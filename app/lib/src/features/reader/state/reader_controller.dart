// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_sort/mail_sort.dart' show VerificationCodes;
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';
import 'package:mail_trust/mail_trust.dart';
import 'package:mail_unsubscribe/mail_unsubscribe.dart';
import 'package:mail_view/mail_view.dart';

import '../../../services/app_services.dart';
import '../../../services/trust_context.dart';
import '../../compose/state/compose_starter.dart';
import '../../discover/state/tip_log.dart';
import '../../inbox/state/mail_counts.dart';
import '../../inbox/state/message_list_model.dart';
import '../../inbox/state/same_content.dart';
import 'read_by.dart';
import 'reader_state.dart';

/// The open message: opening it (read, downloaded and checked), moving to
/// the next one, its images, and keeping it fresh after changes. Drafts
/// open in the compose window instead ([ComposeStarter]).
final class ReaderController {
  ReaderController(
    this._services,
    this._list,
    this._counts,
    this._compose, {
    required this._refresh,
  });

  final AppServices _services;
  final MessageListModel _list;
  final CountsController _counts;
  final ComposeStarter _compose;

  /// Re-reads the mail screen (after a code is found in a message).
  final VoidCallback _refresh;
  bool _disposed = false;

  /// Whether the screen has closed (nothing may be shown any more).
  bool get disposed => _disposed;

  MailStore get _store => _services.store;

  final reader = ValueNotifier<ReaderState>(const ReaderEmpty());

  StoredMessage? get selected => reader.value.message;

  /// Opens [message]: marks it read and shows it, downloading it first if
  /// needed. Drafts open in the compose window instead.
  Future<void> open(StoredMessage message) async {
    if (_compose.isDraft(message)) return _compose.editDraft(message);
    final readBefore = message.flags.seen;
    if (!message.flags.seen) {
      _services.actions.markRead([message]);
      // Only this folder, not every folder of the account.
      _services.worker.requestSync(
        message.accountId,
        mailboxIds: {message.mailboxId},
      );
      message = _store.messages.byId(message.id) ?? message;
      _list.refresh();
      _counts.refresh();
    }
    reader.value = ReaderLoading(message);
    try {
      final ready = await readerFor(message);
      if (_disposed || selected?.id != message.id) return;
      reader.value = ready.copyWith(readBefore: readBefore);
      // For "Free up space": what was opened lately is kept.
      _store.messages.markOpened(message.id);
      if (ready.textOnly) unawaited(_downloadWhole(ready));
    } on BodyUnavailableException catch (e) {
      if (_disposed || selected?.id != message.id) return;
      reader.value = ReaderFailed(message, switch (e.problem) {
        BodyProblem.tooLarge => 'This message is too large to show.',
        BodyProblem.gone => 'This message is no longer on the server.',
        BodyProblem.folderChanged =>
          'The folder changed on the server. Try again after the next sync.',
      });
    } on SyncWorkerException catch (e) {
      if (_disposed || selected?.id != message.id) return;
      reader.value = notDownloaded(
        message,
        e.failure.kind,
        _store.accounts.byId(message.accountId),
      );
    } on Object catch (error, stack) {
      // A bug (parsing, the store): reported, and the pane offers a retry
      // instead of spinning.
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'citusmail',
          context: ErrorDescription('while opening a message'),
        ),
      );
      if (_disposed || selected?.id != message.id) return;
      reader.value = ReaderFailed(message, 'This message couldn\'t be shown.');
    }
  }

  /// Why [message] of [account] couldn't be downloaded.
  static ReaderFailed notDownloaded(
    StoredMessage message,
    SyncFailureKind kind,
    Account? account,
  ) => switch (kind) {
    SyncFailureKind.network => ReaderFailed(
      message,
      'Can\'t reach the server. The message opens once you\'re online.',
    ),
    SyncFailureKind.authentication when account != null => ReaderFailed(
      message,
      account.usesOAuth
          ? 'The sign-in of ${account.email} has ended.'
          : 'The server didn\'t accept the password of ${account.email}.',
      refused: account,
    ),
    SyncFailureKind.authentication => ReaderFailed(
      message,
      'The server didn\'t accept the login.',
    ),
    SyncFailureKind.security => ReaderFailed(
      message,
      'The connection was refused for security reasons.',
    ),
    SyncFailureKind.server => ReaderFailed(
      message,
      'The server had a problem. Try again later.',
    ),
  };

  /// Shown from its text alone ("Available offline"): the whole message,
  /// with its attachments, is downloaded now, as when any message is
  /// opened online, and shown once here. Offline, the text stays, and
  /// the pane says the attachments need a connection.
  Future<void> _downloadWhole(ReaderReady shown) async {
    final message = shown.message;
    try {
      await _services.worker.loadBody(message.id);
    } on Object {
      return;
    }
    if (_disposed || _store.messages.isTextOnly(message.id)) return;
    try {
      final whole = await readerFor(message);
      if (_disposed) return;
      if (reader.value case final ReaderReady open
          when open.message.id == message.id && open.textOnly) {
        reader.value = whole.copyWith(
          imagesShown: whole.imagesShown || open.imagesShown,
          readBefore: open.readBefore,
        );
      }
    } on Object {
      // The text stays on screen.
    }
  }

  /// Downloads the whole message the pane shows from its text alone (to
  /// open an attachment). Throws [SyncWorkerException] offline.
  Future<void> downloadWhole(ReaderReady shown) async {
    await _services.worker.loadBody(shown.message.id);
    await _downloadWhole(shown);
  }

  /// [message] read and checked, as the reading pane shows it, without
  /// opening it (it stays unread): downloads it first if needed. Only
  /// its text may be stored ("Available offline"): then it shows from
  /// that ([ReaderReady.textOnly]). Throws [BodyUnavailableException] or
  /// [SyncWorkerException].
  ///
  /// With [opened] false (the message is not shown: Clean up senders'
  /// Unsubscribe), only its text is downloaded when nothing is stored,
  /// never its attachments.
  Future<ReaderReady> readerFor(
    StoredMessage message, {
    bool opened = true,
  }) async {
    if (_store.messages.body(message.id) == null) {
      await (opened
          ? _services.worker.loadBody(message.id)
          : _services.worker.loadText(message.id));
    }
    final raw = _store.messages.body(message.id);
    if (raw == null) throw const BodyUnavailableException(BodyProblem.gone);
    final textOnly = _store.messages.isTextOnly(message.id);
    final files = textOnly ? _files(message.id) : const <FilePart>[];
    // Parsing and checking a large message must not block the UI.
    final (view, trust, plan) = await compute(_parseAndCheck, (
      raw,
      _trustContext(message),
      // Not downloaded, but checked by name: a risky file still warns
      // (and still stops Unsubscribe being offered).
      [for (final f in files) f.name],
    ));
    _findCode(message, view);
    final ready = ReaderReady(
      _store.messages.byId(message.id) ?? message,
      view,
      to: _store.messages.addresses(message.id, 'to'),
      cc: _store.messages.addresses(message.id, 'cc'),
      trust: trust,
      unsubscribe: plan,
      unsubscribed: unsubscriptionFor(message),
      textOnly: textOnly,
      files: files,
      ownMail: _isOwnMail(message),
    );
    return ready.copyWith(
      imagesShown:
          ready.imagesAllowed &&
          ready.senderVerified &&
          _store.imageSenders.isAllowed(ready.message.from?.address),
    );
  }

  /// The attachments listed for [id] (from the server's structure).
  List<FilePart> _files(MessageId id) => [
    for (final value
        in _store.messages.headers(id)[FilePart.storedHeader] ??
            const <String>[])
      ?FilePart.decode(value),
  ];

  /// A verification email opened before its code was found (older mail
  /// the code reader hasn't reached): the code is read now, so the list
  /// shows it from here on.
  void _findCode(StoredMessage message, MessageView view) {
    if (message.category != MessageCategory.codes) return;
    if (message.code?.isNotEmpty ?? false) return;
    final code = VerificationCodes.inMessage(
      message.subject,
      view.body.plainText,
    );
    if (code == null) return;
    _store.messages.setCode(message.id, code);
    _refresh();
  }

  /// What identifies [message]'s list (List-Id, else the sender).
  static String? listKey(StoredMessage message) => Unsubscription.listKeyOf(
    listId: message.listId,
    fromAddress: message.from?.address,
  );

  /// When the user unsubscribed from [message]'s list, if they did.
  Unsubscription? unsubscriptionFor(StoredMessage message) {
    final key = listKey(message);
    return key == null
        ? null
        : _store.unsubscriptions.find(message.accountId, key);
  }

  /// What the message checks need besides the message. Null for the
  /// user's own mail (Sent, Drafts), which needs no checking.
  TrustContext? _trustContext(StoredMessage message) =>
      _isOwnMail(message) ? null : trustContext(_store, message.accountId);

  bool _isOwnMail(StoredMessage message) {
    final use = _store.mailboxes.byId(message.mailboxId)?.specialUse;
    return use == SpecialUse.sent || use == SpecialUse.drafts;
  }

  void close() => reader.value = const ReaderEmpty();

  /// Loads the open message's images; with [always], also for later mail
  /// from this sender (only offered when the server verified the sender).
  void showImages(ReaderReady r, {bool always = false}) {
    if (!r.imagesAllowed) return;
    final from = r.message.from?.address;
    if (always && r.senderVerified && from != null) {
      try {
        _store.imageSenders.allow(from);
      } on ArgumentError {
        // An address that can't be stored: load this time only.
      }
    }
    if (reader.value case final ReaderReady open
        when open.message.id == r.message.id) {
      reader.value = open.copyWith(imagesShown: true);
    }
  }

  /// Opens the message after (or before) the open one in the list.
  void openNext({bool previous = false}) {
    final visible = _list.visible;
    if (visible.isEmpty) return;
    final index = visible.indexWhere((m) => m.id == selected?.id);
    final next = index < 0
        ? 0
        : (previous ? index - 1 : index + 1).clamp(0, visible.length - 1);
    if (next != index) unawaited(open(visible[next]));
  }

  /// Reads the open message again from the store (its flags, its
  /// section); closes it if it is gone. The reading pane is built again
  /// (it also shows what is stored apart from the message: a block, say),
  /// unless [quiet] and the message is as it was.
  void refreshOpen({bool quiet = false}) {
    final current = selected;
    if (current == null) return;
    final fresh = _store.messages.byId(current.id);
    if (fresh == null) {
      reader.value = const ReaderEmpty();
      return;
    }
    // After a sync that left it as it was (most), the open message isn't
    // built again.
    if (quiet && sameMessage(current, fresh)) return;
    reader.value = switch (reader.value) {
      ReaderLoading() => ReaderLoading(fresh),
      final ReaderReady ready => ready.copyWith(message: fresh),
      ReaderFailed(:final reason, :final refused) => ReaderFailed(
        fresh,
        reason,
        refused: refused,
      ),
      ReaderEmpty() => const ReaderEmpty(),
    };
  }

  /// For the user's own mail that asked for read receipts: the receipts
  /// so far (maybe none). Null when it didn't ask.
  List<ReadReceipt>? receiptsFor(StoredMessage message) {
    final id = message.messageId;
    if (id == null) return null;
    final account = _store.accounts.byId(message.accountId);
    final own =
        account != null &&
        message.from?.address.toLowerCase() == account.email.toLowerCase();
    if (!own) return null;
    final asked =
        _store.receipts.wasRequested(message.accountId, id) ||
        _store.messages
            .headers(message.id)
            .containsKey('disposition-notification-to');
    if (!asked) return null;
    return _store.receipts.forMessage(message.accountId, id);
  }

  /// Who read [message], from the receipts that came back, oldest first.
  List<ReadBy> readsOf(StoredMessage message) => ReadBy.of(_store, message);

  late final _tips = TipLog(_store);

  /// Whether tip [id] could show at [where] (the email it is about),
  /// without counting it as shown.
  bool couldTakeTip(String id, {required Object where}) =>
      _tips.couldTake(id, where: where);

  /// Whether tip [id] may show at [where] now; if so it counts as shown.
  bool takeTip(String id, {required Object where}) =>
      _tips.take(id, where: where);

  /// Whether tip [id] was put away in this session.
  bool tipDismissed(String id) => _tips.dismissed(id);

  /// Puts tip [id] away.
  void dismissTip(String id) => _tips.dismiss(id);

  /// Turns all tips off.
  void turnOffTips() => _tips.enabled = false;

  /// Whether only the text of [message] is on the device ("Available
  /// offline"), not the whole message.
  bool isTextOnly(StoredMessage message) =>
      _store.messages.isTextOnly(message.id);

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    reader.dispose();
  }
}

/// Top level, so [compute] sends only the bytes to the helper isolate.
(MessageView, TrustReport, UnsubscribePlan) _parseAndCheck(
  (Uint8List, TrustContext?, List<String>) input,
) {
  final (raw, context, fileNames) = input;
  final view = MessageView.parse(raw);
  final trust = context == null
      ? TrustReport.empty
      : const TrustChecker().check(view, context, fileNames);
  return (view, trust, UnsubscribePlanner.plan(view.message, trust));
}
