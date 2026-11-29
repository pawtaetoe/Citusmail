// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mail_sync/mail_sync.dart';

import '../../../core/text/mail_text.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../../services/offline_mail.dart';

/// Settings, "Available offline": how far back the text of mail is kept
/// on this device to read without a connection, the space it takes, and
/// "Free up space".
final class OfflineMailSettings extends StatefulWidget {
  const OfflineMailSettings({
    super.key,
    required this.offline,
    required this.explained,
  });

  final OfflineMail offline;

  /// The settings page's explanation with "Learn more".
  final Widget Function(String summary, String more) explained;

  /// The choices, as Settings words them.
  static String label(OfflineRange range) => switch (range) {
    OfflineRange.off => 'Off',
    OfflineRange.month => 'Last 30 days',
    OfflineRange.quarter => 'Last 90 days',
    OfflineRange.year => 'Last year',
    OfflineRange.all => 'All mail',
  };

  /// What it does, in full ("Learn more").
  static const explanation =
      'Downloads the text of your emails in the Inbox, Archive and Sent, '
      'newest first, so they open in full without a connection. Spam and '
      'Trash are left out. Attachments are never downloaded ahead of '
      'time: each one downloads only when you open it. Everything is '
      'kept encrypted on this device. On a phone it runs only on Wi-Fi '
      'while charging; on a computer, not on battery. Free up space '
      'removes the downloaded text, except for emails you opened in the '
      'last 30 days.';

  @override
  State<OfflineMailSettings> createState() => _OfflineMailSettingsState();
}

final class _OfflineMailSettingsState extends State<OfflineMailSettings> {
  ({int count, int bytes})? _space;
  bool _freeing = false;

  OfflineMail get _offline => widget.offline;

  @override
  void initState() {
    super.initState();
    _offline.addListener(_changed);
    unawaited(_readSpace());
  }

  @override
  void dispose() {
    _offline.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    unawaited(_readSpace());
  }

  Future<void> _readSpace() async {
    try {
      final space = await _offline.space();
      if (mounted) setState(() => _space = space);
    } on Object {
      // Shown again with the next change.
    }
  }

  Future<void> _free() async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _freeing = true);
    final before = _space?.bytes ?? 0;
    try {
      final removed = await _offline.freeUpSpace();
      await _readSpace();
      final freed = before - (_space?.bytes ?? before);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            removed == 0
                ? 'Nothing to free: you opened all of it in the last 30 days'
                : 'Freed ${MailText.size(freed < 0 ? 0 : freed)}',
          ),
        ),
      );
    } on Object {
      messenger.showSnackBar(
        const SnackBar(content: Text('Couldn\'t free up space. Try again.')),
      );
    } finally {
      if (mounted) setState(() => _freeing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final range = _offline.range;
    final space = _space;
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          leading: const Icon(AppIcons.availableOffline),
          title: const Text('Available offline'),
          subtitle: widget.explained(
            range.on
                ? 'Read recent mail in full without a connection. '
                      'Never attachments.'
                : 'Off: emails show their preview until opened online.',
            OfflineMailSettings.explanation,
          ),
          trailing: CitusSelect<OfflineRange>(
            key: const ValueKey('offline-range'),
            value: range,
            tooltip: 'How far back mail is available offline',
            options: [
              for (final r in OfflineRange.values)
                CitusSelectOption(r, OfflineMailSettings.label(r)),
            ],
            onChanged: (r) => setState(() => _offline.range = r),
          ),
        ),
        if (space != null && (range.on || space.count > 0))
          Padding(
            padding: const EdgeInsets.fromLTRB(72, 0, 16, 8),
            child: CitusCard(
              muted: true,
              margin: EdgeInsets.zero,
              padding: const EdgeInsets.symmetric(
                horizontal: CitusSpace.l,
                vertical: CitusSpace.s,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Offline mail: ${MailText.size(space.bytes)}',
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                  ),
                  CitusButton(
                    key: const ValueKey('offline-free'),
                    variant: CitusButtonVariant.outline,
                    size: CitusSize.sm,
                    onPressed: _freeing || space.count == 0 ? null : _free,
                    child: const Text('Free up space'),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
