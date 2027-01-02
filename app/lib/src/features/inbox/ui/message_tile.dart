// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:math';

import 'package:background_clipboard/background_clipboard.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:mail_store/mail_store.dart';

import '../../../core/text/mail_text.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/avatar.dart';
import '../../../core/widgets/motion/motion.dart';
import '../../../core/widgets/text_size.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../organise/ui/move_dialog.dart';
import '../../organise/ui/snooze_sheet.dart';
import '../state/mail_controller.dart';
import 'peek.dart';
import 'row_focus.dart';

/// One message in a list: the sender's initials, sender, time, subject and
/// preview, with an unread dot. Every row has the same height, so long lists
/// scroll smoothly.
///
/// - Click opens; Ctrl/Cmd-click or the checkbox selects; Shift-click
///   selects a range.
/// - On hover (desktop): archive, delete, snooze, pin and read buttons.
/// - On touch: swipe right to archive, left to delete; a tap on the
///   avatar selects.
/// - Press and hold, or Space on the row in focus: a peek ([Peek]); the
///   email stays unread.
/// - Right-click or the menu key: the same actions in a menu.
final class MessageTile extends StatefulWidget {
  const MessageTile({
    super.key,
    required this.message,
    required this.controller,
    required this.open,
    required this.checked,
    required this.selecting,
    this.folder,
    this.account,
    this.inPinned = false,
  });

  // Under the Pinned heading, which already shows the pin.
  final bool inPinned;

  /// The folder it is in, among search results.
  final String? folder;

  /// The short name of the account it came to, in a list of several.
  final String? account;

  final StoredMessage message;
  final MailController controller;

  /// It is the message in the reading pane.
  final bool open;

  /// It is selected for a bulk action.
  final bool checked;

  /// Selection mode: taps select instead of opening.
  final bool selecting;

  /// Rows are laid out with this prototype (the same height for all).
  static StoredMessage prototype = StoredMessage(
    id: const MessageId(-1),
    mailboxId: const MailboxId(-1),
    accountId: const AccountId(-1),
    uid: 1,
    receivedAt: DateTime.utc(2026),
    size: 0,
    flags: MessageFlags.none,
    hasAttachments: false,
    category: MessageCategory.general,
    categorySource: CategorySource.rule,
    subject: 'Subject',
    snippet: 'Preview',
  );

  // The text goes under the stamp where less than this is left beside it.
  static const _stackUnderEms = 12;

  @override
  State<MessageTile> createState() => _MessageTileState();
}

final class _MessageTileState extends State<MessageTile> {
  bool _hovered = false;

  /// Just read: the unread dot fades out instead of going at once.
  bool _dotFading = false;

  /// A finger is on the row (so a swipe is the user's, not the row
  /// sliding back).
  bool _swiping = false;

  late final _focus = RowFocusNode(() => widget.message);

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(MessageTile old) {
    super.didUpdateWidget(old);
    final seen = widget.message.flags.seen;
    if (seen != old.message.flags.seen) _dotFading = seen;
  }

  StoredMessage get _m => widget.message;
  MailController get _c => widget.controller;

  /// The sender, or for sent mail the first recipient.
  ({
    String name,
    String address,
    String line,
    int more,
    String spoken,
    String select,
  })
  get _who {
    final sent = _c.list.sentTo[_m.id];
    if (sent == null) {
      final name = MailText.sender(_m);
      return (
        name: name,
        address: _m.from?.address ?? '',
        line: name,
        more: 0,
        spoken: 'From $name',
        select: 'Select $name',
      );
    }
    if (sent.isEmpty) {
      return (
        name: '', // No initials for nobody: the avatar shows "?".
        address: '',
        line: '(no recipient)',
        more: 0,
        spoken: 'No recipient',
        select: 'Select message with no recipient',
      );
    }
    final name = MailText.person(sent.first);
    final more = sent.length - 1;
    return (
      name: name,
      address: sent.first.address,
      line: 'To: $name',
      more: more,
      spoken: switch (more) {
        0 => 'To $name',
        1 => 'To $name and 1 other',
        _ => 'To $name and $more others',
      },
      select: 'Select message to $name',
    );
  }

  // The swipes and hover buttons, for screen readers.
  static const _peekAction = CustomSemanticsAction(label: 'Peek');
  static const _archiveAction = CustomSemanticsAction(label: 'Archive');
  static const _readAction = CustomSemanticsAction(label: 'Mark as read');
  static const _unreadAction = CustomSemanticsAction(label: 'Mark as unread');
  static const _trashAction = CustomSemanticsAction(label: 'Move to Trash');

  /// A look without opening it, beside the row on wider screens.
  void _peek() {
    final box = context.findRenderObject() as RenderBox?;
    final anchor = box == null || !box.hasSize
        ? null
        : box.localToGlobal(Offset.zero) & box.size;
    unawaited(Peek.show(context, _c, _m, anchor: anchor));
  }

  void _select() => _toggleSelected();

  bool get _canArchive {
    final archive = _c.archiveFor(_m);
    return archive != null && archive.id != _m.mailboxId;
  }

  /// A swipe to delete where it would be forever: that needs the reader's
  /// confirmation, so the row stays and says how.
  void _explainDeleteForever() => _c.explainDeleteForever([_m], toOpen: true);

  bool get _touch => switch (Theme.of(context).platform) {
    TargetPlatform.android || TargetPlatform.iOS => true,
    _ => false,
  };

  void _tap() {
    final keys = HardwareKeyboard.instance;
    if (keys.isShiftPressed && widget.selecting) {
      _c.selectRange(_m);
    } else if (widget.selecting ||
        keys.isControlPressed ||
        keys.isMetaPressed) {
      _toggleSelected();
    } else {
      // Phones: the row grows into the message.
      OpenTransition.growFrom(context, _m.id);
      _c.open(_m);
    }
  }

  /// Selects or unselects it, with a click under the finger on touch
  /// (not after a long press, which has the system's own buzz).
  void _toggleSelected({bool click = true}) {
    if (click && _touch) unawaited(HapticFeedback.selectionClick());
    _c.toggleSelected(_m);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final listColors = ListColors.of(context);
    final unread = !_m.flags.seen;
    // The pointer's way to select; a selected row has its stamp's check.
    final showCheckbox = !widget.checked && _hovered && !_touch;
    final showActions = _hovered && !_touch && !widget.selecting;
    final background = widget.checked
        ? listColors.checked
        : widget.open
        ? listColors.selected
        : _hovered
        ? theme.hoverColor
        : Colors.transparent;

    final canArchive = _canArchive;
    final who = _who;
    final stamp = Avatar.sizeOf(context);
    // The stamp's column: 48 to tap, or more once text grows the stamp.
    final leading = Size(max(48, stamp.width), max(48, stamp.height));
    final dot = Center(child: _UnreadDot(listColors.unreadDot));
    // The stamp sits at the column's top.
    final lead = SizedBox.fromSize(
      size: leading,
      child: Align(
        alignment: Alignment.topCenter,
        child: showCheckbox
            ? SizedBox.square(
                dimension: 36,
                child: Checkbox(
                  value: false,
                  onChanged: (_) => _toggleSelected(),
                  semanticLabel: 'Select',
                ),
              )
            : Avatar(
                name: who.name,
                address: who.address,
                selected: widget.checked,
              ),
      ),
    );
    // A tap on the stamp selects (touch).
    final select = showCheckbox
        ? lead
        : Semantics(
            button: true,
            selected: widget.checked ? true : null,
            label: who.select,
            excludeSemantics: true,
            onTap: _select,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _select,
              child: lead,
            ),
          );

    final row = Semantics(
      selected: widget.open || widget.checked,
      customSemanticsActions: {
        _peekAction: _peek,
        if (canArchive) _archiveAction: () => _c.archive([_m]),
        if (unread)
          _readAction: () => _c.toggleRead([_m])
        else
          _unreadAction: () => _c.toggleRead([_m]),
        if (!_c.deletesForever(_m)) _trashAction: () => _c.delete([_m]),
      },
      label: [
        if (unread) 'Unread',
        if (_m.flags.flagged) 'Pinned',
        who.spoken,
        if (widget.folder case final folder?) 'In $folder',
        if (widget.account case final account?) 'Account $account',
        MailText.subject(_m),
        if (_m.shownCode case final code?) 'Code $code',
        if (_c.snoozedUntil(_m) case final until?)
          'Snoozed until ${SnoozeSheet.describe(context, until)}'
        else if (_m.backFromSnooze)
          'Back from snooze ${MailText.listDate(context, _m.listedAt)}'
        else
          MailText.listDate(context, _m.receivedAt),
        if (_m.hasAttachments) 'Has attachments',
        // The preview, unless the code is shown in its place.
        if (_m.shownCode == null)
          if (_m.snippet?.trim() case final preview? when preview.isNotEmpty)
            preview,
      ].join('. '),
      // A right click opens the row's menu where it was clicked.
      child: CitusMenu(
        controller: _menu,
        items: _menuOpen ? _menuItems() : const [],
        onClose: () {
          if (mounted) setState(() => _menuOpen = false);
        },
        builder: (context, _) => MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            // Space peeks; Enter opens this row, as a tap does (not the
            // first row, as the mail shortcuts' Enter would).
            child: Shortcuts(
              shortcuts: const {
                SingleActivator(LogicalKeyboardKey.space): _PeekIntent(),
                SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
                SingleActivator(LogicalKeyboardKey.numpadEnter):
                    ActivateIntent(),
              },
              child: Actions(
                actions: {
                  RowMenuIntent: CallbackAction<RowMenuIntent>(
                    onInvoke: (_) {
                      _openMenuByKey();
                      return null;
                    },
                  ),
                  _PeekIntent: CallbackAction<_PeekIntent>(
                    onInvoke: (_) {
                      _peek();
                      return null;
                    },
                  ),
                },
                child: Material(
                  color: background,
                  borderRadius: BorderRadius.circular(
                    CitusTokens.radiusControl,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    focusNode: _focus,
                    onTap: _tap,
                    onLongPress: _peek,
                    onSecondaryTapUp: (d) => _openMenu(d.globalPosition),
                    child: CitusEdgeRing(
                      child: Stack(
                        // Rows share one height; a short one sits mid-slot.
                        alignment: AlignmentDirectional.centerStart,
                        children: [
                          if (widget.open)
                            CitusCurrentBar(
                              listColors.indicator,
                              key: const ValueKey('open-row-bar'),
                            ),
                          Stack(
                            children: [
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  0,
                                  10,
                                  12,
                                  10,
                                ),
                                child: LayoutBuilder(
                                  builder: (context, box) {
                                    final em = MediaQuery.textScalerOf(context)
                                        .scale(16);
                                    final beside =
                                        box.maxWidth - 10 - leading.width - 6;
                                    if (beside <
                                        MessageTile._stackUnderEms * em) {
                                      return Padding(
                                        padding:
                                            const EdgeInsetsDirectional.only(
                                              start: 10,
                                            ),
                                        child: _text(
                                          context,
                                          unread,
                                          showActions,
                                          who.line,
                                          who.more,
                                          stackedStamp: select,
                                        ),
                                      );
                                    }
                                    return Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        // Unread: a dot, and bold text.
                                        SizedBox(
                                          width: 10,
                                          height: stamp.height,
                                          child: unread
                                              ? dot
                                              : _dotFading &&
                                                    !CitusMotion.reduced(
                                                      context,
                                                    )
                                              ? FadeAway(child: dot)
                                              : null,
                                        ),
                                        select,
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: _text(
                                            context,
                                            unread,
                                            showActions,
                                            who.line,
                                            who.more,
                                          ),
                                        ),
                                      ],
                                    );
                                  },
                                ),
                              ),
                              // Over the first line, so hovering moves no text.
                              if (showActions)
                                PositionedDirectional(
                                  top: 0,
                                  end: 8,
                                  child: _QuickActions(
                                    message: _m,
                                    controller: _c,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    if (!_touch || widget.selecting) return row;
    final status = StatusColors.of(context);
    return Dismissible(
      key: ValueKey('swipe-${_m.id.value}'),
      background: _SwipeBackground(
        alignment: Alignment.centerLeft,
        color: canArchive ? listColors.archive : colors.primary,
        onColor: canArchive ? listColors.onArchive : colors.onPrimary,
        icon: canArchive ? AppIcons.archive : AppIcons.markRead,
        label: canArchive ? 'Archive' : (_m.flags.seen ? 'Unread' : 'Read'),
      ),
      secondaryBackground: _SwipeBackground(
        alignment: Alignment.centerRight,
        color: status.danger,
        onColor: status.onDanger,
        icon: AppIcons.delete,
        label: 'Trash',
      ),
      // A tap under the finger where letting go would act, and again
      // where it no longer would (not as the row slides back by itself).
      onUpdate: (details) {
        if (_swiping && details.reached != details.previousReached) {
          unawaited(HapticFeedback.lightImpact());
        }
      },
      confirmDismiss: (direction) async {
        if (direction == DismissDirection.endToStart) {
          if (_c.deletesForever(_m)) {
            _explainDeleteForever();
            return false;
          }
          _c.delete([_m]);
          return true;
        }
        if (canArchive) {
          _c.archive([_m]);
          return true;
        }
        _c.toggleRead([_m]);
        return false;
      },
      child: Listener(
        onPointerDown: (_) => _swiping = true,
        onPointerUp: (_) => _swiping = false,
        onPointerCancel: (_) => _swiping = false,
        child: row,
      ),
    );
  }

  /// Name, date, subject and preview; unread in bolder type. With a
  /// [stackedStamp], that and the date come first and the text below.
  Widget _text(
    BuildContext context,
    bool unread,
    bool showActions,
    String who,
    int more, {
    Widget? stackedStamp,
  }) {
    final theme = Theme.of(context);
    final nameStyle = theme.textTheme.titleSmall?.copyWith(
      fontWeight: unread ? FontWeight.w700 : FontWeight.w500,
    );
    Widget lines(Widget? time, {bool timeBelow = false}) => _lines(
      context,
      unread,
      showActions,
      who,
      more,
      nameStyle,
      time,
      timeBelow: timeBelow,
      stackedStamp: stackedStamp,
    );

    final until = _c.snoozedUntil(_m);
    if (until == null) return lines(null);
    // In the Snoozed list: when it comes back.
    final snooze = MailText.snoozeColor(theme.brightness);
    final label = SnoozeSheet.describe(context, until);
    final style = CitusmailTheme.condensed(
      theme.textTheme.labelMedium?.copyWith(
        fontSize: _timeSize,
        color: snooze,
        fontWeight: FontWeight.w600,
        // No taller than the preview, whose line it may take.
        height: 1.2,
      ),
    );
    final time = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(AppIcons.snooze, size: 14, color: snooze),
        const SizedBox(width: 4),
        Text(label, style: style),
      ],
    );
    // Stacked, the time has a line of its own.
    if (stackedStamp != null) return lines(time);
    double widthOf(String text, TextStyle? style) => textSizeOf(
      context,
      text,
      DefaultTextStyle.of(context).style.merge(style),
    ).width;

    // What else the first line holds, and a sender of some letters.
    final others =
        (_showPin ? 18 : 0) +
        (_m.hasAttachments ? 18 : 0) +
        18 +
        widthOf(label, style) +
        (more > 0 ? widthOf(' +$more', nameStyle) + 8 : 0) +
        4 * MediaQuery.textScalerOf(context).scale(nameStyle?.fontSize ?? 14);
    return LayoutBuilder(
      builder: (context, box) => lines(time, timeBelow: box.maxWidth < others),
    );
  }

  bool get _showPin => _m.flags.flagged && !widget.inPinned;

  // The smallest a row's time is set.
  static const _timeSize = 14.0;

  /// [timeBelow]: [time] takes the preview's line, or a code row's subject.
  Widget _lines(
    BuildContext context,
    bool unread,
    bool showActions,
    String who,
    int more,
    TextStyle? nameStyle,
    Widget? time, {
    required bool timeBelow,
    required Widget? stackedStamp,
  }) {
    final theme = Theme.of(context);
    final stacked = stackedStamp != null;
    // Stacked, name and subject take two lines. The prototype fills both,
    // so that every row has room for them.
    final lineCount = stacked ? 2 : 1;
    final filler = stacked && identical(_m, MessageTile.prototype) ? '\n' : '';
    final colors = theme.colorScheme;
    final snooze = MailText.snoozeColor(theme.brightness);
    // On a tinted row the primary colour is too pale for text.
    final tinted = widget.checked || widget.open;
    // And so is the muted one under the pointer's wash, in dark.
    final muted = tinted && _hovered
        ? colors.onPrimaryContainer
        : colors.onSurfaceVariant;
    final unreadDate = tinted ? colors.onPrimaryContainer : colors.primary;
    // Scaled down rather than cut off, where even a whole line is short.
    final below = timeBelow
        ? FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: time,
          )
        : null;
    final code = _m.shownCode;
    final preview = _m.snippet?.trim() ?? '';
    final sender = [
      if (_showPin) ...[
        const Icon(AppIcons.pinOn, size: 14, color: MailText.pinColor),
        const SizedBox(width: 4),
      ],
      Expanded(
        child: Row(
          children: [
            Flexible(
              child: Text(
                '$who$filler',
                maxLines: lineCount,
                overflow: TextOverflow.ellipsis,
                style: nameStyle,
              ),
            ),
            // Apart, so a long name never cuts it off.
            if (more > 0)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Text(' +$more', style: nameStyle),
              ),
          ],
        ),
      ),
    ];
    final marks = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_m.hasAttachments)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Icon(AppIcons.attachment, size: 14, color: muted),
          ),
        if (time != null) ...[
          if (!timeBelow) time,
        ] else ...[
          if (_m.backFromSnooze)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: CitusBadge('Snoozed', icon: AppIcons.snooze, tint: snooze),
            ),
          Text(
            MailText.listDate(context, _m.listedAt),
            style: CitusmailTheme.condensed(
              theme.textTheme.labelMedium?.copyWith(
                fontSize: _timeSize,
                color: unread ? unreadDate : muted,
                fontWeight: unread ? FontWeight.w600 : null,
              ),
            ),
          ),
        ],
      ],
    );
    final Widget firstLine;
    if (stacked) {
      firstLine = Row(
        children: [
          stackedStamp,
          const SizedBox(width: CitusSpace.m),
          Expanded(
            // Under the hover buttons, which lie over this line.
            child: ExcludeSemantics(
              child: Visibility(
                visible: !showActions,
                maintainState: true,
                maintainAnimation: true,
                maintainSize: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    // At least a badge's height, as the prototype has none.
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: MediaQuery.textScalerOf(context).scale(22),
                      ),
                      child: FittedBox(fit: BoxFit.scaleDown, child: marks),
                    ),
                    if (unread)
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _UnreadDot(ListColors.of(context).unreadDot),
                            const SizedBox(width: CitusSpace.s),
                            Text(
                              'Unread',
                              style: nameStyle?.copyWith(
                                color: unreadDate,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    } else {
      firstLine = Row(
        children: [
          ...sender,
          // On hover, an unseen copy of the buttons ends the sender early.
          if (showActions)
            Visibility(
              visible: false,
              maintainState: true,
              maintainAnimation: true,
              maintainSize: true,
              child: Align(
                widthFactor: 1,
                heightFactor: 0,
                child: _QuickActions(message: _m, controller: _c),
              ),
            )
          else
            marks,
        ],
      );
    }
    final small = theme.textTheme.bodyMedium?.copyWith(
      color: muted,
      height: 1.35,
    );
    // Folder and account at the end of the last line: 40% of it at most is
    // kept free for them, and they take all that the line leaves.
    final place = [?widget.folder, ?widget.account].join(' · ');
    Widget withPlace(Widget line) => switch (place) {
      '' => line,
      _ => LayoutBuilder(
        builder: (context, box) {
          const gap = 8.0;
          final whole = textSizeOf(
            context,
            place,
            DefaultTextStyle.of(context).style.merge(small),
          ).width.ceilToDouble();
          final kept = min(whole, box.maxWidth * 0.4);
          return Row(
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: max(0, box.maxWidth - gap - kept),
                ),
                child: code == null
                    ? line
                    : FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: AlignmentDirectional.centerStart,
                        child: line,
                      ),
              ),
              const SizedBox(width: gap),
              Expanded(
                child: ExcludeSemantics(
                  child: Text(
                    place,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: tinted
                        ? small?.copyWith(color: colors.onPrimaryContainer)
                        : small,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // At least a badge's height; taller with larger text.
        ExcludeSemantics(
          // Stacked, the line holds the stamp's button.
          excluding: !stacked,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 22),
            child: firstLine,
          ),
        ),
        if (stacked) ExcludeSemantics(child: Row(children: sender)),
        ExcludeSemantics(
          child: code != null && below != null
              ? below
              : Text(
                  '${MailText.subject(_m)}$filler',
                  maxLines: lineCount,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    // Ink even when read: the preview is as large, but muted.
                    color: colors.onSurface,
                    fontWeight: unread ? FontWeight.w600 : FontWeight.w400,
                    height: 1.35,
                  ),
                ),
        ),
        if (code != null)
          withPlace(
            _CodeLine(
              code: code,
              style: theme.textTheme.bodyMedium?.copyWith(height: 1.35),
              // The hover wash alone is enough to make the usual colours
              // pale.
              tinted: tinted || _hovered,
            ),
          )
        // Nothing for the last line: the row's two lines sit mid-slot.
        else if (below != null || place.isNotEmpty || preview.isNotEmpty)
          withPlace(
            ExcludeSemantics(
              child:
                  below ??
                  Text(
                    preview,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: small,
                  ),
            ),
          ),
      ],
    );
  }

  final _menu = MenuController();

  /// The menu's items are made only while it is open (rows are built
  /// often).
  bool _menuOpen = false;

  void _openMenu(Offset at) {
    final box = context.findRenderObject()! as RenderBox;
    setState(() => _menuOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _menu.open(position: box.globalToLocal(at));
    });
  }

  /// At the row's lower edge, so the row and its ring stay in sight.
  void _openMenuByKey() {
    final box = context.findRenderObject()! as RenderBox;
    final height = box.size.height;
    _openMenu(box.localToGlobal(Offset(height, height)));
  }

  List<Widget> _menuItems() {
    CitusMenuItem item(String label, VoidCallback action, [IconData? icon]) =>
        CitusMenuItem(icon: icon, onSelected: action, child: Text(label));
    return [
      item('Open', () => _c.open(_m), AppIcons.openMessage),
      item('Peek', _peek, AppIcons.peek),
      const CitusMenuSeparator(),
      if (_canArchive)
        item('Archive', () => _c.archive([_m]), AppIcons.archive),
      if (!_c.deletesForever(_m))
        item('Move to Trash', () => _c.delete([_m]), AppIcons.delete),
      if (_c.snoozedUntil(_m) != null) ...[
        item('Unsnooze', () => _c.unsnooze([_m]), AppIcons.unsnooze),
        item(
          'Change snooze time…',
          () => SnoozeSheet.show(context, _c, [_m]),
          AppIcons.snooze,
        ),
      ] else if (_c.canSnooze(_m))
        item(
          'Snooze…',
          () => SnoozeSheet.show(context, _c, [_m]),
          AppIcons.snooze,
        ),
      item(
        'Move to folder…',
        () => MoveDialog.show(context, _c, [_m]),
        AppIcons.move,
      ),
      const CitusMenuSeparator(),
      item(
        _m.flags.flagged ? 'Unpin' : 'Pin',
        () => _c.togglePin([_m]),
        _m.flags.flagged ? AppIcons.pinOff : AppIcons.pins,
      ),
      item(
        _m.flags.seen ? 'Mark as unread' : 'Mark as read',
        () => _c.toggleRead([_m]),
        _m.flags.seen ? AppIcons.markUnread : AppIcons.markRead,
      ),
      const CitusMenuSeparator(),
      item('Select', _toggleSelected, AppIcons.selectAll),
    ];
  }
}

final class _UnreadDot extends StatelessWidget {
  const _UnreadDot(this.color);

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 7,
    height: 7,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

/// Space on a row: a peek.
final class _PeekIntent extends Intent {
  const _PeekIntent();
}

/// Copies a verification code, and says so.
abstract final class CopyCode {
  static Future<void> copy(BuildContext context, String code) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    // Marked sensitive, as from a notification: Android 13+ then keeps it
    // out of its clipboard preview.
    await BackgroundClipboard.copy(
      code,
      label: 'Verification code',
      sensitive: true,
    );
    messenger?.showNotice('Copied $code');
  }
}

/// A verification code in place of the preview, so it can be read (and
/// copied with a tap) without opening the message. Exactly one text line
/// high, like the preview it replaces.
final class _CodeLine extends StatelessWidget {
  const _CodeLine({
    required this.code,
    required this.style,
    required this.tinted,
  });

  final String code;
  final TextStyle? style;

  /// The row behind it has a colour: the text is darker (lighter in dark).
  final bool tinted;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final label = tinted ? colors.onPrimaryContainer : colors.onSurfaceVariant;
    final accent = tinted ? colors.onPrimaryContainer : colors.primary;
    final size = style?.fontSize ?? 12;
    // At least one preview line; taller with larger text.
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: size * (style?.height ?? 1.35)),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Tooltip(
          message: 'Copy code',
          child: InkWell(
            key: ValueKey('copy-code-$code'),
            borderRadius: BorderRadius.circular(CitusTokens.radiusMark),
            onTap: () => CopyCode.copy(context, code),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Code ', style: style?.copyWith(color: label)),
                Text(
                  code,
                  style: style?.copyWith(
                    color: accent,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.2,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 4),
                Icon(AppIcons.copy, size: size, color: accent),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Archive, delete, pin and read buttons shown while hovering a row.
final class _QuickActions extends StatelessWidget {
  const _QuickActions({required this.message, required this.controller});

  final StoredMessage message;
  final MailController controller;

  @override
  Widget build(BuildContext context) {
    final archive = controller.archiveFor(message);
    final withKey = controller.services.settings.withKey;
    Widget button(String tip, IconData icon, VoidCallback onPressed) =>
        CitusButton.icon(
          tooltip: tip,
          icon: icon,
          size: CitusSize.sm,
          compact: true,
          onPressed: onPressed,
        );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (archive != null && archive.id != message.mailboxId)
          button(
            withKey('Archive', 'E'),
            AppIcons.archive,
            () => controller.archive([message]),
          ),
        if (!controller.deletesForever(message))
          button(
            withKey('Move to Trash', '#'),
            AppIcons.delete,
            () => controller.delete([message]),
          ),
        if (controller.snoozedUntil(message) != null)
          button(
            'Unsnooze',
            AppIcons.unsnooze,
            () => controller.unsnooze([message]),
          )
        else if (controller.canSnooze(message))
          button(
            withKey('Snooze', 'B'),
            AppIcons.snooze,
            () => SnoozeSheet.show(context, controller, [message]),
          ),
        button(
          withKey(message.flags.flagged ? 'Unpin' : 'Pin', 'S'),
          message.flags.flagged ? AppIcons.pinOn : AppIcons.pinOff,
          () => controller.togglePin([message]),
        ),
        button(
          withKey(message.flags.seen ? 'Mark as unread' : 'Mark as read', 'U'),
          message.flags.seen ? AppIcons.markUnread : AppIcons.markRead,
          () => controller.toggleRead([message]),
        ),
      ],
    );
  }
}

final class _SwipeBackground extends StatelessWidget {
  const _SwipeBackground({
    required this.alignment,
    required this.color,
    required this.onColor,
    required this.icon,
    required this.label,
  });

  final Alignment alignment;
  final Color color;
  final Color onColor;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    color: color,
    alignment: alignment,
    padding: const EdgeInsets.symmetric(horizontal: 24),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: onColor),
        const SizedBox(width: 8),
        Text(
          label,
          style: TextStyle(color: onColor, fontWeight: FontWeight.w600),
        ),
      ],
    ),
  );
}
