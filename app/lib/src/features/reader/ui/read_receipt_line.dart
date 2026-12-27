// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_store/mail_store.dart';

import '../../../core/text/mail_text.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../inbox/state/mail_controller.dart';
import '../state/read_by.dart';
import 'email_page.dart';

/// Under the header of a sent message that asked for a read receipt and
/// got one: "Read on Nov 6, 3:42 PM", or, sent to several people, one
/// "Read by Ana on …" line each. A tap opens the receipt. Shows nothing
/// until someone's mail app says it was read.
final class ReadReceiptLine extends StatelessWidget {
  const ReadReceiptLine({
    super.key,
    required this.controller,
    required this.message,
  });

  final MailController controller;
  final StoredMessage message;

  @override
  Widget build(BuildContext context) {
    if (controller.receiptsFor(message) == null) {
      return const SizedBox.shrink(); // not the user's, or didn't ask
    }
    final reads = controller.readsOf(message);
    if (reads.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Padding(
      // Lined up with the sender's name, beside the avatar.
      padding: const EdgeInsets.only(left: 48, top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final read in reads)
            CitusFocusRing(
              radius: CitusTokens.radiusItem,
              child: InkWell(
                borderRadius: BorderRadius.circular(CitusTokens.radiusItem),
                onTap: read.report == null ? null : () => _open(context, read),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(AppIcons.markAllRead, size: 16, color: muted),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          _text(context, read),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: muted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  static String _text(BuildContext context, ReadBy read) {
    final when = MailText.dayAndTime(context, read.at);
    return read.name == null
        ? 'Read on $when'
        : 'Read by ${read.name} on $when';
  }

  /// Opens the receipt on its own page; Back returns to the sent message.
  Future<void> _open(BuildContext context, ReadBy read) async {
    final report = read.report;
    if (report == null) return;
    // This line goes away once the receipt opens, so the page is pushed
    // first.
    final closed = Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            EmailPage(controller: controller, title: 'Read receipt'),
      ),
    );
    await controller.open(report);
    await closed;
    await controller.open(message);
  }
}
