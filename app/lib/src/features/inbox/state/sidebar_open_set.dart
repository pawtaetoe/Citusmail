// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_store/mail_store.dart';

/// Which folding parts of the sidebar are open, remembered in the
/// settings store as a list of ids. Everything starts folded.
final class SidebarOpenSet {
  const SidebarOpenSet(this._settings, this._setting);

  /// Account ids.
  static const accounts = StringListSetting('ui.openAccounts');

  /// Feature group ids ("found", "tools").
  static const groups = StringListSetting('ui.openSidebarGroups');

  final SettingsRepository _settings;
  final StringListSetting _setting;

  Set<String> _read() => _setting.read(_settings).toSet();

  bool contains(String id) => _read().contains(id);

  void set(String id, {required bool open}) {
    final ids = _read();
    open ? ids.add(id) : ids.remove(id);
    _setting.write(_settings, ids.toList());
  }
}
