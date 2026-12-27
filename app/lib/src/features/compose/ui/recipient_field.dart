// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:mail_protocol/mail_protocol.dart';

import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/ui/ui.dart';
import '../state/compose_controller.dart';

/// "To", "Cc" or "Bcc": addresses as chips, typed text turned into
/// addresses on comma, Enter or leaving the field, with suggestions from
/// people the user has written to. While suggestions show, the arrow keys
/// move through them, Enter picks the highlighted one and Esc hides them.
final class RecipientField extends StatefulWidget {
  const RecipientField({
    super.key,
    required this.label,
    required this.list,
    required this.suggest,
    this.trailing,
    this.autofocus = false,
  });

  /// How long typing pauses before suggestions are looked up.
  static const pause = Duration(milliseconds: 150);

  final String label;
  final RecipientList list;
  final List<MailAddress> Function(String text) suggest;
  final Widget? trailing;
  final bool autofocus;

  @override
  State<RecipientField> createState() => _RecipientFieldState();
}

final class _RecipientFieldState extends State<RecipientField> {
  final _text = TextEditingController();
  final _focus = FocusNode();

  /// Set when the last Enter picked a suggestion.
  bool _picked = false;

  ModalRoute<Object?>? _route;

  @override
  void initState() {
    super.initState();
    _text.text = widget.list.pending;
    widget.list.addListener(_dropCommitted);
    _focus.addListener(() {
      // A window closing takes focus after its recipients are gone.
      if (!_focus.hasFocus && (_route?.isActive ?? true)) _commit();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void dispose() {
    widget.list.removeListener(_dropCommitted);
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  // Text the list took as addresses elsewhere (Send) is now a chip: left
  // here it would not be sent, or bring back a removed address.
  void _dropCommitted() {
    if (widget.list.pending.isEmpty && widget.list.invalid == null) {
      _text.clear();
    }
  }

  void _commit() {
    widget.list.pending = _text.text;
    if (widget.list.commit()) _text.clear();
  }

  /// Suggestions once typing pauses: nothing is looked up for the
  /// letters typed in between. Addresses already added are left out.
  Future<Iterable<MailAddress>> _options(TextEditingValue value) async {
    final text = value.text;
    if (text.trim().length < 2) return const [];
    await Future<void>.delayed(RecipientField.pause);
    if (!mounted || _text.text != text) return const [];
    final added = {
      for (final a in widget.list.addresses) a.address.toLowerCase(),
    };
    return widget
        .suggest(text)
        .where((a) => !added.contains(a.address.toLowerCase()));
  }

  void _pick(MailAddress address) {
    _picked = true;
    widget.list
      ..pending = ''
      ..add(address);
    _text.clear();
  }

  /// Enter: the highlighted suggestion while the list shows, otherwise
  /// what is typed.
  void _submit(VoidCallback pickHighlighted) {
    _picked = false;
    pickHighlighted();
    if (!_picked) _commit();
  }

  void _onChanged(String value) {
    if (value.contains(RegExp(r'[,;]\s*$'))) {
      widget.list.pending = value.replaceAll(RegExp(r'[,;]\s*$'), '');
      if (widget.list.commit()) _text.clear();
    } else {
      widget.list.pending = value;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = CitusTokens.of(context);
    final line = ComposeFieldRow.lineHeight(tokens);
    return ListenableBuilder(
      listenable: widget.list,
      builder: (context, _) => ComposeFieldRow(
        label: widget.label,
        trailing: widget.trailing,
        child: Wrap(
          spacing: 6,
          crossAxisAlignment: WrapCrossAlignment.start,
          children: [
            for (final address in widget.list.addresses)
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: line),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Align(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: CitusChip(
                      // Always with the address: a name alone can mislead.
                      label: Text(address.named(address.displayName?.trim())),
                      wrapLabel: true,
                      tooltip: address.address,
                      deleteTooltip: 'Remove ${address.address}',
                      onDeleted: () => widget.list.remove(address),
                    ),
                  ),
                ),
              ),
            ConstrainedBox(
              // Keeps its focus as chips come and go before it.
              key: const ValueKey('recipient-input'),
              constraints: const BoxConstraints(minWidth: 160, maxWidth: 520),
              child: RawAutocomplete<MailAddress>(
                textEditingController: _text,
                focusNode: _focus,
                optionsBuilder: _options,
                displayStringForOption: (a) => a.address,
                onSelected: _pick,
                // As wide as what is typed (at least 160): it stays on the
                // chips' line while there is room.
                fieldViewBuilder: (context, controller, focus, onSubmit) =>
                    IntrinsicWidth(
                      child: CitusFocusRing(
                        always: true,
                        child: Semantics(
                          label: widget.label,
                          child: TextField(
                            controller: controller,
                            focusNode: focus,
                            autofocus: widget.autofocus,
                            keyboardType: TextInputType.emailAddress,
                            autocorrect: false,
                            enableSuggestions: false,
                            onChanged: _onChanged,
                            onSubmitted: (_) => _submit(onSubmit),
                            style: ComposeFieldRow.textStyle(theme),
                            decoration: ComposeFieldRow.fieldDecoration(
                              tokens,
                              errorText: widget.list.invalid == null
                                  ? null
                                  : widget.list.problem ??
                                        'Not an email address',
                            ),
                          ),
                        ),
                      ),
                    ),
                optionsViewBuilder: (context, onSelected, options) => Align(
                  alignment: Alignment.topLeft,
                  child: CitusPopover(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: 420,
                        maxHeight: 260,
                      ),
                      child: ListView.builder(
                        shrinkWrap: true,
                        padding: EdgeInsets.zero,
                        itemCount: options.length,
                        itemBuilder: (context, i) => _Suggestion(
                          address: options.elementAt(i),
                          highlighted:
                              AutocompleteHighlightedOption.of(context) == i,
                          onTap: onSelected,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A suggested address; the one the arrow keys highlight is filled and
/// scrolled into view.
final class _Suggestion extends StatelessWidget {
  const _Suggestion({
    required this.address,
    required this.highlighted,
    required this.onTap,
  });

  final MailAddress address;
  final bool highlighted;
  final ValueChanged<MailAddress> onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (highlighted) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) {
          unawaited(Scrollable.ensureVisible(context, alignment: 0.5));
        }
      });
    }
    return ListTile(
      dense: true,
      selected: highlighted,
      selectedTileColor: colors.primaryContainer,
      selectedColor: colors.onPrimaryContainer,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(CitusTokens.radiusItem)),
      ),
      hoverColor: CitusTokens.of(context).hover,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      title: Text(address.displayName ?? address.address),
      subtitle: address.displayName == null ? null : Text(address.address),
      onTap: () => onTap(address),
    );
  }
}

/// A line of the compose header ("From", "To", "Cc", "Bcc"): a muted
/// label in a column of its own, then the field, so every line starts
/// its field on the same left edge and is as tall as the others.
final class ComposeFieldRow extends StatelessWidget {
  const ComposeFieldRow({
    super.key,
    required this.label,
    required this.child,
    this.trailing,
  });

  final String label;
  final Widget child;
  final Widget? trailing;

  // The label column: at least this, more when large text needs it.
  static const _minLabelWidth = 56.0;

  static double _labelWidth(BuildContext context, TextStyle? style) {
    var widest = _minLabelWidth;
    for (final label in const ['From', 'To', 'Cc', 'Bcc']) {
      final painter = TextPainter(
        text: TextSpan(text: label, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      widest = math.max(widest, painter.width + CitusSpace.s);
      painter.dispose();
    }
    return widest;
  }

  /// The height of a line of the header (and of each line of chips):
  /// a control's, plus a little air.
  static double lineHeight(CitusTokens tokens) => tokens.height() + 4;

  /// The text typed into a header field.
  static TextStyle? textStyle(ThemeData theme) => theme.textTheme.bodyMedium;

  /// A header field: no box, as tall as a [lineHeight].
  static InputDecoration fieldDecoration(
    CitusTokens tokens, {
    String? hintText,
    String? errorText,
  }) => InputDecoration(
    hintText: hintText,
    errorText: errorText,
    errorMaxLines: 3,
    isDense: true,
    filled: false,
    // 14 x 1.45 of text, the rest padding.
    contentPadding: EdgeInsets.symmetric(
      vertical: (lineHeight(tokens) - 20.3) / 2,
    ),
    border: InputBorder.none,
    enabledBorder: InputBorder.none,
    focusedBorder: InputBorder.none,
    errorBorder: InputBorder.none,
    focusedErrorBorder: InputBorder.none,
  );

  @override
  Widget build(BuildContext context) {
    final tokens = CitusTokens.of(context);
    final line = lineHeight(tokens);
    final style = Theme.of(context).textTheme.bodyMedium
        ?.copyWith(color: tokens.mutedForeground);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: CitusSpace.l,
        vertical: CitusSpace.xs,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: _labelWidth(context, style),
            height: line,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(label, style: style),
            ),
          ),
          Expanded(
            // Beside a short line; below once the addresses need the width.
            child: trailing == null
                ? child
                : Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    children: [
                      child,
                      SizedBox(
                        height: line,
                        child: Align(widthFactor: 1, child: trailing),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
