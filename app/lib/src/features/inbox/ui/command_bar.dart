// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../../../core/state/validation.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/ui/ui_tokens.dart';
import '../state/commands.dart';
import '../state/mail_controller.dart';
import 'command_catalog.dart';
import 'command_rows.dart';

/// Ctrl+K (Cmd+K on a Mac): one box that finds emails, folders, settings
/// and actions. On wide windows only; phones have their own ways.
abstract final class CommandBar {
  /// Narrower than this, the command bar doesn't open.
  static const minWidth = 720.0;

  static bool get _mac => defaultTargetPlatform == TargetPlatform.macOS;

  /// The keys, as shown.
  static String get keys => _mac ? 'Cmd+K' : 'Ctrl+K';

  /// Whether [event] is Ctrl+K (Cmd+K on a Mac).
  static bool isShortcut(KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.keyK) {
      return false;
    }
    final k = HardwareKeyboard.instance;
    if (k.isAltPressed || k.isShiftPressed) return false;
    return _mac
        ? k.isMetaPressed && !k.isControlPressed
        : k.isControlPressed && !k.isMetaPressed;
  }

  /// Whether the window is wide enough for it.
  static bool fits(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= minWidth;

  static final _addAccount = Expando<VoidCallback>('add account');

  /// What "Add account" does for [controller]'s mail screen.
  static void register(MailController controller, {VoidCallback? addAccount}) {
    _addAccount[controller] = addAccount;
  }

  /// Opens the command bar over [context]'s navigator. [explain]: say
  /// why when the window is too narrow (for a button, not for the keys).
  static Future<void> show(
    BuildContext context,
    MailController controller, {
    bool explain = false,
  }) async {
    if (!fits(context)) {
      if (explain) {
        controller.onNotice?.call('The command bar needs a wider window.');
      }
      return;
    }
    final host = Navigator.of(context).context;
    final catalog = CommandCatalog(
      host,
      controller,
      onAddAccount: _addAccount[controller],
    );
    final history = controller.commandHistory;
    final chosen = await showDialog<Command>(
      context: host,
      builder: (_) => CommandBarDialog(catalog: catalog, history: history),
    );
    if (chosen == null) return;
    if (chosen.remember) history.used(chosen.id);
    chosen.run();
  }
}

/// The command bar itself: a field, and the results under it. The field
/// keeps the keyboard; the arrows move through the results.
final class CommandBarDialog extends StatefulWidget {
  const CommandBarDialog({
    super.key,
    required this.catalog,
    required this.history,
  });

  final CommandCatalog catalog;
  final CommandHistory history;

  static const width = 640.0;

  /// The pause in typing before emails are searched.
  static const debounce = Duration(milliseconds: 150);

  @override
  State<CommandBarDialog> createState() => _CommandBarDialogState();
}

final class _CommandBarDialogState extends State<CommandBarDialog> {
  final _text = TextEditingController();
  final _field = FocusNode(debugLabel: 'command bar');
  final _scroll = ScrollController();
  late CommandResults _results;
  late List<CommandId> _recent;
  int _index = 0;
  final _rowKeys = <CommandId, GlobalKey>{};
  Timer? _debounce;

  /// An email search is running; one at a time.
  bool _searching = false;

  /// Text typed while one ran: searched next, the newest only.
  String? _queued;

  @override
  void initState() {
    super.initState();
    _recent = widget.history.ids;
    _results = CommandResults.of(widget.catalog, '', recent: _recent);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _text.dispose();
    _field.dispose();
    _scroll.dispose();
    super.dispose();
  }

  List<Command> get _rows => _results.rows;

  /// Commands and folders at once; emails once typing pauses, so they
  /// are never for older text.
  void _changed(String text) {
    _debounce?.cancel();
    setState(() {
      _results = CommandResults.of(widget.catalog, text, recent: _recent);
      _index = 0;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _debounce = Timer(CommandBarDialog.debounce, () => _searchEmails(text));
  }

  Future<void> _searchEmails(String text) async {
    if (_searching) {
      _queued = text;
      return;
    }
    _searching = true;
    try {
      var next = text;
      var found = await widget.catalog.findEmails(next);
      for (var newer = _queued; newer != null; newer = _queued) {
        _queued = null;
        next = newer;
        found = await widget.catalog.findEmails(next);
      }
      // Typed on since: the newer text's own search comes.
      if (!mounted || next != _text.text) return;
      setState(() {
        _results = CommandResults.of(
          widget.catalog,
          next,
          recent: _recent,
          emails: found,
        );
        _index = _index.clamp(0, _rows.isEmpty ? 0 : _rows.length - 1);
      });
    } on Object catch (e) {
      // The other results stay; the search row still searches all mail.
      debugPrint('command bar email search: ${e.runtimeType}');
    } finally {
      _searching = false;
    }
  }

  void _run([Command? command]) {
    final rows = _rows;
    if (command == null && rows.isEmpty) return;
    Navigator.of(context)
        .pop(command ?? rows[_index.clamp(0, rows.length - 1)]);
  }

  /// Moves the highlight to row [index] and tells screen readers.
  void _highlight(int index, {bool announce = true}) {
    final rows = _rows;
    if (rows.isEmpty) return;
    final i = index.clamp(0, rows.length - 1);
    final up = i < _index;
    setState(() => _index = i);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _rowKeys[rows[i].id]?.currentContext;
      if (row != null && row.mounted) {
        Scrollable.ensureVisible(
          row,
          alignmentPolicy: up
              ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
              : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
      }
    });
    if (announce) {
      unawaited(
        SemanticsService.sendAnnouncement(
          View.of(context),
          _label(rows[i]),
          Directionality.of(context),
        ),
      );
    }
  }

  /// The first row of the next group (or, [back], of the one before).
  void _nextGroup({bool back = false}) {
    final starts = <int>[];
    var at = 0;
    for (final (_, list) in _results.groups) {
      if (list.isEmpty) continue;
      starts.add(at);
      at += list.length;
    }
    if (starts.isEmpty) return;
    final current = starts.lastIndexWhere((s) => s <= _index);
    final next = back
        ? (_index > starts[current] ? current : current - 1)
        : current + 1;
    _highlight(starts[next % starts.length]);
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (CommandBar.isShortcut(event)) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    final shift = HardwareKeyboard.instance.isShiftPressed;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        _highlight(_index + 1);
      case LogicalKeyboardKey.arrowUp:
        _highlight(_index - 1);
      case LogicalKeyboardKey.pageDown:
        _highlight(_index + 5);
      case LogicalKeyboardKey.pageUp:
        _highlight(_index - 5);
      case LogicalKeyboardKey.tab:
        _nextGroup(back: shift);
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        if (event is KeyDownEvent) _run();
      case LogicalKeyboardKey.escape:
        Navigator.of(context).pop();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// What a screen reader says for [c]: its name, group and shortcut.
  String _label(Command c) {
    final group = [
      for (final (group, list) in _results.groups)
        if (list.contains(c)) group,
    ].firstOrNull;
    return [
      c.title,
      ?c.subtitle,
      (group ?? c.group).title,
      if (c.shortcut case final key?) 'shortcut $key',
    ].join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final size = MediaQuery.sizeOf(context);
    final rows = _rows;
    var row = 0;
    return Dialog(
      alignment: Alignment.topCenter,
      insetPadding: EdgeInsets.fromLTRB(
        CitusSpace.l,
        (size.height * 0.12).clamp(CitusSpace.l, 96),
        CitusSpace.l,
        CitusSpace.xl,
      ),
      backgroundColor: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(CitusTokens.radiusCard),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: CommandBarDialog.width,
          maxHeight: 560,
        ),
        child: SizedBox(
          width: CommandBarDialog.width,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: _onKey,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    CitusSpace.l,
                    CitusSpace.xs,
                    CitusSpace.m,
                    CitusSpace.xs,
                  ),
                  child: Row(
                    children: [
                      Icon(AppIcons.search, color: colors.onSurfaceVariant),
                      const SizedBox(width: CitusSpace.m),
                      Expanded(
                        child: Semantics(
                          label: 'Command bar',
                          child: TextField(
                            controller: _text,
                            focusNode: _field,
                            autofocus: true,
                            onChanged: _changed,
                            inputFormatters: [
                              LengthLimitingTextInputFormatter(
                                SearchText.defaultMaxLength,
                              ),
                            ],
                            style: theme.textTheme.titleMedium,
                            textInputAction: TextInputAction.go,
                            decoration: CitusmailTheme.bareField(
                              hintText:
                                  'Find emails, folders, settings and actions',
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: CitusSpace.s),
                      const ExcludeSemantics(child: CommandKey('Esc')),
                    ],
                  ),
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: SingleChildScrollView(
                  controller: _scroll,
                  padding: const EdgeInsets.symmetric(vertical: CitusSpace.xs),
                  child: Semantics(
                    container: true,
                    role: SemanticsRole.list,
                    label: rows.isEmpty
                        ? 'No results'
                        : '${rows.length} results',
                    explicitChildNodes: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (group, list) in _results.groups)
                          if (list.isNotEmpty) ...[
                            CommandHeading(group.title),
                            for (final c in list)
                              CommandRow(
                                key: _rowKeys.putIfAbsent(
                                  c.id,
                                  () => GlobalKey(debugLabel: c.id.id),
                                ),
                                command: c,
                                label: _label(c),
                                highlighted: row++ == _index,
                                onHover: () => _highlight(
                                  rows.indexOf(c),
                                  announce: false,
                                ),
                                onTap: () => _run(c),
                              ),
                          ],
                      ],
                    ),
                  ),
                ),
              ),
              const Divider(height: 1),
              const ExcludeSemantics(child: CommandHints()),
            ],
          ),
        ),
      ),
    );
  }
}
