// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_protocol/mail_protocol.dart';

/// Selects a folder only when the connection needs it.
extension OpenFolder on ImapClient {
  /// The folder [encodedName], kept if open already. [readOnly] (EXAMINE)
  /// accepts either mode; otherwise it must be open read-write.
  Future<SelectedMailbox> openFolder(
    String encodedName, {
    required bool readOnly,
  }) async {
    final open = selected;
    if (open != null &&
        open.name == encodedName &&
        (readOnly || !open.readOnly)) {
      return open;
    }
    return select(encodedName, readOnly: readOnly);
  }

  /// [openFolder], or null when its UIDVALIDITY is no longer [uidValidity]:
  /// the UIDs known for it mean nothing then.
  Future<SelectedMailbox?> openFolderAt(
    String encodedName,
    int? uidValidity, {
    required bool readOnly,
  }) async {
    final open = await openFolder(encodedName, readOnly: readOnly);
    return open.uidValidity == uidValidity ? open : null;
  }
}
