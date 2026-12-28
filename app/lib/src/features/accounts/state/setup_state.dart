// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_oauth/mail_oauth.dart';
import 'package:mail_setup/mail_setup.dart';
import 'package:mail_store/mail_store.dart';

import 'gmail_guide.dart';

/// Where the account setup flow is.
sealed class SetupState {
  const SetupState();
}

/// Waiting for email and password.
final class EnteringCredentials extends SetupState {
  const EnteringCredentials({this.error});

  final String? error;
}

/// Looking for settings.
final class Discovering extends SetupState {
  const Discovering(this.step);

  final DiscoveryStep? step;
}

/// Signing in on the provider's own page, in the browser.
final class SigningIn extends SetupState {
  const SigningIn(this.provider);

  final OAuthProvider provider;
}

/// This build has no registration with [provider]: the user can enter
/// their own ("bring your own client ID").
final class EnteringOwnClient extends SetupState {
  const EnteringOwnClient(this.provider, {this.error});

  final OAuthProvider provider;
  final String? error;
}

/// Settings found; the user confirms (always shown, so the user sees where
/// the password will go).
final class ReviewingSettings extends SetupState {
  const ReviewingSettings(this.settings);

  final DiscoveredSettings settings;
}

/// The user enters or edits settings by hand.
final class EditingSettings extends SetupState {
  const EditingSettings({this.prefill, this.notice});

  final DiscoveredSettings? prefill;

  /// Why the form is shown (e.g. nothing was found).
  final String? notice;
}

/// Logging in to check the settings.
final class Verifying extends SetupState {
  const Verifying(this.settings, {this.saving = false});

  final DiscoveredSettings settings;

  /// The check passed: the account is being saved, too late to cancel.
  final bool saving;
}

/// The check failed.
final class VerificationFailed extends SetupState {
  const VerificationFailed(this.settings, this.result, {this.hostingServer});

  final DiscoveredSettings settings;
  final VerificationResult result;

  /// For a certificate issued to a shared hosting server: that server's
  /// own name, which its certificate is valid for (checked), to offer.
  final String? hostingServer;

  /// The host name to offer instead of the failing one, if any.
  String? get suggestedHost => hostingServer ?? result.suggestedHost;
}

/// Asking for the password alone, keeping the settings.
final class EnteringPassword extends SetupState {
  const EnteringPassword(this.settings, {this.appPassword = false});

  final DiscoveredSettings settings;

  /// Whether the server wants an app password.
  final bool appPassword;
}

/// A Gmail or Google Workspace address: the guided app password setup
/// instead of a password field and server settings.
final class SettingUpGmail extends SetupState {
  const SettingUpGmail(this.guide);

  final GmailGuide guide;
}

/// The account is saved.
final class SetupDone extends SetupState {
  const SetupDone(this.account);

  final Account account;
}
