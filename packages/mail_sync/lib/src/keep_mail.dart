// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_store/mail_store.dart';

/// How far back mail is kept on the device (summaries: headers and a
/// preview; whole messages download when opened). The user's choice, in
/// the settings under [key].
enum KeepMail {
  threeMonths('3m', 91),
  year('1y', 366),
  twoYears('2y', 731),
  everything('all', null);

  const KeepMail(this.storageName, this._days);

  final String storageName;
  final int? _days;

  static const standard = KeepMail.twoYears;

  /// The user's choice, by [storageName].
  static const setting = EnumSetting(
    'sync.keepMail',
    values,
    fallback: standard,
    storedAs: _storageNameOf,
  );

  static String _storageNameOf(KeepMail keep) => keep.storageName;

  static KeepMail read(MailStore store) => setting.read(store.settings);

  /// The oldest date kept, or null for everything.
  DateTime? since(DateTime now) =>
      _days == null ? null : now.subtract(Duration(days: _days));
}
