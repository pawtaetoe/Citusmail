// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:typed_data';

import 'package:mail_protocol/mail_protocol.dart';

/// An action done locally that the server must also get. Every action is
/// idempotent: replaying it after a crash or after another device's changes
/// is harmless (a message already gone counts as done).
sealed class OutboxAction {
  const OutboxAction();

  Map<String, Object?> toJson();

  String encode() => jsonEncode(toJson());

  /// Parses a stored action. Throws [FormatException] for anything that is
  /// not a valid action, so a corrupted entry fails instead of misbehaving.
  static OutboxAction decode(String text) {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      throw const FormatException('action is not JSON');
    }
    if (json is! Map<String, Object?>) {
      throw const FormatException('action is not an object');
    }
    try {
      return switch (json['type']) {
        'setFlags' => SetFlagsAction(
          mailboxId: _mailbox(json, 'mailboxId'),
          uidValidity: _int(json, 'uidValidity'),
          uids: _uids(json),
          add: _strings(json, 'add'),
          remove: _strings(json, 'remove'),
        ),
        'move' => MoveAction(
          mailboxId: _mailbox(json, 'mailboxId'),
          uidValidity: _int(json, 'uidValidity'),
          uids: _uids(json),
          targetMailboxId: _mailbox(json, 'targetMailboxId'),
        ),
        'delete' => DeleteAction(
          mailboxId: _mailbox(json, 'mailboxId'),
          uidValidity: _int(json, 'uidValidity'),
          uids: _uids(json),
        ),
        'append' => AppendAction(
          mailboxId: _mailbox(json, 'mailboxId'),
          flags: _strings(json, 'flags'),
          replaces: _replaces(json),
          replacesId: json['replacesId'] == null
              ? null
              : _string(json, 'replacesId'),
        ),
        'removeDraft' => RemoveDraftAction(
          mailboxId: _mailbox(json, 'mailboxId'),
          messageId: _string(json, 'messageId'),
        ),
        'send' => SendAction(
          from: _string(json, 'from'),
          recipients: _strings(json, 'recipients'),
          sentMailboxId: json['sentMailboxId'] == null
              ? null
              : _mailbox(json, 'sentMailboxId'),
          smtpAccepted: json['smtpAccepted'] == true,
          schedule: json['schedule'] == null
              ? null
              : SendSchedule._fromJson(json['schedule']),
          draft: json['draft'] == null ? null : _string(json, 'draft'),
          replaces: _replaces(json),
          // Older entries kept the flag on the schedule.
          failureNoticed:
              json['failureNoticed'] == true ||
              (json['schedule'] as Map?)?['failureNoticed'] == true,
        ),
        _ => throw FormatException('unknown action type ${json['type']}'),
      };
    } on ArgumentError catch (e) {
      // Constructor validation failed: the stored data is not a valid action.
      throw FormatException('invalid action: ${e.message}');
    }
  }

  static int _int(Map<String, Object?> json, String key) {
    final value = json[key];
    if (value is! int) throw FormatException('$key must be an integer');
    return value;
  }

  static MailboxId _mailbox(Map<String, Object?> json, String key) =>
      MailboxId(_int(json, key));

  static DraftCopy? _replaces(Map<String, Object?> json) {
    final value = json['replaces'];
    if (value == null) return null;
    return DraftCopy.fromJson(value) ??
        (throw const FormatException('replaces must be a draft copy'));
  }

  static String _string(Map<String, Object?> json, String key) {
    final value = json[key];
    if (value is! String) throw FormatException('$key must be a string');
    return value;
  }

  static List<int> _uids(Map<String, Object?> json) {
    final value = json['uids'];
    if (value is! List || value.any((v) => v is! int || v < 1)) {
      throw const FormatException('uids must be a list of UIDs');
    }
    return value.cast<int>();
  }

  static List<String> _strings(Map<String, Object?> json, String key) {
    final value = json[key];
    if (value is! List || value.any((v) => v is! String)) {
      throw FormatException('$key must be a list of strings');
    }
    return value.cast<String>();
  }
}

/// An action on messages identified by UID in one folder.
///
/// Records the folder's UIDVALIDITY when the action was taken: if the
/// server has since reset the folder, the same UIDs may name different
/// messages, so the action must not be replayed.
sealed class UidAction extends OutboxAction {
  UidAction({
    required this.mailboxId,
    required this.uidValidity,
    required List<int> uids,
  }) : uids = List.unmodifiable(uids) {
    if (this.uids.isEmpty || this.uids.any((u) => u < 1)) {
      throw ArgumentError('UIDs must be at least 1');
    }
    if (uidValidity < 1) throw ArgumentError('UIDVALIDITY must be at least 1');
  }

  final MailboxId mailboxId;
  final int uidValidity;
  final List<int> uids;

  Map<String, Object?> get _common => {
    'mailboxId': mailboxId.value,
    'uidValidity': uidValidity,
    'uids': uids,
  };
}

/// Add and/or remove flags (read, flagged...).
final class SetFlagsAction extends UidAction {
  SetFlagsAction({
    required super.mailboxId,
    required super.uidValidity,
    required super.uids,
    List<String> add = const [],
    List<String> remove = const [],
  }) : add = List.unmodifiable(add),
       remove = List.unmodifiable(remove) {
    if (add.isEmpty && remove.isEmpty) throw ArgumentError('nothing to change');
  }

  final List<String> add;
  final List<String> remove;

  @override
  Map<String, Object?> toJson() => {
    'type': 'setFlags',
    ..._common,
    'add': add,
    'remove': remove,
  };
}

/// Move messages to another folder (archive, sort into a folder...).
final class MoveAction extends UidAction {
  MoveAction({
    required super.mailboxId,
    required super.uidValidity,
    required super.uids,
    required this.targetMailboxId,
  }) {
    if (mailboxId == targetMailboxId) {
      throw ArgumentError('source and target are the same folder');
    }
  }

  final MailboxId targetMailboxId;

  @override
  Map<String, Object?> toJson() => {
    'type': 'move',
    ..._common,
    'targetMailboxId': targetMailboxId.value,
  };
}

/// Delete messages: move them to Trash, or remove them for good when
/// they already are in Trash.
final class DeleteAction extends UidAction {
  DeleteAction({
    required super.mailboxId,
    required super.uidValidity,
    required super.uids,
  });

  @override
  Map<String, Object?> toJson() => {'type': 'delete', ..._common};
}

/// Exactly one message in a Drafts folder, for a draft without a
/// Message-ID to find it by. UIDs are never used again while the folder's
/// UIDVALIDITY stays the same, so it can't name another message.
final class DraftCopy {
  const DraftCopy({
    required this.mailboxId,
    required this.uidValidity,
    required this.uid,
  });

  /// Reads what [toJson] wrote; null for anything else.
  static DraftCopy? fromJson(Object? json) => switch (json) {
    {
      'mailboxId': final int mailboxId,
      'uidValidity': final int uidValidity,
      'uid': final int uid,
    }
        when uidValidity >= 1 && uid >= 1 =>
      DraftCopy(
        mailboxId: MailboxId(mailboxId),
        uidValidity: uidValidity,
        uid: uid,
      ),
    _ => null,
  };

  final MailboxId mailboxId;
  final int uidValidity;
  final int uid;

  Map<String, Object?> toJson() => {
    'mailboxId': mailboxId.value,
    'uidValidity': uidValidity,
    'uid': uid,
  };
}

/// Store a message (the entry's data) in a folder, e.g. a draft. Replays
/// skip it if a message with the same Message-ID is already there.
final class AppendAction extends OutboxAction {
  AppendAction({
    required this.mailboxId,
    List<String> flags = const [],
    this.replaces,
    this.replacesId,
  }) : flags = List.unmodifiable(flags) {
    if (replacesId case final id?) RemoveDraftAction.checkId(id);
  }

  final MailboxId mailboxId;
  final List<String> flags;

  /// The older copy of this draft, removed once this one is stored.
  final DraftCopy? replaces;

  /// The Message-ID of that copy (without angle brackets), when it has one.
  final String? replacesId;

  @override
  Map<String, Object?> toJson() => {
    'type': 'append',
    'mailboxId': mailboxId.value,
    'flags': flags,
    'replaces': ?replaces?.toJson(),
    'replacesId': ?replacesId,
  };
}

/// Remove an older copy of a draft from the Drafts folder, found by its
/// Message-ID. Only messages that are marked as drafts are removed, so a
/// real message can never be deleted this way.
final class RemoveDraftAction extends OutboxAction {
  RemoveDraftAction({required this.mailboxId, required this.messageId}) {
    checkId(messageId);
  }

  /// Throws [ArgumentError] unless [messageId] is one, without brackets.
  static void checkId(String messageId) {
    if (messageId.isEmpty ||
        messageId.length > 998 ||
        messageId.contains(RegExp(r'[\s<>]'))) {
      throw ArgumentError.value(messageId, 'messageId', 'not a Message-ID');
    }
  }

  final MailboxId mailboxId;

  /// Without angle brackets.
  final String messageId;

  @override
  Map<String, Object?> toJson() => {
    'type': 'removeDraft',
    'mailboxId': mailboxId.value,
    'messageId': messageId,
  };
}

/// Send a built message (the entry's data) and save it to Sent.
final class SendAction extends OutboxAction {
  SendAction({
    required this.from,
    required List<String> recipients,
    this.sentMailboxId,
    this.smtpAccepted = false,
    this.schedule,
    this.draft,
    this.replaces,
    this.failureNoticed = false,
  }) : recipients = List.unmodifiable(recipients) {
    if (this.recipients.isEmpty) throw ArgumentError('no recipients');
  }

  /// Envelope sender address.
  final String from;

  /// Envelope recipient addresses (To, Cc and Bcc).
  final List<String> recipients;
  final MailboxId? sentMailboxId;

  /// Set as soon as the SMTP server accepted the message, before saving to
  /// Sent, so a crash in between never sends the message twice.
  final bool smtpAccepted;

  /// Set when the user chose a time to send it ("Send later").
  final SendSchedule? schedule;

  /// The draft's content as the compose window stores it, to bring a
  /// failed send back for editing. Scheduled sends keep it in [schedule].
  final String? draft;

  /// The draft's copy in the Drafts folder, removed once this is sent.
  final DraftCopy? replaces;

  /// The user was told that sending failed (so it is told once).
  final bool failureNoticed;

  SendAction markAccepted() => _copy(smtpAccepted: true);

  /// The same send with [schedule] in place of the current one.
  SendAction withSchedule(SendSchedule schedule) => _copy(schedule: schedule);

  SendAction withFailureNoticed(bool noticed) => _copy(failureNoticed: noticed);

  SendAction _copy({
    bool? smtpAccepted,
    SendSchedule? schedule,
    bool? failureNoticed,
  }) => SendAction(
    from: from,
    recipients: recipients,
    sentMailboxId: sentMailboxId,
    smtpAccepted: smtpAccepted ?? this.smtpAccepted,
    schedule: schedule ?? this.schedule,
    draft: draft,
    replaces: replaces,
    failureNoticed: failureNoticed ?? this.failureNoticed,
  );

  @override
  Map<String, Object?> toJson() => {
    'type': 'send',
    'from': from,
    'recipients': recipients,
    'sentMailboxId': sentMailboxId?.value,
    'smtpAccepted': smtpAccepted,
    if (schedule case final s?) 'schedule': s._toJson(),
    'draft': ?draft,
    'replaces': ?replaces?.toJson(),
    if (failureNoticed) 'failureNoticed': true,
  };
}

/// When a scheduled message goes out, and what is needed to take it back
/// as a draft until then. The entry's not-before time is the send time;
/// this keeps the chosen time after a retry moves that, and marks the
/// entry as one the user scheduled (not one waiting out the undo delay).
///
/// Scheduled messages stay on this device (the outbox is never synced),
/// so only this device sends them, once.
final class SendSchedule {
  SendSchedule({
    required DateTime at,
    required this.draft,
    List<int> followUps = const [],
  }) : at = at.toUtc(),
       followUps = List.unmodifiable(followUps) {
    if (this.at.isBefore(DateTime.utc(2000))) {
      throw ArgumentError.value(at, 'at');
    }
    if (this.followUps.any((id) => id < 1)) {
      throw ArgumentError('follow-up ids must be at least 1');
    }
  }

  /// The chosen time (UTC).
  final DateTime at;

  /// The draft's content as the compose window stores it, to bring it
  /// back for editing (attachments are read from the message itself).
  final String draft;

  /// Outbox entries that go with the send and are taken back with it
  /// (such as marking the replied-to message answered).
  final List<int> followUps;

  SendSchedule copyWith({List<int>? followUps}) => SendSchedule(
    at: at,
    draft: draft,
    followUps: followUps ?? this.followUps,
  );

  Map<String, Object?> _toJson() => {
    'at': at.millisecondsSinceEpoch,
    'draft': draft,
    'followUps': followUps,
  };

  static SendSchedule _fromJson(Object? json) {
    if (json is! Map<String, Object?>) {
      throw const FormatException('schedule must be an object');
    }
    final at = json['at'];
    final draft = json['draft'];
    final followUps = json['followUps'];
    if (at is! int) throw const FormatException('schedule.at must be a time');
    if (draft is! String) {
      throw const FormatException('schedule.draft must be a string');
    }
    if (followUps is! List || followUps.any((v) => v is! int)) {
      throw const FormatException('schedule.followUps must be entry ids');
    }
    return SendSchedule(
      at: DateTime.fromMillisecondsSinceEpoch(at, isUtc: true),
      draft: draft,
      followUps: followUps.cast<int>(),
    );
  }
}

/// Whether the entry is waiting or has given up.
enum OutboxState { pending, failed }

/// A queued action as stored.
final class OutboxEntry {
  const OutboxEntry({
    required this.id,
    required this.accountId,
    required this.action,
    required this.state,
    required this.attempts,
    required this.createdAt,
    required this.notBefore,
    this.data,
    this.lastError,
  });

  final int id;
  final AccountId accountId;
  final OutboxAction action;

  /// Raw message bytes for append and send.
  final Uint8List? data;
  final OutboxState state;
  final int attempts;
  final String? lastError;
  final DateTime createdAt;

  /// Retry no earlier than this (backoff after failures).
  final DateTime notBefore;
}
