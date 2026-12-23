// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

/// An account's folders other than the inbox: standard folders first,
/// then the rest as a tree (depth from the folder separator).
/// [deviceDrafts] adds Drafts kept on this device (no mailbox) after Sent,
/// for an account whose server has no Drafts folder.
List<(StoredMailbox?, int)> sidebarFolders(
  List<StoredMailbox> mailboxes, {
  bool deviceDrafts = false,
}) {
  const order = [
    SpecialUse.sent,
    SpecialUse.drafts,
    SpecialUse.archive,
    SpecialUse.junk,
    SpecialUse.trash,
  ];
  final all = mailboxes.where((m) => !m.isInbox && !m.isAppData).toList();
  final special = [
    for (final use in order)
      ...all.where((m) => m.specialUse == use && m.selectable),
  ];
  final others = all.where((m) => !special.contains(m)).toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  int depth(StoredMailbox m) {
    final delimiter = m.delimiter;
    if (delimiter == null || delimiter.isEmpty) return 0;
    final parts = m.name.split(delimiter);
    // cPanel-style servers put every folder under "INBOX.".
    final relative = parts.length > 1 && parts.first.toUpperCase() == 'INBOX'
        ? parts.length - 2
        : parts.length - 1;
    return relative.clamp(0, 4);
  }

  final sent = special.where((m) => m.specialUse == SpecialUse.sent).length;
  return [
    for (final m in special.take(sent)) (m, 0),
    if (deviceDrafts) (null, 0),
    for (final m in special.skip(sent)) (m, 0),
    for (final m in others)
      if (m.selectable ||
          others.any((o) => o != m && o.name.startsWith(m.name)))
        (m, depth(m)),
  ];
}
