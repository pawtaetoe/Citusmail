// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_lookup/mail_lookup.dart';
import 'package:mail_trust/mail_trust.dart';
import 'package:mail_view/mail_view.dart';

import '../../../core/text/mail_text.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/motion/motion.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../inbox/state/mail_controller.dart';
import 'attachment_save_flow.dart';
import 'trust_banner.dart';

/// The files of an email whose text alone is on the device ("Available
/// offline"), listed from the server's structure: a tap downloads the
/// whole email (online; then they show as usual, checked), or says it
/// needs a connection.
final class FilesNotDownloaded extends StatelessWidget {
  const FilesNotDownloaded({
    super.key,
    required this.controller,
    required this.reader,
  });

  final MailController controller;
  final ReaderReady reader;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final file in reader.files)
        if (!file.isLayoutImage)
          _chip(context, file, reader.trust.attachment(file.name)),
    ],
  );

  /// A file, marked as the checks judged its name.
  Widget _chip(BuildContext context, FilePart file, AttachmentVerdict? risky) {
    final style = risky == null ? null : TrustStyle.of(context, risky.level);
    return CitusChip(
      icon: style?.icon ?? AppIcons.attachment,
      background: style?.background,
      foreground: style?.foreground,
      label: Text('${file.name} · ${MailText.size(file.size)}'),
      tooltip: controller.offline.value.offline
          ? NeedsConnection.attachment
          : risky?.reason ?? 'Download',
      onPressed: () => _download(context),
    );
  }

  Future<void> _download(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    void needsConnection() => messenger.showNotice(NeedsConnection.attachment);
    if (controller.offline.value.offline) return needsConnection();
    try {
      await controller.readerController.downloadWhole(reader);
    } on Object {
      needsConnection();
    }
  }
}

final class AttachmentsStrip extends StatelessWidget {
  const AttachmentsStrip({
    super.key,
    required this.attachments,
    required this.trust,
    this.virusTotal,
    this.offline = false,
  });

  final List<AttachmentView> attachments;
  final TrustReport trust;

  /// No account can connect (VirusTotal needs one).
  final bool offline;

  /// VirusTotal by file hash, when the user turned it on.
  final Future<VirusTotalReport> Function(List<int> bytes)? virusTotal;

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
      onPressed: () => _save(context, attachment, verdict),
    );
  }

  Future<void> _save(
    BuildContext context,
    AttachmentView attachment,
    AttachmentVerdict? verdict,
  ) => AttachmentSaveFlow.save(
    context,
    fileName: attachment.fileName,
    bytes: attachment.bytes,
    verdict: verdict,
    virusTotal: virusTotal,
    offline: offline,
  );
}
