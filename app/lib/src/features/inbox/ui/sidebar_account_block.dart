// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/ui/ui.dart';
import 'sidebar_entries.dart';
import 'sidebar_fold.dart';

/// The account's folders other than the inbox: standard folders first,
/// then the rest as a tree (depth from the folder separator).
List<(StoredMailbox, int)> sidebarFolders(MailStore store, Account account) {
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

/// What an account's last sync says, in a few words, and whether it is a
/// problem.
(String, bool) _statusOf(Account account, SyncEvent? event) => switch (event) {
  AccountSyncStarted() => ('Checking for mail…', false),
  AccountSyncFailed(:final failure) => (
    switch (failure.kind) {
      SyncFailureKind.authentication =>
        account.usesOAuth ? 'Sign-in ended' : 'Password not accepted',
      SyncFailureKind.security => 'Connection refused for security',
      SyncFailureKind.network => 'Offline, retrying',
      SyncFailureKind.server => 'Server problem',
    },
    true,
  ),
  AccountSynced() => ('Up to date', false),
  null => ('', false),
};

Color _dotOf(SidebarColors colors, SyncEvent? event) => switch (event) {
  AccountSyncFailed() => colors.problem,
  AccountSyncStarted() => colors.badge,
  AccountSynced() => colors.synced,
  null => colors.muted,
};

/// An account's inbox and folders under a header with its address, status
/// dot and menu (new folder, sign in again, remove). With several
/// accounts the block folds away (remembered), its header showing the
/// account's unread count; a sync problem shows there too.
final class SidebarAccountBlock extends StatelessWidget {
  const SidebarAccountBlock({
    super.key,
    required this.account,
    required this.memory,
    required this.unread,
    required this.event,
    required this.folders,
    required this.onNewFolder,
    required this.onRemove,
    required this.onReconnect,
  });

  final Account account;

  /// Where its folding is remembered; null when it doesn't fold (one
  /// account).
  final SidebarOpenSet? memory;
  final int unread;
  final SyncEvent? event;
  final List<Widget> folders;
  final VoidCallback onNewFolder;
  final VoidCallback onRemove;
  final VoidCallback onReconnect;

  @override
  Widget build(BuildContext context) {
    final colors = SidebarColors.of(context);
    final (status, problem) = _statusOf(account, event);
    final name = account.displayName ?? account.email;
    return SidebarFold(
      memory: memory,
      id: '${account.id.value}',
      header: (open, toggle) => SidebarFoldHeader(
        title: name,
        what: 'folders of $name',
        tooltip: name == account.email ? name : '$name <${account.email}>',
        open: open,
        onToggle: toggle,
        // While folded; open, its Inbox shows it.
        badge: toggle != null && !open ? unread : 0,
        problem: problem ? status : null,
        leading: Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: _dotOf(colors, event),
            shape: BoxShape.circle,
          ),
        ),
        trailing: CitusMenu(
          items: [
            CitusMenuItem(
              icon: AppIcons.folder,
              onSelected: onNewFolder,
              child: const Text('New folder'),
            ),
            CitusMenuItem(
              icon: AppIcons.signIn,
              onSelected: onReconnect,
              child: Text(
                account.usesOAuth ? 'Sign in again' : 'Update password',
              ),
            ),
            const CitusMenuSeparator(),
            CitusMenuItem(
              icon: AppIcons.delete,
              destructive: true,
              onSelected: onRemove,
              child: const Text('Remove account'),
            ),
          ],
          builder: (context, menu) => IconButton(
            tooltip: 'Account',
            icon: Icon(
              AppIcons.moreHorizontal,
              size: SidebarSize.icon,
              color: colors.muted,
            ),
            style: IconButton.styleFrom(
              fixedSize: Size.square(SidebarSize.rowOf(context)),
              minimumSize: Size.square(SidebarSize.rowOf(context)),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: menu.toggleOpen,
          ),
        ),
      ),
      children: folders,
    );
  }
}

/// The accounts' sync status in one line: "All accounts up to date", or
/// how many accounts need looking at. A single account's problem is not
/// repeated here: its block shows it.
final class SidebarSyncSummary extends StatelessWidget {
  const SidebarSyncSummary({
    super.key,
    required this.accounts,
    required this.eventOf,
    required this.onTap,
  });

  final List<Account> accounts;
  final SyncEvent? Function(AccountId accountId) eventOf;

  /// Notifications and how mail is checked.
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = SidebarColors.of(context);
    if (accounts.isEmpty) return const SizedBox.shrink();
    final failed = [
      for (final a in accounts)
        if (eventOf(a.id) is AccountSyncFailed) a,
    ];
    final checking = accounts.any((a) => eventOf(a.id) is AccountSyncStarted);
    // A row like the ones around it ("Notification settings", not the
    // Inbox's Notifications section); a status
    // only when it says something (one failed account says so on its
    // own block, right under its address).
    String? status;
    Color? dot;
    if (failed.length > 1) {
      status = '${failed.length} accounts need attention';
      dot = colors.problem;
    } else if (failed.isEmpty && checking) {
      status = 'Checking for mail…';
      dot = colors.badge;
    } else if (failed.isEmpty &&
        accounts.every((a) => eventOf(a.id) is AccountSynced)) {
      status = accounts.length == 1 ? 'Up to date' : 'All accounts up to date';
      dot = colors.synced;
    }
    // A tap: notifications and how mail is checked (Instant mail).
    return Tooltip(
      message: 'Notifications and checking mail',
      child: SidebarEntry(
        icon: AppIcons.notifications,
        label: 'Notification settings',
        detail: status,
        detailColor: failed.length > 1 ? colors.problem : null,
        dot: dot,
        onTap: onTap,
      ),
    );
  }
}
