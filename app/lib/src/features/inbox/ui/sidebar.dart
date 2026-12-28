// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mail_store/mail_store.dart';

import '../../../app/app.dart' show appName;
import '../../../core/text/mail_text.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/citus_mark.dart';
import '../../../core/widgets/motion/motion.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../calendar/ui/calendar_view.dart';
import '../../discover/ui/discover_page.dart';
import '../../organise/ui/folder_dialogs.dart';
import '../../settings/ui/feature_settings.dart';
import '../../settings/ui/settings_page.dart';
import '../state/mail_controller.dart';
import '../state/mail_location.dart';
import '../state/sidebar_open_set.dart';
import 'attention_sheet.dart';
import 'sidebar_account_block.dart';
import 'sidebar_entries.dart';
import 'sidebar_feature_panel.dart';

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
      controller.services.attention.accounts,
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
          ring: colors.primary,
          problem: colors.error,
          synced: StatusColors.of(context).success,
        ),
      ],
    );
  }

  void _go(MailLocation location) {
    controller.goTo(location);
    onNavigated?.call();
  }

  void _push(BuildContext context, WidgetBuilder page) {
    onNavigated?.call();
    Navigator.of(context).push(MaterialPageRoute<void>(builder: page));
  }

  Widget _build(BuildContext context) {
    final colors = SidebarColors.of(context);
    final accounts = controller.accounts;
    final counts = controller.counts.value;
    final here = controller.location.value;
    final attention = controller.services.attention.accounts.value;

    // Under the list (on a phone's Folders tab, at its end).
    final footer = _footer(context, colors, accounts, attention);

    return CitusRingColor(
      color: colors.ring,
      child: Material(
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
                    _header(context, colors),
                    if (onCompose case final compose?) _composeButton(compose),
                    Expanded(
                      // Keeps Enter and Space from the mail shortcuts.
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
                            ..._places(context, counts, here),
                            ..._accountBlocks(
                              context,
                              accounts,
                              counts,
                              here,
                              attention,
                            ),
                            // Pages about your mail, not places to read it.
                            SidebarFeaturePanel(
                              memory: controller.sidebarOpenSet(
                                SidebarOpenSet.groups,
                              ),
                              groups: sidebarFeatureGroups(
                                controller,
                                asTab: asTab,
                              ),
                              onOpen: (page) => _push(context, page),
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
      ),
    );
  }

  /// The app's name and its buttons: lock, settings, check for mail.
  Widget _header(BuildContext context, SidebarColors colors) {
    final theme = Theme.of(context);
    return Padding(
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
              style: theme.textTheme.titleMedium?.copyWith(color: colors.text),
            ),
          ),
          // The panel is dark in both themes: ghost buttons take its colours.
          Theme(
            data: theme.copyWith(
              colorScheme: theme.colorScheme.copyWith(onSurface: colors.muted),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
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
                  onPressed: () => _push(
                    context,
                    (_) => SettingsPage(
                      services: controller.services,
                      controller: controller,
                      onShowMail: controller.search,
                      onAddAccount: onAddAccount,
                    ),
                  ),
                ),
                CitusButton.icon(
                  tooltip: 'Check for new mail',
                  onPressed: controller.syncNow,
                  loading: controller.status.value is SyncRunning,
                  icon: AppIcons.sync,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _composeButton(VoidCallback onPressed) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
    child: PressScale(
      child: CitusButton(
        tooltip: controller.services.settings.withKey('New message', 'C'),
        variant: CitusButtonVariant.accent,
        icon: AppIcons.compose,
        expand: true,
        onPressed: onPressed,
        child: const Align(
          alignment: Alignment.centerLeft,
          child: Text('New message'),
        ),
      ),
    ),
  );

  /// The places above the accounts: Inbox, Pins, Calendar (not on the
  /// phone's tab), then Outbox, Snoozed and Waiting while they have
  /// something in them.
  List<Widget> _places(
    BuildContext context,
    MailCounts counts,
    MailLocation here,
  ) => [
    if (!asTab) ...[
      SidebarEntry(
        icon: AppIcons.inbox,
        label: 'Inbox',
        bold: true,
        badge: counts.inboxUnread,
        badgeIsUnread: true,
        selected: here == const InboxLocation(),
        onTap: () => _go(const InboxLocation()),
      ),
      SidebarEntry(
        icon: AppIcons.pins,
        label: 'Pins',
        selected: here == const PinsLocation(),
        onTap: () => _go(const PinsLocation()),
      ),
      // Everything dated in the mail, on its own page.
      SidebarEntry(
        icon: AppIcons.calendar,
        label: 'Calendar',
        onTap: () =>
            _push(context, (_) => CalendarPage(controller: controller)),
      ),
    ],
    if (counts.outbox > 0)
      SidebarEntry(
        icon: AppIcons.outbox,
        label: 'Outbox',
        badge: counts.outbox,
        selected: here == const OutboxLocation(),
        onTap: () => _go(const OutboxLocation()),
      ),
    // While something is snoozed.
    if (counts.snoozed > 0)
      SidebarEntry(
        icon: AppIcons.snoozed,
        label: 'Snoozed',
        selected: here == const SnoozedLocation(),
        onTap: () => _go(const SnoozedLocation()),
      ),
    // While a sent email waits for a reply.
    if (counts.followUps > 0)
      SidebarEntry(
        icon: AppIcons.waiting,
        label: 'Waiting for a reply',
        selected: here == const FollowUpsLocation(),
        onTap: () => _go(const FollowUpsLocation()),
      ),
  ];

  /// One block per account: its inbox and folders. With several accounts
  /// each one folds away (remembered), showing its unread count.
  List<Widget> _accountBlocks(
    BuildContext context,
    List<Account> accounts,
    MailCounts counts,
    MailLocation here,
    Set<AccountId> attention,
  ) {
    final several = accounts.length > 1;
    return [
      if (several)
        const SidebarSectionHeading('Accounts')
      else
        const SizedBox(height: 8),
      for (final account in accounts)
        SidebarAccountBlock(
          key: ValueKey('account-${account.id.value}'),
          account: account,
          memory: several
              ? controller.sidebarOpenSet(SidebarOpenSet.accounts)
              : null,
          unread: counts.perAccountUnread[account.id] ?? 0,
          event: controller.lastEvent(account.id),
          needsAttention: account.needsSignIn || attention.contains(account.id),
          onOpen: () => _go(InboxLocation(accountId: account.id)),
          onNewFolder: () =>
              NewFolderDialog.show(context, controller, account.id),
          onRemove: () => onRemoveAccount(account),
          onReconnect: () => onReconnectAccount(account),
          folders: [
            // With one account, the Inbox above is its inbox.
            if (several)
              SidebarEntry(
                icon: AppIcons.inbox,
                indent: 1,
                label: 'Inbox',
                badge: counts.perAccountUnread[account.id] ?? 0,
                badgeIsUnread: true,
                selected: here == InboxLocation(accountId: account.id),
                onTap: () => _go(InboxLocation(accountId: account.id)),
              ),
            for (final (mailbox, depth) in controller.sidebarFoldersOf(account))
              if (mailbox == null)
                SidebarEntry(
                  icon: AppIcons.drafts,
                  indent: several ? 1 : 0,
                  label: 'Drafts',
                  selected: here == DeviceDraftsLocation(account.id),
                  onTap: () => _go(DeviceDraftsLocation(account.id)),
                )
              else
                SidebarEntry(
                  icon: MailText.folderIcon(mailbox),
                  indent: depth + (several ? 1 : 0),
                  label: MailText.folder(mailbox),
                  badge: mailbox.specialUse == null
                      ? counts.folderUnread[mailbox.id] ?? 0
                      : 0,
                  badgeIsUnread: true,
                  selected: here == FolderLocation(mailbox.id, account.id),
                  onTap: () => _go(FolderLocation(mailbox.id, account.id)),
                ),
          ],
        ),
    ];
  }

  List<Widget> _footer(
    BuildContext context,
    SidebarColors colors,
    List<Account> accounts,
    Set<AccountId> attention,
  ) => [
    Divider(color: colors.selected, height: 1),
    const SizedBox(height: 2),
    // One line for all accounts (a single problem shows only on its
    // account's block).
    SidebarSyncSummary(
      accounts: accounts,
      eventOf: controller.lastEvent,
      attention: attention,
      onTap: () {
        onNavigated?.call();
        CheckingMailSheet.show(context, controller);
      },
      onAttention: (failed) => AttentionSheet.show(
        context,
        failed: failed,
        onReconnect: onReconnectAccount,
        onRetry: controller.syncNow,
      ),
    ),
    // Not inside a folded group, so everything the app does is one
    // tap away (a phone's Tools tab lists it instead).
    if (!asTab)
      SidebarEntry(
        icon: AppIcons.allFeatures,
        label: 'All features',
        onTap: () =>
            _push(context, (_) => DiscoverPage(controller: controller)),
      ),
    SidebarEntry(
      icon: AppIcons.addAccount,
      label: 'Add account',
      onTap: onAddAccount,
    ),
    const SizedBox(height: 6),
  ];
}
