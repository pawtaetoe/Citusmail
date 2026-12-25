// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'imap_results.dart';

/// The special use of each folder in a LIST result, by encoded name.
///
/// A server's flag (RFC 6154) always wins. A use no folder is flagged with
/// falls back to a folder named for it, for servers without SPECIAL-USE
/// (older Dovecot, Courier, cPanel, Exchange). Names match case-insensitively
/// on the part after the last delimiter. A folder at the top level or right
/// under INBOX beats one deeper down, then the order in [specialUseNames] decides.
/// A folder never gets two uses, and INBOX and \Noselect folders get none.
///
/// Archive has no name fallback while a folder is flagged \All: on Gmail,
/// archiving means All Mail, not a label that happens to be called Archive.
Map<String, SpecialUse> resolveSpecialUses(Iterable<ImapMailboxInfo> folders) {
  final uses = <String, SpecialUse>{};
  final unflagged = <ImapMailboxInfo>[];
  for (final folder in folders) {
    if (uses.containsKey(folder.encodedName)) continue;
    final use = folder.specialUse;
    if (use != null) {
      uses[folder.encodedName] = use;
    } else if (folder.isSelectable && !folder.isInbox) {
      unflagged.add(folder);
    }
  }
  final flagged = uses.values.toSet();
  for (final MapEntry(key: use, value: candidates) in specialUseNames.entries) {
    if (flagged.contains(use)) continue;
    if (use == SpecialUse.archive && flagged.contains(SpecialUse.all)) {
      continue;
    }
    ImapMailboxInfo? best;
    var bestRank = 0;
    for (final folder in unflagged) {
      if (uses.containsKey(folder.encodedName)) continue;
      final rank = _rank(folder, candidates);
      if (rank != null && (best == null || rank < bestRank)) {
        best = folder;
        bestRank = rank;
      }
    }
    if (best != null) uses[best.encodedName] = use;
  }
  return uses;
}

/// Folder names that stand for a special use, lower case, best first.
const specialUseNames = <SpecialUse, List<String>>{
  SpecialUse.drafts: ['drafts', 'draft'],
  SpecialUse.sent: ['sent', 'sent items', 'sent messages', 'sent mail'],
  SpecialUse.trash: ['trash', 'deleted items', 'deleted messages', 'bin'],
  SpecialUse.junk: [
    'junk',
    'spam',
    'junk e-mail',
    'junk email',
    'junk mail',
    'bulk mail',
  ],
  SpecialUse.archive: ['archive', 'archives'],
};

/// Lower is better; null when [folder] is not named for the use.
int? _rank(ImapMailboxInfo folder, List<String> candidates) {
  final name = folder.name;
  final delimiter = folder.delimiter;
  final cut = delimiter == null || delimiter.isEmpty
      ? -1
      : name.lastIndexOf(delimiter);
  final index = candidates.indexOf(
    name.substring(cut + 1).trim().toLowerCase(),
  );
  if (index < 0) return null;
  final parent = cut < 0 ? '' : name.substring(0, cut);
  final shallow = parent.isEmpty || parent.toUpperCase() == 'INBOX';
  return (shallow ? 0 : candidates.length) + index;
}
