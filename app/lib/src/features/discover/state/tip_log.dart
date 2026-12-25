// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_store/mail_store.dart';

/// Which tips were shown, and whether to show any: each tip once, at
/// most one per session (a run of the app), never while turned off.
/// Tips are named by id; their texts and icons are the UI's.
final class TipLog {
  TipLog(this._store);

  final MailStore _store;

  /// On: tips turned off (synced between devices, so declared there).
  static const offSetting = SyncedPreferences.tipsOff;

  /// The tips shown, by id.
  static const seenSetting = StringListSetting('tips.seen');

  /// The tip put away in its session, by id.
  static const dismissedSetting = StringSetting('tips.seen.dismissed');

  /// The tip shown in this run of the app, per store (a fresh store, as
  /// in tests, is a fresh run).
  static final _session = Expando<(String, Object?)>('tip this session');

  bool get enabled => !offSetting.read(_store.settings);
  set enabled(bool on) => offSetting.write(_store.settings, !on);

  Set<String> get seen => seenSetting.read(_store.settings).toSet();

  /// Whether tip [id] may show now, at [where] (the email it is about);
  /// if so it counts as shown. It shows again only at the same place.
  bool take(String id, {Object? where}) {
    final shown = _session[_store];
    if (shown != null) return enabled && shown == (id, where);
    if (!enabled || seen.contains(id)) return false;
    _session[_store] = (id, where);
    seenSetting.write(_store.settings, [...seen, id]);
    return true;
  }

  /// Whether tip [id] could show now at [where], without counting it as
  /// shown: to skip work for a tip that can't.
  bool couldTake(String id, {Object? where}) {
    final shown = _session[_store];
    if (shown != null) return enabled && shown == (id, where);
    return enabled && !seen.contains(id);
  }

  /// Whether the tip shown in this session was put away.
  bool dismissed(String id) =>
      dismissedSetting.readOrNull(_store.settings) == id;

  void dismiss(String id) => dismissedSetting.write(_store.settings, id);
}
