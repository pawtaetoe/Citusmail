// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:typed_data';

import 'package:mail_protocol/mail_protocol.dart' show tryDecodeComponent;

import 'image_header.dart';

/// An image part of the message, found by its Content-ID.
typedef ContentIdImage = ({Uint8List bytes, String mimeType});

/// Looks up `cid:` images; returns null if there is no such image part.
typedef ContentIdResolver = ContentIdImage? Function(String contentId);

/// Resolves the images of email HTML and decides which are shown.
final class HtmlImages {
  const HtmlImages({required this.maxBytes, this.resolveContentId});

  /// Embedded images larger than this are left out.
  final int maxBytes;
  final ContentIdResolver? resolveContentId;

  /// Which images inside a message are shown.
  ContentIdImage? safe(ContentIdImage image) {
    final type = image.mimeType.toLowerCase() == 'image/jpg'
        ? 'image/jpeg'
        : image.mimeType.toLowerCase();
    if (!_imageTypes.contains(type)) return null; // never SVG
    if (image.bytes.length > maxBytes) return null;
    // The bytes decide, not the label: a readable header of an allowed
    // type and a size safe to decode.
    final info = ImageHeader.read(image.bytes);
    if (info == null) return null;
    return (bytes: image.bytes, mimeType: info.mimeType);
  }

  static const _imageTypes = {
    'image/png',
    'image/jpeg',
    'image/gif',
    'image/webp',
  };

  /// The image a `cid:` or `data:` address holds, if it is one to show.
  ContentIdImage? embedded(String src) {
    final lower = src.toLowerCase();
    ContentIdImage? image;
    if (lower.startsWith('cid:')) {
      final id = tryDecodeComponent(src.substring(4).trim());
      if (id == null) return null; // broken percent-encoding
      image = resolveContentId?.call(id.replaceAll(RegExp(r'^<|>$'), ''));
    } else if (lower.startsWith('data:')) {
      image = _dataUri(src);
    }
    if (image == null) return null;
    return safe(image);
  }

  /// A remote image's address as https, or null for anything else
  /// (`cid:`, `data:`, relative or unusable addresses).
  static Uri? remoteUrl(String src) {
    if (src.isEmpty || src.length > 4096) return null;
    var text = src;
    if (text.startsWith('//')) text = 'https:$text';
    final uri = Uri.tryParse(text);
    if (uri == null || uri.host.isEmpty) return null;
    return switch (uri.scheme.toLowerCase()) {
      'https' => uri,
      'http' => uri.replace(scheme: 'https'),
      _ => null,
    };
  }

  /// `data:image/png;base64,...` only.
  ContentIdImage? _dataUri(String src) {
    final comma = src.indexOf(',');
    if (comma < 0) return null;
    final meta = src.substring(5, comma).toLowerCase().split(';');
    if (!meta.contains('base64')) return null;
    final encoded = src.substring(comma + 1).replaceAll(RegExp(r'\s'), '');
    if (encoded.length > maxBytes * 4 ~/ 3 + 4) return null;
    try {
      return (bytes: base64.decode(encoded), mimeType: meta.first.trim());
    } on FormatException {
      return null;
    }
  }
}
