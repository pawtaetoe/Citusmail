// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/widgets/ui/ui.dart';
import '../../inbox/state/mail_controller.dart';
import '../../inbox/ui/command_bar.dart';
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
final class MailKeyboardShortcuts extends StatelessWidget {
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
    const _Shortcut('X', 'Select the open message'),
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
    return _mac ? meta && !ctrl : ctrl && !meta;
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
    if (_isUndo(event)) {
      final undo = controller.undoNotice;
      if (undo == null) return KeyEventResult.ignored;
      undo();
      return KeyEventResult.handled;
    }
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isMetaPressed || keys.isAltPressed) {
      return KeyEventResult.ignored;
    }
    // Caps Lock gives 'E' for e: the letters match either way (Shift+E
    // stays free).
    final character = keys.isShiftPressed
        ? event.character
        : event.character?.toLowerCase();
    final c = controller;
    final targets = c.targets;
    final reader = c.reader.value;
    final handled = switch ((event.logicalKey, character)) {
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
      (LogicalKeyboardKey.delete, _) => _delete,
      (_, 'j') => () => c.openNext(),
      (_, 'k') => () => c.openNext(previous: true),
      (_, 'e') => () => c.archive(targets),
      (_, '#') => _delete,
      (_, 's') => () => c.togglePin(targets),
      (_, 'u') => () => c.toggleRead(targets),
      (_, 'v') => () => MoveDialog.show(context, c, targets),
      (_, 'b') when targets.isNotEmpty => () => SnoozeSheet.show(
        context,
        c,
        targets,
      ),
      (_, 'x') => () {
        final open = c.selected;
        if (open != null) c.toggleSelected(open);
      },
      (_, 'r') when reader is ReaderReady => () => c.reply(reader),
      (_, 'a') when reader is ReaderReady => () => c.replyAll(reader),
      (_, 'f') when reader is ReaderReady => () => c.forward(reader),
      (_, 'c') => c.compose,
      (_, '/') => searchFocus.requestFocus,
      (_, '?') => () => showShortcuts(context, controller: c),
      _ => null,
    };
    if (handled == null) return KeyEventResult.ignored;
    // A held key repeats only moving: a held E must not archive message
    // after message (each one opens, and so is read, as the last goes).
    if (event is KeyRepeatEvent && character != 'j' && character != 'k') {
      return KeyEventResult.handled;
    }
    handled();
    return KeyEventResult.handled;
  }

  /// Delete by keyboard never deletes for good (that needs the button and
  /// a confirmation): it says so instead.
  void _delete() {
    final messages = controller.targets;
    if (messages.isEmpty) return;
    if (messages.any(controller.deletesForever)) {
      controller.explainDeleteForever(messages);
    } else {
      controller.delete(messages);
    }
  }

  /// With [controller], on a wide window: the command bar too.
  static Future<void> showShortcuts(
    BuildContext context, {
    MailController? controller,
  }) => showDialog<void>(
    context: context,
    builder: (dialog) => CitusDialog(
      title: const Text('Keyboard shortcuts'),
      width: 380,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final s in [
            ...shortcuts,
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

  @override
  Widget build(BuildContext context) {
    CommandBar.register(controller, addAccount: onAddAccount);
    return Focus(
      focusNode: focusNode,
      autofocus: true,
      onKeyEvent: (_, event) => _onKey(context, event),
      child: child,
    );
  }
}
