// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:math' show max;

import 'package:flutter/material.dart';

import '../theme/spacing.dart';
import 'ui/ui.dart';

/// A row that stacks where large text leaves its [body] too little width:
/// [leading] and [trailing] on the first line, [body] under them.
final class StackingRow extends StatelessWidget {
  const StackingRow({
    super.key,
    this.leading,
    required this.body,
    this.trailing,
    this.gap = CitusSpace.l,
    this.trailingGap = CitusSpace.l,
    this.stackedInset = 0,
    this.stackedEnd = 0,
  });

  final Widget? leading;
  final Widget body;
  final Widget? trailing;

  /// Between [leading] and [body].
  final double gap;

  /// Between [body] and [trailing].
  final double trailingGap;

  /// Above and below a stacked row.
  final double stackedInset;

  /// After a stacked [body], where the row's own padding is a button's.
  final double stackedEnd;

  // In ems, so it follows the text size. A 320dp phone keeps its rows at
  // normal text.
  static const _stackUnderEms = 15;

  /// Whether [width] is too narrow for texts beside each other.
  static bool isNarrow(BuildContext context, double width) =>
      width < _stackUnderEms * MediaQuery.textScalerOf(context).scale(16);

  /// Whether the row around [context] is stacked.
  static bool stackedOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Stacked>()?.stacked ?? false;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final stacked = isNarrow(context, constraints.maxWidth);
      final body = _Stacked(stacked: stacked, child: this.body);
      if (!stacked) {
        return Row(
          children: [
            if (leading case final leading?) ...[leading, SizedBox(width: gap)],
            Expanded(child: body),
            if (trailing case final trailing?) ...[
              SizedBox(width: trailingGap),
              // A bound, so the trailing's own texts can wrap.
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: constraints.maxWidth),
                child: trailing,
              ),
            ],
          ],
        );
      }
      return Padding(
        padding: EdgeInsets.symmetric(vertical: stackedInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (leading != null || trailing != null) ...[
              Row(
                children: [
                  if (leading case final leading?) ...[
                    leading,
                    SizedBox(width: gap),
                  ],
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerEnd,
                      heightFactor: 1,
                      child: trailing,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: CitusSpace.s),
            ],
            Padding(
              padding: EdgeInsetsDirectional.only(end: stackedEnd),
              child: body,
            ),
          ],
        ),
      );
    },
  );
}

final class _Stacked extends InheritedWidget {
  const _Stacked({required this.stacked, required super.child});

  final bool stacked;

  @override
  bool updateShouldNotify(_Stacked old) => old.stacked != stacked;
}

/// A text in a [StackingRow]: at most [maxLines] beside the rest, and all
/// the lines it needs once the row stacks.
final class StackingText extends StatelessWidget {
  const StackingText(this.text, {super.key, this.maxLines = 1, this.style});

  final String text;
  final int maxLines;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final stacked = StackingRow.stackedOf(context);
    return Text(
      text,
      maxLines: stacked ? null : maxLines,
      overflow: stacked ? null : TextOverflow.ellipsis,
      style: style,
    );
  }
}

/// A [ListTile] for large text: it stacks (see [StackingRow]), and its
/// [leading] and [trailing] grow with their text, where ListTile stops
/// them at 56dp.
final class StackingTile extends StatelessWidget {
  const StackingTile({
    super.key,
    this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.contentPadding = const EdgeInsetsDirectional.only(start: 16, end: 24),
    this.minVerticalPadding = CitusSpace.s,
  });

  final Widget? leading;
  final Widget title;
  final Widget? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry contentPadding;
  final double minVerticalPadding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final padding = contentPadding.resolve(Directionality.of(context));
    return InkWell(
      customBorder: theme.listTileTheme.shape,
      onTap: onTap,
      child: Semantics(
        button: onTap != null,
        child: CitusEdgeRing(
          child: SafeArea(
            top: false,
            bottom: false,
            minimum: padding,
            child: IconTheme.merge(
              data: IconThemeData(color: muted),
              child: DefaultTextStyle(
                style: theme.textTheme.labelSmall!.copyWith(color: muted),
                child: StackingRow(
                  leading: leading,
                  trailing: trailing,
                  stackedInset: minVerticalPadding,
                  stackedEnd: max(0, padding.left - padding.right),
                  body: Builder(
                    builder: (context) {
                      final stacked = StackingRow.stackedOf(context);
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        minTileHeight: stacked ? 0 : null,
                        minVerticalPadding: stacked ? 0 : minVerticalPadding,
                        // The whole row's cursor.
                        mouseCursor: MouseCursor.defer,
                        title: title,
                        subtitle: subtitle,
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
