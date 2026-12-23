// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_trust/mail_trust.dart';
import 'package:mail_view/mail_view.dart';

import '../../../core/text/mail_text.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/ui/ui.dart';
import '../state/attachment_download.dart';
import 'trust_banner.dart';

/// The files of an email whose text alone is on the device ("Available
/// offline"), listed from the server's structure. A tap downloads the
/// whole email, with a spinner on that file, and then hands the file to
/// [onDownloaded] so the same tap saves it; a failure says why, with
/// Retry when trying again could help. Nothing downloads without a tap.
final class FilesNotDownloaded extends StatefulWidget {
  const FilesNotDownloaded({
    super.key,
    required this.files,
    required this.trust,
    required this.offline,
    required this.download,
    required this.usesOAuth,
    required this.onDownloaded,
  });

  final List<FilePart> files;
  final TrustReport trust;

  /// No account can connect now.
  final bool Function() offline;

  /// Downloads the whole email: its attachments, or null if it still
  /// isn't whole (or another email is open now).
  final Future<List<AttachmentView>?> Function() download;

  /// The account signs in with OAuth (for the right sign-in message).
  final bool Function() usesOAuth;

  /// The tapped file, downloaded. Called even if this list is gone by
  /// then (the email now shows whole), so it must not use this widget's
  /// context.
  final void Function(AttachmentView attachment) onDownloaded;

  @override
  State<FilesNotDownloaded> createState() => _FilesNotDownloadedState();
}

final class _FilesNotDownloadedState extends State<FilesNotDownloaded> {
  late final _download = AttachmentDownload(
    download: () => widget.download(),
    offline: () => widget.offline(),
    usesOAuth: () => widget.usesOAuth(),
  );

  @override
  void dispose() {
    _download.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _download,
    builder: (context, _) => Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final (file, index) in FilePart.numbered(widget.files))
          if (!file.isLayoutImage)
            _chip(context, file, index, widget.trust.attachment(file.name)),
      ],
    ),
  );

  /// A file, marked as the checks judged its name, with a spinner while
  /// it downloads.
  Widget _chip(
    BuildContext context,
    FilePart file,
    int index,
    AttachmentVerdict? risky,
  ) {
    final style = risky == null ? null : TrustStyle.of(context, risky.level);
    final downloading = _download.downloading(file.name, index);
    final iconSize = CitusTokens.of(context).dense ? 14.0 : 16.0;
    return CitusChip(
      icon: style?.icon ?? AppIcons.attachment,
      avatar: downloading
          ? SizedBox.square(
              dimension: iconSize,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: style?.foreground,
                semanticsLabel: 'Downloading ${file.name}',
              ),
            )
          : null,
      background: style?.background,
      foreground: style?.foreground,
      label: Text('${file.name} · ${MailText.size(file.size)}'),
      tooltip: downloading
          ? 'Downloading…'
          : widget.offline()
          ? NeedsConnection.attachment
          : risky?.reason ?? 'Download and save',
      onPressed: downloading ? null : () => _fetch(file.name, index),
    );
  }

  Future<void> _fetch(String fileName, int index) async {
    final messenger = ScaffoldMessenger.of(context);
    final result = await _download.fetch(fileName, index);
    switch (result) {
      case null:
        return; // another file is still downloading
      case AttachmentFetched(:final attachment):
        widget.onDownloaded(attachment);
      case AttachmentFetchFailed(:final problem):
        // Gone means another email is open, or this one now shows whole.
        if (!mounted) return;
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(problem.message),
              action: problem.canRetry
                  ? SnackBarAction(
                      label: 'Retry',
                      onPressed: () {
                        if (mounted) _fetch(fileName, index);
                      },
                    )
                  : null,
            ),
          );
    }
  }
}
