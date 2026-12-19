// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mail_compose/mail_compose.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import '../../../core/state/validation.dart';
import '../../../core/text/mail_text.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/theme/motion.dart';
import '../../../core/widgets/delete_confirm.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/list_note.dart';
import '../../../core/widgets/load_failed_view.dart';
import '../../../core/widgets/skeleton_rows.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../ai/ui/ai_tidy_sheet.dart';
import '../../ai/ui/ask_mail_panel.dart';
import '../../compose/state/outbox_controller.dart';
import '../../compose/state/send_later_times.dart';
import '../../compose/ui/send_later_sheet.dart';
import '../../discover/ui/whats_new.dart';
import '../../found/ui/attachments_page.dart';
import '../../organise/ui/code_cleanup_banner.dart';
import '../../organise/ui/folder_dialogs.dart';
import '../../organise/ui/follow_ups_list.dart';
import '../../organise/ui/move_dialog.dart';
import '../../organise/ui/screener_page.dart';
import '../../organise/ui/snooze_sheet.dart';
import '../state/location_controller.dart';
import '../state/mail_controller.dart';
import '../state/mail_location.dart';
import '../state/message_list_model.dart';
import 'device_drafts_view.dart';
import 'inbox_summary_line.dart';
import 'message_tile.dart';
import 'new_since_away_section.dart';
import 'search_correction_line.dart';
import 'search_filter_bar.dart';
import 'server_search_line.dart';

/// The middle pane: search and compose, the view's header (or the bulk
/// action bar while selecting), then the messages.
final class MessageListPane extends StatelessWidget {
  const MessageListPane({
    super.key,
    required this.controller,
    required this.onCompose,
    required this.searchFocus,
    this.leading,
    this.controlsAtBottom = false,
    this.tabRoot,
    this.endSpace = 0,
  });

  final MailController controller;

  /// Phones: the search bar ([MessageSearchBar]) and the selection actions
  /// ([MessageSelectionControls]) are the phone layout's own; only the
  /// view's title stays here.
  final bool controlsAtBottom;

  /// Phones: the place this list is a tab for (Inbox, Pins), titled
  /// without a way back; other places have one, back to it. Elsewhere
  /// (null) only the inboxes have no way back.
  final MailLocation? tabRoot;

  /// Room after the last row, so a button floating over the list (the
  /// phone's New message) never covers it.
  final double endSpace;

  /// Null when the sidebar has the "New message" button.
  final VoidCallback? onCompose;

  /// Focused by the "/" shortcut.
  final FocusNode searchFocus;

  /// A menu button on narrow screens, where the sidebar is a drawer.
  final Widget? leading;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: ListColors.of(context).background,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (controlsAtBottom)
          // At least 48 px, taller with large text.
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: _ViewHeader(controller: controller, tabRoot: tabRoot),
          )
        else ...[
          _TopBar(
            controller: controller,
            onCompose: onCompose,
            searchFocus: searchFocus,
            leading: leading,
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: ValueListenableBuilder(
              valueListenable: controller.selection,
              builder: (context, selected, _) => selected.isEmpty
                  ? _ViewHeader(controller: controller)
                  : _SelectionBar(
                      controller: controller,
                      count: selected.length,
                      withTidy: true,
                    ),
            ),
          ),
        ],
        SearchFilterBar(controller: controller, searchFocus: searchFocus),
        // After an update: what is new, once.
        WhatsNewCard(controller: controller),
        // Searching with the "Ask your mail" assistant on: its answer.
        AskMailPanel(controller: controller),
        SearchCorrectionLine(controller: controller),
        // Little found on the device: search the servers too.
        ServerSearchLine(controller: controller),
        Expanded(
          child: _Messages(controller: controller, endSpace: endSpace),
        ),
      ],
    ),
  );
}

/// Phones: the search field alone, at the top of the inbox (New message
/// is a button of its own there).
final class MessageSearchBar extends StatelessWidget {
  const MessageSearchBar({
    super.key,
    required this.controller,
    required this.searchFocus,
  });

  final MailController controller;
  final FocusNode searchFocus;

  @override
  Widget build(BuildContext context) => _TopBar(
    controller: controller,
    onCompose: null,
    searchFocus: searchFocus,
    padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
    height: 48,
  );
}

/// Phones: the actions for the selected messages, at the bottom of the
/// screen; those that don't fit are under "More".
final class MessageSelectionControls extends StatelessWidget {
  const MessageSelectionControls({super.key, required this.controller});

  final MailController controller;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller.selection,
    builder: (context, selected, _) => ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 60),
      child: _SelectionBar(
        controller: controller,
        count: selected.length,
        fit: true,
      ),
    ),
  );
}

// ------------------------------------------------------------- top bar

final class _TopBar extends StatefulWidget {
  const _TopBar({
    required this.controller,
    required this.onCompose,
    required this.searchFocus,
    this.leading,
    this.padding = const EdgeInsets.fromLTRB(12, 12, 12, 4),
    this.height = 44,
  });

  final MailController controller;
  final VoidCallback? onCompose;
  final FocusNode searchFocus;
  final Widget? leading;
  final EdgeInsets padding;

  /// The search field's (phones: a full tap target).
  final double height;

  @override
  State<_TopBar> createState() => _TopBarState();
}

final class _TopBarState extends State<_TopBar> with WidgetsBindingObserver {
  final _search = TextEditingController();

  /// Whether the on-screen keyboard was showing at the last change.
  bool _keyboardShown = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _search.dispose();
    super.dispose();
  }

  /// The keyboard closed (Android's back button) while the search box had
  /// focus: let go of it too, so no cursor is left blinking.
  @override
  void didChangeMetrics() {
    final views = WidgetsBinding.instance.platformDispatcher.views;
    if (views.isEmpty) return;
    final shown = views.first.viewInsets.bottom > 0;
    if (_keyboardShown && !shown && widget.searchFocus.hasFocus) {
      widget.searchFocus.unfocus();
    }
    _keyboardShown = shown;
  }

  /// Attachments from all your mail, with their own search.
  void _openFiles(BuildContext context) {
    // Not back to an open keyboard on return.
    widget.searchFocus.unfocus();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AttachmentsPage(controller: widget.controller),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: widget.padding,
    child: Row(
      children: [
        ?widget.leading,
        Expanded(
          child: ListenableBuilder(
            listenable: Listenable.merge([
              widget.controller.location,
              widget.searchFocus,
            ]),
            builder: (context, _) {
              final location = widget.controller.location.value;
              if (location is! SearchLocation && _search.text.isNotEmpty) {
                _search.clear();
              }
              final searching =
                  location is SearchLocation || widget.searchFocus.hasFocus;
              final theme = Theme.of(context);
              return SizedBox(
                height: widget.height,
                child: TextField(
                  controller: _search,
                  focusNode: widget.searchFocus,
                  // A tap anywhere else lets go of the search box, on touch
                  // too (Flutter keeps focus on touch by default).
                  onTapOutside: (_) => widget.searchFocus.unfocus(),
                  textInputAction: TextInputAction.search,
                  inputFormatters: [
                    LengthLimitingTextInputFormatter(
                      SearchText.defaultMaxLength,
                    ),
                  ],
                  onSubmitted: (text) => widget.controller.search(
                    const SearchText()(text).valueOrNull ?? '',
                  ),
                  decoration: InputDecoration(
                    hintText: 'Search mail',
                    prefixIcon: const Icon(AppIcons.search, size: 20),
                    // Teaches the shortcut where it is used.
                    suffixText: searching ? null : '/',
                    suffixStyle: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    // While searching: the files in your mail, and a way out.
                    suffixIcon: searching
                        ? Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _FilesButton(
                                onPressed: () => _openFiles(context),
                              ),
                              if (location is SearchLocation)
                                IconButton(
                                  tooltip: 'Clear search',
                                  icon: const Icon(AppIcons.close, size: 18),
                                  onPressed: () => widget.controller.goTo(
                                    const InboxLocation(),
                                  ),
                                )
                              else
                                const SizedBox(width: 6),
                            ],
                          )
                        : null,
                    isDense: true,
                    fillColor: theme.colorScheme.surface,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                  ),
                ),
              );
            },
          ),
        ),
        if (widget.onCompose case final compose?) ...[
          const SizedBox(width: 8),
          PressScale(
            child: CitusButton.icon(
              tooltip: 'New message (C)',
              variant: CitusButtonVariant.accent,
              icon: AppIcons.compose,
              onPressed: compose,
            ),
          ),
        ],
      ],
    ),
  );
}

/// "Files" in the search field: the Attachments page, for when what you
/// are looking for is a file rather than an email.
final class _FilesButton extends StatelessWidget {
  const _FilesButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => CitusButton(
    tooltip: 'Attachments from all your mail',
    variant: CitusButtonVariant.link,
    size: CitusSize.sm,
    // Not compact: a near miss on a phone would open the keyboard.
    icon: AppIcons.attachment,
    onPressed: onPressed,
    child: const Text('Files'),
  );
}

// --------------------------------------------------------------- header

/// The view's title (with a way back, outside the inbox), and the sync
/// status line.
final class _ViewHeader extends StatelessWidget {
  const _ViewHeader({required this.controller, this.tabRoot});

  final MailController controller;

  /// See [MessageListPane.tabRoot].
  final MailLocation? tabRoot;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller.location,
    builder: (context, location, _) => Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 8, 0),
      child: Row(
        children: [
          Expanded(child: _title(context, location)),
          AiTidyButton(controller: controller),
          _StatusLine(controller: controller),
        ],
      ),
    ),
  );

  Widget _title(BuildContext context, MailLocation location) {
    final theme = Theme.of(context);
    final store = controller.services.store;
    final heading = theme.textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.w600,
    );
    final root = tabRoot;
    if (root == null ? location is InboxLocation : location == root) {
      return Padding(
        padding: const EdgeInsets.only(left: 4),
        child: Text(
          location is PinsLocation ? 'Pins' : 'Inbox',
          style: heading,
        ),
      );
    }
    final title = switch (location) {
      SectionLocation(:final section) => MailText.section(section),
      FolderLocation(:final mailboxId) => switch (store.mailboxes.byId(
        mailboxId,
      )) {
        final mailbox? => MailText.folder(mailbox),
        null => '',
      },
      PinsLocation() => 'Pins',
      OutboxLocation() => 'Outbox',
      DeviceDraftsLocation() => 'Drafts',
      SnoozedLocation() => 'Snoozed',
      FollowUpsLocation() => 'Waiting for a reply',
      SearchLocation(:final text) =>
        text.isEmpty ? 'Filtered mail' : 'Results for "$text"',
      InboxLocation() => 'Inbox',
    };
    final folder = location is FolderLocation
        ? store.mailboxes.byId(location.mailboxId)
        : null;
    return Row(
      children: [
        CitusButton.icon(
          // Phones: back to the tab it was opened from.
          tooltip: root == null ? 'Back to Inbox' : 'Back',
          icon: AppIcons.back,
          onPressed: () => controller.goTo(root ?? const InboxLocation()),
        ),
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: heading,
          ),
        ),
        if (folder != null && controller.canHaveRules(folder))
          CitusButton.icon(
            tooltip: 'Folder rules',
            icon: AppIcons.folderRules,
            onPressed: () =>
                FolderRulesDialog.show(context, controller, folder),
          ),
      ],
    );
  }
}

/// "Updating…", "Offline", "Up to date": what sync is doing, always
/// visible (and a tap checks again). With no account reachable, how many
/// changes wait: "Offline · 3 changes will sync".
final class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.controller});

  final MailController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([controller.status, controller.offline]),
    builder: (context, _) {
      final status = controller.status.value;
      final offline = controller.offline.value;
      final colors = Theme.of(context).colorScheme;
      final (text, icon, color) = switch (status) {
        _ when offline.offline && status is! SyncRunning => (
          offline.line,
          AppIcons.offline,
          colors.onSurfaceVariant,
        ),
        SyncRunning() => ('Updating…', null, colors.onSurfaceVariant),
        SyncProblem(kind: SyncFailureKind.network) => (
          'Offline',
          AppIcons.offline,
          colors.onSurfaceVariant,
        ),
        SyncProblem(
          kind: SyncFailureKind.authentication,
          :final account,
          :final oauth,
        ) =>
          (
            oauth
                ? 'Sign-in ended ($account): sign in again'
                : 'Password not accepted ($account)',
            AppIcons.problem,
            colors.error,
          ),
        SyncProblem() => ('Can\'t update', AppIcons.problem, colors.error),
        SyncIdle(lastSynced: final at?) => (
          'Updated ${MailText.listDate(context, at)}',
          null,
          colors.onSurfaceVariant,
        ),
        SyncIdle() => ('', null, colors.onSurfaceVariant),
      };
      if (text.isEmpty) return const SizedBox.shrink();
      // A refused login is fixed, not retried.
      final fix = switch (status) {
        SyncProblem(kind: SyncFailureKind.authentication) && final problem =>
          problem,
        _ => null,
      };
      return Tooltip(
        message: fix == null
            ? 'Check for new mail'
            : (fix.oauth ? 'Sign in again' : 'Update the password'),
        child: InkWell(
          borderRadius: BorderRadius.circular(CitusmailTheme.radiusSmall),
          onTap: fix == null
              ? controller.syncNow
              : () => controller.reconnect(fix),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (status is SyncRunning)
                  // Turns every frame while mail is checked: only this
                  // little square is painted again, not the list header.
                  const RepaintBoundary(
                    child: SizedBox.square(
                      dimension: 12,
                      child: CircularProgressIndicator(strokeWidth: 1.5),
                    ),
                  )
                else if (icon != null)
                  Icon(icon, size: 14, color: color),
                const SizedBox(width: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 240),
                  child: Text(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium
                        ?.copyWith(color: color),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Shown while messages are selected: what can be done to all of them.
final class _SelectionBar extends StatelessWidget {
  const _SelectionBar({
    required this.controller,
    required this.count,
    this.withTidy = false,
    this.fit = false,
  });

  final MailController controller;
  final int count;

  /// "Ask AI to tidy" here too (wide screens, where this bar takes the
  /// header's place; on phones the header above keeps it).
  final bool withTidy;

  /// Phones: as many actions as fit, the rest under "More".
  final bool fit;

  @override
  Widget build(BuildContext context) {
    final targets = controller.targets;
    final allRead = targets.every((m) => m.flags.seen);
    final allPinned = targets.every((m) => m.flags.flagged);
    final snoozed = controller.location.value is SnoozedLocation;
    final canSnooze = targets.isNotEmpty && targets.every(controller.canSnooze);
    final oneAccount = targets.map((m) => m.accountId).toSet().length == 1;
    // In Trash, or an account without one: deleting is for good, so ask.
    final forever = targets.any(controller.deletesForever);
    final selectAll = _Action(
      'Select all shown',
      AppIcons.selectAll,
      controller.selectAllVisible,
    );
    // On phones, the everyday actions come first.
    final actions = [
      if (!fit) selectAll,
      _Action(
        'Archive (E)',
        AppIcons.archive,
        () => controller.archive(targets),
      ),
      _Action(
        forever ? 'Delete forever' : 'Move to Trash (#)',
        forever ? AppIcons.deleteForever : AppIcons.delete,
        () async {
          if (forever &&
              !await confirmDeleteForever(context, count: targets.length)) {
            return;
          }
          controller.delete(targets);
        },
      ),
      if (snoozed)
        _Action(
          'Unsnooze',
          AppIcons.unsnooze,
          () => controller.unsnooze(targets),
        ),
      if (canSnooze)
        _Action(
          snoozed ? 'Change snooze time (B)' : 'Snooze (B)',
          AppIcons.snooze,
          () => SnoozeSheet.show(context, controller, targets),
        ),
      _Action(
        allRead ? 'Mark as unread (U)' : 'Mark as read (U)',
        allRead ? AppIcons.markUnread : AppIcons.markRead,
        () => controller.toggleRead(targets),
      ),
      _Action(
        allPinned ? 'Unpin (S)' : 'Pin (S)',
        allPinned ? AppIcons.pinOn : AppIcons.pinOff,
        () => controller.togglePin(targets),
      ),
      if (oneAccount)
        _Action(
          'Move to folder (V)',
          AppIcons.move,
          () => MoveDialog.show(context, controller, targets),
        ),
      if (fit) selectAll,
    ];
    Widget bar(List<Widget> buttons) => Container(
      color: ListColors.of(context).checked,
      padding: const EdgeInsets.fromLTRB(4, 0, 8, 0),
      child: Row(
        children: [
          CitusButton.icon(
            tooltip: 'Cancel selection (Esc)',
            icon: AppIcons.close,
            onPressed: controller.clearSelection,
          ),
          Expanded(
            child: Text(
              '$count selected',
              maxLines: fit ? 1 : null,
              overflow: fit ? TextOverflow.ellipsis : null,
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          ...buttons,
        ],
      ),
    );
    if (!fit) {
      return bar([
        for (final action in actions) action.button(),
        if (withTidy) AiTidyButton(controller: controller),
      ]);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        // Cancel and the count (wider with larger text) first, then a
        // button for each action that fits, one of them More if not all
        // do.
        const button = 48.0;
        final count = MediaQuery.textScalerOf(context).scale(96);
        final room = ((constraints.maxWidth - 12 - button - count) / button)
            .floor();
        final shown = room >= actions.length
            ? actions
            : actions.take((room - 1).clamp(0, actions.length)).toList();
        final more = actions.skip(shown.length).toList();
        return bar([
          for (final action in shown) action.button(),
          if (more.isNotEmpty)
            CitusMenuButton(
              items: [
                for (final action in more)
                  CitusMenuItem(
                    icon: action.icon,
                    onSelected: action.onPressed,
                    child: Text(action.label),
                  ),
              ],
            ),
        ]);
      },
    );
  }
}

/// One of the selection bar's actions: a button, or a line under More.
final class _Action {
  const _Action(this.label, this.icon, this.onPressed);

  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  Widget button() =>
      CitusButton.icon(tooltip: label, icon: icon, onPressed: onPressed);
}

// ------------------------------------------------------------- messages

final class _Messages extends StatefulWidget {
  const _Messages({required this.controller, this.endSpace = 0});

  final MailController controller;
  final double endSpace;

  @override
  State<_Messages> createState() => _MessagesState();
}

final class _MessagesState extends State<_Messages> {
  final _scroll = ScrollController();

  MailController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final p = _scroll.position;
      // After a failure, only the footer's button tries again.
      if (!_c.list.showsSections &&
          !_c.list.olderFailed &&
          p.pixels > p.maxScrollExtent - 600) {
        _c.loadMore();
      }
    });
    _c.location.addListener(_toTop);
    _c.status.addListener(_statusChanged);
    _statusChanged();
    _c.reader.addListener(_readerChanged);
  }

  /// The message open in the reading pane: the list is built again when
  /// another one opens, not each time the open one loads or changes.
  late final _openId = ValueNotifier<MessageId?>(_c.selected?.id);

  void _readerChanged() => _openId.value = _c.selected?.id;

  /// The first check for mail is under way: rows on their way, not
  /// "empty". Follows the sync status, so the list is built again only
  /// when this changes, not on every sync.
  final _arriving = ValueNotifier<bool>(false);

  void _statusChanged() {
    final status = _c.status.value;
    if (status is SyncIdle && status.lastSynced != null) _checked = true;
    _arriving.value = !_checked && status is SyncRunning;
  }

  void _toTop() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  void dispose() {
    _c.location.removeListener(_toTop);
    _c.status.removeListener(_statusChanged);
    _c.reader.removeListener(_readerChanged);
    _arriving.dispose();
    _openId.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Keeps the summary line's state while the list around it changes.
  final _summaryKey = GlobalKey(debugLabel: 'summary line');

  /// Mail has been checked at least once while this list was shown; till
  /// then an empty list may just be mail on its way.
  bool _checked = false;

  Widget _tile(StoredMessage m) {
    final selection = _c.selection.value;
    return MessageTile(
      key: ValueKey(m.id.value),
      message: m,
      controller: _c,
      open: _openId.value == m.id,
      checked: selection.contains(m.id),
      selecting: selection.isNotEmpty,
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      _c.list,
      _c.selection,
      _openId,
      _c.codesOffer,
      _arriving,
      _c.locationController.viewLoad,
    ]),
    builder: (context, _) {
      final list = _c.list;
      // The first check for mail: rows on their way, not "empty".
      const arriving = SkeletonRows(label: 'Checking for mail…');
      final firstCheck = _arriving.value;
      // Asks once, in the Verification section, before tidying up codes.
      final codesOffer = _c.codesOffer.value
          ? SliverToBoxAdapter(child: CodeCleanupBanner(controller: _c))
          : null;
      if (list.location is OutboxLocation) return _outbox();
      if (list.location case DeviceDraftsLocation(:final accountId)) {
        return DeviceDraftsView(controller: _c, accountId: accountId);
      }
      if (list.location is FollowUpsLocation) {
        return FollowUpsView(controller: _c);
      }
      final prototype = MessageTile(
        message: MessageTile.prototype,
        controller: _c,
        open: false,
        checked: false,
        selecting: false,
      );
      if (list.showsSections) {
        if (list.sections.isEmpty &&
            list.screenerWaiting == 0 &&
            list.followUps.isEmpty &&
            list.newSinceAway.isEmpty) {
          if (firstCheck) return arriving;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // A parcel or an appointment today, even with no mail.
              InboxSummaryLine(key: _summaryKey, controller: _c),
              Expanded(
                child: EmptyState(
                  icon: AppIcons.inbox,
                  text: 'Your inbox is empty.',
                  hint: 'Nothing new has arrived.',
                  action: 'Check for new mail',
                  onAction: _c.syncNow,
                ),
              ),
            ],
          );
        }
        return Scrollbar(
          controller: _scroll,
          child: CustomScrollView(
            controller: _scroll,
            slivers: [
              // One quiet line: new mail, a code, what is on today.
              SliverToBoxAdapter(
                child: InboxSummaryLine(key: _summaryKey, controller: _c),
              ),
              // What arrived while the user was away, at the very top.
              if (!list.newSinceAway.isEmpty)
                SliverMainAxisGroup(
                  slivers: [
                    SliverPersistentHeader(
                      pinned: true,
                      delegate: NewSinceAwayHeader(list.newSinceAway, _c),
                    ),
                    SliverPrototypeExtentList.builder(
                      prototypeItem: prototype,
                      itemCount: list.awayShown.length,
                      itemBuilder: (_, i) => _tile(list.awayShown[i]),
                    ),
                    SliverToBoxAdapter(
                      child: NewSinceAwayFooter(
                        mail: list.newSinceAway,
                        hidden:
                            list.newSinceAway.messages.length -
                            list.awayShown.length,
                        onShowAll: list.showAllAway,
                      ),
                    ),
                  ],
                ),
              // Sent mail that got no reply in time, on top.
              if (list.followUps.isNotEmpty)
                SliverToBoxAdapter(
                  child: NoReplySection(rows: list.followUps, controller: _c),
                ),
              // First-time senders, only while someone is waiting.
              if (list.screenerWaiting > 0)
                SliverToBoxAdapter(
                  child: _ScreenerEntry(
                    waiting: list.screenerWaiting,
                    onOpen: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => ScreenerPage(
                          controller: _c,
                          accountId: list.location.accountId,
                        ),
                      ),
                    ),
                  ),
                ),
              for (final section in list.sections)
                SliverMainAxisGroup(
                  slivers: [
                    SliverPersistentHeader(
                      pinned: true,
                      delegate: _SectionHeader(
                        section,
                        _c,
                        MediaQuery.textScalerOf(context),
                      ),
                    ),
                    if (section.section == SmartSection.codes) ?codesOffer,
                    // Folds smoothly; only the part on screen moves.
                    FoldingSliver(
                      key: ValueKey('fold-${section.section.name}'),
                      open: section.expanded,
                      builder: (_) => SliverMainAxisGroup(
                        slivers: [
                          SliverPrototypeExtentList.builder(
                            prototypeItem: prototype,
                            itemCount: section.messages.length,
                            itemBuilder: (_, i) => _tile(section.messages[i]),
                          ),
                          if (section.hasMore)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  58,
                                  0,
                                  16,
                                  8,
                                ),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: CitusButton(
                                    variant: CitusButtonVariant.link,
                                    onPressed: () =>
                                        list.showMoreInSection(section.section),
                                    child: Text(
                                      'Show more (${section.count.total - section.messages.length} more)',
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          // Only what is still in the Inbox is here; mail
                          // pinned elsewhere (archived, sent...) is in Pins.
                          if (section.section == SmartSection.pinned)
                            SliverToBoxAdapter(
                              child: _PinsElsewhere(
                                controller: _c,
                                here: section.count.total,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              SliverToBoxAdapter(child: SizedBox(height: 24 + widget.endSpace)),
            ],
          ),
        );
      }
      final messages = list.messages;
      if (messages.isEmpty) {
        return switch (list.location) {
          SearchLocation() => const EmptyState(
            icon: AppIcons.searchOff,
            text: 'No messages found.',
            hint: 'Try other words, or the name of who wrote.',
          ),
          SnoozedLocation() => const EmptyState(
            icon: AppIcons.snooze,
            text: 'Nothing is snoozed.',
            hint:
                'Snooze an email (the clock button, or B) to have it come '
                'back to the top of your inbox when you choose.',
          ),
          PinsLocation() => const EmptyState(
            icon: AppIcons.pins,
            text: 'Nothing is pinned.',
            hint:
                'Pin an email (the pin button, or S) to keep it here, at '
                'hand.',
          ),
          _ when firstCheck => arriving,
          // A view folder (Gmail's Starred) syncs when opened: empty
          // only once that worked.
          FolderLocation() => switch (_c.locationController.viewLoad.value) {
            ViewLoad.loading => const SkeletonRows(label: 'Loading messages…'),
            ViewLoad.failed => LoadFailedView(
              reason:
                  "Couldn't load this folder. Check your connection, then "
                  'try again.',
              onRetry: _c.locationController.retryView,
            ),
            ViewLoad.idle => const EmptyState(
              icon: AppIcons.mail,
              text: 'No messages here.',
            ),
          },
          _ => const EmptyState(icon: AppIcons.mail, text: 'No messages here.'),
        };
      }
      return Scrollbar(
        controller: _scroll,
        child: CustomScrollView(
          controller: _scroll,
          slivers: [
            if (list.location case SectionLocation(section: SmartSection.codes))
              ?codesOffer,
            SliverPrototypeExtentList.builder(
              prototypeItem: prototype,
              itemCount: messages.length,
              itemBuilder: (_, i) => _tile(messages[i]),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Center(
                  child: list.loadingOlder
                      ? const CircularProgressIndicator()
                      : list.location is SnoozedLocation
                      ? Text(
                          'Each comes back to the top of your inbox at the '
                          'time shown.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        )
                      // Search on the device stops here; the server
                      // search above may find the rest.
                      : list.searchCapped
                      ? Text(
                          'Showing the first ${MessageListModel.searchLimit} '
                          'matches on this device. Narrow the search, or '
                          'search the server, to find the rest.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        )
                      : list.reachedEnd
                      ? Text(
                          'No older messages',
                          style: TextStyle(
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        )
                      : list.olderFailed
                      ? Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              "Couldn't load older messages.",
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                            ),
                            CitusButton(
                              variant: CitusButtonVariant.link,
                              onPressed: _c.loadMore,
                              child: const Text('Try again'),
                            ),
                          ],
                        )
                      : CitusButton(
                          variant: CitusButtonVariant.link,
                          onPressed: _c.loadMore,
                          child: const Text('Load older messages'),
                        ),
                ),
              ),
            ),
            if (widget.endSpace > 0)
              SliverToBoxAdapter(child: SizedBox(height: widget.endSpace)),
          ],
        ),
      );
    },
  );

  Widget _outbox() {
    final entries = _c.outbox;
    if (entries.isEmpty) {
      return const EmptyState(
        icon: AppIcons.outbox,
        text: 'Everything has been sent.',
      );
    }
    // Scheduled messages ("Send later"): a word on when they really go.
    final note = entries.any((e) => ScheduledSend.of(e) != null);
    return ListView.separated(
      itemCount: entries.length + (note ? 1 : 0),
      separatorBuilder: (_, i) =>
          note && i == 0 ? const SizedBox.shrink() : const Divider(indent: 16),
      itemBuilder: (context, i) {
        // Scheduled messages: what it takes for them to go out.
        if (note && i == 0) return ListNote(SendLaterSheet.outboxNote);
        return _OutboxTile(entry: entries[i - (note ? 1 : 0)], controller: _c);
      },
    );
  }
}

/// Under the Inbox's Pinned section: how many more are pinned in other
/// folders, and a way to see them all (the Pins list).
final class _PinsElsewhere extends StatelessWidget {
  const _PinsElsewhere({required this.controller, required this.here});

  final MailController controller;

  /// Pinned mail in this Inbox's section.
  final int here;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller.counts,
    builder: (context, counts, _) {
      final elsewhere = counts.pins - here;
      if (elsewhere <= 0) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.fromLTRB(58, 0, 16, 8),
        child: Align(
          alignment: Alignment.centerLeft,
          child: CitusButton(
            key: const ValueKey('see-all-pins'),
            variant: CitusButtonVariant.link,
            icon: AppIcons.pins,
            onPressed: () => controller.goTo(const PinsLocation()),
            child: Text(
              elsewhere == 1
                  ? '1 more pinned elsewhere · See all pins'
                  : '$elsewhere more pinned elsewhere · See all pins',
            ),
          ),
        ),
      );
    },
  );
}

/// An accordion header that stays at the top while its section scrolls:
/// name, unread count, the senders of a collapsed section, "mark all read".
final class _SectionHeader extends SliverPersistentHeaderDelegate {
  _SectionHeader(this.state, this.controller, this.textScaler);

  final SectionState state;
  final MailController controller;

  /// Larger text makes the header taller, so its two lines still fit.
  final TextScaler textScaler;

  static const height = 52.0;

  double get _height => height + textScaler.scale(36) - 36;

  @override
  double get minExtent => _height;
  @override
  double get maxExtent => _height;

  @override
  bool shouldRebuild(_SectionHeader old) => true;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final section = state.section;
    final count = state.count;
    final senders = {
      for (final m in state.messages.take(MessageListModel.collapsedPreview))
        MailText.sender(m),
    }.join(', ');
    final total = count.total == 1 ? '1 message' : '${count.total} messages';
    // Folded sections say who wrote (or how many), so they can stay
    // folded; an open section shows its messages, so it says nothing.
    final summary = state.expanded
        ? null
        : senders.isEmpty
        ? total
        : senders;
    return Material(
      color: ListColors.of(context).background,
      child: Semantics(
        button: true,
        expanded: state.expanded,
        label:
            '${MailText.section(section)}, ${count.total} messages, ${count.unread} unread',
        child: InkWell(
          onTap: () => controller.list.toggleSection(section),
          child: DecoratedBox(
            // A rule only while the header floats over its messages.
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: overlapsContent
                      ? colors.outlineVariant
                      : Colors.transparent,
                ),
              ),
            ),
            child: Padding(
              // The icon sits over the avatars, the name over the senders.
              // 2 above and below: "mark all read" gets its full 48.
              padding: const EdgeInsets.fromLTRB(22, 2, 6, 2),
              child: Row(
                children: [
                  SizedBox(
                    width: 36,
                    child: Icon(
                      MailText.sectionIcon(section),
                      size: 18,
                      color: MailText.sectionColor(section, colors),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                MailText.section(section),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall,
                              ),
                            ),
                            if (count.unread > 0) ...[
                              const SizedBox(width: 10),
                              CountSwitcher(
                                count: count.unread,
                                builder: (context, unread) => Text(
                                  '$unread new',
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: colors.primary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        if (summary != null)
                          Text(
                            summary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                              height: 1.3,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (count.unread > 0)
                    IconButton(
                      tooltip: 'Mark all ${MailText.section(section)} as read',
                      icon: const Icon(AppIcons.markAllRead, size: 20),
                      color: colors.onSurfaceVariant,
                      onPressed: () => controller.markSectionRead(section),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: AnimatedRotation(
                      turns: state.expanded ? 0.5 : 0,
                      duration: CitusMotion.of(context, CitusMotion.fold),
                      curve: CitusMotion.standard,
                      child: Icon(
                        AppIcons.expand,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The Screener at the top of the Smart Inbox: how many first-time
/// senders wait for a decision. Shaped like a section header.
final class _ScreenerEntry extends StatelessWidget {
  const _ScreenerEntry({required this.waiting, required this.onOpen});

  final int waiting;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final who = waiting == 1
        ? '1 new sender is waiting'
        : '$waiting new senders are waiting';
    return Material(
      color: ListColors.of(context).background,
      child: Semantics(
        button: true,
        label: 'Screener, $who',
        excludeSemantics: true,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 8, 6, 8),
            child: Row(
              children: [
                SizedBox(
                  width: 36,
                  child: Icon(
                    MailText.sectionIcon(SmartSection.screener),
                    size: 18,
                    color: MailText.sectionColor(SmartSection.screener, colors),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text('Screener', style: theme.textTheme.titleSmall),
                          const SizedBox(width: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: colors.primaryContainer,
                              borderRadius: BorderRadius.circular(
                                CitusmailTheme.radiusSmall,
                              ),
                            ),
                            child: Text(
                              '$waiting',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: colors.onPrimaryContainer,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        '$who for your OK',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Icon(AppIcons.chevron, color: colors.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

final class _OutboxTile extends StatelessWidget {
  const _OutboxTile({required this.entry, required this.controller});

  final OutboxEntry entry;
  final MailController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final headers = entry.data == null
        ? null
        : const MimeParser().parse(entry.data!);
    final failed = entry.state == OutboxState.failed;
    final scheduled = ScheduledSend.of(entry);
    final now = SendLaterTimes.clock();
    final waiting = scheduled != null && scheduled.waitingAt(now);
    final status = switch (entry) {
      _ when failed =>
        'Not sent: ${entry.lastError ?? 'the server refused it'}',
      _ when entry.lastError != null => 'Will try again: ${entry.lastError}',
      _ when waiting => SendLaterSheet.sendsAt(context, scheduled.at),
      _ when scheduled != null =>
        'Was due ${SendLaterSheet.describe(context, scheduled.at)}, '
            'sending now…',
      _ when entry.notBefore.isAfter(now) => 'Sending shortly…',
      _ => 'Waiting to send…',
    };
    return ListTile(
      key: ValueKey('outbox-${entry.id}'),
      leading: Icon(
        failed
            ? AppIcons.problem
            : waiting
            ? AppIcons.time
            : AppIcons.sendLater,
        color: failed ? theme.colorScheme.error : theme.colorScheme.primary,
      ),
      title: Text(
        headers?.subject?.trim().isNotEmpty == true
            ? headers!.subject!
            : '(no subject)',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [
          if (headers != null && headers.to.isNotEmpty)
            'To ${headers.to.map((a) => a.address).join(', ')}',
          status,
        ].join('\n'),
        style: TextStyle(color: failed ? theme.colorScheme.error : null),
      ),
      isThreeLine: true,
      trailing: failed
          ? Wrap(
              children: [
                CitusButton.icon(
                  tooltip: 'Try again',
                  icon: AppIcons.retry,
                  onPressed: () => controller.retrySend(entry),
                ),
                if (OutboxController.canEdit(entry))
                  CitusButton.icon(
                    tooltip: 'Edit',
                    icon: AppIcons.compose,
                    onPressed: () => controller.editFailed(entry),
                  ),
                CitusButton.icon(
                  tooltip: 'Delete',
                  icon: AppIcons.delete,
                  onPressed: () => controller.discardSend(entry),
                ),
              ],
            )
          : waiting
          ? _ScheduledMenu(scheduled: scheduled, controller: controller)
          : null,
    );
  }
}

enum _ScheduledAction { sendNow, changeTime, edit, cancel }

/// What can be done with a message waiting for its time.
final class _ScheduledMenu extends StatelessWidget {
  const _ScheduledMenu({required this.scheduled, required this.controller});

  final ScheduledSend scheduled;
  final MailController controller;

  Future<void> _act(BuildContext context, _ScheduledAction action) async {
    switch (action) {
      case _ScheduledAction.sendNow:
        controller.sendScheduledNow(scheduled);
      case _ScheduledAction.changeTime:
        final at = await SendLaterSheet.pick(context, current: scheduled.at);
        if (at == null || !context.mounted) return;
        controller.rescheduleSend(
          scheduled,
          at,
          SendLaterSheet.sendsAt(context, at),
        );
      case _ScheduledAction.edit:
        controller.editScheduled(scheduled);
      case _ScheduledAction.cancel:
        controller.cancelScheduled(scheduled);
    }
  }

  @override
  Widget build(BuildContext context) => CitusMenuButton(
    tooltip: 'Scheduled message options',
    items: [
      for (final (action, icon, label, description) in const [
        (_ScheduledAction.sendNow, AppIcons.send, 'Send now', null),
        (_ScheduledAction.changeTime, AppIcons.time, 'Change time', null),
        (
          _ScheduledAction.edit,
          AppIcons.compose,
          'Edit',
          'Back to a draft; not sent until you send it',
        ),
        (
          _ScheduledAction.cancel,
          AppIcons.cancelSend,
          'Cancel sending',
          'Moves it to Drafts',
        ),
      ])
        CitusMenuItem(
          icon: icon,
          description: description,
          onSelected: () => _act(context, action),
          child: Text(label),
        ),
    ],
  );
}
