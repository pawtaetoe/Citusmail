// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_store/mail_store.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/theme/motion.dart';
import '../../../core/widgets/page_scaffold.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../../services/app_services.dart';

/// Settings > Images: the senders whose images load without asking.
final class ImageSendersPage extends StatefulWidget {
  const ImageSendersPage({super.key, required this.services});

  final AppServices services;

  @override
  State<ImageSendersPage> createState() => _ImageSendersPageState();
}

final class _ImageSendersPageState extends State<ImageSendersPage> {
  ImageSenderRepository get _senders => widget.services.store.imageSenders;

  /// Removed, but kept in the store while Undo is offered, so undoing
  /// leaves nothing behind (no removal for the other devices to apply).
  final _removing = <int>{};

  void _remove(ImageSender sender) {
    final senders = _senders;
    setState(() => _removing.add(sender.id));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        undoSnackBar(
          content: Text('Images from ${sender.address} will ask first.'),
          onUndo: () {
            if (mounted) setState(() => _removing.remove(sender.id));
          },
        ),
      ).closed.then((reason) {
        if (reason == SnackBarClosedReason.action) return;
        senders.remove(sender.id);
        if (mounted) setState(() => _removing.remove(sender.id));
      });
  }

  @override
  Widget build(BuildContext context) {
    final senders = [
      for (final sender in _senders.all())
        if (!_removing.contains(sender.id)) sender,
    ];
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return PageScaffold(
      title: 'Images',
      boundBody: true,
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              'Images are hidden until you load them, so senders can\'t see '
              'when you open their mail. Images from these senders load '
              'automatically, when your mail server confirms the mail is '
              'really from them. Tracking pixels are never loaded.',
              style: TextStyle(color: muted),
            ),
          ),
          if (senders.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'No senders yet. Choose "Always from this sender" on a message.',
                style: TextStyle(color: muted),
              ),
            ),
          for (final sender in senders)
            ListTile(
              leading: const Icon(AppIcons.image),
              title: Text(sender.address),
              trailing: CitusButton(
                variant: CitusButtonVariant.link,
                onPressed: () => _remove(sender),
                child: Text(
                  'Remove',
                  semanticsLabel: 'Remove ${sender.address}',
                ),
              ),
            ),
        ],
      ),
    );
  }
}
