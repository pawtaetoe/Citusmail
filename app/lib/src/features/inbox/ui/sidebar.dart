// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

import '../../../app/app.dart' show appName;
import '../../../core/text/mail_text.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/citus_mark.dart';
import '../../../core/widgets/motion/motion.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../accounts/ui/accounts_page.dart';
import '../../calendar/ui/calendar_view.dart';
import '../../discover/ui/discover_page.dart';
import '../../found/ui/appointments_page.dart';
import '../../found/ui/deliveries_page.dart';
import '../../found/ui/events_page.dart';
import '../../found/ui/subscriptions_page.dart';
import '../../found/ui/trips_page.dart';
import '../../organise/ui/folder_dialogs.dart';
import '../../organise/ui/privacy_report_page.dart';
import '../../organise/ui/sender_cleanup_page.dart';
import '../../settings/ui/feature_settings.dart';
import '../../settings/ui/settings_page.dart';
import '../state/mail_controller.dart';
import '../state/mail_location.dart';
import 'sidebar_account_block.dart';
import 'sidebar_entries.dart';
import 'sidebar_feature_panel.dart';
import 'sidebar_fold.dart';

/// The dark navigation column: the Smart Inbox and pins, each account's
/// inbox and folders, then pages about your mail ("Found in your mail",
/// "Tools") on a tinted band of their own. Accounts and groups fold the
/// same way, remembered. It rebuilds only when counts, the place shown or
/// sync status change.
final class Sidebar extends StatelessWidget {
  const Sidebar({
    super.key,
    required this.controller,
    required this.onAddAccount,
    required this.onRemoveAccount,
    required this.onReconnectAccount,
    this.onNavigated,
    this.onCompose,
    this.asTab = false,
  });

  final MailController controller;
  final VoidCallback onAddAccount;
  final void Function(Account account) onRemoveAccount;

  /// A new password, or a new sign-in for an OAuth account.
  final void Function(Account account) onReconnectAccount;

  /// Called after the user picked a place (closes the drawer on phones).
  final VoidCallback? onNavigated;

  /// Shows a "New message" button at the top (wide layouts, where the
  /// sidebar is always visible).
  final VoidCallback? onCompose;

  /// The Folders tab on phones: the list's colours, taller rows for the
  /// thumb, and everything in one scrolling list. Inbox, Pins, Calendar
  /// and "Found in your mail" have tabs of their own there, so they are
  /// left out.
  final bool asTab;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      controller.counts,
      controller.location,
      controller.status,
      controller.accountsChanged,
    ]),
    builder: (context, _) => asTab
        ? SidebarTall(
            child: Theme(
              data: _tabTheme(context),
              child: Builder(builder: _build),
            ),
          )
        : _build(context),
  );

  /// The sidebar's colours on the phone's Folders tab: those of the list,
  /// so the tab reads like the others.
  static ThemeData _tabTheme(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return theme.copyWith(
      extensions: [
        for (final e in theme.extensions.values)
          if (e is! SidebarColors) e,
        SidebarColors(
          background: ListColors.of(context).background,
          selected: colors.onSurface.withValues(alpha: 0.08),
          hover: colors.onSurface.withValues(alpha: 0.04),
          text: colors.onSurface,
          muted: colors.onSurfaceVariant,
          badge: CitusPalette.citrus,
          onBadge: CitusPalette.onCitrus,
          indicator: colors.primary,
          problem: colors.error,
          synced: StatusColors.of(context).success,
        ),
      ],
    );
  }

  Widget _build(BuildContext context) {
    final colors = SidebarColors.of(context);
    final store = controller.services.store;
    final accounts = store.accounts.all();
    final counts = controller.counts.value;
    final here = controller.location.value;
    final syncing = controller.status.value is SyncRunning;
    final several = accounts.length > 1;

    void go(MailLocation location) {
      controller.goTo(location);
      onNavigated?.call();
    }

    // Under the list (on a phone's Folders tab, at its end).
    final footer = <Widget>[
      Divider(color: colors.selected, height: 1),
      const SizedBox(height: 2),
      // One line for all accounts (a single problem shows only on its
      // account's block).
      SidebarSyncSummary(
        accounts: accounts,
        eventOf: controller.lastEvent,
        onTap: () {
          onNavigated?.call();
          CheckingMailSheet.show(context, controller);
        },
      ),
      // Not inside a folded group, so everything the app does is one
      // tap away (a phone's Tools tab lists it instead).
      if (!asTab)
        SidebarEntry(
          icon: AppIcons.allFeatures,
          label: 'All features',
          onTap: () {
            onNavigated?.call();
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => DiscoverPage(controller: controller),
              ),
            );
          },
        ),
      SidebarEntry(
        icon: AppIcons.addAccount,
        label: 'Add account',
        onTap: onAddAccount,
      ),
      const SizedBox(height: 6),
    ];

    return Material(
      color: colors.background,
      child: SafeArea(
        right: false,
        child: IconTheme(
          data: IconThemeData(color: colors.muted, size: 20),
          child: DefaultTextStyle.merge(
            style: TextStyle(color: colors.text),
            child: FocusTraversalGroup(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 10, 8, 4),
                    child: Row(
                      children: [
                        const CitusMark(size: 22),
                        const SizedBox(width: 10),
                        // Takes what the buttons leave, so any name fits.
                        Expanded(
                          child: Text(
                            appName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(color: colors.text),
                          ),
                        ),
                        ValueListenableBuilder(
                          valueListenable: controller.services.lock.isOn,
                          builder: (context, on, _) => on
                              ? CitusButton.icon(
                                  tooltip: 'Lock now',
                                  icon: AppIcons.lock,
                                  onPressed: controller.services.lock.lockNow,
                                )
                              : const SizedBox.shrink(),
                        ),
                        CitusButton.icon(
                          tooltip: 'Settings',
                          icon: AppIcons.settings,
                          onPressed: () {
                            onNavigated?.call();
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => SettingsPage(
                                  services: controller.services,
                                  controller: controller,
                                  onShowMail: controller.search,
                                  onAddAccount: onAddAccount,
                                ),
                              ),
                            );
                          },
                        ),
                        CitusButton.icon(
                          tooltip: 'Check for new mail',
                          onPressed: controller.syncNow,
                          loading: syncing,
                          icon: AppIcons.sync,
                        ),
                      ],
                    ),
                  ),
                  if (onCompose case final compose?)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                      child: PressScale(
                        child: CitusButton(
                          tooltip: 'New message (C)',
                          variant: CitusButtonVariant.accent,
                          icon: AppIcons.compose,
                          expand: true,
                          onPressed: compose,
                          child: const Align(
                            alignment: Alignment.centerLeft,
                            child: Text('New message'),
                          ),
                        ),
                      ),
                    ),
                  Expanded(
                    // Enter and Space work the focused row here, instead of
                    // reaching the mail shortcuts (Enter opens a message).
                    child: Shortcuts(
                      shortcuts: const {
                        SingleActivator(LogicalKeyboardKey.enter):
                            ActivateIntent(),
                        SingleActivator(LogicalKeyboardKey.numpadEnter):
                            ActivateIntent(),
                        SingleActivator(LogicalKeyboardKey.space):
                            ActivateIntent(),
                      },
                      child: ListView(
                        padding: const EdgeInsets.only(top: 2, bottom: 8),
                        children: [
                          if (!asTab) ...[
                            SidebarEntry(
                              icon: AppIcons.inbox,
                              label: 'Inbox',
                              bold: true,
                              badge: counts.inboxUnread,
                              selected: here == const InboxLocation(),
                              onTap: () => go(const InboxLocation()),
                            ),
                            SidebarEntry(
                              icon: AppIcons.pins,
                              label: 'Pins',
                              selected: here == const PinsLocation(),
                              onTap: () => go(const PinsLocation()),
                            ),
                            // Everything dated in the mail, on its own page.
                            SidebarEntry(
                              icon: AppIcons.calendar,
                              label: 'Calendar',
                              onTap: () {
                                onNavigated?.call();
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) =>
                                        CalendarPage(controller: controller),
                                  ),
                                );
                              },
                            ),
                          ],
                          if (counts.outbox > 0)
                            SidebarEntry(
                              icon: AppIcons.outbox,
                              label: 'Outbox',
                              badge: counts.outbox,
                              selected: here == const OutboxLocation(),
                              onTap: () => go(const OutboxLocation()),
                            ),
                          // While something is snoozed.
                          if (counts.snoozed > 0)
                            SidebarEntry(
                              icon: AppIcons.snoozed,
                              label: 'Snoozed',
                              selected: here == const SnoozedLocation(),
                              onTap: () => go(const SnoozedLocation()),
                            ),
                          // While a sent email waits for a reply.
                          if (counts.followUps > 0)
                            SidebarEntry(
                              icon: AppIcons.waiting,
                              label: 'Waiting for a reply',
                              selected: here == const FollowUpsLocation(),
                              onTap: () => go(const FollowUpsLocation()),
                            ),
                          if (several)
                            const SidebarSectionHeading('Accounts')
                          else
                            const SizedBox(height: 8),
                          // One block per account: its inbox and folders.
                          // With several accounts each one folds away
                          // (remembered), showing its unread count.
                          for (final account in accounts)
                            SidebarAccountBlock(
                              key: ValueKey('account-${account.id.value}'),
                              account: account,
                              memory: several
                                  ? SidebarOpenSet(
                                      store,
                                      SidebarOpenSet.accounts,
                                    )
                                  : null,
                              unread: counts.perAccountUnread[account.id] ?? 0,
                              event: controller.lastEvent(account.id),
                              onNewFolder: () => NewFolderDialog.show(
                                context,
                                controller,
                                account.id,
                              ),
                              onRemove: () => onRemoveAccount(account),
                              onReconnect: () => onReconnectAccount(account),
                              folders: [
                                // With one account, the Inbox above is its
                                // inbox.
                                if (several)
                                  SidebarEntry(
                                    icon: AppIcons.inbox,
                                    indent: 1,
                                    label: 'Inbox',
                                    badge:
                                        counts.perAccountUnread[account.id] ??
                                        0,
                                    selected:
                                        here ==
                                        InboxLocation(accountId: account.id),
                                    onTap: () => go(
                                      InboxLocation(accountId: account.id),
                                    ),
                                  ),
                                for (final (mailbox, depth) in _folders(
                                  store,
                                  account,
                                ))
                                  SidebarEntry(
                                    icon: MailText.folderIcon(mailbox),
                                    indent: depth + (several ? 1 : 0),
                                    label: MailText.folder(mailbox),
                                    badge: mailbox.specialUse == null
                                        ? counts.folderUnread[mailbox.id] ?? 0
                                        : 0,
                                    selected:
                                        here ==
                                        FolderLocation(mailbox.id, account.id),
                                    onTap: () => go(
                                      FolderLocation(mailbox.id, account.id),
                                    ),
                                  ),
                              ],
                            ),
                          // Pages about your mail, apart from the places to
                          // read it.
                          SidebarFeaturePanel(
                            memory: SidebarOpenSet(
                              store,
                              SidebarOpenSet.groups,
                            ),
                            groups: [
                              for (final group in _featureGroups())
                                if (!asTab || !_onToolsTab.contains(group.id))
                                  group,
                            ],
                            onOpen: (page) {
                              onNavigated?.call();
                              Navigator.of(context)
                                  .push(MaterialPageRoute<void>(builder: page));
                            },
                          ),
                          if (asTab) ...footer,
                        ],
                      ),
                    ),
                  ),
                  if (!asTab) ...footer,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The id of "Found in your mail".
  static const _foundGroup = 'found';

  /// The groups the phone shows on its Tools tab instead of here.
  static const _onToolsTab = {_foundGroup, 'tools'};

  /// The pages below the accounts, in folding groups. Adding a page is
  /// one line here (and one in features.dart, for the phone's Tools tab).
  List<SidebarFeatureGroup> _featureGroups() => [
    (
      id: _foundGroup,
      title: 'Found in your mail',
      pages: [
        (
          icon: AppIcons.subscriptions,
          label: 'Subscriptions',
          page: (_) => SubscriptionsPage(controller: controller),
        ),
        (
          icon: AppIcons.deliveries,
          label: 'Deliveries',
          page: (_) => DeliveriesPage(controller: controller),
        ),
        (
          icon: AppIcons.trips,
          label: 'Trips',
          page: (_) => TripsPage(controller: controller),
        ),
        (
          icon: AppIcons.appointments,
          label: 'Appointments',
          page: (_) => AppointmentsPage(controller: controller),
        ),
        (
          icon: AppIcons.events,
          label: 'Events',
          page: (_) => EventsPage(controller: controller),
        ),
        (
          icon: AppIcons.onlineAccounts,
          label: 'Online accounts',
          page: (_) => AccountsPage(controller: controller),
        ),
      ],
    ),
    (
      id: 'tools',
      title: 'Tools',
      pages: [
        (
          icon: AppIcons.cleanUp,
          label: 'Clean up',
          page: (_) => SenderCleanupPage(controller: controller),
        ),
        (
          icon: AppIcons.privacyReport,
          label: 'Privacy report',
          page: (_) => PrivacyReportPage(
            services: controller.services,
            onShowMail: controller.search,
          ),
        ),
      ],
    ),
  ];

  /// The account's folders other than the inbox: standard folders first,
  /// then the rest as a tree (depth from the folder separator).
  static List<(StoredMailbox, int)> _folders(MailStore store, Account account) {
    const order = [
      SpecialUse.sent,
      SpecialUse.drafts,
      SpecialUse.archive,
      SpecialUse.junk,
      SpecialUse.trash,
    ];
    final all = store.mailboxes
        .forAccount(account.id)
        .where((m) => !m.isInbox && !m.isAppData)
        .toList();
    final special = [
      for (final use in order)
        ...all.where((m) => m.specialUse == use && m.selectable),
    ];
    final others = all.where((m) => !special.contains(m)).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    int depth(StoredMailbox m) {
      final delimiter = m.delimiter;
      if (delimiter == null || delimiter.isEmpty) return 0;
      final parts = m.name.split(delimiter);
      // cPanel-style servers put every folder under "INBOX.".
      final relative = parts.length > 1 && parts.first.toUpperCase() == 'INBOX'
          ? parts.length - 2
          : parts.length - 1;
      return relative.clamp(0, 4);
    }

    return [
      for (final m in special) (m, 0),
      for (final m in others)
        if (m.selectable ||
            others.any((o) => o != m && o.name.startsWith(m.name)))
          (m, depth(m)),
    ];
  }
}
