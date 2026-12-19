// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_store/mail_store.dart';

import 'search_choices.dart';

export 'search_choices.dart';

/// What the message list shows.
sealed class MailLocation {
  const MailLocation();

  /// The account it is limited to, or null for all accounts.
  AccountId? get accountId => null;
}

/// The inbox of every account (or one), as the Smart Inbox.
final class InboxLocation extends MailLocation {
  const InboxLocation({this.accountId});

  @override
  final AccountId? accountId;

  @override
  bool operator ==(Object other) =>
      other is InboxLocation && other.accountId == accountId;

  @override
  int get hashCode => Object.hash(InboxLocation, accountId);
}

/// All messages of one Smart Inbox section ("Show all").
final class SectionLocation extends MailLocation {
  const SectionLocation(this.section, {this.accountId});

  final SmartSection section;

  @override
  final AccountId? accountId;

  @override
  bool operator ==(Object other) =>
      other is SectionLocation &&
      other.section == section &&
      other.accountId == accountId;

  @override
  int get hashCode => Object.hash(SectionLocation, section, accountId);
}

/// One server folder.
final class FolderLocation extends MailLocation {
  const FolderLocation(this.mailboxId, this.accountId);

  final MailboxId mailboxId;

  @override
  final AccountId accountId;

  @override
  bool operator ==(Object other) =>
      other is FolderLocation && other.mailboxId == mailboxId;

  @override
  int get hashCode => Object.hash(FolderLocation, mailboxId);
}

/// Pinned messages in every folder of every account.
final class PinsLocation extends MailLocation {
  const PinsLocation();

  @override
  bool operator ==(Object other) => other is PinsLocation;

  @override
  int get hashCode => (PinsLocation).hashCode;
}

/// Search results across everything stored. Typos are corrected when
/// what was typed finds little, unless [exact] ("Search for … instead").
/// [text] is empty when only [choices] (filters) narrow the mail.
final class SearchLocation extends MailLocation {
  const SearchLocation(
    this.text, {
    this.exact = false,
    this.choices = const SearchChoices(),
  });

  final String text;
  final bool exact;
  final SearchChoices choices;

  @override
  bool operator ==(Object other) =>
      other is SearchLocation &&
      other.text == text &&
      other.exact == exact &&
      other.choices == choices;

  @override
  int get hashCode => Object.hash(SearchLocation, text, exact, choices);
}

/// Messages waiting to be sent, or that failed.
final class OutboxLocation extends MailLocation {
  const OutboxLocation();

  @override
  bool operator ==(Object other) => other is OutboxLocation;

  @override
  int get hashCode => (OutboxLocation).hashCode;
}

/// Snoozed mail, soonest back first.
final class SnoozedLocation extends MailLocation {
  const SnoozedLocation();

  @override
  bool operator ==(Object other) => other is SnoozedLocation;

  @override
  int get hashCode => (SnoozedLocation).hashCode;
}

/// Sent mail waiting for a reply ("Remind me if no reply"), and what came
/// back with "No reply yet".
final class FollowUpsLocation extends MailLocation {
  const FollowUpsLocation();

  @override
  bool operator ==(Object other) => other is FollowUpsLocation;

  @override
  int get hashCode => (FollowUpsLocation).hashCode;
}

/// Drafts kept on this device, for an account without a Drafts folder on
/// its server.
final class DeviceDraftsLocation extends MailLocation {
  const DeviceDraftsLocation(this.accountId);

  @override
  final AccountId accountId;

  @override
  bool operator ==(Object other) =>
      other is DeviceDraftsLocation && other.accountId == accountId;

  @override
  int get hashCode => Object.hash(DeviceDraftsLocation, accountId);
}
