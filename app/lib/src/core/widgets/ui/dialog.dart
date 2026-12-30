// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../../theme/citusmail_theme.dart';
import 'button.dart';
import 'ui_tokens.dart';

/// A dialog: a [title], an optional muted [description], [content], and
/// [actions] at the bottom right (the main one last), on a raised
/// surface with a hairline and 20dp corners, 24dp of padding, at most
/// [width] wide (512dp: a dialog asks one thing).
///
/// Laid out like Material's AlertDialog, so moving one over is a rename.
/// The content scrolls when the window is too short for it.
final class CitusDialog extends StatelessWidget {
  const CitusDialog({
    super.key,
    this.title,
    this.description,
    this.content,
    this.actions = const [],
    this.width = 512,
    this.contentPadding,
    this.icon,
    this.scrollController,
  });

  /// Keeps a scrollbar in view while [content] runs past the window, so
  /// that nothing below goes unnoticed. The caller disposes it.
  final ScrollController? scrollController;

  final Widget? title;
  final String? description;
  final Widget? content;
  final List<Widget> actions;

  /// The most it is wide (it is narrower in a narrower window).
  final double width;

  /// Padding around [content] in place of 24dp at the sides (a list that
  /// runs to the edges).
  final EdgeInsetsGeometry? contentPadding;

  /// An icon above the title.
  final IconData? icon;

  static const _padding = CitusSpace.xl;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = CitusTokens.of(context);
    final head = [
      if (icon case final icon?) ...[
        Icon(icon, size: 24, color: theme.colorScheme.primary),
        const SizedBox(height: CitusSpace.m),
      ],
      if (title case final title?)
        DefaultTextStyle.merge(
          style: theme.dialogTheme.titleTextStyle,
          child: Semantics(header: true, child: title),
        ),
    ];
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: tokens.mutedForeground,
    );
    // The description and the content scroll when the window is short;
    // the title and the actions stay.
    final scrolled = [
      if (description case final description?)
        Padding(
          padding: EdgeInsets.fromLTRB(
            _padding,
            head.isEmpty ? _padding : 6,
            _padding,
            0,
          ),
          child: Text(description, style: muted),
        ),
      if (content case final content?)
        Padding(
          padding:
              contentPadding ??
              EdgeInsets.fromLTRB(
                _padding,
                head.isEmpty && description == null ? _padding : CitusSpace.l,
                _padding,
                0,
              ),
          child: DefaultTextStyle.merge(
            style: theme.textTheme.bodyMedium,
            child: content,
          ),
        ),
    ];
    Widget scroller = SingleChildScrollView(
      controller: scrollController,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: scrolled,
      ),
    );
    if (scrollController case final controller?) {
      // Instead of the desktop's own scrollbar, which fades away.
      scroller = ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: Scrollbar(
          controller: controller,
          thumbVisibility: true,
          child: scroller,
        ),
      );
    }
    final body = scrolled.isEmpty ? null : Flexible(child: scroller);
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(
        horizontal: CitusSpace.l,
        vertical: CitusSpace.xl,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width),
        child: Semantics(
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (head.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    _padding,
                    _padding,
                    _padding,
                    0,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: head,
                  ),
                ),
              ?body,
              if (actions.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    _padding,
                    _padding,
                    _padding,
                    _padding - 4,
                  ),
                  child: OverflowBar(
                    alignment: MainAxisAlignment.end,
                    overflowAlignment: OverflowBarAlignment.end,
                    spacing: CitusSpace.s,
                    overflowSpacing: CitusSpace.s,
                    children: actions,
                  ),
                )
              else
                const SizedBox(height: _padding),
            ],
          ),
        ),
      ),
    );
  }
}

/// Asks before doing something that can't be taken back easily: [title],
/// an optional [message], and two buttons, [cancel] and [confirm] (in the
/// error colour when [destructive]). True only when the user confirmed.
Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  String? message,
  required String confirm,
  String cancel = 'Cancel',
  bool destructive = false,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => CitusDialog(
      title: Text(title),
      description: message,
      actions: [
        CitusButton(
          variant: CitusButtonVariant.outline,
          onPressed: () => Navigator.pop(context, false),
          child: Text(cancel),
        ),
        CitusButton(
          variant: destructive
              ? CitusButtonVariant.destructive
              : CitusButtonVariant.primary,
          onPressed: () => Navigator.pop(context, true),
          child: Text(confirm),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

// Before leaving an editor with unsaved text.
Future<bool> confirmDiscardChanges(BuildContext context) => confirmDialog(
  context,
  title: 'Discard changes?',
  cancel: 'Keep editing',
  confirm: 'Discard',
);

/// Asks before [child]'s route pops while [changed].
final class DiscardChangesScope extends StatelessWidget {
  const DiscardChangesScope({
    super.key,
    required this.changed,
    required this.child,
  });

  final bool changed;
  final Widget child;

  Future<void> _leave(BuildContext context) async {
    if (!await confirmDiscardChanges(context) || !context.mounted) return;
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !changed,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _leave(context);
    },
    child: child,
  );
}

/// Tells something and waits for OK: [title], an optional [message].
Future<void> noticeDialog(
  BuildContext context, {
  required String title,
  String? message,
  String ok = 'OK',
}) => showDialog<void>(
  context: context,
  builder: (context) => CitusDialog(
    title: Text(title),
    description: message,
    actions: [
      CitusButton(onPressed: () => Navigator.pop(context), child: Text(ok)),
    ],
  ),
);
