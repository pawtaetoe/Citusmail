// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:mail_store/mail_store.dart';

import '../../../core/state/validation.dart';
import '../../../core/text/mail_text.dart';
import '../../../core/theme/app_icons.dart';
import '../../../services/store_reader.dart';
import '../../ai/ui/ai_translate.dart';
import '../../discover/state/feature_id.dart';
import '../../discover/ui/discover_page.dart';
import '../../discover/ui/features.dart';
import '../../discover/ui/keyboard_shortcuts.dart';
import '../../organise/ui/block_dialog.dart';
import '../../organise/ui/move_dialog.dart';
import '../../organise/ui/screener_page.dart';
import '../../organise/ui/snooze_sheet.dart';
import '../../reader/state/summaries.dart';
import '../../settings/ui/settings_catalog.dart';
import '../../settings/ui/settings_page.dart';
import '../state/commands.dart';
import '../state/mail_controller.dart';
import '../state/mail_location.dart';

/// The groups of the command bar's results, in their usual order.
enum CommandGroup {
  recent('Recent'),
  actions('Actions'),
  goTo('Go to'),
  settings('Settings'),
  create('New'),
  emails('Emails');

  const CommandGroup(this.title);

  final String title;
}

/// One thing the command bar can do.
final class Command {
  const Command({
    required this.id,
    required this.group,
    required this.title,
    required this.icon,
    required this.run,
    this.subtitle,
    this.words = const [],
    this.shortcut,
    this.remember = true,
  });

  /// Stable, and the only thing kept of it in the recent commands.
  final CommandId id;
  final CommandGroup group;
  final String title;

  /// A little more, after the title (where it is, what it acts on).
  final String? subtitle;
  final IconData icon;

  /// Other words people use for it.
  final List<String> words;

  /// Its keyboard shortcut, if it has one.
  final String? shortcut;

  /// Whether it may go in the recent commands (not emails or searches).
  final bool remember;
  final VoidCallback run;
}

/// Everything the command bar offers right now: the actions that apply
/// to the open email or the selection, places, settings, new things, and
/// a search of the mail.
final class CommandCatalog {
  CommandCatalog(
    this.context,
    this.controller, {
    this.onAddAccount,
    bool? android,
  }) : _android = android ?? Platform.isAndroid;

  /// Where the commands run: the navigator below the dialog.
  final BuildContext context;
  final MailController controller;

  /// Off, no key hints: the keys do nothing.
  bool get _singleKeys => controller.services.settings.singleKeyShortcuts;
  final VoidCallback? onAddAccount;
  final bool _android;

  late final List<Command> actions = _actions();
  late final List<Command> places = _places();
  late final List<Command> settings = _settings();
  late final List<Command> create = _create();

  List<Command> get all => [...actions, ...places, ...settings, ...create];

  Command? byId(CommandId id) => all.where((c) => c.id == id).firstOrNull;

  // -------------------------------------------------------------- actions

  List<Command> _actions() {
    final c = controller;
    final targets = c.targets;
    if (targets.isEmpty) return const [];
    final reader = c.reader.value;
    final ready = reader is ReaderReady ? reader : null;
    final one = targets.length == 1 ? targets.single : null;
    final on = c.selecting
        ? (one != null
              ? 'On the selected email'
              : 'On ${targets.length} selected emails')
        : 'On the open email';
    Command action(
      CommandAction id,
      String title,
      IconData icon,
      VoidCallback run, {
      String? shortcut,
      List<String> words = const [],
      String? subtitle,
    }) => Command(
      id: ActionCommand(id),
      group: CommandGroup.actions,
      title: title,
      subtitle: subtitle ?? on,
      icon: icon,
      shortcut: _singleKeys ? shortcut : null,
      words: words,
      run: run,
    );

    final canArchive = targets.any((m) {
      final archive = c.archiveFor(m);
      return archive != null && archive.id != m.mailboxId;
    });
    final oneAccount = targets.map((m) => m.accountId).toSet().length == 1;
    final snoozedOne = one != null && c.snoozedUntil(one) != null;
    final pinned = targets.every((m) => m.flags.flagged);
    final read = targets.every((m) => m.flags.seen);
    final open = c.selected;
    final summaries = c.services.summaries;
    return [
      if (canArchive)
        action(
          CommandAction.archive,
          'Archive',
          AppIcons.archive,
          () => c.archive(targets),
          shortcut: 'E',
          words: const ['done', 'file away'],
        ),
      if (!targets.every(c.deletesForever))
        action(
          CommandAction.delete,
          'Move to Trash',
          AppIcons.delete,
          () => c.delete(targets.where((m) => !c.deletesForever(m)).toList()),
          shortcut: '#',
          words: const ['delete', 'trash', 'remove', 'bin'],
        ),
      if (targets.any(c.canSnooze))
        action(
          CommandAction.snooze,
          snoozedOne ? 'Change snooze time…' : 'Snooze…',
          AppIcons.snooze,
          () => unawaited(SnoozeSheet.show(context, c, targets)),
          shortcut: 'B',
          words: const ['later', 'remind', 'postpone', 'snooze'],
        ),
      if (oneAccount)
        action(
          CommandAction.move,
          'Move to folder…',
          AppIcons.move,
          () => unawaited(MoveDialog.show(context, c, targets)),
          shortcut: 'V',
          words: const ['folder', 'file', 'label'],
        ),
      action(
        CommandAction.pin,
        pinned ? 'Unpin' : 'Pin',
        pinned ? AppIcons.pinOn : AppIcons.pinOff,
        () => c.togglePin(targets),
        shortcut: 'S',
        words: const ['pin', 'unpin', 'star', 'flag', 'keep', 'important'],
      ),
      action(
        CommandAction.read,
        read ? 'Mark as unread' : 'Mark as read',
        read ? AppIcons.markUnread : AppIcons.markRead,
        () => c.toggleRead(targets),
        shortcut: 'U',
        words: const ['read', 'unread', 'seen', 'new'],
      ),
      if (one != null && c.blockFor(one) == null && c.canBlock(one))
        action(
          CommandAction.block,
          'Block sender',
          AppIcons.block,
          () => unawaited(BlockDialog.show(context, c, one)),
          words: const ['spam', 'junk', 'ban', 'stop'],
        ),
      if (ready != null && open != null) ...[
        action(
          CommandAction.reply,
          'Reply',
          AppIcons.reply,
          () => c.reply(ready),
          shortcut: 'R',
          words: const ['answer', 'respond'],
          subtitle: 'To the open email',
        ),
        action(
          CommandAction.replyAll,
          'Reply all',
          AppIcons.replyAll,
          () => c.replyAll(ready),
          shortcut: 'A',
          words: const ['everyone', 'answer all', 'respond'],
          subtitle: 'To the open email',
        ),
        action(
          CommandAction.forward,
          'Forward',
          AppIcons.forward,
          () => c.forward(ready),
          shortcut: 'F',
          words: const ['send on', 'share', 'fwd'],
          subtitle: 'The open email',
        ),
        if (summaries.available)
          action(
            CommandAction.summarise,
            'Summarise',
            AppIcons.summarise,
            () => summaries.ask(ready.message, SummaryScope.message),
            words: const ['summary', 'summarize', 'short', 'ai'],
            subtitle: 'The open email, with the AI assistant',
          ),
        if (AiTranslate.isOn(c))
          action(
            CommandAction.translate,
            'Translate',
            AppIcons.translate,
            () => AiTranslate.run(context, c, ready),
            words: const ['language', 'translation', 'ai'],
            subtitle: 'The open email, with the AI assistant',
          ),
      ],
    ];
  }

  // --------------------------------------------------------------- places

  void _goTo(MailLocation location) => controller.goTo(location);

  void _push(WidgetBuilder page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: page));

  List<Command> _places() {
    final c = controller;
    Command place(
      CommandId id,
      String title,
      IconData icon,
      VoidCallback run, {
      String? subtitle,
      List<String> words = const [],
      String? shortcut,
    }) => Command(
      id: id,
      group: CommandGroup.goTo,
      title: title,
      subtitle: subtitle,
      icon: icon,
      words: words,
      shortcut: _singleKeys ? shortcut : null,
      run: run,
    );

    Command feature(
      CommandPlace at,
      FeatureId id, {
      String? title,
      String? subtitle,
      List<String> words = const [],
    }) {
      final f = Features.byId(id)!;
      return place(
        PlaceCommand(at),
        title ?? f.title,
        f.icon,
        () => f.open(context, c),
        subtitle: subtitle ?? f.group.title,
        words: [f.title, ...words],
      );
    }

    final accounts = c.accounts;
    final several = accounts.length > 1;
    return [
      place(
        const PlaceCommand(CommandPlace.inbox),
        'Inbox',
        AppIcons.inbox,
        () => _goTo(const InboxLocation()),
        words: const ['mail', 'home', 'smart inbox'],
        subtitle: several ? 'All accounts' : null,
      ),
      place(
        const PlaceCommand(CommandPlace.pins),
        'Pins',
        AppIcons.pins,
        () => _goTo(const PinsLocation()),
        words: const ['pinned', 'starred', 'flagged', 'important'],
      ),
      place(
        const PlaceCommand(CommandPlace.snoozed),
        'Snoozed',
        AppIcons.snoozed,
        () => _goTo(const SnoozedLocation()),
        words: const ['later', 'snooze'],
      ),
      place(
        const PlaceCommand(CommandPlace.followUps),
        'Waiting for a reply',
        AppIcons.waiting,
        () => _goTo(const FollowUpsLocation()),
        words: const ['follow up', 'no reply', 'reminders'],
      ),
      place(
        const PlaceCommand(CommandPlace.outbox),
        'Outbox',
        AppIcons.outbox,
        () => _goTo(const OutboxLocation()),
        words: const ['sending', 'unsent', 'queue', 'failed'],
      ),
      place(
        const PlaceCommand(CommandPlace.screener),
        'Screener',
        AppIcons.screener,
        () => _push((_) => ScreenerPage(controller: c)),
        words: const ['new senders', 'first time', 'waiting'],
      ),
      for (final section in SmartSection.values)
        if (section != SmartSection.screener && section != SmartSection.snoozed)
          place(
            SectionCommand(section),
            MailText.section(section),
            MailText.sectionIcon(section),
            () => _goTo(SectionLocation(section)),
            subtitle: 'In the inbox',
            words: const ['section'],
          ),
      for (final account in accounts) ...[
        if (several)
          place(
            AccountCommand(account.id),
            account.email,
            AppIcons.account,
            () => _goTo(InboxLocation(accountId: account.id)),
            subtitle: 'Inbox of this account',
            words: const ['account', 'inbox'],
          ),
        for (final mailbox in c.mailboxesOf(account))
          if (!mailbox.isInbox && !mailbox.isAppData && mailbox.selectable)
            place(
              FolderCommand(mailbox.id),
              MailText.folder(mailbox),
              MailText.folderIcon(mailbox),
              () => _goTo(FolderLocation(mailbox.id, account.id)),
              subtitle: several ? account.email : 'Folder',
              words: [
                'folder',
                if (several) account.email,
                if (mailbox.name != MailText.folder(mailbox)) mailbox.name,
              ],
            ),
      ],
      feature(
        CommandPlace.subscriptions,
        FeatureId.subscriptions,
        words: const ['bills', 'renewals', 'paid'],
      ),
      feature(
        CommandPlace.deliveries,
        FeatureId.deliveries,
        words: const ['parcels', 'packages', 'shipping'],
      ),
      feature(
        CommandPlace.returns,
        FeatureId.deliveries,
        title: 'Returns',
        subtitle: 'In Deliveries',
        words: const ['refunds', 'send back'],
      ),
      feature(
        CommandPlace.trips,
        FeatureId.trips,
        words: const ['flights', 'hotels', 'bookings'],
      ),
      feature(
        CommandPlace.appointments,
        FeatureId.appointments,
        words: const ['bookings', 'tables', 'events'],
      ),
      feature(
        CommandPlace.onlineAccounts,
        FeatureId.onlineAccounts,
        words: const ['sign ups', 'websites'],
      ),
      feature(
        CommandPlace.files,
        FeatureId.files,
        title: 'Attachments',
        words: const ['files', 'documents', 'photos'],
      ),
      feature(
        CommandPlace.cleanUp,
        FeatureId.cleanUp,
        words: const ['senders', 'tidy'],
      ),
      feature(
        CommandPlace.privacyReport,
        FeatureId.privacyReport,
        words: const ['trackers', 'images'],
      ),
      place(
        const PlaceCommand(CommandPlace.settings),
        'Settings',
        AppIcons.settings,
        () => unawaited(SettingsPage.open(context, controller: c)),
        words: const ['preferences', 'options'],
      ),
      place(
        const PlaceCommand(CommandPlace.features),
        'All features',
        AppIcons.allFeatures,
        () => _push((_) => DiscoverPage(controller: c)),
        words: const ['discover', 'help', 'what can it do'],
      ),
      place(
        const PlaceCommand(CommandPlace.shortcuts),
        'Keyboard shortcuts',
        AppIcons.keyboard,
        () => unawaited(ShortcutsHelp.show(context, singleKeys: _singleKeys)),
        shortcut: '?',
        words: const ['keys', 'help'],
      ),
    ];
  }

  // ------------------------------------------------------------- settings

  List<Command> _settings() => [
    for (final e in SettingsCatalog.available(android: _android))
      if (e.id != SettingId.commandBar)
        Command(
          id: SettingCommand(e.id),
          group: CommandGroup.settings,
          title: e.title,
          subtitle: SettingsCatalog.section(e.section).shortTitle,
          icon: SettingsCatalog.section(e.section).icon,
          words: [
            ...e.words,
            SettingsCatalog.section(e.section).title,
            'setting',
          ],
          run: () => unawaited(
            SettingsPage.open(context, controller: controller, show: e.id),
          ),
        ),
  ];

  // ------------------------------------------------------------------ new

  List<Command> _create() => [
    Command(
      id: const CreateCommand(CommandCreate.message),
      group: CommandGroup.create,
      title: 'New message',
      icon: AppIcons.compose,
      shortcut: 'C',
      words: const ['compose', 'write', 'email', 'mail', 'send'],
      run: controller.compose,
    ),
    if (onAddAccount case final add?)
      Command(
        id: const CreateCommand(CommandCreate.account),
        group: CommandGroup.create,
        title: 'Add account',
        icon: AppIcons.addAccount,
        words: const ['email address', 'sign in', 'log in', 'connect'],
        run: add,
      ),
  ];

  // --------------------------------------------------------------- emails

  /// How many emails the search shows.
  static const emailCount = 5;

  /// Shorter text matches most of the mailbox (or, under three
  /// letters, can't use the index), so it searches no emails.
  static const emailMinLength = 3;

  /// Email searches started so far (for tests).
  @visibleForTesting
  static int emailSearches = 0;

  /// The emails matching [text] (the same search as the search field),
  /// read off the UI isolate. None for text under [emailMinLength].
  Future<List<StoredMessage>> findEmails(String text) async {
    final query = _searchText(text);
    if (query.length < emailMinLength) return const [];
    emailSearches++;
    return controller.services.reads.run(_emailsTask(query));
  }

  /// The emails [found] for [text], and a search of all mail as the last
  /// row.
  List<Command> emails(String text, List<StoredMessage> found) {
    final query = _searchText(text);
    if (query.isEmpty) return const [];
    return [
      for (final m in found)
        Command(
          id: EmailCommand(m.id),
          group: CommandGroup.emails,
          title: MailText.subject(m),
          subtitle:
              '${MailText.sender(m)} · '
              '${MailText.listDate(context, m.receivedAt)}',
          icon: m.flags.seen ? AppIcons.mail : AppIcons.markUnread,
          remember: false,
          run: () => unawaited(controller.open(m)),
        ),
      Command(
        id: const SearchCommand(),
        group: CommandGroup.emails,
        title: 'Search all mail for “$query”',
        icon: AppIcons.search,
        remember: false,
        run: () => controller.search(query),
      ),
    ];
  }

  static String _searchText(String text) =>
      const SearchText()(text).valueOrNull ?? '';
}

/// Sent to the store reader: captures only the query.
StoreTask<List<StoredMessage>> _emailsTask(String query) =>
    (store) => store.messages.search(query, limit: CommandCatalog.emailCount);

/// The results for what was typed, in groups.
final class CommandResults {
  const CommandResults(this.groups);

  final List<(CommandGroup, List<Command>)> groups;

  List<Command> get rows => [for (final (_, list) in groups) ...list];

  /// Most rows shown per group while typing.
  static const perGroup = 6;

  /// With nothing typed: recent commands, then what applies here, the
  /// main places, and new things. Otherwise the best matches, the group
  /// with the best match first, and [emails] last.
  static CommandResults of(
    CommandCatalog catalog,
    String query, {
    List<CommandId> recent = const [],
    List<StoredMessage> emails = const [],
  }) {
    if (query.trim().isEmpty) {
      final used = [for (final id in recent) ?catalog.byId(id)]
          .take(CommandHistory.size)
          .toList();
      final usedIds = {for (final c in used) c.id};
      List<Command> fresh(Iterable<Command> list) => [
        for (final c in list)
          if (!usedIds.contains(c.id)) c,
      ];
      return CommandResults([
        if (used.isNotEmpty) (CommandGroup.recent, used),
        if (fresh(catalog.actions) case final a when a.isNotEmpty)
          (CommandGroup.actions, a),
        if (fresh(catalog.places.take(5)) case final p when p.isNotEmpty)
          (CommandGroup.goTo, p),
        if (fresh(catalog.create) case final n when n.isNotEmpty)
          (CommandGroup.create, n),
      ]);
    }
    final scored = <(CommandGroup, List<Command>, double)>[];
    for (final (group, list) in [
      // On a tie, doing it comes before its setting.
      (CommandGroup.actions, catalog.actions),
      (CommandGroup.goTo, catalog.places),
      (CommandGroup.create, catalog.create),
      (CommandGroup.settings, catalog.settings),
    ]) {
      final found = <(Command, double)>[];
      for (final c in list) {
        final s = CommandMatch.score(query, c.title, words: c.words);
        if (s != null) found.add((c, s));
      }
      if (found.isEmpty) continue;
      // Stable: equal scores keep the catalog's order.
      final ranked = [for (final (i, f) in found.indexed) (f.$1, f.$2, i)]
        ..sort((a, b) => b.$2 != a.$2 ? b.$2.compareTo(a.$2) : a.$3 - b.$3);
      scored.add((
        group,
        [for (final r in ranked.take(perGroup)) r.$1],
        ranked.first.$2,
      ));
    }
    final order = [for (final (i, s) in scored.indexed) (s, i)]
      ..sort(
        (a, b) => b.$1.$3 != a.$1.$3 ? b.$1.$3.compareTo(a.$1.$3) : a.$2 - b.$2,
      );
    return CommandResults([
      for (final ((group, list, _), _) in order) (group, list),
      (CommandGroup.emails, catalog.emails(query, emails)),
    ]);
  }
}
