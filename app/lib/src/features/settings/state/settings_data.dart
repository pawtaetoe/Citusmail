// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import '../../../background/background_mail.dart';
import '../../discover/state/tip_log.dart';
import '../../inbox/state/corrections.dart';

/// What the settings pages read from and write to the store.
final class SettingsData {
  SettingsData(this._store);

  final MailStore _store;

  AccountRepository get accounts => _store.accounts;
  ImageSenderRepository get imageSenders => _store.imageSenders;
  ScreenerRepository get screener => _store.screener;

  KeepMail get keepMail => KeepMail.read(_store);
  set keepMail(KeepMail value) =>
      KeepMail.setting.write(_store.settings, value);

  bool get tipsOn => TipLog(_store).enabled;
  set tipsOn(bool on) => TipLog(_store).enabled = on;

  CodeCleanupSettings get codeCleanup => CodeCleanupSettings(_store);

  bool get learnedAnything => Corrections(_store).learnedAnything;
  void forgetCorrections() => Corrections(_store).forget();

  ServerRulesStatus? serverRulesStatus(AccountId id) =>
      ServerRules.statusOf(_store, id);

  ({DateTime at, bool ok})? get lastBackgroundCheck =>
      BackgroundMail.lastCheck(_store);
}
