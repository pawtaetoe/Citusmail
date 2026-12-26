// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';

/// Link protection services rewrite every link in a message so a click
/// passes their check first: Outlook and Hotmail (Safe Links), Proofpoint,
/// Google and Barracuda. The real destination is inside the rewritten
/// address. Checks compare what a link shows with where it really goes,
/// so they look through these wrappers. Each one is recognised only on
/// its own service's exact host, so a lookalike can't use this to hide.
abstract final class LinkWrappers {
  /// The addresses [link] may lead to once its protection wrappers (up to
  /// three, nested) are taken off; [link] itself when it has none. More
  /// than one when a wrapper names several: which one opens is up to the
  /// service.
  static Set<Uri> unwrap(Uri link) {
    var current = {link};
    for (var i = 0; i < 3; i++) {
      current = {for (final link in current) ..._inner(link)};
    }
    return current;
  }

  static List<Uri> _inner(Uri link) {
    final host = link.host.toLowerCase();
    final Iterable<String> targets;
    if (host.endsWith('.safelinks.protection.outlook.com')) {
      targets = _parameters(link, 'url');
    } else if (host == 'urldefense.proofpoint.com' &&
        link.path.startsWith('/v2/url')) {
      // u=https-3A__example.com_path : "-" is "%", "_" is "/".
      targets = _parameters(link, 'u').map(_proofpointTarget);
    } else if (host == 'urldefense.com' && link.path.startsWith('/v3/__')) {
      targets = [?_urlDefenseV3Target(link.toString())];
    } else if ((host == 'www.google.com' || host == 'google.com') &&
        link.path == '/url') {
      targets = [..._parameters(link, 'q'), ..._parameters(link, 'url')];
    } else if (host == 'linkprotect.cudasvc.com' && link.path == '/url') {
      targets = _parameters(link, 'a');
    } else {
      return [link];
    }
    final inner = [for (final target in targets) ?_webAddress(target)];
    return inner.isEmpty ? [link] : inner;
  }

  static Uri? _webAddress(String text) {
    final uri = Uri.tryParse(text.trim());
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return null;
    }
    return uri;
  }

  // Bytes that aren't UTF-8 become U+FFFD, so they can't hide the rest.
  static const _lenientUtf8 = Utf8Codec(allowMalformed: true);

  // Every value of the parameter, as a link can repeat it.
  static List<String> _parameters(Uri link, String name) => [
    for (final pair in link.query.split('&'))
      ?Uri.splitQueryString(pair, encoding: _lenientUtf8)[name],
  ];

  // What decoding would refuse, or read as a space.
  static final _notEscaped = RegExp(r'[+\u0080-\uFFFF]+|%(?![0-9A-Fa-f]{2})');

  static String _proofpointTarget(String u) => Uri.decodeQueryComponent(
    u
        .replaceAll('-', '%')
        .replaceAll('_', '/')
        .replaceAllMapped(_notEscaped, (m) => Uri.encodeComponent(m[0]!)),
    encoding: _lenientUtf8,
  );

  // The destination, then the bytes left out of it, in base64. Its "?"
  // and "#" may be plain, so the whole link is searched, not its path.
  static final _v3 = RegExp(r'^https?://[^/]*/v3/__(.*?)__;([^!]*)');

  // "*" stands for one left-out byte, "**A" for 2, "**B" for 3, and so on.
  static final _v3LeftOut = RegExp(r'\*(?:\*([A-Za-z0-9_-]))?');
  static const _v3Lengths =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';

  static String? _urlDefenseV3Target(String link) {
    final match = _v3.firstMatch(link);
    if (match == null) return null;
    final bytes = _base64Bytes(match[2]!);
    var next = 0;
    return match[1]!.replaceAllMapped(_v3LeftOut, (m) {
      final run = m[1];
      final end = next + (run == null ? 1 : _v3Lengths.indexOf(run) + 2);
      if (end > bytes.length) return m[0]!;
      final text = bytes.sublist(next, end).map(_urlByte).join();
      next = end;
      return text;
    });
  }

  // None when it isn't base64: the destination then keeps its stars.
  static List<int> _base64Bytes(String text) {
    try {
      return base64Url.decode(base64Url.normalize(text));
    } on FormatException {
      return const [];
    }
  }

  // Letters of other alphabets are percent-encoded, as in any address.
  static String _urlByte(int byte) => byte < 0x80
      ? String.fromCharCode(byte)
      : '%${byte.toRadixString(16).toUpperCase()}';
}
