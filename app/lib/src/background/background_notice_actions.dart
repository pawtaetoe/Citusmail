// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import '../features/security/state/app_lock.dart';
import '../services/app_services.dart';
import '../services/app_settings.dart';
import '../services/notice_actions.dart';
import '../services/secret_store.dart';

/// Opens the store, or null when there is none yet.
typedef OpenStore = Future<(MailStore, SecretStore)?> Function();

/// Sends [accountId]'s queued changes to the server.
typedef SendQueued = Future<void> Function(
  MailStore store,
  SecretStore secrets,
  AccountId accountId,
);

/// Takes down what [accountId]'s handled mail left on screen.
typedef Withdraw = Future<void> Function(MailStore store, AccountId accountId);

/// Hands a pressed button to the app's own engine; true once it acted.
typedef HandOff = Future<bool> Function(NoticeAction action, MessageId id);

/// Android: Archive, Mark as read or Delete pressed on a notification, in
/// the background engine Android starts for it (also with the app closed).
/// While the app's own engine syncs, the app acts on it ([AppNoticeActions])
/// and sends it with its next sync, so no second engine syncs alongside.
/// Otherwise the change is made here as the app makes it ([NoticeActions])
/// and replayed to the server at once, on this engine's own connection;
/// what fails is retried by the next sync; [done] then clears what the
/// change left on screen (a summary). Nothing happens with
/// notifications off or the app lock on. Presses run one at a time (the
/// engine is reused).
abstract final class BackgroundNoticeActions {
  static Future<void> _last = Future.value();

  static Future<void> run(
    NoticeAction action,
    MessageId messageId, {
    OpenStore open = AppStartup.openExisting,
    HandOff handOff = AppNoticeActions.handOff,
    SendQueued send = _replay,
    Withdraw? done,
  }) {
    final next = _last.then(
      (_) => _run(action, messageId, open, handOff, send, done),
    );
    _last = next.then((_) {}, onError: (Object _) {});
    return next;
  }

  static Future<void> _run(
    NoticeAction action,
    MessageId messageId,
    OpenStore open,
    HandOff handOff,
    SendQueued send,
    Withdraw? done,
  ) async {
    final opened = await open();
    if (opened == null) return;
    final (store, secrets) = opened;
    try {
      if (!AppSettings(store).notifications || AppLock.isEnabledIn(store)) {
        return;
      }
      if (await handOff(action, messageId)) return;
      // A late answer from the app finds the change made: nothing to send.
      final accountId = NoticeActions(
        store,
        MailActions(store),
      ).perform(action, messageId);
      if (accountId == null) return;
      await done?.call(store, accountId);
      await send(store, secrets, accountId);
    } finally {
      store.close();
    }
  }

  static Future<void> _replay(
    MailStore store,
    SecretStore secrets,
    AccountId accountId,
  ) async {
    final engine = SyncEngine(
      store,
      DefaultMailConnector(KeychainCredentials(secrets)),
      syncCodes: KeychainSyncCodes(secrets),
    );
    try {
      await engine.replayNow(accountId);
    } finally {
      await engine.dispose();
    }
  }
}

/// Android: buttons pressed while the app's own engine syncs are done by
/// the app ([MailNotifier.create]'s onAction), found through a port named
/// in [IsolateNameServer]. The port is open only while that engine syncs:
/// stopped, the app would only queue the change, so the background engine
/// sends it at once instead.
abstract final class AppNoticeActions {
  static const _portName = 'citusmail/notice-actions';

  /// How long a background engine waits for the app's answer. A stale
  /// name (the app's isolate gone) never answers.
  static const answerTimeout = Duration(seconds: 2);

  static Future<void> Function(NoticeAction action, MessageId id)? _handler;
  static bool _syncing = false;
  static ReceivePort? _port;

  /// In the app: how it acts on a button.
  static void handleWith(
    Future<void> Function(NoticeAction action, MessageId id)? handler,
  ) {
    _handler = handler;
    _update();
  }

  /// In the app: its engine started ([on]) or stopped syncing.
  static void appSyncing(bool on) {
    _syncing = on;
    _update();
  }

  static void _update() {
    final handler = _handler;
    if (handler != null && _syncing) {
      if (_port != null) return;
      final port = ReceivePort();
      _port = port;
      IsolateNameServer.removePortNameMapping(_portName);
      IsolateNameServer.registerPortWithName(port.sendPort, _portName);
      port.listen((message) => unawaited(_answer(message)));
    } else if (_port case final port?) {
      IsolateNameServer.removePortNameMapping(_portName);
      port.close();
      _port = null;
    }
  }

  // Message: the button's id and a port for the answer (true once done).
  static Future<void> _answer(Object? message) async {
    if (message is! List || message.length != 2) return;
    final [id, reply] = message;
    if (reply is! SendPort) return;
    final button = NoticeAction.parse(id is String ? id : null);
    final handler = _handler;
    if (button == null || handler == null || !_syncing) {
      reply.send(false);
      return;
    }
    try {
      await handler(button.action, button.messageId);
      reply.send(true);
    } on Object catch (e) {
      debugPrint('notification action: ${e.runtimeType}');
      reply.send(false);
    }
  }

  /// In a background engine: asks the app to do [action] on [messageId];
  /// false when the app's engine does not sync or did not answer in time.
  static Future<bool> handOff(
    NoticeAction action,
    MessageId messageId, {
    Duration timeout = answerTimeout,
  }) async {
    final app = IsolateNameServer.lookupPortByName(_portName);
    if (app == null) return false;
    final answer = ReceivePort();
    try {
      app.send([action.idFor(messageId), answer.sendPort]);
      final done = await answer.first.timeout(timeout, onTimeout: () => false);
      return done == true;
    } finally {
      answer.close();
    }
  }
}
