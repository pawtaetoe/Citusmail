// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_compose/mail_compose.dart';
import 'package:mail_store/mail_store.dart';

import '../../../core/text/mail_text.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/flap.dart';
import '../../../core/widgets/list_note.dart';
import '../../../core/widgets/load_failed_view.dart';
import '../../../core/widgets/motion/motion.dart';
import '../../../core/widgets/skeleton_rows.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../accounts/state/account_names.dart';
import '../../ai/ui/ask_mail_panel.dart';
import '../../compose/ui/send_later_sheet.dart';
import '../../discover/ui/whats_new.dart';
import '../../organise/ui/code_cleanup_banner.dart';
import '../../organise/ui/follow_ups_list.dart';
import '../../organise/ui/screener_page.dart';
import '../state/location_controller.dart';
import '../state/mail_controller.dart';
import '../state/mail_location.dart';
import '../state/message_list_model.dart';
import 'device_drafts_view.dart';
import 'inbox_summary_line.dart';
import 'list_section_header.dart';
import 'list_top_bar.dart';
import 'message_tile.dart';
import 'new_since_away_section.dart';
import 'outbox_tile.dart';
import 'search_correction_line.dart';
import 'search_field_controller.dart';
import 'search_filter_bar.dart';
import 'selection_bar.dart';
import 'server_search_line.dart';

/// The middle pane: search and compose, the view's header (or the bulk
/// action bar while selecting), then the messages.
final class MessageListPane extends StatelessWidget {
  const MessageListPane({
    super.key,
    required this.controller,
    required this.onCompose,
    required this.searchFocus,
    required this.searchText,
    this.leading,
    this.controlsAtBottom = false,
    this.tabRoot,
    this.endSpace = 0,
    this.phoneSearch,
  });

  final MailController controller;

  /// Phones: the search bar ([MessageSearchBar]) and the selection actions
  /// ([MessageSelectionControls]) are the phone layout's own; only the
  /// view's title stays here.
  final bool controlsAtBottom;

  /// Phones: the search bar, in the header under the title.
  final Widget? phoneSearch;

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

  /// The search field's words.
  final SearchFieldController searchText;

  /// A menu button on narrow screens, where the sidebar is a drawer.
  final Widget? leading;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: ListColors.of(context).background,
    child: LayoutBuilder(
      builder: (context, pane) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (controlsAtBottom) ...[
            ChromeBand(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // At least 48 px, taller with large text.
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: ViewHeader(controller: controller, tabRoot: tabRoot),
                  ),
                  ?phoneSearch,
                ],
              ),
            ),
            Flap(color: ChromeColors.of(context).background, depth: 16),
          ] else ...[
            TopBar(
              controller: controller,
              onCompose: onCompose,
              searchFocus: searchFocus,
              searchText: searchText,
              leading: leading,
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: ValueListenableBuilder(
                valueListenable: controller.selection,
                builder: (context, selected, _) => selected.isEmpty
                    ? ViewHeader(controller: controller)
                    : SelectionBar(
                        controller: controller,
                        count: selected.length,
                        withTidy: true,
                      ),
              ),
            ),
          ],
          Expanded(
            // The header has taken the status bar's inset.
            child: MediaQuery.removePadding(
              context: context,
              removeTop: controlsAtBottom,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // In a short pane the filters leave room for the mail.
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: pane.maxHeight / 3),
                    child: SearchFilterBar(
                      controller: controller,
                      searchFocus: searchFocus,
                      searchText: searchText,
                    ),
                  ),
                  // After an update: what is new, once.
                  WhatsNewCard(controller: controller),
                  // Searching with "Ask your mail" on: its answer.
                  AskMailPanel(controller: controller),
                  SearchCorrectionLine(controller: controller),
                  // Little found on the device: search the servers too.
                  ServerSearchLine(controller: controller),
                  Expanded(
                    child: _Messages(
                      controller: controller,
                      endSpace: endSpace,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Phones: the search field alone, in the inbox's header (New message is
/// a button of its own there).
final class MessageSearchBar extends StatelessWidget {
  const MessageSearchBar({
    super.key,
    required this.controller,
    required this.searchFocus,
    required this.searchText,
  });

  final MailController controller;
  final FocusNode searchFocus;
  final SearchFieldController searchText;

  @override
  Widget build(BuildContext context) => TopBar(
    controller: controller,
    onCompose: null,
    searchFocus: searchFocus,
    searchText: searchText,
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
    height: 48,
  );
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

  Widget _tile(StoredMessage m, {bool inPinned = false}) {
    final selection = _c.selection.value;
    return MessageTile(
      key: ValueKey(m.id.value),
      message: m,
      controller: _c,
      open: _openId.value == m.id,
      checked: selection.contains(m.id),
      selecting: selection.isNotEmpty,
      folder: _c.list.location is SearchLocation ? _folderOf(m) : null,
      account: _accountNames[m.accountId],
      inPinned: inPinned || _c.list.location is PinsLocation,
    );
  }

  String? _folderOf(StoredMessage m) =>
      _folderNames.putIfAbsent(m.mailboxId, () {
        final mailbox = _c.mailboxById(m.mailboxId);
        return mailbox == null ? null : MailText.folder(mailbox);
      });

  /// Folder names of search results, read once per list.
  Map<MailboxId, String?> _folderNames = {};

  /// The accounts' short names, in lists that mix several accounts.
  Map<AccountId, String> _accountNames = const {};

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
        return DeviceDraftsView(
          controller: _c,
          accountId: accountId,
          endSpace: widget.endSpace,
        );
      }
      if (list.location is FollowUpsLocation) {
        return FollowUpsView(controller: _c, endSpace: widget.endSpace);
      }
      _accountNames = list.location.accountId == null
          ? AccountNames.short(_c.accounts)
          : const {};
      _folderNames = {};
      // Never shown, so Tab must not stop on it.
      final prototype = ExcludeFocus(
        child: MessageTile(
          message: MessageTile.prototype,
          controller: _c,
          open: false,
          checked: false,
          selecting: false,
          folder: list.location is SearchLocation ? 'Folder' : null,
          account: _accountNames.isEmpty ? null : 'Account',
        ),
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
              // One quiet line: a code, what is on today.
              SliverToBoxAdapter(
                child: InboxSummaryLine(key: _summaryKey, controller: _c),
              ),
              // What arrived while the user was away, at the very top.
              if (!list.newSinceAway.isEmpty)
                SliverMainAxisGroup(
                  slivers: [
                    NewSinceAwayHeader(list.newSinceAway, _c),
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
                  child: ScreenerEntry(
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
                    SectionHeader(section, _c),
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
                            itemBuilder: (_, i) => _tile(
                              section.messages[i],
                              inPinned: section.section == SmartSection.pinned,
                            ),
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
                              child: PinsElsewhere(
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
            icon: AppIcons.search,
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
      padding: widget.endSpace > 0
          ? EdgeInsets.only(bottom: widget.endSpace)
          : null,
      itemCount: entries.length + (note ? 1 : 0),
      separatorBuilder: (_, i) =>
          note && i == 0 ? const SizedBox.shrink() : const Divider(indent: 16),
      itemBuilder: (context, i) {
        // Scheduled messages: what it takes for them to go out.
        if (note && i == 0) return ListNote(SendLaterSheet.outboxNote);
        return OutboxTile(entry: entries[i - (note ? 1 : 0)], controller: _c);
      },
    );
  }
}
