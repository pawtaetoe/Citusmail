// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/motion/motion.dart';
import '../../../core/widgets/ui/ui.dart';

/// "Show original": the raw message in a scrollable, selectable view.
final class OriginalDialog extends StatelessWidget {
  const OriginalDialog({
    super.key,
    required this.text,
    required this.cut,
    required this.onSave,
  });

  final String text;

  /// Only the start is shown (very large message).
  final bool cut;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final split = text.indexOf(RegExp(r'\r?\n\r?\n'));
    final headers = split < 0 ? text : text.substring(0, split);
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900, maxHeight: 760),
        child: DefaultTabController(
          length: 2,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Original message',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    CitusButton.icon(
                      tooltip: 'Copy',
                      icon: AppIcons.copy,
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.maybeOf(context);
                        await Clipboard.setData(ClipboardData(text: text));
                        messenger?.showNotice('Copied');
                      },
                    ),
                    CitusButton.icon(
                      tooltip: 'Save as .eml',
                      icon: AppIcons.save,
                      onPressed: onSave,
                    ),
                    CitusButton.icon(
                      tooltip: 'Close',
                      icon: AppIcons.close,
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              // Under the title, not spread across the wide dialog: 4 plus
              // the tab's own 16 lines the first label up with it.
              const TabBar(
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                padding: EdgeInsets.symmetric(horizontal: CitusSpace.xs),
                tabs: [
                  Tab(text: 'Headers'),
                  Tab(text: 'Source'),
                ],
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    for (final body in [headers, text])
                      SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: SelectableText(
                          body + (cut && body == text ? '\n[…]' : ''),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(fontFamily: 'monospace'),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
