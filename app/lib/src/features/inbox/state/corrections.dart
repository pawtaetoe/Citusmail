// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:mail_sort/mail_sort.dart';
import 'package:mail_store/mail_store.dart';

import '../../../services/app_settings.dart';

/// What the app learned from the user's corrections ("Not a
/// subscription", "Not a delivery", "Not a booking", "Not an account",
/// "Not an appointment", and "List again"), kept in the settings store on the device. Found
/// items that look like ones the user rejected are left out
/// ([vetoed]); nothing is ever added.
///
/// Off ("Learn from my corrections" in Settings, Advanced), nothing is
/// learned or left out: the pages show exactly what the rules find.
///
/// The corrected emails' vectors (from the on-device embedding) are kept
/// too, in the encrypted store and never synced ([VectorRepository]):
/// an email is then like a rejected one when it is from the same domain
/// and close (cosine 0.6), or very close from anyone (0.7)
/// ([CorrectionNeighbours]). Where there are none (corrections made on
/// another device, or before 0.6.8; emails not embedded yet), today's
/// classifier decides, as before.
final class Corrections {
  Corrections(this._store);

  final MailStore _store;

  /// What was learned, as [MailLearning.toText]: the classifier's
  /// corrections first (as [MailTypeClassifier.toText], which older
  /// versions read), then the mail model's adjustments.
  static const modelSetting = StringSetting('learning.model');

  /// Items the user listed again after learning hid them ("kind/key").
  static const keptSetting = StringListSetting(
    'learning.kept',
    separator: '\n',
  );

  /// Items opened, which counted once each ("kind/key", the newest last).
  static const openedSetting = StringListSetting(
    'learning.opened',
    separator: '\n',
  );
  static const _openedMax = 300;

  bool get on => AppSettings(_store).learnFromCorrections;

  MailLearning _load() =>
      MailLearning.fromText(modelSetting.readOrNull(_store.settings));

  void _save(MailLearning learning) {
    if (learning.isEmpty) {
      modelSetting.clear(_store.settings);
    } else {
      modelSetting.write(_store.settings, learning.toText());
    }
  }

  /// The user said the item made of [emails] is not a [kind] (or, with
  /// [undo], took that back).
  void rejected(
    MailKind kind,
    Iterable<MailSample> emails, {
    bool undo = false,
  }) {
    if (!on) return;
    final learning = _load();
    // Corrections made before vectors were kept stay with the classifier.
    if (!undo &&
        learning.hasCorrections(kind) &&
        !_store.vectors.hasLearned(kind.code)) {
      _store.vectors.markLearnedBefore(kind.code);
    }
    for (final email in emails) {
      learning.reject(kind, email, undo: undo);
    }
    _save(learning);
    final ids = [for (final e in emails) ?e.messageId];
    if (undo) {
      _store.vectors.unlearn(kind.code, -1, ids);
    } else {
      _store.vectors.learn(kind.code, -1, _withDomains(emails));
    }
  }

  static List<({MessageId id, String? domain})> _withDomains(
    Iterable<MailSample> emails,
  ) => [
    for (final e in emails)
      if (e.messageId case final id?) (id: id, domain: e.domain),
  ];

  /// The user listed again an item learning had hid ([key], made of
  /// [emails]): it is never left out again, and counts for [kind].
  void kept(MailKind kind, String key, Iterable<MailSample> emails) {
    _write(keptSetting, {..._read(keptSetting), '${kind.code}/$key'});
    if (!on) return;
    final learning = _load();
    for (final email in emails) {
      learning.confirm(kind, email);
    }
    _save(learning);
    _store.vectors.learn(kind.code, 1, _withDomains(emails));
  }

  /// The user opened an item the rules found: a weak sign that it is one,
  /// counted once per item, and only once something was learned against
  /// [kind] (else nothing changes).
  void opened(MailKind kind, String key, Iterable<MailSample> emails) {
    if (!on) return;
    final learning = _load();
    if (!learning.hasCorrections(kind)) return;
    final opened = _readList(openedSetting);
    final id = '${kind.code}/$key';
    if (opened.contains(id)) return;
    for (final email in emails.take(6)) {
      learning.confirm(kind, email, weight: MailTypeClassifier.openedWeight);
    }
    _save(learning);
    final list = [...opened, id];
    openedSetting.write(
      _store.settings,
      list
          .skip(list.length > _openedMax ? list.length - _openedMax : 0)
          .toList(),
    );
  }

  /// "Forget what it learned": everything learned is gone, and every
  /// page shows what the rules find again.
  void forget() {
    modelSetting.clear(_store.settings);
    keptSetting.clear(_store.settings);
    openedSetting.clear(_store.settings);
    SenderSortChoices(_store).clear();
    _store.vectors.forgetLearned();
  }

  /// Whether anything was learned.
  bool get learnedAnything =>
      modelSetting.isSetIn(_store.settings) ||
      keptSetting.isSetIn(_store.settings) ||
      SenderSortChoices.setting.isSetIn(_store.settings);

  /// The keys of [items] (each key and its emails) to leave out as not a
  /// [kind]: most of their emails look like ones the user rejected.
  /// Worked out off the UI thread; none when learning is off or nothing
  /// was learned against [kind].
  Future<Set<String>> vetoed(
    MailKind kind,
    Map<String, List<MailSample>> items,
  ) async {
    if (!on || items.isEmpty) return const {};
    final text = modelSetting.readOrNull(_store.settings);
    if (!MailTypeClassifier.fromText(text).hasCorrections(kind)) {
      return const {};
    }
    final kept = _read(keptSetting);
    final open = {
      for (final MapEntry(:key, :value) in items.entries)
        if (!kept.contains('${kind.code}/$key')) key: value,
    };
    if (open.isEmpty) return const {};
    // The corrected emails' vectors, and those of the items' emails.
    final learned = _store.vectors.learned(
      kind.code,
      model: MailModel.embeddingTag,
    );
    final vectors = learned.vectors.isEmpty
        ? const <MessageId, Int8List>{}
        : _store.vectors.of([
            for (final emails in open.values)
              for (final e in emails) ?e.messageId,
          ], model: MailModel.embeddingTag);
    return compute(
      _vetoed,
      _VetoJob(
        text,
        kind,
        {
          for (final MapEntry(:key, :value) in open.entries)
            key: [
              for (final e in value)
                e.withEmbedding(vectors[e.messageId] ?? e.embedding),
            ],
        },
        [
          for (final v in learned.vectors)
            (rejected: v.label < 0, domain: v.domain, vector: v.vector),
        ],
        // Corrections without a vector yet, or from before vectors:
        // the classifier still counts for them.
        alsoClassifier:
            learned.missing > 0 || _store.vectors.learnedBefore(kind.code),
      ),
    );
  }

  Set<String> _read(StringListSetting setting) => {..._readList(setting)};

  List<String> _readList(StringListSetting setting) =>
      setting.read(_store.settings);

  void _write(StringListSetting setting, Set<String> values) =>
      setting.write(_store.settings, values.toList());
}

/// What [Corrections.vetoed] works out on another isolate.
final class _VetoJob {
  const _VetoJob(
    this.text,
    this.kind,
    this.items,
    this.corrected, {
    required this.alsoClassifier,
  });

  final String? text;
  final MailKind kind;
  final Map<String, List<MailSample>> items;
  final List<CorrectedEmail> corrected;
  final bool alsoClassifier;
}

/// Each item is left out when more than half its emails look like ones
/// the user rejected: by their vectors where both have one
/// ([CorrectionNeighbours]), else (and also, for corrections without a
/// vector) by the classifier, as before.
Set<String> _vetoed(_VetoJob job) {
  final classifier = MailTypeClassifier.fromText(job.text);
  final neighbours = job.corrected.isEmpty
      ? null
      : CorrectionNeighbours(job.corrected);
  bool rejects(MailSample email) {
    final vector = email.embedding;
    if (neighbours == null || vector == null) {
      return classifier.rejects(job.kind, email);
    }
    return neighbours.rejects(vector, email.domain) ||
        (job.alsoClassifier && classifier.rejects(job.kind, email));
  }

  return {
    for (final MapEntry(:key, :value) in job.items.entries)
      if (value.where(rejects).length * 2 > value.length) key,
  };
}

/// What the classifier reads of a stored message whose text is [text]
/// (its preview, or the downloaded body) and whose sender's registrable
/// domain is [domain].
MailSample mailSample(
  StoredMessage? message, {
  required String domain,
  required String subject,
  required String text,
  String? senderName,
}) => MailSample(
  messageId: message?.id,
  address: message?.from?.address,
  domain: domain,
  senderName: senderName,
  subject: subject,
  text: text,
  bulk:
      message != null &&
      (message.listId != null ||
          message.category == MessageCategory.newsletters),
);
