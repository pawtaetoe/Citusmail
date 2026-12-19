// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/foundation.dart';
import 'package:mail_sync/mail_sync.dart';
import 'package:mail_view/mail_view.dart';

import '../../../core/text/mail_text.dart';

/// Why a tapped attachment didn't download, in the user's words.
enum AttachmentProblem {
  offline(NeedsConnection.attachment),
  network('Can\'t reach the server. Check your connection and try again.'),
  signIn('The sign-in has ended. Sign in again from the account menu.'),
  password('The server didn\'t accept your password.'),
  refused('The server refused the connection for security reasons.'),
  server('The server had a problem. Try again later.'),
  tooLarge('This email is too large to download on this device.'),
  gone('This email is no longer on the server.'),
  folderChanged(
    'The folder changed on the server. Try again after the next sync.',
  ),
  missing('The email downloaded, but this file wasn\'t in it.'),
  failed('Couldn\'t download this file. Try again.');

  const AttachmentProblem(this.message);

  final String message;

  /// Trying again could work without the user changing anything else.
  bool get canRetry => switch (this) {
    tooLarge || gone || signIn || password || refused || missing => false,
    offline || network || server || folderChanged || failed => true,
  };
}

/// What one tap on an attachment came to.
sealed class AttachmentFetch {
  const AttachmentFetch();
}

final class AttachmentFetched extends AttachmentFetch {
  const AttachmentFetched(this.attachment);

  final AttachmentView attachment;
}

final class AttachmentFetchFailed extends AttachmentFetch {
  const AttachmentFetchFailed(this.problem);

  final AttachmentProblem problem;
}

/// Downloads the email behind an attachment the user tapped, one tap at a
/// time, and hands back that attachment so the same tap opens it. Nothing
/// here runs unless [fetch] is called from a tap: no prefetching.
final class AttachmentDownload extends ChangeNotifier {
  AttachmentDownload({
    required this._download,
    required this._offline,
    required this._usesOAuth,
  });

  /// Downloads the whole email; its attachments, or null if it still
  /// isn't whole afterwards.
  final Future<List<AttachmentView>?> Function() _download;
  final bool Function() _offline;
  final bool Function() _usesOAuth;

  /// The file being downloaded, for its progress; null when idle.
  String? get pending => _pending;
  String? _pending;

  bool _disposed = false;

  /// Downloads for the tapped [fileName]. Null while another tap is still
  /// downloading (taps are not queued).
  Future<AttachmentFetch?> fetch(String fileName) async {
    if (_pending != null) return null;
    if (_offline()) {
      return const AttachmentFetchFailed(AttachmentProblem.offline);
    }
    _set(fileName);
    try {
      final attachments = await _download();
      final found = attachments
          ?.where((a) => a.fileName == fileName)
          .firstOrNull;
      return found == null
          ? const AttachmentFetchFailed(AttachmentProblem.missing)
          : AttachmentFetched(found);
    } on BodyUnavailableException catch (e) {
      return AttachmentFetchFailed(switch (e.problem) {
        BodyProblem.tooLarge => AttachmentProblem.tooLarge,
        BodyProblem.gone => AttachmentProblem.gone,
        BodyProblem.folderChanged => AttachmentProblem.folderChanged,
      });
    } on SyncWorkerException catch (e) {
      return AttachmentFetchFailed(switch (e.failure.kind) {
        SyncFailureKind.network =>
          _offline() ? AttachmentProblem.offline : AttachmentProblem.network,
        SyncFailureKind.authentication =>
          _usesOAuth() ? AttachmentProblem.signIn : AttachmentProblem.password,
        SyncFailureKind.security => AttachmentProblem.refused,
        SyncFailureKind.server => AttachmentProblem.server,
      });
    } on Object catch (error, stack) {
      // A bug (parsing, the store): reported, and the tap can be retried.
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'citusmail',
          context: ErrorDescription('while downloading an attachment'),
        ),
      );
      return const AttachmentFetchFailed(AttachmentProblem.failed);
    } finally {
      _set(null);
    }
  }

  void _set(String? fileName) {
    if (_disposed) return;
    _pending = fileName;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
