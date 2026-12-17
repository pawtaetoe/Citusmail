// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../../../core/theme/citusmail_theme.dart';
import 'sidebar_entries.dart';
import 'sidebar_fold.dart';

/// A page the sidebar opens (Subscriptions, Clean up…).
typedef SidebarFeature = ({IconData icon, String label, WidgetBuilder page});

/// A folding group of pages, such as "Tools".
typedef SidebarFeatureGroup = ({
  String id,
  String title,
  List<SidebarFeature> pages,
});

/// Pages about your mail, apart from the places to read it: below the
/// accounts, under small muted headings, so they read as features, not
/// folders. Each group folds (folded at first; remembered).
final class SidebarFeaturePanel extends StatelessWidget {
  const SidebarFeaturePanel({
    super.key,
    required this.memory,
    required this.groups,
    required this.onOpen,
  });

  final SidebarOpenSet memory;
  final List<SidebarFeatureGroup> groups;
  final void Function(WidgetBuilder page) onOpen;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: CitusSpace.l),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final group in groups)
          SidebarFold(
            key: ValueKey('group-${group.id}'),
            memory: memory,
            id: group.id,
            header: (open, toggle) => SidebarFoldHeader(
              title: group.title,
              what: group.title,
              open: open,
              onToggle: toggle,
              heading: true,
            ),
            children: [
              for (final page in group.pages)
                SidebarEntry(
                  icon: page.icon,
                  label: page.label,
                  indent: 1,
                  onTap: () => onOpen(page.page),
                ),
            ],
          ),
      ],
    ),
  );
}
