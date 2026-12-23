// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_store/mail_store.dart';

import '../../../services/app_services.dart';

/// The Screener's decisions, for Settings > Screened senders.
final class ScreenedSenders {
  ScreenedSenders(AppServices services) : _store = services.store;

  final MailStore _store;

  List<ScreenedSender> all() => _store.screener.all();

  /// Where screened-out mail goes.
  ScreenOutPlace get outPlace => _store.screener.outPlace;

  void letIn(ScreenedSender s) =>
      _store.screener.decide(s.kind, s.value, ScreenerDecision.letIn);

  void screenOut(ScreenedSender s) =>
      _store.screener.decide(s.kind, s.value, ScreenerDecision.screenOut);

  /// Asks again next time.
  void forget(ScreenedSender s) => _store.screener.remove(s.id);
}
