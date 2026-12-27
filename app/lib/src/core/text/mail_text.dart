// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_sort/mail_sort.dart' show DueDates;
import 'package:mail_store/mail_store.dart';

import '../theme/app_icons.dart';

/// User-facing names, icons and dates for mail, in one place.
abstract final class MailText {
  /// The colour of pins everywhere.
  static const pinColor = Color(0xFFE5484D);

  static String section(SmartSection section) => switch (section) {
    SmartSection.pinned => 'Pinned',
    SmartSection.codes => 'Verification',
    SmartSection.screener => 'Screener',
    SmartSection.snoozed => 'Snoozed',
    SmartSection.important => 'Important',
    SmartSection.general => 'General',
    SmartSection.notifications => 'Notifications',
    SmartSection.newsletters => 'Newsletters',
  };

  /// Snoozed mail: the time it comes back, the "Snoozed" badge.
  /// Reaches 4.5:1 as text on the list, a selected row and its badge.
  static Color snoozeColor(Brightness brightness) =>
      brightness == Brightness.light
      ? const Color(0xFF951868)
      : const Color(0xFFFAA8D8);

  static IconData sectionIcon(SmartSection section) => switch (section) {
    SmartSection.pinned => AppIcons.pins,
    SmartSection.codes => AppIcons.codes,
    SmartSection.screener => AppIcons.screener,
    SmartSection.snoozed => AppIcons.snoozed,
    SmartSection.important => AppIcons.important,
    SmartSection.general => AppIcons.mail,
    SmartSection.notifications => AppIcons.notifications,
    SmartSection.newsletters => AppIcons.newsletters,
  };

  static Color sectionColor(SmartSection section, ColorScheme colors) =>
      switch (section) {
        SmartSection.pinned => pinColor,
        SmartSection.codes => const Color(0xFF0B8AA8),
        SmartSection.screener => const Color(0xFF0090FF),
        SmartSection.snoozed => snoozeColor(colors.brightness),
        SmartSection.important => const Color(0xFFF5A524),
        SmartSection.general => colors.primary,
        SmartSection.notifications => const Color(0xFF30A46C),
        SmartSection.newsletters => const Color(0xFFF76B15),
      };

  /// A folder's name in the sidebar: standard folders get standard names,
  /// whatever the server calls them.
  static String folder(StoredMailbox mailbox) => mailbox.isInbox
      ? 'Inbox'
      : switch (mailbox.specialUse) {
          SpecialUse.sent => 'Sent',
          SpecialUse.drafts => 'Drafts',
          SpecialUse.archive => 'Archive',
          SpecialUse.trash => 'Trash',
          SpecialUse.junk => 'Spam',
          SpecialUse.all => 'All Mail',
          SpecialUse.flagged => 'Starred',
          SpecialUse.important => 'Important',
          null => _lastSegment(mailbox),
        };

  static IconData folderIcon(StoredMailbox mailbox) => mailbox.isInbox
      ? AppIcons.inbox
      : switch (mailbox.specialUse) {
          SpecialUse.sent => AppIcons.sent,
          SpecialUse.drafts => AppIcons.drafts,
          SpecialUse.archive => AppIcons.archive,
          SpecialUse.trash => AppIcons.delete,
          SpecialUse.junk => AppIcons.junk,
          SpecialUse.all => AppIcons.allMail,
          SpecialUse.flagged => AppIcons.starred,
          SpecialUse.important => AppIcons.important,
          null => AppIcons.folder,
        };

  /// `INBOX.Projects.2026` -> `2026` (the tree shows the rest).
  static String _lastSegment(StoredMailbox mailbox) {
    final delimiter = mailbox.delimiter;
    if (delimiter == null || delimiter.isEmpty) return mailbox.name;
    return mailbox.name.split(delimiter).last;
  }

  /// Who a message is from, for lists.
  static String sender(StoredMessage message) {
    final from = message.from;
    return from == null ? '(no sender)' : person(from);
  }

  /// A person's name for lists, or their address without one.
  static String person(MailAddress address) {
    final name = address.displayName?.trim();
    return name == null || name.isEmpty ? address.address : name;
  }

  static String subject(StoredMessage message) {
    final subject = message.subject?.trim();
    return subject == null || subject.isEmpty ? '(no subject)' : subject;
  }

  static String address(MailAddress address) =>
      address.named(address.displayName?.trim());

  /// Time today, "Yesterday", day and month this year, else a full date.
  static String listDate(BuildContext context, DateTime when) {
    final local = when.toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(local.year, local.month, local.day);
    final localizations = MaterialLocalizations.of(context);
    if (day == today) {
      return localizations.formatTimeOfDay(
        TimeOfDay.fromDateTime(local),
        alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
      );
    }
    if (DueDates.daysBetween(day, today) == 1) return 'Yesterday';
    if (local.year == now.year) return localizations.formatShortMonthDay(local);
    return localizations.formatShortDate(local);
  }

  /// A day and time in a sentence: "Nov 6, 3:42 PM", with the year when
  /// it isn't this year.
  static String dayAndTime(BuildContext context, DateTime when) {
    final local = when.toLocal();
    final localizations = MaterialLocalizations.of(context);
    final day = local.year == DateTime.now().year
        ? localizations.formatShortMonthDay(local)
        : localizations.formatShortDate(local);
    final time = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(local),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return '$day, $time';
  }

  /// The date in the reading pane: weekday, date and time.
  static String fullDate(BuildContext context, DateTime when) {
    final local = when.toLocal();
    final localizations = MaterialLocalizations.of(context);
    final time = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(local),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return '${localizations.formatFullDate(local)}, $time';
  }

  static String size(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

/// What needs a connection, said the same way wherever it is offered
/// while no account can connect: a clear message instead of a silent
/// failure.
abstract final class NeedsConnection {
  /// An attachment of an email whose text alone is on the device.
  static const attachment =
      'You\'re offline. Attachments download once you\'re back online.';

  /// The text alone was downloaded ahead of time ("Available offline").
  static const textOnly =
      'Downloaded for reading offline, without its attachments: they '
      'download once you\'re back online.';
}
