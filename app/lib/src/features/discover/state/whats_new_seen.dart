// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_store/mail_store.dart';

/// The newest app version whose "What's new" notes were seen.
final class WhatsNewSeen {
  WhatsNewSeen(this._store);

  final MailStore _store;

  static const setting = StringSetting('whatsNew.seen');

  /// The newest version seen (null: never).
  String? get version => setting.readOrNull(_store.settings);

  void mark(String version) => setting.write(_store.settings, version);
}
