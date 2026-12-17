// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_sync/mail_sync.dart';

import '../../../app/app.dart' show appName;
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/motion/motion.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../../services/app_services.dart';
import '../../inbox/state/corrections.dart';
import '../../organise/ui/code_cleanup_banner.dart';
import 'security_dialogs.dart';
import 'setting_group.dart';
import 'settings_catalog.dart';
import 'settings_nav.dart';

/// One account's server rules, in words.
String serverRulesText(ServerRulesStatus? status) => switch (status?.state) {
  null => 'Set up with the next check for mail.',
  ServerRulesState.active => 'Running on the server.',
  ServerRulesState.nothingToRun =>
    'Nothing to run yet: no blocked senders or folder rules.',
  ServerRulesState.otherScriptActive =>
    'The server already runs another filter ("${status!.detail}"), so the rules '
        'run in $appName only.',
  ServerRulesState.notSupported =>
    'This server doesn\'t support rules on the server.',
  ServerRulesState.failed =>
    'Couldn\'t update the server: ${status!.detail ?? 'unknown problem'}. '
        'Tried again later.',
};

/// Settings for people who want more: checks by outside services (with
/// their own API keys) and rules on the mail server. Kept off the main
/// Settings page so it stays simple.
final class AdvancedSettingsPage extends StatefulWidget {
  const AdvancedSettingsPage({
    super.key,
    required this.services,
    this.highlight,
  });

  final AppServices services;

  /// The setting found by the Settings search, marked.
  final SettingId? highlight;

  @override
  State<AdvancedSettingsPage> createState() => _AdvancedSettingsPageState();
}

final class _AdvancedSettingsPageState extends State<AdvancedSettingsPage> {
  Future<void> _setSafeBrowsing(bool on) async {
    final safety = widget.services.linkSafety;
    if (!on) {
      await safety.disable();
    } else {
      await showDialog<void>(
        context: context,
        builder: (_) => SafeBrowsingDialog(safety: safety),
      );
    }
    if (mounted) setState(() {});
  }

  Future<void> _setVirusTotal(bool on) async {
    if (!on) {
      await widget.services.virusTotal.disable();
    } else {
      await showDialog<void>(
        context: context,
        builder: (_) => VirusTotalDialog(checks: widget.services.virusTotal),
      );
    }
    if (mounted) setState(() {});
  }

  /// "Forget what it learned", after asking.
  Future<void> _forget() async {
    final forget = await showDialog<bool>(
      context: context,
      builder: (context) => CitusDialog(
        title: const Text('Forget what it learned?'),
        description:
            'Things that were left out because they looked like ones you '
            'corrected are listed again. The ones you marked yourself stay '
            'hidden.',
        actions: [
          CitusButton(
            variant: CitusButtonVariant.outline,
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          CitusButton(
            variant: CitusButtonVariant.outline,
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Forget'),
          ),
        ],
      ),
    );
    if (forget != true || !mounted) return;
    setState(() => Corrections(widget.services.store).forget());
    ScaffoldMessenger.of(context).showNotice('Forgot what it learned');
  }

  Future<void> _setServerRules(bool on) async {
    setState(() => widget.services.settings.serverRules = on);
    try {
      await widget.services.worker.syncNow();
    } on SyncWorkerException {
      // Tried again with the next sync.
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.services.settings;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Advanced')),
      body: ListView(
        // The last setting scrolls above the phone's navigation bar.
        padding: EdgeInsets.only(
          bottom: 24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Text(
              'Outside services and rules on the server are off unless you '
              'turn them on, and $appName works fully without them.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SettingGroup('Checks by outside services'),
          SettingHighlight(
            on: widget.highlight == SettingId.safeBrowsing,
            child: SwitchListTile(
              secondary: const Icon(AppIcons.safeBrowsing),
              title: const Text('Check links with Google Safe Browsing'),
              subtitle: Text(
                widget.services.linkSafety.enabled
                    ? (widget.services.linkSafety.status ??
                          'Downloading Google\'s lists…')
                    : 'Off. Links are checked on this device only.',
              ),
              value: widget.services.linkSafety.enabled,
              onChanged: _setSafeBrowsing,
            ),
          ),
          SettingHighlight(
            on: widget.highlight == SettingId.virusTotal,
            child: SwitchListTile(
              secondary: const Icon(AppIcons.virusTotal),
              title: const Text('Ask VirusTotal about flagged files and links'),
              subtitle: Text(
                widget.services.virusTotal.enabled
                    ? 'On, with your API key. Offered for risky attachments and suspicious '
                          'links, only when you tap "Check with VirusTotal".'
                    : 'Off.',
              ),
              value: widget.services.virusTotal.enabled,
              onChanged: _setVirusTotal,
            ),
          ),
          const SettingGroup('Mail server'),
          SettingHighlight(
            on: widget.highlight == SettingId.serverRules,
            child: SwitchListTile(
              secondary: const Icon(AppIcons.server),
              title: const Text('Rules on the mail server'),
              subtitle: const Text(
                'Blocked senders and folder rules also run on your mail server, so mail is sorted '
                'even when $appName isn\'t open. Only where the server supports it (Sieve); a '
                'filter you already use there is never replaced.',
              ),
              value: settings.serverRules,
              onChanged: _setServerRules,
            ),
          ),
          if (settings.serverRules)
            for (final account in widget.services.store.accounts.all())
              ListTile(
                dense: true,
                contentPadding: const EdgeInsets.only(left: 72, right: 16),
                title: Text(account.email),
                subtitle: Text(
                  serverRulesText(
                    ServerRules.statusOf(widget.services.store, account.id),
                  ),
                ),
              ),
          const SettingGroup('Subscriptions, deliveries, trips and accounts'),
          SettingHighlight(
            on: widget.highlight == SettingId.learning,
            child: SwitchListTile(
              secondary: const Icon(AppIcons.learning),
              title: const Text('Learn from my corrections'),
              subtitle: const Text(
                'When you say something isn\'t a subscription, delivery, '
                'booking or account, similar ones are left out too. Learned on '
                'this device, only from your own choices.',
              ),
              value: settings.learnFromCorrections,
              onChanged: (on) =>
                  setState(() => settings.learnFromCorrections = on),
            ),
          ),
          ListTile(
            leading: const Icon(AppIcons.reset),
            title: const Text('Forget what it learned'),
            subtitle: const Text(
              'Lists everything as it was found again. What you marked '
              'yourself stays hidden.',
            ),
            enabled: Corrections(widget.services.store).learnedAnything,
            onTap: _forget,
          ),
        ],
      ),
    );
  }
}

/// How old codes get before they are cleaned up, and where they go.
final class CodeCleanupDialog extends StatefulWidget {
  const CodeCleanupDialog({super.key, required this.settings});

  final CodeCleanupSettings settings;

  @override
  State<CodeCleanupDialog> createState() => _CodeCleanupDialogState();
}

final class _CodeCleanupDialogState extends State<CodeCleanupDialog> {
  CodeCleanupSettings get _settings => widget.settings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final age = _settings.age;
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
      child: Text(
        text,
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
    return CitusDialog(
      title: const Text('Clean up old codes'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              CodeCleanupText.explanation,
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
          heading('When'),
          RadioGroup<CodeCleanupAge>(
            groupValue: age,
            onChanged: (a) {
              if (a == null) return;
              setState(() {
                _settings.age = a;
                if (a != CodeCleanupAge.off) _settings.agree();
              });
            },
            child: Column(
              children: [
                for (final a in CodeCleanupAge.values)
                  RadioListTile<CodeCleanupAge>(
                    value: a,
                    title: Text(CodeCleanupText.age(a)),
                  ),
              ],
            ),
          ),
          if (age != CodeCleanupAge.off) ...[
            heading('What happens'),
            RadioGroup<CodeCleanupAction>(
              groupValue: _settings.action,
              onChanged: (a) {
                if (a != null) setState(() => _settings.action = a);
              },
              child: Column(
                children: [
                  for (final a in CodeCleanupAction.values)
                    RadioListTile<CodeCleanupAction>(
                      value: a,
                      title: Text(CodeCleanupText.action(a)),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
      contentPadding: const EdgeInsets.only(top: 12, bottom: 8),
      actions: [
        CitusButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ],
    );
  }
}
