// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mail_store/mail_store.dart';

import '../../../core/widgets/ui/ui.dart';
import '../../inbox/state/mail_controller.dart';
import '../../inbox/ui/command_bar.dart';
import '../../inbox/ui/row_focus.dart';
import '../../organise/ui/move_dialog.dart';
import '../../organise/ui/snooze_sheet.dart';

/// One shortcut, for the keys and for the help sheet.
final class _Shortcut {
  const _Shortcut(this.keys, this.description);

  final String keys;
  final String description;
}

/// Mail keyboard shortcuts (the common Gmail-style keys). They never fire
/// while typing in a text field or in an open menu; `?` shows them all.
///
/// They act on the selection, else the row with the focus ring, else the
/// open message ([RowFocus]).
final class MailKeyboardShortcuts extends StatefulWidget {
  const MailKeyboardShortcuts({
    super.key,
    required this.controller,
    required this.searchFocus,
    required this.focusNode,
    required this.child,
    this.onAddAccount,
  });

  final MailController controller;
  final FocusNode searchFocus;
  final FocusNode focusNode;
  final Widget child;

  /// "Add account" in the command bar.
  final VoidCallback? onAddAccount;

  static final shortcuts = [
    const _Shortcut('J / K', 'Next / previous message'),
    const _Shortcut('Enter', 'Open the message in focus, or the first'),
    const _Shortcut('Space', 'Peek at the message in focus (it stays unread)'),
    const _Shortcut('Esc', 'Close the message, or cancel the selection'),
    const _Shortcut('E', 'Archive'),
    const _Shortcut('# or Delete', 'Move to Trash'),
    _Shortcut('Z or ${_mac ? 'Cmd' : 'Ctrl'}+Z', 'Undo, while Undo shows'),
    const _Shortcut('V', 'Move to folder'),
    const _Shortcut('B', 'Snooze, or change the snooze time'),
    const _Shortcut('S', 'Pin or unpin'),
    const _Shortcut('U', 'Mark as read or unread'),
    const _Shortcut('X', 'Select the message in focus, or the open one'),
    const _Shortcut('Menu or Shift+F10', 'Menu of the message in focus'),
    const _Shortcut('R / A / F', 'Reply / Reply all / Forward'),
    const _Shortcut('C', 'New message'),
    _Shortcut(
      '${_mac ? 'Cmd' : 'Ctrl'}+Enter',
      'Send, while writing a message',
    ),
    const _Shortcut('Esc', 'Close the message being written (keeps the draft)'),
    const _Shortcut('/', 'Search'),
    const _Shortcut('?', 'These shortcuts'),
  ];

  static bool get _mac => defaultTargetPlatform == TargetPlatform.macOS;

  @override
  State<MailKeyboardShortcuts> createState() => _MailKeyboardShortcutsState();
}

final class _MailKeyboardShortcutsState extends State<MailKeyboardShortcuts> {
  late final _rows = RowFocus(widget.controller, widget.focusNode);

  MailController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _rows.follow();
  }

  @override
  void dispose() {
    _stopWaiting();
    _rows.dispose();
    super.dispose();
  }

  /// Z, or Ctrl+Z (Cmd+Z on a Mac); not Shift, which is Redo elsewhere.
  static bool _isUndo(KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.keyZ) {
      return false;
    }
    final k = HardwareKeyboard.instance;
    if (k.isAltPressed || k.isShiftPressed) return false;
    final ctrl = k.isControlPressed;
    final meta = k.isMetaPressed;
    if (!ctrl && !meta) return true;
    return MailKeyboardShortcuts._mac ? meta && !ctrl : ctrl && !meta;
  }

  /// Whether a text field has the keyboard (then keys are text).
  static bool _typing() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return false;
    return context.widget is EditableText ||
        context.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  KeyEventResult _onKey(BuildContext context, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (CitusMenu.hasKeyboard) return KeyEventResult.ignored;
    // Ctrl+K (Cmd+K): the command bar, also from a text field.
    if (CommandBar.isShortcut(event) && CommandBar.fits(context)) {
      unawaited(CommandBar.show(context, controller));
      return KeyEventResult.handled;
    }
    if (_typing()) return KeyEventResult.ignored;
    // While a reply waits for its message, typing early must not act.
    if (_waiting != null) {
      final cancel = event.logicalKey == LogicalKeyboardKey.escape;
      if (!cancel && event.character != null || _isDelete(event)) {
        return KeyEventResult.handled;
      }
      if (cancel) _stopWaiting();
    }
    final keys = HardwareKeyboard.instance;
    final singleKeys = controller.services.settings.singleKeyShortcuts;
    if (_isUndo(event) &&
        (singleKeys || keys.isControlPressed || keys.isMetaPressed)) {
      final undo = controller.undoNotice;
      if (undo == null) return KeyEventResult.ignored;
      undo();
      return KeyEventResult.handled;
    }
    if (keys.isControlPressed || keys.isMetaPressed || keys.isAltPressed) {
      return KeyEventResult.ignored;
    }
    // Caps Lock gives 'E' for e: the letters match either way (Shift+E
    // stays free). Turned off, no letter or symbol matches.
    final character = !singleKeys
        ? null
        : keys.isShiftPressed
        ? event.character
        : event.character?.toLowerCase();
    final c = controller;
    final menu =
        event.logicalKey == LogicalKeyboardKey.contextMenu ||
        event.logicalKey == LogicalKeyboardKey.f10 && keys.isShiftPressed;
    // The selection comes first, for the keys that act on many.
    final forMany = _isDelete(event) || '#esuvb'.has(character);
    var targets = c.targets;
    if (menu || 'xraf'.has(character) || forMany && !c.selecting) {
      if (event is KeyRepeatEvent) return KeyEventResult.handled;
      final aim = _rows.aim();
      if (!aim.clear) return KeyEventResult.handled;
      targets = [?aim.message];
    }
    final one = targets.firstOrNull;
    final handled = switch ((event.logicalKey, character)) {
      _ when menu => () => _rows.openMenu(one),
      (LogicalKeyboardKey.escape, _) => () {
        if (c.selecting) {
          c.clearSelection();
        } else {
          c.closeMessage();
        }
      },
      (LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter, _)
          when c.selected == null =>
        () => c.openNext(),
      (LogicalKeyboardKey.delete, _) || (_, '#') => () => _delete(targets),
      (_, 'j' || 'k') => () {
        c.openNext(previous: character == 'k');
        _rows.followOpen();
      },
      (_, 'e') => () => c.archive(targets),
      (_, 's') => () => c.togglePin(targets),
      (_, 'u') => () => c.toggleRead(targets),
      (_, 'v') => () => MoveDialog.show(context, c, targets),
      (_, 'b') when targets.isNotEmpty => () => SnoozeSheet.show(
        context,
        c,
        targets,
      ),
      (_, 'x') when one != null => () => c.toggleSelected(one),
      (_, 'r') when one != null => () => _answer(one, c.reply),
      (_, 'a') when one != null => () => _answer(one, c.replyAll),
      (_, 'f') when one != null => () => _answer(one, c.forward),
      (_, 'c') => c.compose,
      (_, '/') => widget.searchFocus.requestFocus,
      (_, '?') => () => ShortcutsHelp.show(context, controller: c),
      _ => null,
    };
    if (handled == null) return KeyEventResult.ignored;
    // A held key repeats only moving: a held E must not archive message
    // after message (each one opens, and so is read, as the last goes).
    if (event is KeyRepeatEvent && character != 'j' && character != 'k') {
      return KeyEventResult.handled;
    }
    _rows.acting();
    handled();
    return KeyEventResult.handled;
  }

  static bool _isDelete(KeyEvent event) =>
      event.logicalKey == LogicalKeyboardKey.delete;

  /// Delete by keyboard never deletes for good (that needs the button and
  /// a confirmation): it says so instead.
  void _delete(List<StoredMessage> messages) {
    if (messages.isEmpty) return;
    if (messages.any(controller.deletesForever)) {
      controller.explainDeleteForever(
        messages,
        toOpen:
            !controller.selecting &&
            messages.single.id != controller.selected?.id,
      );
    } else {
      controller.delete(messages);
    }
  }

  /// The reader's listener while a reply waits for its message.
  VoidCallback? _waiting;

  void _stopWaiting() {
    if (_waiting case final waiting?) {
      controller.reader.removeListener(waiting);
      _waiting = null;
    }
  }

  /// Answers [message] with [write], opening it first when it isn't open.
  /// Nothing is written if something else is open or in focus by then.
  void _answer(StoredMessage message, void Function(ReaderReady) write) {
    final reader = controller.reader;
    if (controller.selected?.id != message.id) controller.open(message);
    void check() {
      final now = reader.value;
      final same = now.message?.id == message.id;
      if (same && now is ReaderLoading) return;
      _stopWaiting();
      if (same && now is ReaderReady && widget.focusNode.hasFocus) {
        if (!_typing()) write(now);
      }
    }

    reader.addListener(_waiting = check);
    check();
  }

  @override
  Widget build(BuildContext context) {
    CommandBar.register(controller, addAccount: widget.onAddAccount);
    return Focus(
      focusNode: widget.focusNode,
      autofocus: true,
      onKeyEvent: (_, event) => _onKey(context, event),
      child: widget.child,
    );
  }
}

extension on String {
  /// Whether [character] is one of these.
  bool has(String? character) =>
      character != null && character.isNotEmpty && contains(character);
}

/// The list of shortcuts, opened with `?`.
abstract final class ShortcutsHelp {
  /// With [controller], on a wide window: the command bar too.
  static Future<void> show(
    BuildContext context, {
    MailController? controller,
    bool singleKeys = true,
  }) => showDialog<void>(
    context: context,
    builder: (dialog) => CitusDialog(
      title: const Text('Keyboard shortcuts'),
      width: 380,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!singleKeys)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(
                'Single letters and symbols are turned off in Settings, '
                'under Single-key shortcuts.',
              ),
            ),
          for (final s in [
            ...MailKeyboardShortcuts.shortcuts,
            if (controller != null && CommandBar.fits(context))
              _Shortcut(
                CommandBar.keys,
                'Command bar: emails, folders, settings, actions',
              ),
          ])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  SizedBox(
                    width: 110,
                    child: Text(
                      s.keys,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Expanded(child: Text(s.description)),
                ],
              ),
            ),
        ],
      ),
      actions: [
        if (controller != null && CommandBar.fits(context))
          CitusButton(
            variant: CitusButtonVariant.outline,
            onPressed: () {
              Navigator.pop(dialog);
              unawaited(CommandBar.show(context, controller));
            },
            child: const Text('Open the command bar'),
          ),
        CitusButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('Done'),
        ),
      ],
    ),
  );
}
