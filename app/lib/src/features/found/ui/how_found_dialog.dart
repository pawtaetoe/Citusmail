// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../../services/app_services.dart';
import '../../settings/ui/feature_settings.dart';

/// "How is this found?": [text], then the read-ahead switch when [services] is given.
final class HowFoundDialog extends StatelessWidget {
  const HowFoundDialog({super.key, required this.text, this.services});

  final String text;

  /// Without it, [text] is a muted description and there is no switch.
  final AppServices? services;

  static Future<void> show(
    BuildContext context, {
    required String text,
    AppServices? services,
  }) => showDialog<void>(
    context: context,
    builder: (_) => HowFoundDialog(text: text, services: services),
  );

  @override
  Widget build(BuildContext context) {
    final services = this.services;
    return CitusDialog(
      title: const Text('How is this found?'),
      description: services == null ? text : null,
      content: services == null
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(text),
                const SizedBox(height: CitusSpace.m),
                // Its own switch, here where it fills the page.
                AutoReadSwitch(services: services),
              ],
            ),
      actions: [
        CitusButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('OK'),
        ),
      ],
    );
  }
}
