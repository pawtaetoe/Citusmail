// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_store/mail_store.dart';

import '../../../app/app.dart' show appName;
import '../../../background/background_mail.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/ui/ui.dart';

/// When the background check last ran, and, if Android holds it back to
/// save battery, a way to allow it (the app's page in Android's settings).
final class BackgroundChecks extends StatefulWidget {
  const BackgroundChecks({
    super.key,
    required this.store,
    required this.batteryLimited,
  });

  final MailStore store;
  final Future<bool> Function() batteryLimited;

  @override
  State<BackgroundChecks> createState() => _BackgroundChecksState();
}

final class _BackgroundChecksState extends State<BackgroundChecks> {
  bool _limited = false;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _check();
    // Back from Android's settings: look again.
    _lifecycle = AppLifecycleListener(onResume: _check);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final limited = await widget.batteryLimited();
    if (mounted) setState(() => _limited = limited);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final last = BackgroundMail.lastCheck(widget.store);
    final lastText = switch (last) {
      null => 'No background check has run yet.',
      (:final at, ok: true) => 'Last background check: ${_ago(at)}.',
      (:final at, ok: false) =>
        'Last background check: ${_ago(at)}, but not every account could be '
            'reached.',
    };
    return ListTile(
      leading: const Icon(AppIcons.backgroundChecks),
      title: const Text('Background checks'),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _limited
                ? '$lastText Android is saving battery for $appName, so '
                      'checks can wait until you open the app.'
                : lastText,
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
          ),
          if (_limited)
            const Align(
              alignment: AlignmentDirectional.centerStart,
              child: CitusButton(
                variant: CitusButtonVariant.link,
                onPressed: BackgroundMail.askToRunInBackground,
                child: Text('Allow in background'),
              ),
            ),
        ],
      ),
    );
  }

  static String _ago(DateTime at) {
    final minutes = DateTime.now().difference(at).inMinutes;
    if (minutes < 1) return 'just now';
    if (minutes < 60) return '$minutes min ago';
    final hours = minutes ~/ 60;
    if (hours < 24) return hours == 1 ? '1 hour ago' : '$hours hours ago';
    final days = hours ~/ 24;
    return days == 1 ? 'yesterday' : '$days days ago';
  }
}
