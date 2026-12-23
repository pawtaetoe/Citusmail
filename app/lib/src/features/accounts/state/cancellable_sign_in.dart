// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_oauth/mail_oauth.dart';

/// Signs in on a provider's page and returns the tokens.
typedef OAuthSignInFn = Future<OAuthTokens> Function(
  OAuthProvider provider,
  String email,
);

/// What a browser sign-in stopped by [CancellableSignIn.cancel] ends in.
final class SignInCancelled implements Exception {
  const SignInCancelled();
}

/// A browser sign-in the user can stop while it waits, as setup and
/// reconnecting both offer. A stopped run's late answer is dropped.
final class CancellableSignIn {
  CancellableSignIn(this._signIn, [this._stop]);

  final OAuthSignInFn _signIn;

  /// Ends the browser wait (the browser's `cancel`).
  final void Function()? _stop;

  /// Bumped by each run and by [cancel]; a stale run is dropped.
  int _generation = 0;

  /// The tokens for [email]. Throws what the sign-in throws, or
  /// [SignInCancelled] once [cancel] stopped this run.
  Future<OAuthTokens> run(OAuthProvider provider, String email) async {
    final generation = ++_generation;
    final OAuthTokens tokens;
    try {
      tokens = await _signIn(provider, email);
    } on Object {
      if (generation != _generation) throw const SignInCancelled();
      rethrow;
    }
    if (generation != _generation) throw const SignInCancelled();
    return tokens;
  }

  /// Stops the running sign-in, if any.
  void cancel() {
    _generation++;
    _stop?.call();
  }
}
