// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../../../core/theme/app_icons.dart';
import '../state/mail_controller.dart';

/// A small, calm line while no account can connect, on the phone's tabs
/// that have no list header (Calendar, Tools, Folders): "Offline · 3
/// changes will sync". Nothing while online.
final class OfflineLine extends StatelessWidget {
  const OfflineLine({super.key, required this.controller});

  final MailController controller;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller.offline,
    builder: (context, offline, _) {
      if (!offline.offline) return const SizedBox.shrink();
      final color = Theme.of(context).colorScheme.onSurfaceVariant;
      return Semantics(
        liveRegion: true,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Row(
            children: [
              Icon(AppIcons.offline, size: 14, color: color),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  offline.line,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium
                      ?.copyWith(color: color),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
