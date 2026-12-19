// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_protocol/mail_protocol.dart';
import 'package:test/test.dart';

ImapMailboxInfo box(String name, {String? delimiter = '.', String? flag}) =>
    ImapMailboxInfo(
      encodedName: name,
      delimiter: delimiter,
      attributes: {?flag},
    );

void main() {
  test('Dovecot and Courier with INBOX. prefix and no flags', () {
    expect(
      resolveSpecialUses([
        box('INBOX'),
        box('INBOX.Drafts'),
        box('INBOX.Sent'),
        box('INBOX.Trash'),
        box('INBOX.Junk'),
        box('INBOX.Archive'),
        box('INBOX.Projects'),
      ]),
      {
        'INBOX.Drafts': SpecialUse.drafts,
        'INBOX.Sent': SpecialUse.sent,
        'INBOX.Trash': SpecialUse.trash,
        'INBOX.Junk': SpecialUse.junk,
        'INBOX.Archive': SpecialUse.archive,
      },
    );
  });

  test('Exchange names, case-insensitive, slash delimiter', () {
    expect(
      resolveSpecialUses([
        box('INBOX', delimiter: '/'),
        box('sent items', delimiter: '/'),
        box('Deleted Items', delimiter: '/'),
        box('JUNK E-MAIL', delimiter: '/'),
        box('Archives', delimiter: '/'),
        box('Drafts', delimiter: '/'),
      ]),
      {
        'sent items': SpecialUse.sent,
        'Deleted Items': SpecialUse.trash,
        'JUNK E-MAIL': SpecialUse.junk,
        'Archives': SpecialUse.archive,
        'Drafts': SpecialUse.drafts,
      },
    );
  });

  test('Apple-style and other names', () {
    expect(
      resolveSpecialUses([
        box('INBOX/Sent Messages', delimiter: '/'),
        box('INBOX/Deleted Messages', delimiter: '/'),
        box('Bulk Mail', delimiter: '/'),
      ]),
      {
        'INBOX/Sent Messages': SpecialUse.sent,
        'INBOX/Deleted Messages': SpecialUse.trash,
        'Bulk Mail': SpecialUse.junk,
      },
    );
    expect(resolveSpecialUses([box('Spam')]), {'Spam': SpecialUse.junk});
  });

  test('a flat namespace matches the whole name', () {
    expect(
      resolveSpecialUses([
        box('Sent', delimiter: null),
        box('A.Trash', delimiter: null),
      ]),
      {'Sent': SpecialUse.sent},
    );
  });

  test('a flag always wins over a name', () {
    // Namecheap: a plain INBOX.Junk next to the flagged INBOX.spam.
    expect(
      resolveSpecialUses([
        box('INBOX'),
        box('INBOX.Junk'),
        box('INBOX.spam', flag: r'\Junk'),
        box('INBOX.Sent'),
      ]),
      {'INBOX.spam': SpecialUse.junk, 'INBOX.Sent': SpecialUse.sent},
    );
  });

  test('a flagged folder never gets a second use', () {
    // Named Trash but flagged \Archive: stays Archive, and no Trash.
    expect(resolveSpecialUses([box('Trash', flag: r'\Archive')]), {
      'Trash': SpecialUse.archive,
    });
  });

  test('top level or under INBOX beats a deeper folder', () {
    expect(
      resolveSpecialUses([
        box('Clients.Acme.Sent'),
        box('INBOX.Sent'),
        box('Work.Trash'),
        box('Trash'),
      ]),
      {'INBOX.Sent': SpecialUse.sent, 'Trash': SpecialUse.trash},
    );
    expect(resolveSpecialUses([box('Mail.Drafts')]), {
      'Mail.Drafts': SpecialUse.drafts,
    });
  });

  test('the best name wins at the same depth', () {
    expect(resolveSpecialUses([box('Sent Items'), box('Sent')]), {
      'Sent': SpecialUse.sent,
    });
  });

  test('INBOX and \\Noselect folders get no use', () {
    expect(
      resolveSpecialUses([
        box('Trash', flag: r'\Noselect'),
        box('INBOX.Trash.Old'),
      ]),
      isEmpty,
    );
  });

  test('no Archive by name on Gmail, where All Mail is the archive', () {
    expect(
      resolveSpecialUses([
        box('[Gmail]/All Mail', delimiter: '/', flag: r'\All'),
        box('Archive', delimiter: '/'),
      ]),
      {'[Gmail]/All Mail': SpecialUse.all},
    );
  });

  test('duplicate names are resolved once', () {
    expect(resolveSpecialUses([box('Sent'), box('Sent')]), {
      'Sent': SpecialUse.sent,
    });
  });
}
