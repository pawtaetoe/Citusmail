// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../accounts/state/sign_in_fix.dart';
import '../state/sidebar_open_set.dart';
import 'attention_sheet.dart';
import 'sidebar_entries.dart';
import 'sidebar_fold.dart';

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

/// The status line of an account whose server refused its password or
/// sign-in: it stays until a new one works, even while a retry runs.
String _attentionOf(Account account) =>
    account.usesOAuth ? 'Sign in needed' : 'Password needed';

const _markSize = 12.0;

/// The mark beside an account: a shape for each state, none when all is
/// well.
IconData? _markOf(SyncEvent? event) => switch (event) {
  AccountSyncFailed(:final failure) =>
    failure.kind == SyncFailureKind.network
        ? AppIcons.offline
        : AppIcons.problem,
  AccountSyncStarted() => AppIcons.sync,
  AccountSynced() || null => null,
};

/// An account's inbox and folders under a header with its address, status
/// mark and menu (new folder, sign in again, remove). With several
/// accounts the block folds away (remembered), its header showing the
/// account's unread count; a sync problem shows there too.
final class SidebarAccountBlock extends StatelessWidget {
  const SidebarAccountBlock({
    super.key,
    required this.account,
    required this.memory,
    required this.unread,
    required this.event,
    required this.needsAttention,
    required this.folders,
    required this.onOpen,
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

  /// Its server refused the password or sign-in.
  final bool needsAttention;
  final List<Widget> folders;

  /// Opens its inbox, with several accounts.
  final VoidCallback onOpen;
  final VoidCallback onNewFolder;
  final VoidCallback onRemove;
  final VoidCallback onReconnect;

  @override
  Widget build(BuildContext context) {
    final colors = SidebarColors.of(context);
    final (status, problem) = needsAttention
        ? (_attentionOf(account), true)
        : _statusOf(account, event);
    final mark = needsAttention ? AppIcons.problem : _markOf(event);
    final email = account.email;
    final name = account.displayName ?? email;
    final named = name != email;
    return SidebarFold(
      memory: memory,
      id: '${account.id.value}',
      header: (open, toggle) => SidebarFoldHeader(
        title: name,
        // Accounts often share the sender's name.
        detail: named ? email : null,
        what: 'folders of ${named ? '$name, $email' : email}',
        tooltip: named ? '$name <$email>' : email,
        open: open,
        onToggle: toggle,
        onOpen: toggle == null ? null : onOpen,
        // While folded; open, its Inbox shows it.
        badge: toggle != null && !open ? unread : 0,
        problem: problem ? status : null,
        onProblem: needsAttention ? onReconnect : null,
        // Its room stays, so names don't move with every check.
        leading: SizedBox.square(
          dimension: _markSize,
          child: mark == null
              ? null
              : Icon(
                  mark,
                  size: _markSize,
                  color: problem ? colors.problem : colors.muted,
                ),
        ),
        status: mark == null ? null : status,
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
              child: Text(signInFixLabel(oauth: account.usesOAuth)),
            ),
            const CitusMenuSeparator(),
            CitusMenuItem(
              icon: AppIcons.delete,
              destructive: true,
              onSelected: onRemove,
              child: const Text('Remove account'),
            ),
          ],
          builder: (context, menu) => SidebarRowButton(
            tooltip: 'Options for $email',
            onPressed: menu.toggleOpen,
            child: Icon(
              AppIcons.moreHorizontal,
              size: SidebarSize.icon,
              color: colors.muted,
            ),
          ),
        ),
      ),
      children: folders,
    );
  }
}

/// Sync status of all accounts in one line.
/// - Being offline needs nothing done, so isn't counted.
/// - A single account's problem shows in its block, not here.
final class SidebarSyncSummary extends StatelessWidget {
  const SidebarSyncSummary({
    super.key,
    required this.accounts,
    required this.eventOf,
    required this.attention,
    required this.onTap,
    required this.onAttention,
  });

  final List<Account> accounts;
  final SyncEvent? Function(AccountId accountId) eventOf;

  /// Accounts that need a new password or sign-in: they count as failed
  /// while a retry runs. Ones that arrived from another device and wait
  /// for their first sign-in ([Account.needsSignIn]) always count.
  final Set<AccountId> attention;

  /// Notifications and how mail is checked.
  final VoidCallback onTap;

  /// Lists the accounts that failed, from two on.
  final ValueChanged<List<FailedAccount>> onAttention;

  @override
  Widget build(BuildContext context) {
    final colors = SidebarColors.of(context);
    if (accounts.isEmpty) return const SizedBox.shrink();
    final failed = [
      for (final a in accounts)
        if (a.needsSignIn ||
            attention.contains(a.id) ||
            switch (eventOf(a.id)) {
              AccountSyncFailed(:final failure) =>
                failure.kind != SyncFailureKind.network,
              _ => false,
            })
          a,
    ];
    final checking = accounts.any((a) => eventOf(a.id) is AccountSyncStarted);
    // A row like the ones around it ("Notification settings", not the
    // Inbox's Notifications section); a status
    // only when it says something (one failed account says so on its
    // own block, right under its address).
    String? status;
    Color? dot;
    if (failed.isEmpty && checking) {
      status = 'Checking for mail…';
      dot = colors.badge;
    } else if (failed.isEmpty &&
        accounts.every((a) => eventOf(a.id) is AccountSynced)) {
      status = accounts.length == 1 ? 'Up to date' : 'All accounts up to date';
      dot = colors.synced;
    }
    // A tap: notifications and how mail is checked (Instant mail).
    final settings = Tooltip(
      message: 'Notifications and checking mail',
      child: SidebarEntry(
        icon: AppIcons.notifications,
        label: 'Notification settings',
        detail: status,
        dot: dot,
        onTap: onTap,
      ),
    );
    if (failed.length < 2) return settings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SidebarEntry(
          icon: AppIcons.problem,
          color: colors.problem,
          label: '${failed.length} accounts need attention',
          onTap: () => onAttention([
            for (final a in failed)
              (
                account: a,
                problem: a.needsSignIn || attention.contains(a.id)
                    ? _attentionOf(a)
                    : _statusOf(a, eventOf(a.id)).$1,
                refused: a.needsSignIn || attention.contains(a.id),
              ),
          ]),
        ),
        settings,
      ],
    );
  }
}
