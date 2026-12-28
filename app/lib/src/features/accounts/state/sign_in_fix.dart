// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

/// The button that fixes a refused login; [oauth] when the account signs in
/// with OAuth, so it has no password here.
String signInFixLabel({required bool oauth}) =>
    oauth ? 'Sign in again' : 'Update password';
