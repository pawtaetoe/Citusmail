// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_store/mail_store.dart' show SignOff;

import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/ui/ui.dart';

enum SignOffAction { none, write, manage }

/// The sign-off at the end of the message, marked as such: a select
/// above it says which it is and offers the others, none, a new one, or
/// managing the list (tapping the text opens it too).
final class SignOffBlock extends StatelessWidget {
  const SignOffBlock({
    super.key,
    required this.menu,
    required this.signOff,
    required this.signOffs,
    required this.onSelected,
  });

  final MenuController menu;
  final SignOff? signOff;
  final List<SignOff> signOffs;
  final ValueChanged<Object> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = CitusTokens.of(context);
    final current = signOff;
    final label = switch (current) {
      null => signOffs.isEmpty ? 'Add a sign-off' : 'No sign-off',
      final s when !s.isSaved => 'Sign-off: this email only',
      final s => 'Sign-off: ${s.name}',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: CitusSpace.s),
        CitusMenu(
          controller: menu,
          items: [
            for (final s in signOffs)
              CitusMenuItem(
                checked: current?.id == s.id,
                onSelected: () => onSelected(s),
                child: Text(s.name),
              ),
            CitusMenuItem(
              checked: current == null,
              onSelected: () => onSelected(SignOffAction.none),
              child: const Text('None'),
            ),
            const CitusMenuSeparator(),
            CitusMenuItem(
              icon: AppIcons.add,
              onSelected: () => onSelected(SignOffAction.write),
              child: const Text('Write a new sign-off…'),
            ),
            CitusMenuItem(
              icon: AppIcons.settings,
              onSelected: () => onSelected(SignOffAction.manage),
              child: const Text('Manage sign-offs…'),
            ),
          ],
          builder: (context, controller) => CitusSelectTrigger(
            buttonKey: const ValueKey('compose-sign-off'),
            tooltip: 'Choose the sign-off (signature)',
            icon: AppIcons.signOff,
            size: CitusSize.sm,
            label: label,
            open: controller.isOpen,
            onPressed: controller.toggleOpen,
          ),
        ),
        if (current != null)
          GestureDetector(
            onTap: menu.open,
            child: Container(
              key: const ValueKey('compose-sign-off-text'),
              margin: const EdgeInsets.only(top: CitusSpace.s, bottom: 4),
              padding: const EdgeInsets.only(left: CitusSpace.m),
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(color: tokens.border, width: 2),
                ),
              ),
              child: Text(
                current.block,
                style: theme.textTheme.bodyLarge?.copyWith(height: 1.45),
              ),
            ),
          ),
        const SizedBox(height: CitusSpace.m),
      ],
    );
  }
}
