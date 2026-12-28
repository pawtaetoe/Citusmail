// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mail_setup/mail_setup.dart';
import 'package:mail_store/mail_store.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/ui/ui.dart';
import '../state/gmail_guide.dart';
import '../state/reconnect.dart';
import 'gmail_guide_view.dart';

/// Reconnects a Gmail account with an app password, through the same
/// guide as setup: for an account that signed in with Google in a build
/// without Google sign-in, or whose app password stopped working. Pops
/// with true once the new app password is checked and saved.
class GmailReconnectPage extends StatefulWidget {
  const GmailReconnectPage({
    super.key,
    required this.account,
    required this.reconnector,
    this.notice,
    this.readClipboard,
  });

  final Account account;
  final Reconnector reconnector;

  /// Said on the guide's first screen (why an app password is needed).
  final String? notice;

  /// Tests: the clipboard.
  final ReadClipboard? readClipboard;

  static Future<bool> show(
    BuildContext context,
    Account account,
    Reconnector reconnector, {
    String? notice,
  }) async =>
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => GmailReconnectPage(
            account: account,
            reconnector: reconnector,
            notice: notice,
          ),
        ),
      ) ??
      false;

  @override
  State<GmailReconnectPage> createState() => _GmailReconnectPageState();
}

class _GmailReconnectPageState extends State<GmailReconnectPage> {
  late final GmailGuide _guide = GmailGuide(
    email: widget.account.email,
    settings: Reconnector.settingsOf(widget.account),
    workspace: KnownProvider.forEmail(widget.account.email) == null,
    notice: widget.notice,
    check: (code) => widget.reconnector.checkAppPassword(widget.account, code),
    save: (code) => widget.reconnector.saveAppPassword(widget.account, code),
    readClipboard: widget.readClipboard,
  )..addListener(_onGuide);

  bool _left = false;

  void _onGuide() {
    if (_guide.connected && mounted && !_left) {
      _left = true;
      // Seen briefly, then back where the user came from.
      Navigator.of(context).pop(true);
    }
  }

  @override
  void dispose() {
    _guide
      ..removeListener(_onGuide)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _guide,
    builder: (context, _) => PopScope(
      canPop: _guide.step == GmailStep.intro,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _guide.back();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Reconnect Gmail'),
          automaticallyImplyLeading: false,
          actions: [
            CitusButton.icon(
              tooltip: 'Cancel',
              icon: AppIcons.close,
              onPressed: _guide.saving
                  ? null
                  : () => Navigator.of(context).pop(false),
            ),
          ],
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: GmailGuideView(
                  guide: _guide,
                  onLeave: () => unawaited(Navigator.of(context).maybePop()),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
