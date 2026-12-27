// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_oauth/mail_oauth.dart';
import 'package:mail_setup/mail_setup.dart';
import 'package:mail_store/mail_store.dart';

import '../../../app/app.dart' show appName;
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../reader/ui/link_opener.dart';
import '../state/cancellable_sign_in.dart';
import '../state/reconnect.dart';
import 'gmail_reconnect_page.dart';

/// Asks for an account's new password, or runs its OAuth sign-in again.
/// Pops with true once the new secret is checked and saved.
class ReconnectDialog extends StatefulWidget {
  const ReconnectDialog({
    super.key,
    required this.account,
    required this.reconnector,
  });

  final Account account;
  final Reconnector reconnector;

  static Future<bool> show(
    BuildContext context,
    Account account,
    Reconnector reconnector,
  ) async =>
      await showDialog<bool>(
        context: context,
        builder: (_) =>
            ReconnectDialog(account: account, reconnector: reconnector),
      ) ??
      false;

  @override
  State<ReconnectDialog> createState() => _ReconnectDialogState();
}

class _ReconnectDialogState extends State<ReconnectDialog> {
  final _password = TextEditingController();
  bool _busy = false;
  bool _showPassword = false;
  String? _error;

  Account get _account => widget.account;

  KnownProvider? get _known => KnownProvider.forImapHost(_account.imap.host);

  String get _providerName => switch (_account.oauthProvider) {
    final id? => OAuthProvider.byId(id)?.name ?? id,
    null => '',
  };

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _run(Future<String?> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final String? error;
    try {
      error = await action();
    } on SignInCancelled {
      // [_cancelSignIn] already stepped back.
      return;
    }
    if (!mounted) return;
    if (error == null) {
      Navigator.pop(context, true);
    } else {
      setState(() {
        _busy = false;
        _error = error;
      });
    }
  }

  /// Waiting for the browser sign-in, which Cancel and Back stop.
  bool get _signingIn => _busy && _account.usesOAuth;

  /// Stops the browser sign-in and goes back to before it, as setup does.
  void _cancelSignIn() {
    widget.reconnector.cancelSignIn();
    setState(() => _busy = false);
  }

  /// The account reconnects through the guided Gmail setup instead.
  bool get _guideOnly => widget.reconnector.needsAppPasswordGuide(_account);

  static const guideNotice =
      'Google sign-in isn\'t available in this version. Reconnect with an '
      'app password — it takes 2 minutes.';

  /// The same, on the guide's first screen (which says how long it takes).
  static const pageNotice =
      'Google sign-in isn\'t available in this version, so Gmail now '
      'connects with an app password. Your mail stays as it is.';

  /// The guided Gmail setup, on its own page; this closes too once it
  /// has saved the new app password.
  Future<void> _openGuide() async {
    final fixed = await GmailReconnectPage.show(
      context,
      _account,
      widget.reconnector,
      notice: _guideOnly ? pageNotice : null,
    );
    if (fixed && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    if (_guideOnly) return _guideDialog(context);
    final oauth = _account.usesOAuth;
    // Added on another device: no password here to replace yet.
    final fromSync = _account.needsSignIn;
    final appPassword = _known?.appPasswordUrl;
    final dialog = CitusDialog(
      title: Text(switch ((oauth, fromSync)) {
        (true, true) => 'Sign in',
        (true, false) => 'Sign in again',
        (false, true) => 'Enter password',
        (false, false) => 'Update password',
      }),
      width: 400,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_account.email, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          if (fromSync) ...[
            const Text(
              'Added on another device. Passwords never sync, so sign in '
              'once on this one to get its mail here.',
            ),
            const SizedBox(height: 8),
            _server(context),
            const SizedBox(height: 8),
          ],
          if (oauth)
            Text(
              'Your browser opens $_providerName\'s page. Sign in as ${_account.email}; '
              '$appName never sees your password. Your mail stays as it is.',
            )
          else ...[
            TextField(
              controller: _password,
              enabled: !_busy,
              autofocus: true,
              obscureText: !_showPassword,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: switch ((appPassword == null, fromSync)) {
                  (true, true) => 'Password',
                  (true, false) => 'New password',
                  (false, true) => 'App password',
                  (false, false) => 'New app password',
                },
                suffixIcon: IconButton(
                  tooltip: _showPassword ? 'Hide password' : 'Show password',
                  icon: Icon(
                    _showPassword
                        ? AppIcons.hidePassword
                        : AppIcons.showPassword,
                  ),
                  onPressed: () =>
                      setState(() => _showPassword = !_showPassword),
                ),
              ),
              onSubmitted: (_) => _submitPassword(),
            ),
            const SizedBox(height: 8),
            Text(
              fromSync
                  ? 'It is checked with your mail server before it is saved.'
                  : 'It is checked with your mail server before it replaces the old one.',
            ),
            if (appPassword != null)
              CitusButton(
                variant: CitusButtonVariant.link,
                icon: AppIcons.openExternal,
                onPressed: () =>
                    LinkOpener.launch(context, Uri.parse(appPassword)),
                child: Text(
                  'Create an app password (${Uri.parse(appPassword).host})',
                ),
              ),
            if (Reconnector.isGmail(_account))
              CitusButton(
                key: const Key('reconnect-guide'),
                variant: CitusButtonVariant.link,
                icon: AppIcons.help,
                onPressed: _busy ? null : _openGuide,
                child: const Text('Show me how, step by step'),
              ),
          ],
          if (_busy) ...[
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
            const SizedBox(height: 8),
            Text(
              oauth ? 'Waiting for the sign-in in your browser…' : 'Checking…',
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 16),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
      actions: [
        CitusButton(
          variant: CitusButtonVariant.outline,
          onPressed: _signingIn
              ? _cancelSignIn
              : () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        CitusButton(
          onPressed: _busy
              ? null
              : oauth
              ? () => _run(() => widget.reconnector.signInAgain(_account))
              : _submitPassword,
          child: Text(oauth ? 'Continue with $_providerName' : 'Save'),
        ),
      ],
    );
    // Back (or Escape) while the browser is open stops the sign-in only.
    return PopScope(
      canPop: !_signingIn,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _signingIn) _cancelSignIn();
      },
      child: dialog,
    );
  }

  /// A Google sign-in this build doesn't offer: why, and the way back in.
  Widget _guideDialog(BuildContext context) {
    // The guide would send the app password to these servers.
    final problem = Reconnector.serverProblem(_account);
    return CitusDialog(
      title: const Text('Reconnect Gmail'),
      width: 400,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_account.email, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          if (_account.needsSignIn) ...[
            _server(context),
            const SizedBox(height: 8),
          ],
          if (problem != null)
            Text(
              problem,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            )
          else ...[
            const Text(guideNotice),
            const SizedBox(height: 8),
            const Text('Your mail stays as it is.'),
          ],
        ],
      ),
      actions: [
        CitusButton(
          variant: CitusButtonVariant.outline,
          onPressed: () => Navigator.pop(context, false),
          child: Text(problem == null ? 'Not now' : 'Close'),
        ),
        if (problem == null)
          CitusButton(
            key: const Key('reconnect-with-app-password'),
            onPressed: _openGuide,
            child: const Text('Reconnect with an app password'),
          ),
      ],
    );
  }

  /// Where the password or sign-in goes. An account from another device
  /// brings its servers with it: shown before anything is typed, so one
  /// that isn't the user's own mail server is seen.
  Widget _server(BuildContext context) => Text.rich(
    key: const Key('reconnect-server'),
    TextSpan(
      children: [
        const TextSpan(text: 'Incoming server: '),
        TextSpan(
          text: _account.imap.host,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ],
    ),
  );

  void _submitPassword() {
    if (_busy) return;
    _run(() => widget.reconnector.usePassword(_account, _password.text));
  }
}
