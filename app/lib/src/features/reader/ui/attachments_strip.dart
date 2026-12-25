// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_trust/mail_trust.dart';
import 'package:mail_view/mail_view.dart';

import '../../../core/text/mail_text.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/ui/ui.dart';
import 'trust_banner.dart';

final class AttachmentsStrip extends StatelessWidget {
  const AttachmentsStrip({
    super.key,
    required this.attachments,
    required this.trust,
    required this.onSave,
  });

  final List<AttachmentView> attachments;
  final TrustReport trust;
  final void Function(AttachmentView attachment) onSave;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final attachment in attachments)
        _chip(context, attachment, trust.attachment(attachment.fileName)),
    ],
  );

  Widget _chip(
    BuildContext context,
    AttachmentView attachment,
    AttachmentVerdict? verdict,
  ) {
    final style = verdict == null
        ? null
        : TrustStyle.of(context, verdict.level);
    return CitusChip(
      icon: style?.icon ?? AppIcons.attachment,
      background: style?.background,
      foreground: style?.foreground,
      label: Text(
        '${attachment.displayName} · ${MailText.size(attachment.approximateSize)}',
      ),
      tooltip: verdict == null ? 'Save to Downloads' : verdict.reason,
      onPressed: () => onSave(attachment),
    );
  }
}
