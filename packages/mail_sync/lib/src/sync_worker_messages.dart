// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// What the UI isolate and the worker send each other.

part of 'sync_worker.dart';

final class _Boot {
  const _Boot(this.config, this.replyTo);

  final SyncWorkerConfig config;
  final SendPort replyTo;
}

final class _Ready {
  const _Ready(this.commands);

  final SendPort commands;
}

final class _Request {
  const _Request(this.id, this.command);

  final int id;
  final _Command command;
}

final class _Reply {
  const _Reply(this.id, this.value);

  final int id;
  final Object? value;
}

final class _Failed {
  const _Failed(this.id, this.error);

  final int id;
  final Object error;
}

final class _Event {
  const _Event(this.event);

  final SyncEvent event;
}

final class _PasswordRequest {
  const _PasswordRequest(this.id, this.account);

  final int id;
  final Account account;
}

final class _SyncCodeRequest {
  const _SyncCodeRequest(this.id);

  final int id;
}

final class _SyncCodeReply {
  const _SyncCodeReply(this.id, this.code);

  final int id;
  final String? code;
}

final class _PasswordReply {
  const _PasswordReply(this.id, this.password, this.failure);

  final int id;
  final String? password;
  final SyncFailure? failure;
}

sealed class _Command {
  const _Command();
}

final class _ForgetAppData extends _Command {
  const _ForgetAppData();
}

final class _Start extends _Command {
  const _Start();
}

final class _Stop extends _Command {
  const _Stop();
}

final class _SyncNow extends _Command {
  const _SyncNow(this.accountId);

  final AccountId? accountId;
}

final class _SyncFolder extends _Command {
  const _SyncFolder(this.mailboxId);

  final MailboxId mailboxId;
}

final class _RequestSync extends _Command {
  const _RequestSync(this.accountId, this.mailboxIds);

  final AccountId accountId;

  /// Null for every folder.
  final Set<MailboxId>? mailboxIds;
}

final class _CheckInboxes extends _Command {
  const _CheckInboxes();
}

final class _Reconnect extends _Command {
  const _Reconnect();
}

final class _SyncAt extends _Command {
  const _SyncAt(this.accountId, this.at, this.mailboxIds);

  final AccountId accountId;
  final DateTime at;

  /// Null for every folder.
  final Set<MailboxId>? mailboxIds;
}

final class _LoadBody extends _Command {
  const _LoadBody(
    this.messageId, {
    this.background = false,
    this.textOnly = false,
  });

  final MessageId messageId;
  final bool background;
  final bool textOnly;
}

final class _Resort extends _Command {
  const _Resort();
}

final class _CountSearchWords extends _Command {
  const _CountSearchWords();
}

final class _LookUpFiles extends _Command {
  const _LookUpFiles(this.messageIds);

  final List<MessageId> messageIds;
}

final class _FetchOlder extends _Command {
  const _FetchOlder(this.mailboxId, this.count);

  final MailboxId mailboxId;
  final int count;
}

final class _SearchServer extends _Command {
  const _SearchServer(this.accountId, this.text, this.filters);

  final AccountId accountId;
  final String text;
  final SearchFilters filters;
}

final class _CreateFolder extends _Command {
  const _CreateFolder(this.accountId, this.name);

  final AccountId accountId;
  final String name;
}

final class _ReadVacation extends _Command {
  const _ReadVacation(this.account);

  final Account account;
}

final class _WriteVacation extends _Command {
  const _WriteVacation(this.account, this.reply, this.zone);

  final Account account;
  final VacationReply reply;
  final Duration zone;
}

final class _BackfillVectors extends _Command {
  const _BackfillVectors(this.policy, {required this.recentOnly});

  final BackfillPolicy policy;
  final bool recentOnly;
}

final class _PrefetchText extends _Command {
  const _PrefetchText(this.since, this.max);

  final DateTime? since;
  final int? max;
}

final class _FreeTextOnly extends _Command {
  const _FreeTextOnly(this.keepOpenedSince, {this.receivedBefore});

  final DateTime keepOpenedSince;
  final DateTime? receivedBefore;
}

final class _AccountsChanged extends _Command {
  const _AccountsChanged();
}

final class _Shutdown extends _Command {
  const _Shutdown();
}
