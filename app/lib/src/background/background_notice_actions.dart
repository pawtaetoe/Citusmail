// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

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

/// Android: Archive, Mark as read or Delete pressed on a notification, in
/// the background engine Android starts for it (also with the app closed).
/// The change is made as the app makes it ([NoticeActions]) and replayed
/// to the server at once, on this engine's own connection; what fails is
/// retried by the next sync. Nothing happens with notifications off or the
/// app lock on. Presses run one at a time (the engine is reused).
abstract final class BackgroundNoticeActions {
  static Future<void> _last = Future.value();

  static Future<void> run(
    NoticeAction action,
    MessageId messageId, {
    OpenStore open = AppStartup.openExisting,
    SendQueued send = _replay,
  }) {
    final next = _last.then((_) => _run(action, messageId, open, send));
    _last = next.then((_) {}, onError: (Object _) {});
    return next;
  }

  static Future<void> _run(
    NoticeAction action,
    MessageId messageId,
    OpenStore open,
    SendQueued send,
  ) async {
    final opened = await open();
    if (opened == null) return;
    final (store, secrets) = opened;
    try {
      if (!AppSettings(store).notifications || AppLock.isEnabledIn(store)) {
        return;
      }
      final accountId = NoticeActions(
        store,
        MailActions(store),
      ).perform(action, messageId);
      if (accountId != null) await send(store, secrets, accountId);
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
