// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:mail_sort/mail_sort.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import '../../../app/app.dart' show appName;
import '../../../core/state/load_state.dart';
import '../../../core/text/numbers.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/avatar.dart';
import '../../../core/widgets/delete_confirm.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/load_failed_view.dart';
import '../../../core/widgets/motion/motion.dart';
import '../../../core/widgets/page_scaffold.dart';
import '../../../core/widgets/skeleton_rows.dart';
import '../../../core/widgets/text_size.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../inbox/state/mail_controller.dart';
import '../../inbox/ui/mail_shell.dart';
import '../state/sender_cleanup_model.dart';
import 'block_dialog.dart';
import 'unsubscribe_dialog.dart';

/// Senders whose mail piles up: who sends the most, and whose mail is
/// rarely opened, with ways to stop it and clear it out. Worked out on
/// the device from the stored mail.
final class SenderCleanupPage extends StatefulWidget {
  const SenderCleanupPage({super.key, required this.controller, this.now});

  final MailController controller;

  /// Today (tests).
  final DateTime Function()? now;

  @override
  State<SenderCleanupPage> createState() => _SenderCleanupPageState();
}

/// What can be done to senders.
enum _Action { unsubscribe, archive, delete, block, keep }

/// Which of a sender's mail Archive or Delete takes.
enum _Scope { recent, all }

final class _SenderCleanupPageState extends State<SenderCleanupPage> {
  late final SenderCleanupModel _model = SenderCleanupModel(
    widget.controller,
    now: widget.now,
  );

  /// Picked senders, by key.
  Set<String> _selected = const {};

  /// The sender being prepared for unsubscribing (its message may need
  /// downloading).
  String? _preparing;
  bool _showKept = false;

  MailController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _model.load();
  }

  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  List<SenderGroup> get _selectedGroups => [
    for (final g in _model.shown)
      if (_selected.contains(g.key)) g,
  ];

  void _toggle(SenderGroup g) => setState(() {
    final next = {..._selected};
    if (!next.remove(g.key)) next.add(g.key);
    _selected = next;
  });

  void _clearSelection() => setState(() => _selected = const {});

  void _notice(String text, {VoidCallback? undo}) {
    if (_c.onNotice case final notice?) return notice(text, undo: undo);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        undo == null
            ? SnackBar(content: Text(text))
            : undoSnackBar(
                context,
                content: Text(text),
                onUndo: undo,
                limit: undoTime(context),
              ),
      );
  }

  static String _who(List<SenderGroup> groups) =>
      groups.length == 1 ? groups.single.name : '${groups.length} senders';

  static String _emails(int n) => countOf(n, 'email');

  /// The period the cards count, as the cards say it.
  static const _period = '3 months';

  Future<void> _act(_Action action, List<SenderGroup> groups) async {
    if (groups.isEmpty) return;
    switch (action) {
      case _Action.unsubscribe:
        await _unsubscribe(groups.single);
      case _Action.archive:
        await _archive(groups);
      case _Action.delete:
        await _delete(groups);
      case _Action.block:
        await _block(groups.single);
      case _Action.keep:
        _keep(groups);
    }
  }

  /// Every message from them in the inboxes goes to Archive, as one queued
  /// move per folder; Undo puts it back. When some of it is older than
  /// the period the cards count, the user chooses: only the recent mail,
  /// or all of it.
  Future<void> _archive(List<SenderGroup> groups) async {
    final scope = SenderCleanupModel.scopeOf(
      _model.inboxMail(groups),
      _model.since,
    );
    if (scope.all.isEmpty) {
      _notice('Nothing from ${_who(groups)} is in your Inbox.');
      return;
    }
    var mail = scope.all;
    if (scope.older > 0) {
      final choice = await _ScopeDialog.show(
        context,
        title: 'Archive ${_emails(scope.all.length)} from ${_who(groups)}?',
        scope: scope,
        what: 'They move from your Inbox to Archive.',
        confirm: 'Archive',
      );
      if (choice == null || !mounted) return;
      if (choice == _Scope.recent) mail = scope.recent;
    }
    _clearSelection();
    _c.archive(
      mail,
      done: (archived) => 'Archived ${_emails(archived)} from ${_who(groups)}',
    );
  }

  /// Every message from them that this page counts (any folder but Sent,
  /// Drafts, Trash and Junk) goes to Trash, or, when the user chooses,
  /// only what came in the period the cards count; Undo puts it back.
  /// Without a Trash folder it goes for good, which is asked again.
  Future<void> _delete(List<SenderGroup> groups) async {
    final scope = SenderCleanupModel.scopeOf(
      _model.allMail(groups),
      _model.since,
    );
    if (scope.all.isEmpty) {
      _notice('Only pinned emails from ${_who(groups)} are left.');
      return;
    }
    final total = scope.all.length;
    final forever = _foreverCount(scope.all);
    final choice = await _ScopeDialog.show(
      context,
      title: 'Delete ${_emails(total)} from ${_who(groups)}?',
      scope: scope,
      what: _whereTheyGo(scope.hasChoice, total: total, forever: forever),
      confirm: forever == 0 ? 'Move to Trash' : 'Delete',
    );
    if (choice == null || !mounted) return;
    final mail = choice == _Scope.recent ? scope.recent : scope.all;
    final gone = _foreverCount(mail);
    if (gone > 0 && !await confirmDeleteForever(context, count: gone)) return;
    if (!mounted) return;
    _clearSelection();
    _c.delete(mail);
  }

  /// What the delete question says happens to the mail.
  String _whereTheyGo(
    bool hasChoice, {
    required int total,
    required int forever,
  }) {
    final they = hasChoice ? 'They' : 'All ${_emails(total)}';
    return switch (forever) {
      0 when total == 1 => 'It goes to Trash, from every folder.',
      0 => '$they go to Trash, from every folder.',
      _ when total == 1 => 'It is deleted forever, from every folder.',
      _ when forever == total =>
        '$they are deleted forever, from every folder.',
      _ =>
        '$they go to Trash, from every folder, or are deleted forever '
            'where an account has no Trash folder.',
    };
  }

  /// How many of [mail] deleting removes for good.
  int _foreverCount(List<StoredMessage> mail) =>
      mail.where(_c.deletesForever).length;

  void _keep(List<SenderGroup> groups) {
    final keys = [for (final g in groups) g.key];
    _model.keep(groups);
    _clearSelection();
    final text = groups.length == 1
        ? '${groups.single.name} won\'t be listed here'
        : '${groups.length} senders won\'t be listed here';
    ScaffoldMessenger.of(context)
        .showUndo(content: Text(text), onUndo: () => _model.unkeep(keys));
  }

  Future<void> _block(SenderGroup group) async {
    final message = _model.newest(group);
    if (message == null) return;
    await BlockDialog.show(context, _c, message);
    if (mounted) {
      _clearSelection();
      await _model.load();
    }
  }

  /// The usual Unsubscribe, with its checks, on the sender's newest
  /// message that offers it.
  Future<void> _unsubscribe(SenderGroup group) async {
    final message = _model.unsubscribeMessage(group);
    if (message == null) return;
    setState(() => _preparing = group.key);
    String? problem;
    ReaderReady? ready;
    try {
      // Not opened: only its text is downloaded if need be.
      ready = await _c.readerFor(message, opened: false);
    } on BodyUnavailableException {
      problem = 'Their latest email is no longer on the server.';
    } on SyncWorkerException {
      problem = 'Can\'t reach your mail server. Try again when you\'re online.';
    }
    if (!mounted) return;
    setState(() => _preparing = null);
    if (ready == null) return _notice(problem!);
    if (!ready.unsubscribe.available) {
      final reason = ready.unsubscribe.reason;
      return _notice(
        'Unsubscribe isn\'t offered for ${group.name}.'
        '${reason == null ? '' : ' $reason'}',
      );
    }
    await UnsubscribeDialog.show(context, _c, ready);
    if (mounted) {
      _clearSelection();
      await _model.load();
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final phone = constraints.maxWidth < MailShell.mediumWidth;
      return ListenableBuilder(
        listenable: _model,
        builder: (context, _) {
          final picked = _selectedGroups;
          final selecting = picked.isNotEmpty;
          final actions = _ActionBar(
            groups: picked,
            model: _model,
            onAction: (a) => _act(a, picked),
            compact: phone,
          );
          return PageScaffold(
            title: 'Clean up',
            help: (
              tooltip: 'How is this worked out?',
              onPressed: () => _HowDialog.show(context),
            ),
            maxWidth: 820,
            appBar: selecting
                ? AppBar(
                    backgroundColor: Theme.of(context)
                        .extension<ListColors>()
                        ?.checked,
                    leading: CitusButton.icon(
                      tooltip: 'Cancel selection',
                      icon: AppIcons.close,
                      onPressed: _clearSelection,
                    ),
                    title: Text('${picked.length} selected'),
                    actions: [if (!phone) actions, const SizedBox(width: 8)],
                  )
                : null,
            bottomNavigationBar: phone && selecting
                ? Material(
                    color: Theme.of(context).colorScheme.surfaceContainer,
                    child: SafeArea(top: false, child: actions),
                  )
                : null,
            body: SafeArea(top: false, child: _body(context)),
          );
        },
      );
    },
  );

  Widget _body(BuildContext context) => switch (_model.state) {
    Loading() => const SkeletonRows(
      label: 'Looking through your mail…',
      maxWidth: 820,
    ),
    LoadFailed(:final reason) => LoadFailedView(
      reason: reason,
      onRetry: _model.load,
    ),
    Loaded() => _senders(context),
  };

  Widget _senders(BuildContext context) {
    final shown = _model.shown;
    final kept = _model.keptGroups;
    // Header, senders, then the kept ones.
    final header = <Widget>[
      _Summary(model: _model),
      _Filters(model: _model),
      if (shown.isEmpty)
        EmptyState(
          icon: AppIcons.cleanUp,
          text: 'Nothing to clean up',
          hint: _model.bulkOnly
              ? 'No newsletters or notifications in the last 3 months.'
              : 'No mail from senders in the last 3 months.',
        ),
    ];
    final footer = <Widget>[
      if (kept.isNotEmpty) ...[
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: CitusButton(
            variant: CitusButtonVariant.link,
            onPressed: () => setState(() => _showKept = !_showKept),
            child: Text(
              _showKept
                  ? 'Hide the senders you keep'
                  : 'Show ${kept.length} sender${kept.length == 1 ? '' : 's'} you keep',
            ),
          ),
        ),
        if (_showKept)
          for (final g in kept)
            ListTile(
              leading: Avatar(name: g.name, address: g.label),
              title: Text(g.name),
              subtitle: Text(g.label),
              trailing: CitusButton(
                variant: CitusButtonVariant.link,
                onPressed: () => _model.unkeep([g.key]),
                child: const Text('List again'),
              ),
            ),
      ],
    ];
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          itemCount: header.length + shown.length + footer.length,
          itemBuilder: (context, i) {
            if (i < header.length) return header[i];
            i -= header.length;
            if (i < shown.length) {
              final g = shown[i];
              return _SenderTile(
                group: g,
                model: _model,
                selected: _selected.contains(g.key),
                preparing: _preparing == g.key,
                onToggle: () => _toggle(g),
                onAction: (a) => _act(a, [g]),
              );
            }
            return footer[i - shown.length];
          },
        ),
      ),
    );
  }
}

/// "120 emails from 14 senders you rarely open", over what is listed.
final class _Summary extends StatelessWidget {
  const _Summary({required this.model});

  final SenderCleanupModel model;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shown = model.shown;
    final rare = SenderCleanup.rarelyOpenedTotal(shown);
    final total = shown.fold(0, (sum, g) => sum + g.count);
    final title = rare.senders == 0
        ? 'Nothing you rarely open'
        : '${_SenderCleanupPageState._emails(rare.emails)} from '
              '${rare.senders} sender${rare.senders == 1 ? '' : 's'} you rarely open';
    return CitusCard(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
            '${_SenderCleanupPageState._emails(total)} from '
            '${shown.length} sender${shown.length == 1 ? '' : 's'} in the '
            'last 3 months. Pick senders to unsubscribe, archive or delete '
            'their mail.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// Which senders, in which order.
final class _Filters extends StatelessWidget {
  const _Filters({required this.model});

  final SenderCleanupModel model;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        CitusSegmented<bool>(
          segments: const [
            CitusSegment(true, 'Newsletters and notifications'),
            CitusSegment(false, 'All senders'),
          ],
          selected: model.bulkOnly,
          onChanged: (v) => model.bulkOnly = v,
        ),
        CitusSelect<SenderOrder>(
          value: model.order,
          icon: AppIcons.sort,
          options: const [
            CitusSelectOption(SenderOrder.mostMail, 'Most mail'),
            CitusSelectOption(SenderOrder.leastOpened, 'Least opened'),
          ],
          onChanged: (v) => model.order = v,
        ),
      ],
    ),
  );
}

/// One sender: who, how much mail and how much of it was opened, when the
/// last came, and what it is.
final class _SenderTile extends StatelessWidget {
  const _SenderTile({
    required this.group,
    required this.model,
    required this.selected,
    required this.preparing,
    required this.onToggle,
    required this.onAction,
  });

  final SenderGroup group;
  final SenderCleanupModel model;
  final bool selected;
  final bool preparing;
  final VoidCallback onToggle;
  final void Function(_Action) onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final g = group;
    final material = MaterialLocalizations.of(context);
    final pct = (g.openRate * 100).round();
    final opened = g.opened == 0
        ? 'none opened'
        : g.opened == g.count
        ? 'all opened'
        : '${grouped(g.opened)} opened ($pct%)';
    final unsubscribed = model.unsubscribed(g);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    return CitusCard(
      key: ValueKey('sender-${g.key}'),
      margin: const EdgeInsets.symmetric(vertical: 4),
      color: selected ? theme.extension<ListColors>()?.checked : null,
      onTap: onToggle,
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                checked: selected,
                label: selected ? 'Selected' : 'Select ${g.name}',
                child: Avatar(
                  name: g.name,
                  address: g.label,
                  selected: selected,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      g.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                    Text(
                      g.byDomain
                          ? '${g.label} · ${g.addresses.length} address${g.addresses.length == 1 ? '' : 'es'}'
                          : g.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: muted,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${_SenderCleanupPageState._emails(g.count)} in '
                      '${_SenderCleanupPageState._period} · $opened · '
                      'last ${material.formatShortMonthDay(g.last.toLocal())}',
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        if (g.kind == SenderKind.newsletter)
                          const CitusBadge('Newsletter'),
                        if (g.kind == SenderKind.notification)
                          const CitusBadge('Notifications'),
                        if (unsubscribed != null)
                          CitusBadge(
                            'Unsubscribed ${material.formatShortMonthDay(unsubscribed.at.toLocal())}',
                          )
                        else if (g.canUnsubscribe)
                          const CitusBadge('Can unsubscribe'),
                      ],
                    ),
                  ],
                ),
              ),
              CitusMenuButton(
                tooltip: 'What to do with ${g.name}',
                items: [
                  for (final (action, icon, label) in [
                    if (g.canUnsubscribe && unsubscribed == null)
                      (
                        _Action.unsubscribe,
                        AppIcons.unsubscribe,
                        'Unsubscribe',
                      ),
                    (_Action.archive, AppIcons.archive, 'Archive all'),
                    (_Action.delete, AppIcons.delete, 'Delete all'),
                    (_Action.block, AppIcons.block, 'Block sender'),
                    (_Action.keep, AppIcons.done, 'Keep'),
                  ])
                    CitusMenuItem(
                      icon: icon,
                      onSelected: () => onAction(action),
                      child: Text(label),
                    ),
                ],
              ),
            ],
          ),
          if (preparing) ...[
            const SizedBox(height: 8),
            const LinearProgressIndicator(),
          ],
        ],
      ),
    );
  }
}

/// What can be done to the picked senders: in the top bar on wide
/// screens, at the bottom on phones. Unsubscribe and Block take one
/// sender at a time.
final class _ActionBar extends StatelessWidget {
  const _ActionBar({
    required this.groups,
    required this.model,
    required this.onAction,
    required this.compact,
  });

  final List<SenderGroup> groups;
  final SenderCleanupModel model;
  final void Function(_Action) onAction;

  /// At the bottom of a phone screen.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final one = groups.length == 1 ? groups.single : null;
    final canUnsubscribe =
        one != null && one.canUnsubscribe && model.unsubscribed(one) == null;
    final buttons = <_ActionButton>[
      if (canUnsubscribe)
        (_Action.unsubscribe, AppIcons.unsubscribe, 'Unsubscribe'),
      (_Action.archive, AppIcons.archive, 'Archive all'),
      (_Action.delete, AppIcons.delete, 'Delete all'),
      if (one != null) (_Action.block, AppIcons.block, 'Block sender'),
      (_Action.keep, AppIcons.done, 'Keep'),
    ];
    if (compact) return _BottomActions(buttons: buttons, onAction: onAction);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (action, icon, label) in buttons)
          Tooltip(
            message: label,
            child: CitusButton(
              variant: CitusButtonVariant.link,
              icon: icon,
              onPressed: () => onAction(action),
              child: Text(label),
            ),
          ),
      ],
    );
  }
}

typedef _ActionButton = (_Action, IconData, String);

/// The actions across a phone's bottom, each label under its icon. Equal
/// widths while every label fits on a line. Otherwise each takes the width
/// its words need, on as many rows as that fills.
final class _BottomActions extends StatelessWidget {
  const _BottomActions({required this.buttons, required this.onAction});

  final List<_ActionButton> buttons;
  final void Function(_Action) onAction;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelSmall;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        // Room around a label, and no less than a touch target.
        int cell(double text) => max(44, (text + CitusSpace.s).ceil());
        final whole = [
          for (final (_, _, label) in buttons)
            cell(textSizeOf(context, label, style).width),
        ].reduce(max);
        final equal = whole * buttons.length <= width;
        final rows = <List<(int, _ActionButton)>>[];
        var left = 0.0;
        for (final button in buttons) {
          final need = equal
              ? whole
              : cell(longestWordOf(context, button.$3, style));
          if (rows.isEmpty || need > left) {
            rows.add([]);
            left = width;
          }
          rows.last.add((need, button));
          left -= need;
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final row in rows)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (need, button) in row)
                    Expanded(
                      flex: need,
                      child: _button(button, style, equal: equal),
                    ),
                ],
              ),
          ],
        );
      },
    );
  }

  Widget _button(
    _ActionButton button,
    TextStyle? style, {
    required bool equal,
  }) {
    final (action, icon, label) = button;
    return Tooltip(
      message: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(CitusTokens.radiusControl),
        onTap: () => onAction(action),
        child: CitusEdgeRing(
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: CitusSpace.xs,
                vertical: CitusSpace.s,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                // From the top, the icons beside a two-line label line up.
                mainAxisAlignment: equal
                    ? MainAxisAlignment.center
                    : MainAxisAlignment.start,
                children: [
                  Icon(icon),
                  const SizedBox(height: 2),
                  Text(label, textAlign: TextAlign.center, style: style),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

final class _HowDialog extends StatelessWidget {
  const _HowDialog();

  static Future<void> show(BuildContext context) =>
      showDialog<void>(context: context, builder: (_) => const _HowDialog());

  @override
  Widget build(BuildContext context) => CitusDialog(
    title: const Text('How is this worked out?'),
    description:
        '$appName counts the mail you received in the last 3 months that is '
        'on this device, per sender, and how much of it you opened. A '
        'company\'s no-reply addresses count as one sender. People you have '
        'written to and your own addresses are never listed. Nothing is sent '
        'anywhere.\n\n'
        'Archive all moves the sender\'s mail in your Inbox to Archive. '
        'Delete all moves the sender\'s mail to Trash, from every folder. '
        'If an account has no Trash folder, it is deleted forever. '
        'When some of it is older than 3 months, you choose: only the last '
        '3 months, or all of it. Pinned emails stay where they are and '
        'aren\'t counted. Keep takes a sender off this page; you can list '
        'them again at the bottom.',
    actions: [
      CitusButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('OK'),
      ),
    ],
  );
}

/// Asks before Archive or Delete takes a sender's mail: how much, and,
/// when some of it is older than the period the cards count, whether to
/// take only the recent mail ("Only the last 3 months (28)") or all of it
/// ("All 7,080").
final class _ScopeDialog extends StatelessWidget {
  const _ScopeDialog({
    required this.title,
    required this.scope,
    required this.what,
    required this.confirm,
  });

  final String title;
  final CleanupScope scope;

  /// Where the mail goes.
  final String what;

  /// The button when there is no choice to make.
  final String confirm;

  static Future<_Scope?> show(
    BuildContext context, {
    required String title,
    required CleanupScope scope,
    required String what,
    required String confirm,
  }) => showDialog<_Scope>(
    context: context,
    builder: (_) =>
        _ScopeDialog(title: title, scope: scope, what: what, confirm: confirm),
  );

  @override
  Widget build(BuildContext context) {
    const period = _SenderCleanupPageState._period;
    final recent = scope.recent.length;
    final older = scope.older;
    final counts = scope.hasChoice
        ? '${grouped(recent)} came in the last $period; '
              '${grouped(older)} ${older == 1 ? 'is' : 'are'} older. '
        : older > 0
        ? '${scope.all.length == 1 ? 'It is' : 'They are all'} older than '
              '$period. '
        : '';
    return CitusDialog(
      title: Text(title),
      description: '$counts$what Pinned emails stay where they are.',
      actions: [
        CitusButton(
          variant: CitusButtonVariant.outline,
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        if (scope.hasChoice) ...[
          CitusButton(
            variant: CitusButtonVariant.outline,
            onPressed: () => Navigator.pop(context, _Scope.recent),
            child: Text('Only the last $period (${grouped(recent)})'),
          ),
          CitusButton(
            onPressed: () => Navigator.pop(context, _Scope.all),
            child: Text('All ${grouped(scope.all.length)}'),
          ),
        ] else
          CitusButton(
            onPressed: () => Navigator.pop(context, _Scope.all),
            child: Text(confirm),
          ),
      ],
    );
  }
}
