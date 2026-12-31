// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mail_sync/mail_sync.dart';

import '../../../core/state/validation.dart';
import '../../../core/text/mail_text.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/motion/motion.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../accounts/state/sign_in_fix.dart';
import '../../ai/ui/ai_tidy_sheet.dart';
import '../../found/ui/attachments_page.dart';
import '../../organise/ui/folder_dialogs.dart';
import '../state/mail_controller.dart';
import '../state/mail_location.dart';
import 'search_field_controller.dart';

final class TopBar extends StatefulWidget {
  const TopBar({
    super.key,
    required this.controller,
    required this.onCompose,
    required this.searchFocus,
    required this.searchText,
    this.leading,
    this.padding = const EdgeInsets.fromLTRB(12, 12, 12, 4),
    this.height = 44,
  });

  final MailController controller;
  final VoidCallback? onCompose;
  final FocusNode searchFocus;
  final SearchFieldController searchText;
  final Widget? leading;
  final EdgeInsets padding;

  /// The search field's (phones: a full tap target).
  final double height;

  @override
  State<TopBar> createState() => _TopBarState();
}

final class _TopBarState extends State<TopBar> with WidgetsBindingObserver {
  // Focused while anything in the search box is, "Files" included.
  final _box = FocusNode(
    debugLabel: 'search box',
    canRequestFocus: false,
    skipTraversal: true,
  );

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
    _box.dispose();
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
            listenable: Listenable.merge([widget.controller.location, _box]),
            builder: (context, _) {
              final location = widget.controller.location.value;
              final searching = location is SearchLocation || _box.hasFocus;
              final theme = Theme.of(context);
              // In a phone's header: a filled field on the chrome.
              final chrome = CitusChrome.maybeOf(context);
              final muted = chrome?.muted;
              OutlineInputBorder? edge([BorderSide side = BorderSide.none]) =>
                  chrome == null
                  ? null
                  : OutlineInputBorder(
                      borderRadius: BorderRadius.circular(
                        CitusTokens.radiusControl,
                      ),
                      borderSide: side,
                    );
              return Focus(
                focusNode: _box,
                child: SizedBox(
                  height: widget.height,
                  child: TextField(
                    controller: widget.searchText,
                    style: chrome == null
                        ? null
                        : theme.textTheme.bodyLarge?.copyWith(
                            color: chrome.text,
                          ),
                    cursorColor: chrome?.text,
                    focusNode: widget.searchFocus,
                    // Flutter keeps focus on a touch outside by default.
                    onTapOutside: (_) => widget.searchFocus.unfocus(),
                    textInputAction: TextInputAction.search,
                    inputFormatters: [
                      LengthLimitingTextInputFormatter(
                        SearchText.defaultMaxLength,
                      ),
                    ],
                    onSubmitted: (_) =>
                        widget.controller.search(widget.searchText.query),
                    decoration: InputDecoration(
                      hintText: 'Search mail',
                      hintStyle: muted == null
                          ? null
                          : theme.textTheme.bodyLarge?.copyWith(color: muted),
                      prefixIcon: const Icon(AppIcons.search, size: 20),
                      prefixIconColor: muted,
                      border: edge(),
                      enabledBorder: edge(),
                      focusedBorder: edge(
                        BorderSide(
                          color: chrome?.text ?? Colors.transparent,
                          width: CitusTokens.ringWidth,
                        ),
                      ),
                      // Teaches the shortcut where it is used.
                      suffixText:
                          searching ||
                              !widget
                                  .controller
                                  .services
                                  .settings
                                  .singleKeyShortcuts
                          ? null
                          : '/',
                      suffixStyle: theme.textTheme.labelMedium?.copyWith(
                        color: muted ?? theme.colorScheme.onSurfaceVariant,
                      ),
                      // While searching: files, and a way out.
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
                                    color: chrome?.text,
                                    icon: const Icon(AppIcons.close, size: 18),
                                    onPressed: widget.controller.clearSearch,
                                  )
                                else
                                  const SizedBox(width: 6),
                              ],
                            )
                          : null,
                      isDense: true,
                      filled: chrome == null ? null : true,
                      fillColor: chrome?.field ?? theme.colorScheme.surface,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                      ),
                    ),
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
              tooltip: widget.controller.services.settings.withKey(
                'New message',
                'C',
              ),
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
final class ViewHeader extends StatelessWidget {
  const ViewHeader({super.key, required this.controller, this.tabRoot});

  final MailController controller;

  /// See [MessageListPane.tabRoot].
  final MailLocation? tabRoot;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller.location,
    builder: (context, location, _) => Padding(
      // The controls stand over the headings' own.
      padding: const EdgeInsets.fromLTRB(12, 0, 6, 0),
      // The status wraps under the title rather than cutting either.
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        runAlignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          // The large phone title stops growing early, as app bars do.
          MediaQuery.withClampedTextScaling(
            maxScaleFactor: CitusChrome.maybeOf(context) == null
                ? double.infinity
                : 1.34,
            child: _title(context, location),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AiTidyButton(controller: controller),
              if (location is InboxLocation)
                CitusButton.icon(
                  tooltip: 'Show unread mail',
                  icon: AppIcons.markUnread,
                  // This inbox, of one account or all.
                  onPressed: () => controller.filterSearch(
                    SearchChoices(
                      inbox: (accountId: location.accountId),
                      unread: true,
                    ),
                    text: '',
                  ),
                ),
              Flexible(
                child: StatusLine(
                  controller: controller,
                  iconOnly: tabRoot != null,
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  String _titleOf(MailLocation location) => switch (location) {
    SectionLocation(:final section) => MailText.section(section),
    FolderLocation(:final mailboxId) => switch (controller.mailboxById(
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

  Widget _title(BuildContext context, MailLocation location) {
    final theme = Theme.of(context);
    // A phone's header has a larger title.
    final chrome = CitusChrome.maybeOf(context);
    final heading = chrome == null
        ? theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)
        : theme.textTheme.headlineSmall?.copyWith(color: chrome.text);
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
    final title = _titleOf(location);
    // A search goes back to where it began.
    final back = location is SearchLocation
        ? controller.locationController.searchedFrom
        : root ?? const InboxLocation();
    final folder = location is FolderLocation
        ? controller.mailboxById(location.mailboxId)
        : null;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CitusButton.icon(
          // Phones: back to the tab it was opened from.
          tooltip: root == null || location is SearchLocation
              ? 'Back to ${_titleOf(back)}'
              : 'Back',
          icon: AppIcons.back,
          onPressed: () => controller.goTo(back),
        ),
        Flexible(
          child: Text(
            title,
            maxLines: 2,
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
final class StatusLine extends StatelessWidget {
  const StatusLine({
    super.key,
    required this.controller,
    this.iconOnly = false,
  });

  final MailController controller;

  /// Phones: while all is well, one button of a fixed size that turns into
  /// a spinner, so checking for mail moves nothing. Problems still say what
  /// is wrong.
  final bool iconOnly;

  static String _othersFail(int others) => switch (others) {
    0 => '',
    1 => ' · 1 other fails',
    _ => ' · $others others fail',
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([controller.status, controller.offline]),
    builder: (context, _) {
      final status = controller.status.value;
      final offline = controller.offline.value;
      final colors = Theme.of(context).colorScheme;
      final chrome = CitusChrome.maybeOf(context);
      final muted = chrome?.muted ?? colors.onSurfaceVariant;
      final failed = chrome?.problem ?? colors.error;
      final (text, icon, color) = switch (status) {
        _ when offline.offline && status is! SyncRunning => (
          offline.line,
          AppIcons.offline,
          muted,
        ),
        SyncRunning() => ('Updating…', null, muted),
        SyncProblem(kind: SyncFailureKind.network) => (
          'Offline',
          AppIcons.offline,
          muted,
        ),
        SyncProblem(
          kind: SyncFailureKind.authentication,
          :final account,
          :final oauth,
          :final others,
        ) =>
          (
            (oauth
                    ? 'Sign-in ended ($account): sign in again'
                    : 'Password not accepted ($account)') +
                _othersFail(others),
            AppIcons.problem,
            failed,
          ),
        SyncProblem(:final account, :final others) => (
          'Can\'t update $account${_othersFail(others)}',
          AppIcons.problem,
          failed,
        ),
        SyncIdle(lastSynced: final at?) => (
          'Updated ${MailText.listDate(context, at)}',
          null,
          muted,
        ),
        SyncIdle() => ('', null, muted),
      };
      final well =
          status is SyncRunning || status is SyncIdle && !offline.offline;
      if (iconOnly && well) {
        return CitusButton.icon(
          tooltip: status is SyncRunning
              ? text
              : ['Check for new mail', if (text.isNotEmpty) text].join('. '),
          icon: AppIcons.retry,
          loading: status is SyncRunning,
          onPressed: controller.syncNow,
        );
      }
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
            : signInFixLabel(oauth: fix.oauth),
        child: InkWell(
          borderRadius: BorderRadius.circular(CitusTokens.radiusControl),
          onTap: fix == null
              ? controller.syncNow
              : () => controller.reconnect(fix),
          child: CitusEdgeRing(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (status is SyncRunning)
                    // Spins every frame: keep the header from repainting.
                    const RepaintBoundary(
                      child: SizedBox.square(
                        dimension: 12,
                        child: CircularProgressIndicator(strokeWidth: 1.5),
                      ),
                    )
                  else if (icon != null)
                    Icon(icon, size: 14, color: color),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      text,
                      style: Theme.of(context).textTheme.labelMedium
                          ?.copyWith(color: color),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
