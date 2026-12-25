// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../../../app/app.dart' show appName;
import '../../../core/widgets/ui/ui.dart';
import '../../../services/link_safety.dart';
import '../../../services/virus_total_checks.dart';

/// Asks before Google Safe Browsing is turned on: what it does, what is
/// sent, and (for builds without one) the user's own API key.
final class SafeBrowsingDialog extends StatefulWidget {
  const SafeBrowsingDialog({super.key, required this.safety});

  final LinkSafety safety;

  @override
  State<SafeBrowsingDialog> createState() => _SafeBrowsingDialogState();
}

final class _SafeBrowsingDialogState extends State<SafeBrowsingDialog> {
  final _key = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _turnOn() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final problem = await widget.safety.enable(ownKey: _key.text);
    if (!mounted) return;
    if (problem == null) {
      Navigator.pop(context);
    } else {
      setState(() {
        _busy = false;
        _error = problem;
      });
    }
  }

  @override
  Widget build(BuildContext context) => CitusDialog(
    title: const Text('Check links with Google Safe Browsing?'),
    width: 420,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '$appName downloads Google\'s lists of dangerous sites and checks links you open '
          'against them on this device. Only when a link looks like one on the lists is a '
          'short piece of its fingerprint sent to Google to confirm; the link itself never is. '
          'Google sees your IP address when the lists are downloaded.',
        ),
        if (!widget.safety.hasBuiltInKey) ...[
          const SizedBox(height: 16),
          const Text(
            'This copy of $appName needs your own Google API key with the Safe Browsing API '
            'turned on (free, from Google Cloud). It stays in this device\'s keychain.',
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _key,
            enabled: !_busy,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: 'API key',
              errorText: _key.text.trim().isEmpty
                  ? null
                  : LinkSafety.keyRule(_key.text).reason,
            ),
          ),
        ],
        if (_busy) ...[
          const SizedBox(height: 16),
          const LinearProgressIndicator(),
          const SizedBox(height: 8),
          const Text('Downloading the lists…'),
        ],
        if (_error != null) ...[
          const SizedBox(height: 16),
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
      ],
    ),
    actions: [
      CitusButton(
        variant: CitusButtonVariant.outline,
        onPressed: _busy ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      CitusButton(
        onPressed:
            _busy ||
                (!widget.safety.hasBuiltInKey &&
                    !LinkSafety.keyRule(_key.text).isValid)
            ? null
            : _turnOn,
        child: const Text('Turn on'),
      ),
    ],
  );
}

/// Asks before VirusTotal is turned on: what is sent, and the user's key.
final class VirusTotalDialog extends StatefulWidget {
  const VirusTotalDialog({super.key, required this.checks});

  final VirusTotalChecks checks;

  @override
  State<VirusTotalDialog> createState() => _VirusTotalDialogState();
}

final class _VirusTotalDialogState extends State<VirusTotalDialog> {
  final _key = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _turnOn() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final problem = await widget.checks.enable(_key.text);
    if (!mounted) return;
    if (problem == null) {
      Navigator.pop(context);
    } else {
      setState(() {
        _busy = false;
        _error = problem;
      });
    }
  }

  @override
  Widget build(BuildContext context) => CitusDialog(
    title: const Text('Ask VirusTotal?'),
    width: 420,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'When $appName flags an attachment or a link as risky, it can ask VirusTotal what '
          'dozens of security vendors think of it, only when you tap "Check with VirusTotal".',
        ),
        const SizedBox(height: 8),
        const Text(
          'For a file, only its fingerprint (SHA-256) is sent; the file never is. For a link, '
          'the address itself is sent. VirusTotal (Google) keeps what it is asked and sees your '
          'IP address.',
        ),
        const SizedBox(height: 12),
        const Text(
          'Use your own free API key from virustotal.com (your profile, "API key"). It stays in '
          'this device\'s keychain.',
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _key,
          enabled: !_busy,
          autocorrect: false,
          enableSuggestions: false,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: 'API key',
            errorText: _key.text.trim().isEmpty
                ? null
                : VirusTotalChecks.keyRule(_key.text).reason,
            errorMaxLines: 2,
          ),
        ),
        if (_busy) ...[
          const SizedBox(height: 16),
          const LinearProgressIndicator(),
        ],
        if (_error != null) ...[
          const SizedBox(height: 16),
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
      ],
    ),
    actions: [
      CitusButton(
        variant: CitusButtonVariant.outline,
        onPressed: _busy ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      CitusButton(
        onPressed: _busy || !VirusTotalChecks.keyRule(_key.text).isValid
            ? null
            : _turnOn,
        child: const Text('Turn on'),
      ),
    ],
  );
}
