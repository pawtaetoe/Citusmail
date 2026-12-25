// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

/// Whether this build offers "Sign in with Google" for Gmail and Google
/// Workspace: `--dart-define=CITUSMAIL_GOOGLE_SIGN_IN=true`, off unless
/// set.
///
/// Google sign-in asks for full mail access (`https://mail.google.com/`),
/// a restricted scope: a public app using it needs Google's verification
/// and a paid security assessment every year. Public builds connect Gmail
/// with an app password instead (the guided setup); tester builds turn
/// this on to try Google sign-in as a second way.
///
/// Off, no Google sign-in is offered anywhere, the user's own Google
/// client ID included. Accounts already signed in with Google keep
/// working for as long as their sign-in renews (with the client ID the
/// build still carries); when it can't, they reconnect with an app
/// password. Microsoft sign-in is not affected.
const googleSignInEnabled = bool.fromEnvironment('CITUSMAIL_GOOGLE_SIGN_IN');
