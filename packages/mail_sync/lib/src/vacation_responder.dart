// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

import 'server_rules.dart';
import 'sieve_script_lock.dart';

/// Whether an account's server can send an out-of-office reply.
enum VacationSupport {
  /// ManageSieve with the vacation extension.
  available,

  /// ManageSieve, but no vacation extension.
  noVacation,

  /// No ManageSieve on the server.
  notSupported,
}

/// What the server offers, and the reply it holds.
final class VacationState {
  const VacationState(this.support, {this.reply, this.dates = false});

  final VacationSupport support;

  /// The reply on the server; null when none was set.
  final VacationReply? reply;

  /// The server can limit the reply to dates.
  final bool dates;
}

/// Reads and writes the out-of-office reply on the mail server, as a
/// marked part of the script the server runs ([SieveVacation]), so the
/// user's other rules stay as they are. With no script running, it goes
/// in the app's own ([ServerRules.scriptName]). Both hold
/// [SieveScriptLock], ahead of the rules' changes, from before they
/// connect: saves reach the server in the order the user made them, and a
/// read shows the save before it.
interface class VacationResponder {
  VacationResponder(this._open, {SieveScriptLock? lock})
    : _lock = lock ?? SieveScriptLock();

  final SieveOpener _open;
  final SieveScriptLock _lock;

  /// Throws [MailException] when the server could not be asked.
  Future<VacationState> read(Account account) =>
      _lock.run(account.id, user: true, () => _read(account));

  Future<VacationState> _read(Account account) async {
    final ManageSieveClient client;
    try {
      client = await _open(account);
    } on MailConnectionException {
      return const VacationState(VacationSupport.notSupported);
    } on MailTimeoutException {
      return const VacationState(VacationSupport.notSupported);
    }
    try {
      final extensions = client.capabilities.extensions;
      if (!extensions.contains(SieveVacation.extension)) {
        return const VacationState(VacationSupport.noVacation);
      }
      final target = await _target(client);
      return VacationState(
        VacationSupport.available,
        reply: SieveVacation.parse(target.script),
        dates: extensions.containsAll(SieveVacation.dateExtensions),
      );
    } finally {
      await client.logout();
    }
  }

  /// Stores [reply]; [zone] is the user's UTC offset, which its dates are
  /// read in. Throws [MailException] when the server refused it.
  Future<void> write(
    Account account,
    VacationReply reply, {
    required Duration zone,
  }) => _lock.run(account.id, user: true, () async {
    final client = await _open(account);
    try {
      final target = await _target(client);
      await client.putScript(
        target.name,
        SieveVacation.apply(
          target.script,
          reply,
          addresses: [account.email],
          zone: zone,
        ),
      );
      if (!target.active) await client.setActive(target.name);
    } finally {
      await client.logout();
    }
  });

  /// The script the server runs (or the app's own), and its text.
  static Future<({String name, String script, bool active})> _target(
    ManageSieveClient client,
  ) async {
    final scripts = await client.listScripts();
    final active = scripts.where((s) => s.active).firstOrNull;
    final name = active?.name ?? ServerRules.scriptName;
    final exists = scripts.any((s) => s.name == name);
    return (
      name: name,
      script: exists ? await client.getScript(name) : '',
      active: active != null,
    );
  }
}
