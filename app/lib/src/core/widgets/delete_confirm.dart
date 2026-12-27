// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../text/numbers.dart';
import 'ui/dialog.dart';

/// Asks before deleting [count] messages for good (in Trash, or on an
/// account with no Trash folder, where the server deletes at once).
/// [toTrash] more, deleted with them, only go to Trash: it says so.
Future<bool> confirmDeleteForever(
  BuildContext context, {
  int count = 1,
  int toTrash = 0,
}) {
  final total = grouped(count + toTrash);
  return confirmDialog(
    context,
    title: toTrash == 0 ? 'Delete forever?' : 'Delete $total messages?',
    message: switch ((count, toTrash)) {
      (1, 0) =>
        'This message will be deleted from the server and can\'t be '
            'recovered.',
      (_, 0) =>
        'These $total messages will be deleted from the server and can\'t '
            'be recovered.',
      _ =>
        '${grouped(count)} of these $total messages will be deleted from the '
            'server and can\'t be recovered. The other '
            '${toTrash == 1 ? 'one goes' : '${grouped(toTrash)} go'} to Trash.',
    },
    confirm: 'Delete',
  );
}
