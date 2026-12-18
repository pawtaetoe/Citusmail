// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_store/mail_store.dart';

import '../../../services/app_services.dart';

/// The sign-offs and each account's defaults, for Settings > Sign-offs.
final class SignOffBook {
  SignOffBook(AppServices services) : _store = services.store;

  final MailStore _store;

  SignOffRepository get _signOffs => _store.signOffs;

  List<SignOff> all() => _signOffs.all();

  SignOff add({
    required String name,
    required String text,
    required bool separator,
  }) => _signOffs.add(name: name, text: text, separator: separator);

  void update(SignOff signOff) => _signOffs.update(signOff);

  void remove(SignOff signOff) => _signOffs.remove(signOff.id);

  void restore(SignOff signOff) => _signOffs.restore(signOff);

  void reorder(List<String> ids) => _signOffs.reorder(ids);

  SignOffDefaults defaultsFor(Account account) =>
      _signOffs.defaultsFor(account.email);

  void setDefaults(Account account, SignOffDefaults defaults) =>
      _signOffs.setDefaults(account.email, defaults);

  List<Account> get accounts => _store.accounts.all();

  /// "Best regards," and the user's name, to start from.
  String get example {
    final name = accounts
        .map((a) => a.displayName?.trim() ?? '')
        .where((n) => n.isNotEmpty)
        .firstOrNull;
    return name == null ? 'Best regards,\n' : 'Best regards,\n$name';
  }
}
