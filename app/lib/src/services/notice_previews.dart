// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_view/mail_view.dart';

/// Downloads a message's text into the store, never its attachments.
typedef NoticeTextLoader = Future<void> Function(MessageId messageId);

/// The start of each email's text, for its notification. Most servers
/// send no preview with a new email, so its text is downloaded first.
abstract final class NoticePreviews {
  /// Texts downloaded at most for one announcement, newest first.
  static const maxDownloads = 10;

  /// Notifications wait at most this long for downloads, and again for
  /// reading them: hostile HTML can take minutes.
  static const patience = Duration(seconds: 6);

  /// Larger texts are not parsed for a few lines of preview.
  static const maxBytes = 256 * 1024;

  /// Characters kept of each text: more than any notification shows.
  static const _maxLength = 1000;

  /// The texts of [messages] (oldest first), from their stored bodies.
  /// Those with neither a body nor a preview are downloaded with [load].
  /// Never throws: a message without text is left out.
  static Future<Map<MessageId, String>> of(
    MailStore store,
    List<StoredMessage> messages, {
    NoticeTextLoader? load,
    Duration patience = patience,
  }) async {
    try {
      if (load != null) {
        final missing = [
          for (final m in messages.reversed)
            if ((m.snippet ?? '').trim().isEmpty &&
                store.messages.body(m.id) == null)
              m.id,
        ].take(maxDownloads).toList();
        if (missing.isNotEmpty) {
          await _download(missing, load, patience);
        }
      }
      final bodies = <int, Uint8List>{
        for (final m in messages)
          if (store.messages.body(m.id) case final raw?
              when raw.length <= maxBytes)
            m.id.value: raw,
      };
      if (bodies.isEmpty) return const {};
      final texts = await compute(_texts, bodies).timeout(patience);
      return {
        for (final MapEntry(:key, :value) in texts.entries)
          MessageId(key): value,
      };
    } on Object catch (e) {
      debugPrint('notification previews: ${e.runtimeType}');
      return const {};
    }
  }

  static Future<void> _download(
    List<MessageId> ids,
    NoticeTextLoader load,
    Duration patience,
  ) async {
    var late = false;
    Future<void> all() async {
      for (final id in ids) {
        if (late) return;
        try {
          await load(id);
        } on Object catch (e) {
          // Offline, or gone from the server: shown without its text.
          debugPrint('notification text: ${e.runtimeType}');
        }
      }
    }

    await all().timeout(patience, onTimeout: () => late = true);
  }

  static Map<int, String> _texts(Map<int, Uint8List> bodies) {
    final texts = <int, String>{};
    for (final MapEntry(key: id, value: raw) in bodies.entries) {
      try {
        final text = clean(MessageView.parse(raw).body.plainText);
        if (text.isNotEmpty) {
          texts[id] = text.length > _maxLength
              ? text.substring(0, _maxLength)
              : text;
        }
      } on Object {
        // Unreadable: shown without its text.
      }
    }
    return texts;
  }

  /// [text] on one line, without the invisible characters that senders
  /// pad their preview text with.
  static String clean(String text) =>
      text.replaceAll(_invisible, '').replaceAll(RegExp(r'\s+'), ' ').trim();

  // Soft hyphen, grapheme joiner, zero-width space, word joiner, BOM.
  // Not U+200D or U+200C: emoji and some scripts need them.
  static final _invisible = RegExp('[\u00AD\u034F\u200B\u2060\uFEFF]');
}
