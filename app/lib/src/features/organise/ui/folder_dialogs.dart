// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_store/mail_store.dart';

import '../../../core/state/validation.dart';
import '../../../core/text/mail_text.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../inbox/state/mail_controller.dart';

/// Asks for a folder name and creates the folder on the server.
abstract final class NewFolderDialog {
  static Future<void> show(
    BuildContext context,
    MailController controller,
    AccountId accountId,
  ) => showDialog<void>(
    context: context,
    builder: (_) => _NewFolder(controller: controller, accountId: accountId),
  );
}

final class _NewFolder extends StatefulWidget {
  const _NewFolder({required this.controller, required this.accountId});

  final MailController controller;
  final AccountId accountId;

  @override
  State<_NewFolder> createState() => _NewFolderState();
}

final class _NewFolderState extends State<_NewFolder> {
  final _name = TextEditingController();

  /// What the server said, until the name changes.
  String? _error;
  bool _busy = false;

  /// The account's folders: the name follows their separator.
  late final _rule = FolderName(
    widget.controller.mailboxesOfAccount(widget.accountId),
  );

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() => _error = null));
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  /// The name as typed, checked.
  Validated<String> get _checked => _rule(_name.text);

  Future<void> _create() async {
    final name = _checked.valueOrNull;
    if (name == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await widget.controller.createFolder(widget.accountId, name);
    if (!mounted) return;
    if (error == null) {
      Navigator.pop(context);
    } else {
      setState(() {
        _busy = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) => CitusDialog(
    title: const Text('New folder'),
    content: TextField(
      controller: _name,
      autofocus: true,
      enabled: !_busy,
      onSubmitted: (_) => _create(),
      decoration: InputDecoration(
        labelText: 'Name',
        helperText: 'Use / for a folder inside another, like Projects/2026.',
        // Nothing typed yet is not a mistake yet.
        errorText: _error ?? (_name.text.isEmpty ? null : _checked.reason),
        errorMaxLines: 2,
      ),
    ),
    actions: [
      CitusButton(
        variant: CitusButtonVariant.outline,
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      CitusButton(
        onPressed: _busy || !_checked.isValid ? null : _create,
        child: _busy
            ? const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Text('Create'),
      ),
    ],
  );
}

/// The rules that file new mail into one folder.
abstract final class FolderRulesDialog {
  static Future<void> show(
    BuildContext context,
    MailController controller,
    StoredMailbox mailbox,
  ) => showDialog<void>(
    context: context,
    builder: (_) => _Rules(controller: controller, mailbox: mailbox),
  );

  static String describe(RuleField field, String value) => switch (field) {
    RuleField.fromAddress => 'From $value',
    RuleField.fromDomain => 'From anyone at $value',
    RuleField.toAddress => 'Sent to $value',
    RuleField.subject => 'Subject contains "$value"',
  };
}

final class _Rules extends StatefulWidget {
  const _Rules({required this.controller, required this.mailbox});

  final MailController controller;
  final StoredMailbox mailbox;

  @override
  State<_Rules> createState() => _RulesState();
}

final class _RulesState extends State<_Rules> {
  final _value = TextEditingController();
  RuleField _field = RuleField.fromAddress;
  bool _existing = false;
  String? _error;

  // Removed here, each still in its place in the list with an Undo.
  final _removed = <FolderRule>[];

  // The rule last removed or restored. Its new button takes the focus from
  // the one it replaces (autofocus only works where nothing had it).
  int? _swapped;
  final _swappedFocus = FocusNode();

  @override
  void dispose() {
    _value.dispose();
    _swappedFocus.dispose();
    super.dispose();
  }

  void _remove(FolderRule rule) => _swap(rule, () {
    widget.controller.removeRule(rule);
    _removed.add(rule);
  });

  void _restore(FolderRule rule) => _swap(rule, () {
    widget.controller.restoreRule(rule);
    _removed.remove(rule);
  });

  void _swap(FolderRule rule, VoidCallback change) {
    setState(() {
      change();
      _swapped = rule.id;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _swappedFocus.requestFocus();
    });
  }

  void _add() {
    final error = widget.controller.addRule(
      widget.mailbox,
      _field,
      _value.text,
      includeExisting: _existing,
    );
    setState(() {
      _error = error;
      if (error == null) {
        _value.clear();
        _existing = false;
        // The new rule may have the id of the one removed last.
        _swapped = null;
      }
    });
  }

  static String _fieldLabel(RuleField field) => switch (field) {
    RuleField.fromAddress => 'From address',
    RuleField.fromDomain => 'From domain',
    RuleField.toAddress => 'Sent to address',
    RuleField.subject => 'Subject contains',
  };

  @override
  Widget build(BuildContext context) {
    final rules = [
      for (final rule in widget.controller.rulesFor(widget.mailbox.id))
        (rule: rule, removed: false),
      for (final rule in _removed) (rule: rule, removed: true),
    ]..sort((a, b) => a.rule.id.compareTo(b.rule.id));
    final theme = Theme.of(context);
    return CitusDialog(
      title: Text('Rules for ${MailText.folder(widget.mailbox)}'),
      width: 480,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'New mail in your inbox that matches any of these moves here, '
            'on the server, so every device sees it.',
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          if (rules.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('No rules yet.'),
            ),
          for (final (:rule, :removed) in rules)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(AppIcons.folderRules),
              title: Text(
                FolderRulesDialog.describe(rule.field, rule.value),
                style: removed
                    ? TextStyle(
                        color: theme.colorScheme.onSurfaceVariant,
                        decoration: TextDecoration.lineThrough,
                      )
                    : null,
              ),
              // Read out, as the row changes in place.
              subtitle: removed
                  ? Semantics(liveRegion: true, child: const Text('Removed'))
                  : null,
              trailing: removed
                  ? CitusButton(
                      variant: CitusButtonVariant.ghost,
                      focusNode: rule.id == _swapped ? _swappedFocus : null,
                      onPressed: () => _restore(rule),
                      child: const Text('Undo'),
                    )
                  : CitusButton.icon(
                      tooltip: 'Remove rule',
                      focusNode: rule.id == _swapped ? _swappedFocus : null,
                      icon: AppIcons.delete,
                      onPressed: () => _remove(rule),
                    ),
            ),
          const Divider(height: 24),
          Row(
            children: [
              CitusSelect<RuleField>(
                value: _field,
                options: [
                  for (final field in RuleField.values)
                    CitusSelectOption(field, _fieldLabel(field)),
                ],
                onChanged: (field) => setState(() => _field = field),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _value,
                  onSubmitted: (_) => _add(),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: switch (_field) {
                      RuleField.fromAddress => 'orders@shop.example',
                      RuleField.fromDomain => 'shop.example',
                      RuleField.toAddress => 'me+shopping@example.com',
                      RuleField.subject => 'Invoice',
                    },
                    errorText: _error,
                  ),
                ),
              ),
            ],
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _existing,
            onChanged: (v) => setState(() => _existing = v ?? false),
            title: const Text('Also move matching mail already in the inbox'),
          ),
        ],
      ),
      actions: [
        CitusButton(
          variant: CitusButtonVariant.outline,
          onPressed: _add,
          child: const Text('Add rule'),
        ),
        CitusButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ],
    );
  }
}
