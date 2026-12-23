// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/foundation.dart';
import 'package:mail_compose/mail_compose.dart';
import 'package:mail_store/mail_store.dart';

import '../../../core/state/notice.dart';
import 'compose_starter.dart';

/// Drafts kept on this device for an account with no Drafts folder on its
/// server: listed, opened again in compose, or deleted.
final class DeviceDraftsController {
  DeviceDraftsController(
    this._drafts,
    this._compose, {
    required this._refresh,
    required this._notify,
  });

  final DraftStore _drafts;
  final ComposeStarter _compose;

  /// Re-reads the mail screen after a change.
  final VoidCallback _refresh;
  final ShowNotice _notify;

  /// The drafts [accountId] keeps on this device, oldest first.
  List<Draft> of(AccountId accountId) => _drafts.keptOnDevice(accountId);

  /// Opens [draft] in compose, as it is stored now.
  void open(Draft draft) {
    final id = draft.id;
    final current = id == null ? null : _drafts.load(id);
    if (current == null) {
      _notify('This draft is no longer on this device.');
      _refresh();
      return;
    }
    _compose.show(current);
  }

  /// Deletes [draft], with Undo.
  void delete(Draft draft) {
    _drafts.discard(draft);
    _refresh();
    _notify(
      'Draft deleted.',
      undo: () {
        _drafts.save(draft.copyWith(clearId: true));
        _refresh();
      },
    );
  }
}
