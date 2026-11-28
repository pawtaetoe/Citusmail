// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:mail_embed/mail_embed.dart';
import 'package:mail_store/mail_store.dart';

import 'write_steps.dart';

/// Makes and stores each email's vector (package:mail_embed) where the
/// email is stored: in the sync worker, inside its time-sized write
/// steps, so the screen never waits for it. Each email is embedded once
/// (again when its body arrives, or with a new model).
///
/// The model is loaded only when there is something to embed, in this
/// isolate ([LazyEmbedder]), and dropped after a few idle minutes.
final class MailVectors {
  MailVectors(this._store, this.model);

  final MailStore _store;

  /// The model, loaded when needed.
  final LazyEmbedder model;

  /// The embedder, loading the model if needed; null when it can't be.
  Future<MailEmbedder?> ready() => model.acquire();

  /// Makes the vectors of summaries just stored as [ids] (in the order
  /// of [summaries]), from the sender's name, the subject and the
  /// preview. Synchronous: called inside a write step.
  void stored(
    MailEmbedder embedder,
    List<MessageId> ids,
    List<MessageSummary> summaries,
  ) {
    final tag = embeddingTag(embedder.asset);
    _store.vectors.save([
      for (final (i, s) in summaries.indexed)
        if (i < ids.length)
          (
            id: ids[i],
            model: tag,
            fromBody: false,
            vector: embedder.embedStored(
              senderName: s.from?.displayName,
              subject: s.subject ?? '',
              body: s.snippet ?? '',
            ),
          ),
    ]);
  }

  /// The body of [id] was stored: its vector is made again from the
  /// body (the first pieces of its text).
  Future<void> bodyStored(MessageId id) async {
    final embedder = await ready();
    if (embedder == null) return;
    embedTexts(embedder, _store.vectors.texts([id]));
  }

  /// Makes and stores the vectors of [texts], in one transaction.
  /// Synchronous: called inside a write step.
  void embedTexts(MailEmbedder embedder, List<VectorText> texts) {
    if (texts.isEmpty) return;
    final tag = embeddingTag(embedder.asset);
    _store.vectors.save([
      for (final t in texts)
        (
          id: t.id,
          model: tag,
          fromBody: t.fromBody,
          vector: embedder.embedStored(
            senderName: t.senderName,
            subject: t.subject,
            body: t.text,
          ),
        ),
    ]);
  }
}

/// How fast the backfill may go now: the gap between two write steps;
/// null when it must stop (on battery, power saving, charging stopped).
typedef BackfillPace = Duration?;

/// Asked before each page of the backfill: may it go on, and how fast.
typedef BackfillPolicy = FutureOr<BackfillPace> Function();

/// What a backfill did.
final class BackfillResult {
  const BackfillResult({
    required this.embedded,
    required this.left,
    required this.stoppedEarly,
    required this.busy,
  });

  /// Emails embedded in this run.
  final int embedded;

  /// Emails still waiting (for the next run).
  final int left;

  /// The policy (or the caller) stopped it before the end.
  final bool stoppedEarly;

  /// Time spent embedding and storing (not the pauses between steps).
  final Duration busy;

  @override
  String toString() =>
      'BackfillResult($embedded embedded, $left left'
      '${stoppedEarly ? ', stopped' : ''}, ${busy.inMilliseconds} ms busy)';
}

/// Embeds the stored emails that have no vector yet (mail stored before
/// this version, by the Android background check, or whose body came
/// later), newest first, in short write steps ([WriteSteps], about 8 ms
/// each) with a pause after each, so sync and the screen's writes never
/// wait long. Asks [BackfillPolicy] before each page whether it may go
/// on: on Android only while charging (and not in power saving), on a
/// desktop on mains power. Resumable: every step is stored, and the next
/// run starts with what is left.
final class VectorBackfill {
  VectorBackfill(
    this._store,
    this._vectors, {
    this.page = 400,
    WriteSteps? steps,
  }) : _steps = steps ?? WriteSteps(initial: 16, max: 64);

  final MailStore _store;
  final MailVectors _vectors;
  final WriteSteps _steps;

  /// Emails read per query; each is then embedded a write step at a time.
  final int page;

  /// Runs until nothing is left, [policy] says stop, [stopped] is true,
  /// or [max] emails are done. With [since], only mail received since
  /// then (a bounded catch-up of recent mail).
  Future<BackfillResult> run({
    required BackfillPolicy policy,
    bool Function()? stopped,
    int? max,
    DateTime? since,
  }) async {
    var embedded = 0;
    var early = false;
    final busy = Stopwatch();
    VectorCursor? after;
    bool halt() => stopped?.call() ?? false;
    outer:
    while (true) {
      if (max != null && embedded >= max) break;
      if (halt()) {
        early = true;
        break;
      }
      final pace = await policy();
      if (pace == null || halt()) {
        early = true;
        break;
      }
      final embedder = await _vectors.ready();
      if (embedder == null) {
        early = true;
        break;
      }
      final tag = embeddingTag(embedder.asset);
      busy.start();
      var texts = _store.vectors.pending(
        model: tag,
        limit: max == null ? page : (max - embedded).clamp(1, page),
        after: after,
      );
      busy.stop();
      if (since != null) {
        final recent = texts.where((t) => !t.receivedAt.isBefore(since));
        if (recent.length < texts.length) {
          texts = recent.toList();
          if (texts.isEmpty) break;
        }
      }
      if (texts.isEmpty) break;
      after = (receivedAt: texts.last.receivedAt, id: texts.last.id);
      var done = 0;
      await _steps.run(
        texts,
        (part) {
          busy.start();
          _vectors.embedTexts(embedder, part);
          busy.stop();
          done += part.length;
        },
        pause: pace,
        stop: halt,
      );
      embedded += done;
      if (done < texts.length) {
        early = true;
        break outer;
      }
      if (since != null && texts.length < page) break;
    }
    return BackfillResult(
      embedded: embedded,
      left: _left(),
      stoppedEarly: early,
      busy: busy.elapsed,
    );
  }

  int _left() {
    final tag = _vectors.model.tag;
    return tag == null ? -1 : _store.vectors.pendingCount(model: tag);
  }
}
