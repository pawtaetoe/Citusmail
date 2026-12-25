// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

/// [failed] (what went wrong, as a sentence) and a plain hint for [error],
/// for showing to the user instead of the error's own text.
///
/// `problemText('Couldn\'t read notes.txt.', error)` gives "Couldn't read
/// notes.txt. It may have moved, or access was denied."
String problemText(String failed, Object error) => '$failed ${_hint(error)}';

String _hint(Object error) => switch (error) {
  SocketException() ||
  HttpException() ||
  TlsException() => 'Check your network connection and try again.',
  TimeoutException() => 'It took too long. Try again.',
  FileSystemException() => 'It may have moved, or access was denied.',
  _ => 'Try again.',
};
