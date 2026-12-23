// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Search text as people type it (quotes, punctuation) and the filters.

import 'dart:typed_data';

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:test/test.dart';

import 'support/temp_store.dart';

const ada = MailAddress(
  displayName: 'Ada Lovelace',
  localPart: 'ada',
  domain: 'shop.example',
);
const adaShort = MailAddress(
  displayName: 'Ada',
  localPart: 'ada',
  domain: 'shop.example',
);
const bob = MailAddress(
  displayName: 'Bob Example',
  localPart: 'bob',
  domain: 'bank.example',
);
const cy = MailAddress(displayName: 'Cy', localPart: 'cy', domain: 'x.example');

final seen = MessageFlags.fromImap([r'\Seen']);

void main() {
  late TempStore temp;
  late MailStore store;
  setUp(() {
    temp = TempStore.create();
    store = temp.store;
    final account = temp.addAccount();
    final inbox = store.mailboxes.replaceAll(account.id, [
      ImapMailboxInfo(encodedName: 'INBOX', delimiter: '.', attributes: {}),
    ]).single;
    final ids = store.messages.upsertSummaries(inbox.id, [
      MessageSummary(
        uid: 1,
        subject: 'Invoice 4411 attached',
        from: ada,
        hasAttachments: true,
        receivedAt: DateTime.utc(2026, 12, 10),
      ),
      MessageSummary(
        uid: 2,
        subject: 'Your invoice is ready',
        from: bob,
        flags: seen,
        receivedAt: DateTime.utc(2026, 11, 1),
      ),
      MessageSummary(
        uid: 3,
        subject: 'Team lunch',
        from: adaShort,
        flags: seen,
        hasAttachments: true,
        receivedAt: DateTime.utc(2025, 6, 1),
      ),
      MessageSummary(
        uid: 4,
        subject: 'Quarterly results',
        from: cy,
        to: [ada],
        receivedAt: DateTime.utc(2026, 12, 18),
      ),
      MessageSummary(
        uid: 5,
        subject: 'Re: "Project Falcon" kickoff',
        from: bob,
        receivedAt: DateTime.utc(2026, 12, 1),
      ),
    ]);
    store.messages.saveBody(
      ids[3],
      Uint8List(0),
      searchableText: 'Please find the final invoice.',
    );
  });
  tearDown(() => temp.dispose());

  List<int> uids(
    String text, [
    SearchFilters filters = const SearchFilters.none(),
  ]) =>
      store.messages.search(text, filters: filters).map((m) => m.uid).toList();

  group('typed text', () {
    test('terms are split; quotes and punctuation around them dropped', () {
      expect(SearchQuery.parse('"Project  Falcon", invoice?')!.terms, [
        'Project Falcon',
        'invoice',
      ]);
      expect(SearchQuery.parse("don't (a.b@c.example.)")!.terms, [
        "don't",
        'a.b@c.example',
      ], reason: 'punctuation inside a term is kept');
      expect(SearchQuery.parse('C++ #42 50%')!.terms, ['C++', '#42', '50%']);
    });

    test('quoted or punctuated words find what the bare word finds', () {
      expect(uids('invoice'), [4, 1, 2]);
      for (final typed in [
        '"invoice"',
        'invoice?',
        'invoice.',
        'invoice,',
        '(invoice)',
        '“invoice”',
        "'invoice'",
        '«invoice»',
        '"invoice?"',
        'invoice!!!',
      ]) {
        expect(uids(typed), [4, 1, 2], reason: typed);
      }
    });

    test('a quoted phrase matches as written; plain words in any order', () {
      expect(uids('"project falcon"'), [5]);
      expect(uids('"falcon project"'), isEmpty);
      expect(uids('falcon project'), [5]);
      expect(uids('"project falcon'), [5], reason: 'unclosed quote');
    });

    test('only quotes or punctuation finds nothing, without errors', () {
      for (final typed in ['"', '""', '?', '...', '!?', '“ ”', '( )', '*']) {
        expect(SearchQuery.parse(typed), isNull, reason: typed);
        expect(uids(typed), isEmpty, reason: typed);
        expect(
          store.messages.searchForgiving(typed).messages,
          isEmpty,
          reason: typed,
        );
      }
    });
  });

  group('filters', () {
    test('a filter that is empty after cleaning is no filter', () {
      expect(SearchFilters(from: ' "" ').isEmpty, isTrue);
      expect(SearchFilters(from: '"ada".').from, 'ada');
      expect(uids(''), isEmpty, reason: 'no text and no filters');
    });

    test('from: the sender name or address, not a recipient', () {
      expect(uids('', SearchFilters(from: 'ada')), [1, 3]);
      expect(uids('', SearchFilters(from: 'Lovelace')), [1]);
      expect(uids('', SearchFilters(from: 'bank.example')), [5, 2]);
      expect(uids('', SearchFilters(from: 'ad')), [
        1,
        3,
      ], reason: 'shorter than the index: substring match');
      expect(uids('', SearchFilters(from: 'nobody')), isEmpty);
    });

    test('unread, has attachment', () {
      expect(uids('', SearchFilters(unread: true)), [4, 1, 5]);
      expect(uids('', SearchFilters(hasAttachment: true)), [1, 3]);
    });

    test('dates: after is inclusive, before exclusive', () {
      expect(uids('', SearchFilters(after: DateTime.utc(2026, 12, 1))), [
        4,
        1,
        5,
      ]);
      expect(uids('', SearchFilters(before: DateTime.utc(2026))), [3]);
      expect(
        uids(
          '',
          SearchFilters(
            after: DateTime.utc(2026, 11, 1),
            before: DateTime.utc(2026, 12, 10),
          ),
        ),
        [5, 2],
      );
    });

    test('filters combine with each other and with the text', () {
      expect(uids('invoice', SearchFilters(unread: true)), [4, 1]);
      expect(uids('invoice?', SearchFilters(from: 'bob')), [2]);
      expect(
        uids('invoice', SearchFilters(before: DateTime.utc(2026, 12, 1))),
        [2],
      );
      expect(
        uids('', SearchFilters(from: 'ada', hasAttachment: true, unread: true)),
        [1],
      );
      expect(
        uids('', SearchFilters(from: 'ada', after: DateTime.utc(2026, 1, 1))),
        [1],
      );
      expect(uids('lunch', SearchFilters(from: 'ada', unread: true)), isEmpty);
      expect(uids('Re', SearchFilters(from: 'bob', unread: true)), [
        5,
      ], reason: 'a short term with filters');
    });

    test('forgiving search applies the filters too', () {
      final filters = SearchFilters(unread: true);
      expect(
        store.messages
            .searchForgiving('', filters: filters)
            .messages
            .map((m) => m.uid),
        [4, 1, 5],
      );
      expect(
        store.messages
            .searchForgiving('"invoice"', filters: filters)
            .messages
            .map((m) => m.uid),
        [4, 1],
      );
    });
  });
}
