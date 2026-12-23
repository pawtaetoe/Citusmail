// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import '../../../background/background_mail.dart';
import '../../../services/app_services.dart';
import '../../discover/state/tip_log.dart';
import '../../inbox/state/corrections.dart';

/// What the settings pages read from and write to the store.
final class SettingsData {
  SettingsData(AppServices services) : _store = services.store;

  final MailStore _store;

  List<Account> get accounts => _store.accounts.all();
  void reorderAccounts(List<AccountId> ids) => _store.accounts.reorder(ids);

  List<ImageSender> get imageSenders => _store.imageSenders.all();
  void removeImageSender(ImageSender sender) =>
      _store.imageSenders.remove(sender.id);

  /// How many senders the Screener has a decision for.
  int get screenedCount => _store.screener.all().length;

  bool get screenerOn => _store.screener.enabled;
  set screenerOn(bool on) =>
      on ? _store.screener.enable() : _store.screener.disable();

  ScreenOutPlace get screenOutPlace => _store.screener.outPlace;
  set screenOutPlace(ScreenOutPlace place) => _store.screener.outPlace = place;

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
