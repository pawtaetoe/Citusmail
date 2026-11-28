// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

/// The emails' vectors and those kept for corrections
/// ([VectorRepository]).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:test/test.dart';

import 'support/temp_store.dart';

const _model = 'mail-embed-test/1';

Int8List _v(int fill) => Int8List.fromList(List.filled(256, fill));

void main() {
  late TempStore temp;
  late MailStore store;
  late List<MessageId> ids;
  setUp(() {
    temp = TempStore.create();
    store = temp.store;
    final account = temp.addAccount();
    final inbox = store.mailboxes.replaceAll(account.id, [
      ImapMailboxInfo(encodedName: 'INBOX', delimiter: '.', attributes: {}),
    ]).single;
    ids = store.messages.upsertSummaries(inbox.id, [
      for (var uid = 1; uid <= 5; uid++)
        MessageSummary(
          uid: uid,
          // uid 5 is the newest.
          receivedAt: DateTime.utc(2026, 11, 1 + uid),
          subject: 'Subject $uid',
          snippet: 'Preview $uid',
          from: MailAddress(
            displayName: 'Sender $uid',
            localPart: 's$uid',
            domain: 'shop$uid.example',
          ),
        ),
    ]);
  });
  tearDown(() => temp.dispose());

  NewVector vec(int i, {bool body = false, int fill = 1, String? model}) =>
      (id: ids[i], model: model ?? _model, fromBody: body, vector: _v(fill));

  test('stored summaries give their ids in order', () {
    expect(ids.length, 5);
    expect(
      [for (final id in ids) store.messages.byId(id)!.uid],
      [1, 2, 3, 4, 5],
    );
  });

  test('emails without a vector wait, newest first, and resume below a '
      'cursor', () {
    final first = store.vectors.pending(model: _model, limit: 2);
    expect([for (final t in first) t.subject], ['Subject 5', 'Subject 4']);
    expect(first.first.senderName, 'Sender 5');
    expect(first.first.text, 'Preview 5');
    expect(first.first.fromBody, isFalse);
    final next = store.vectors.pending(
      model: _model,
      limit: 2,
      after: (receivedAt: first.last.receivedAt, id: first.last.id),
    );
    expect([for (final t in next) t.subject], ['Subject 3', 'Subject 2']);
    expect(store.vectors.pendingCount(model: _model), 5);

    store.vectors.save([vec(4), vec(3)]);
    expect(store.vectors.count(model: _model), 2);
    expect(store.vectors.pendingCount(model: _model), 3);
    expect(
      [for (final t in store.vectors.pending(model: _model)) t.subject],
      ['Subject 3', 'Subject 2', 'Subject 1'],
    );
    // Another model: everything again.
    expect(store.vectors.pendingCount(model: 'other/1'), 5);
  });

  test('a body arriving makes the email wait again, then read from the '
      'body; a later preview never replaces it', () {
    store.vectors.save([vec(0)]);
    expect(store.vectors.pendingCount(model: _model), 4);
    store.messages.saveBody(
      ids[0],
      Uint8List.fromList(utf8.encode('Subject: Subject 1\r\n\r\nThe body')),
      searchableText: 'The whole body text',
    );
    final [text] = store.vectors.texts([ids[0]]);
    expect(text.fromBody, isTrue);
    expect(text.text, 'The whole body text');
    expect(
      store.vectors.pending(model: _model).map((t) => t.id),
      contains(ids[0]),
    );
    store.vectors.save([vec(0, body: true, fill: 2)]);
    expect(
      store.vectors.pending(model: _model).map((t) => t.id),
      isNot(contains(ids[0])),
    );
    // The summary stored again (a sync), embedded from the preview.
    store.vectors.save([vec(0, fill: 9)]);
    expect(store.vectors.of([ids[0]], model: _model)[ids[0]], _v(2));
  });

  test('vectors of emails gone are not stored, and go with their email', () {
    store.database.execute('DELETE FROM messages WHERE id = ?', [ids[1].value]);
    store.vectors.save([vec(1), vec(2)]);
    expect(store.vectors.of(ids, model: _model).keys, [ids[2]]);
    store.database.execute('DELETE FROM messages WHERE id = ?', [ids[2].value]);
    expect(store.vectors.count(model: _model), 0);
  });

  test('corrections keep their vectors, filled in when the email gets one, '
      'and kept after it is gone', () {
    store.vectors.save([vec(0, fill: 5)]);
    store.vectors.learn('b', -1, [
      (id: ids[0], domain: 'shop1.example'),
      (id: ids[1], domain: 'shop2.example'),
    ]);
    var learned = store.vectors.learned('b', model: _model);
    expect(learned.vectors.single.vector, _v(5));
    expect(learned.vectors.single.label, -1);
    expect(learned.vectors.single.domain, 'shop1.example');
    expect(learned.missing, 1);
    // The second email is embedded later.
    store.vectors.save([vec(1, fill: 6)]);
    learned = store.vectors.learned('b', model: _model);
    expect(learned.missing, 0);
    expect(learned.vectors.length, 2);
    // Its email deleted: the first correction's vector stays.
    store.database.execute('DELETE FROM messages WHERE id = ?', [ids[0].value]);
    learned = store.vectors.learned('b', model: _model);
    expect([for (final l in learned.vectors) l.vector[0]], containsAll([5, 6]));
    // Other kinds have none; Undo takes one back.
    expect(store.vectors.learned('s', model: _model).vectors, isEmpty);
    store.vectors.unlearn('b', -1, [ids[1]]);
    expect(store.vectors.learned('b', model: _model).vectors.length, 1);
    expect(store.vectors.hasLearned('b'), isTrue);
    expect(store.vectors.learnedBefore('b'), isFalse);
    store.vectors.markLearnedBefore('b');
    store.vectors.markLearnedBefore('b');
    expect(store.vectors.learnedBefore('b'), isTrue);
    expect(store.vectors.learned('b', model: _model).vectors.length, 1);
    store.vectors.forgetLearned();
    expect(store.vectors.hasLearned('b'), isFalse);
  });
}
