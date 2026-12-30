// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_compose/mail_compose.dart';
import 'package:mail_store/mail_store.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/list_note.dart';
import '../../../core/widgets/ui/ui.dart';
import '../state/mail_controller.dart';

/// The Drafts list of an account with no Drafts folder on its server:
/// the drafts kept on this device, each opened again in compose on a tap.
final class DeviceDraftsView extends StatelessWidget {
  const DeviceDraftsView({
    super.key,
    required this.controller,
    required this.accountId,
    this.endSpace = 0,
  });

  final MailController controller;
  final AccountId accountId;

  // Room after the last row for a floating button.
  final double endSpace;

  static const note =
      "This account's server has no Drafts folder, so these drafts are "
      'kept only on this device.';

  @override
  Widget build(BuildContext context) {
    final drafts = controller.deviceDrafts.of(accountId);
    if (drafts.isEmpty) {
      return const EmptyState(
        icon: AppIcons.drafts,
        text: 'No drafts on this device.',
      );
    }
    // The rows' ink shows over the list's own background.
    return Material(
      type: MaterialType.transparency,
      child: ListView.separated(
        padding: endSpace > 0 ? EdgeInsets.only(bottom: endSpace) : null,
        itemCount: drafts.length + 1,
        separatorBuilder: (_, i) =>
            i == 0 ? const SizedBox.shrink() : const Divider(indent: 16),
        itemBuilder: (context, i) => i == 0
            ? const ListNote(note)
            : _DraftTile(draft: drafts[i - 1], controller: controller),
      ),
    );
  }
}

final class _DraftTile extends StatelessWidget {
  const _DraftTile({required this.draft, required this.controller});

  final Draft draft;
  final MailController controller;

  @override
  Widget build(BuildContext context) {
    final subject = draft.subject.trim();
    final preview = draft.body.trim().replaceAll(RegExp(r'\s+'), ' ');
    return ListTile(
      key: ValueKey('device-draft-${draft.id}'),
      leading: Icon(
        AppIcons.drafts,
        color: Theme.of(context).colorScheme.primary,
      ),
      title: Text(
        subject.isEmpty ? '(no subject)' : subject,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [
          if (draft.to.isNotEmpty)
            'To ${draft.to.map((a) => a.address).join(', ')}'
          else
            'No recipients yet',
          if (preview.isNotEmpty) preview,
        ].join('\n'),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      isThreeLine: preview.isNotEmpty,
      onTap: () => controller.deviceDrafts.open(draft),
      trailing: CitusButton.icon(
        tooltip: 'Delete draft',
        icon: AppIcons.delete,
        onPressed: () => controller.deviceDrafts.delete(draft),
      ),
    );
  }
}
