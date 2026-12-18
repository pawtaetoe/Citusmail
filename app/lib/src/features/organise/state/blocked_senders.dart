// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_store/mail_store.dart';

import '../../../services/app_services.dart';

/// The blocks, for Settings > Blocked senders.
final class BlockedSenders {
  BlockedSenders(AppServices services) : _store = services.store;

  final MailStore _store;

  List<BlockedSender> all() => _store.blocks.all();

  void unblock(BlockedSender block) => _store.blocks.unblock(block.id);
}
