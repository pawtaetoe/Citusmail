// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Shared by parsed messages and BODYSTRUCTURE, so both list the same files.

import 'content_type.dart';

/// The sender's file name, from Content-Disposition else the Content-Type
/// `name` parameter, decoded; null when missing or blank.
String? senderFilename(ContentType type, ContentDisposition? disposition) {
  final raw = disposition?.filename ?? type.parameters['name'];
  if (raw == null || raw.trim().isEmpty) return null;
  return MimeFieldParser.decodeFilename(raw.trim());
}

/// Whether a leaf part is a file rather than part of the message body.
bool isFileLeaf(
  ContentType type,
  ContentDisposition? disposition,
  String? filename,
) {
  if (disposition?.isAttachment ?? false) return true;
  if (filename != null) return !(disposition?.isInline ?? false);
  return const {'application', 'audio', 'video'}.contains(type.type) &&
      !_notFiles.contains(type.mimeType);
}

// Signatures, encryption wrappers and calendars.
const _notFiles = {
  'application/pgp-signature',
  'application/pgp-encrypted',
  'application/pkcs7-signature',
  'application/x-pkcs7-signature',
  'application/pkcs7-mime',
  'application/x-pkcs7-mime',
  'application/ics',
};
