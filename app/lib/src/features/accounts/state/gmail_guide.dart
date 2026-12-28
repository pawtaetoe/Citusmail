// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:mail_setup/mail_setup.dart';

import '../../../app/app.dart' show appName;
import '../../../core/text/problem_text.dart';
import 'setup_controller.dart' show SetupText;

/// Where the guided Gmail setup is. [intro] has no number; the others are
/// steps 1 to 4.
enum GmailStep {
  intro,

  /// 1: 2-Step Verification on (Google offers app passwords only then).
  twoStep,

  /// 2: the app password made on Google's page.
  create,

  /// 3: the code pasted here.
  paste,

  /// 4: checked with Gmail (IMAP, then SMTP), and saved.
  connect;

  /// 1 to 4, or null for the intro.
  int? get number => this == intro ? null : index;

  static const count = 4;
}

/// What went wrong connecting, in the guide's terms: each has its own
/// explanation and next step ([GmailGuideText]).
enum GmailProblem {
  /// Gmail asked for an app password: the normal Google password was
  /// entered.
  normalPassword,

  /// Gmail refused the code: mistyped, revoked, or for another account.
  wrongCode,

  /// IMAP is off in the account's Gmail settings (older accounts).
  imapOff,

  /// IMAP is off for a work or school domain, by its administrator.
  imapOffByAdmin,

  /// Google wants a sign-in on its website first.
  webSignIn,

  /// Too many tries or connections, or a passing problem: later.
  busy,

  /// Anything else: offline, a timeout, the server, a certificate (the
  /// general setup wording).
  other;

  static GmailProblem of(VerificationResult result) => switch (result.problem) {
    VerificationProblem.appPasswordRequired => normalPassword,
    VerificationProblem.credentials => wrongCode,
    VerificationProblem.imapDisabled => imapOff,
    VerificationProblem.imapDisabledByAdmin => imapOffByAdmin,
    VerificationProblem.webLoginRequired => webSignIn,
    VerificationProblem.busy => busy,
    _ => other,
  };
}

/// Reads the clipboard's text, or null.
typedef ReadClipboard = Future<String?> Function();

Future<String?> _systemClipboard() async =>
    (await Clipboard.getData(Clipboard.kTextPlain))?.text;

Future<void> _clearSystemClipboard() =>
    Clipboard.setData(const ClipboardData(text: ''));

/// The guided Gmail setup: an app password made on Google's page and
/// pasted here, step by step, instead of a password field. Used to add an
/// account and to reconnect one.
///
/// Its place and what was pasted live here, not in the widgets, so the
/// guide is where the user left it when they come back from the browser
/// (the screen may have been rebuilt meanwhile, by the app lock for one).
///
/// The clipboard is only read when the user taps Paste, or comes back to
/// the guide after opening Google's app password page ([returned]); never
/// in the background. The code stays in memory until it is saved (in the
/// keychain, like any password) or the guide is left; it is never logged.
final class GmailGuide extends ChangeNotifier {
  GmailGuide({
    required this.email,
    required this.settings,
    required this._check,
    required this._save,
    this.workspace = false,
    this.notice,
    this._code = '',
    this._step = GmailStep.intro,
    ReadClipboard? readClipboard,
    Future<void> Function()? clearClipboard,
  }) : _readClipboardText = readClipboard ?? _systemClipboard,
       _clearClipboardText = clearClipboard ?? _clearSystemClipboard;

  final String email;

  /// Where the code is checked: Gmail's servers, built in or found.
  final DiscoveredSettings settings;

  /// A Google Workspace address (a work or school domain at Google).
  final bool workspace;

  /// Said first, above the intro (why a reconnect needs an app password).
  final String? notice;

  /// Signs in with the code; saves nothing, so it can be cancelled.
  final Future<VerificationResult> Function(String code) _check;

  /// Saves the account with a code that passed [_check].
  final Future<void> Function(String code) _save;
  final ReadClipboard _readClipboardText;
  final Future<void> Function() _clearClipboardText;

  GmailStep _step;
  String _code;
  VerificationResult? _failure;
  String? _error;
  bool _connecting = false;
  bool _saving = false;

  /// The latest check; an earlier one's answer is ignored.
  int _attempt = 0;
  bool _connected = false;
  bool _openedCreatePage = false;
  bool _fromClipboard = false;
  String? _suggested;
  bool _disposed = false;

  GmailStep get step => _step;

  /// The code as typed or pasted.
  String get code => _code;

  /// [code] as an app password (16 lowercase letters), or null.
  String? get normalizedCode => AppPasswordCode.parse(_code);

  /// The hint under the field while what's there isn't 16 letters.
  String? get codeHint => _code.trim().isEmpty || normalizedCode != null
      ? null
      : GmailGuideText.codeHint;

  bool get canConnect => _code.trim().isNotEmpty && !_connecting;

  /// The last check's failure, shown on step 4.
  VerificationResult? get failure => _failure;
  GmailProblem? get problem => switch (_failure) {
    final f? => GmailProblem.of(f),
    null => null,
  };

  /// Why the last check or save threw, shown on step 4.
  String? get error => _error;

  /// Checking the code, or [saving] it.
  bool get connecting => _connecting;

  /// The check passed and the account is being saved: too late to cancel.
  bool get saving => _saving;
  bool get connected => _connected;

  /// A code found on the clipboard on coming back from Google's page, to
  /// offer ("Use the code you copied?"); null once used or dismissed.
  bool get hasSuggestion => _suggested != null;

  void _go(GmailStep step) {
    if (_connecting) return;
    _step = step;
    _notify();
  }

  /// Straight to [step], for the screenshots and tests.
  void goToForTest(GmailStep step) => _go(step);

  /// From the intro to step 1.
  void begin() => _go(GmailStep.twoStep);

  /// "I already have an app password": straight to pasting it.
  void haveCode() => _go(GmailStep.paste);

  void next() {
    if (_step.index < GmailStep.paste.index) {
      _go(GmailStep.values[_step.index + 1]);
    }
  }

  /// One step back; false on the intro (the caller leaves the guide).
  /// Stops a running check; stays while [saving].
  bool back() {
    if (_connecting) {
      cancelCheck();
      return true;
    }
    if (_step == GmailStep.intro) return false;
    _go(switch (_step) {
      // After a failed check: back to the code.
      GmailStep.connect => GmailStep.paste,
      final s => GmailStep.values[s.index - 1],
    });
    return true;
  }

  /// Back to step 2 for a new code: the refused one is dropped.
  void newCode() {
    if (_connecting) return;
    _code = '';
    _fromClipboard = false;
    _failure = null;
    _error = null;
    _go(GmailStep.create);
  }

  /// Back to step 3 to paste another code.
  void otherCode() {
    if (_connecting) return;
    _failure = null;
    _error = null;
    _go(GmailStep.paste);
  }

  void setCode(String text) {
    if (text == _code) return;
    _code = text;
    _fromClipboard = false;
    _notify();
  }

  /// The user opened Google's app password page: coming back may find
  /// the code they copied there.
  void openedCreatePage() => _openedCreatePage = true;

  /// Paste: the clipboard's text into the field (the user asked for it).
  /// Returns false when there was no text.
  Future<bool> paste() async {
    final text = await _readClipboard();
    if (text == null || text.trim().isEmpty) return false;
    _code = text.trim();
    _fromClipboard = true;
    _suggested = null;
    _step = GmailStep.paste;
    _notify();
    return true;
  }

  /// The app came back to the front with the guide on screen. After a
  /// visit to Google's app password page, a 16-letter code on the
  /// clipboard is offered.
  Future<void> returned() async {
    if (!_openedCreatePage ||
        _connecting ||
        normalizedCode != null ||
        (_step != GmailStep.create && _step != GmailStep.paste)) {
      return;
    }
    final found = AppPasswordCode.parse(await _readClipboard() ?? '');
    if (found == null || _disposed) return;
    _suggested = found;
    _notify();
  }

  /// "Use it": the suggested code into the field, on step 3.
  void useSuggestion() {
    final code = _suggested;
    if (code == null) return;
    _suggested = null;
    _code = code;
    _fromClipboard = true;
    _step = GmailStep.paste;
    _notify();
  }

  void dismissSuggestion() {
    _suggested = null;
    _notify();
  }

  /// Stops waiting for the check and goes back to the code, which is kept.
  /// A late answer is ignored and nothing is saved.
  void cancelCheck() {
    if (!_connecting || _saving) return;
    _attempt++;
    _connecting = false;
    _go(GmailStep.paste);
  }

  /// Step 4: checks the code with Gmail (IMAP, then SMTP), then saves the
  /// account. A failure stays on step 4 with what to do.
  Future<void> connect() async {
    if (!canConnect) return;
    final attempt = ++_attempt;
    // Cancelled, or the guide was left.
    bool stopped() => _disposed || attempt != _attempt;
    final code = normalizedCode ?? _code.trim();
    _suggested = null;
    _failure = null;
    _error = null;
    _connecting = true;
    _step = GmailStep.connect;
    _notify();
    final VerificationResult result;
    try {
      result = await _check(code);
      if (stopped()) return;
      if (result.succeeded) {
        _saving = true;
        _notify();
        await _save(code);
      }
    } on Object catch (e) {
      if (!stopped()) {
        // Step 4 must stop showing "Checking" whatever went wrong.
        _connecting = false;
        _saving = false;
        _error = problemText('Couldn\'t connect.', e);
        _notify();
      }
      if (e is Error) rethrow;
      return;
    }
    _connecting = false;
    _saving = false;
    if (result.succeeded) {
      _connected = true;
      if (_fromClipboard) await _clearCopiedCode(code);
    } else {
      _failure = result;
    }
    _notify();
  }

  /// Takes the code off the clipboard once it is saved, so other apps
  /// can't read it later; anything copied since is left alone.
  Future<void> _clearCopiedCode(String code) async {
    try {
      final text = await _readClipboardText();
      if (AppPasswordCode.parse(text ?? '') == code) {
        await _clearClipboardText();
      }
    } on Object {
      // The clipboard isn't essential.
    }
  }

  Future<String?> _readClipboard() async {
    try {
      return await _readClipboardText();
    } on Object {
      return null;
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _code = '';
    _suggested = null;
    super.dispose();
  }
}

/// The guide's wording, in one place: short, plain, no jargon.
abstract final class GmailGuideText {
  static const twoStepUrl = 'https://myaccount.google.com/signinoptions/twosv';
  static const appPasswordsUrl = 'https://myaccount.google.com/apppasswords';
  static const gmailImapSettingsUrl =
      'https://mail.google.com/mail/u/0/#settings/fwdandpop';
  static const gmailUrl = 'https://mail.google.com/';

  static const introTitle = 'Connect your Gmail';
  static const intro =
      'Gmail needs a special password for email apps. It takes about '
      '2 minutes, and your Google password stays private.';
  static const workspaceIntro =
      'Your address uses Gmail (Google Workspace). Gmail needs a special '
      'password for email apps. It takes about 2 minutes, and your Google '
      'password stays private.';
  static const why =
      'Google asks email apps to use an app password instead of your '
      'Google password. It only works for email, and you can remove it any '
      'time in your Google Account.';

  static const twoStepTitle = 'Turn on 2-Step Verification';
  static const twoStep =
      'Google only offers app passwords when 2-Step Verification is on.';
  static const twoStepNote = 'Already on? Just continue.';

  static const createTitle = 'Create an app password';
  static const createSteps = [
    'Sign in if Google asks.',
    'Type $appName as the app name, then tap Create.',
    'Google shows a 16-letter code. Copy it.',
  ];
  static const notOfferedTitle = 'Don\'t see app passwords?';
  static const notOffered = [
    (
      '2-Step Verification is off.',
      'Turn it on first (Step 1), then try again.',
    ),
    (
      'You only use security keys, or Advanced Protection.',
      'Google doesn\'t offer app passwords then. Adding your phone as a '
          'second step can bring them back.',
    ),
    (
      'It\'s a work or school account.',
      'Your administrator may have turned app passwords off. Ask them.',
    ),
  ];

  static const pasteTitle = 'Paste the code';
  static const paste = 'Paste the 16-letter code you copied from Google.';
  static const codeHint = 'App passwords are 16 letters.';
  static const suggestion = 'Use the code you copied?';
  static const suggestionDetail =
      'There\'s a 16-letter code on your clipboard.';

  static const connectTitle = 'Connect';
  static const checking = 'Checking with Gmail…';
  static const saving = 'Saving the account…';
  static const connected = 'Connected.';
  static const failedTitle = 'Couldn\'t connect';

  /// What went wrong, and what to do next.
  static String problem(
    GmailProblem problem,
    VerificationResult result,
    DiscoveredSettings settings,
  ) => switch (problem) {
    GmailProblem.normalPassword =>
      'That looks like your normal Google password. Gmail needs the '
          '16-letter app password from Step 2.',
    GmailProblem.wrongCode =>
      'Gmail didn\'t accept this code. Create a new app password and paste '
          'it here.',
    GmailProblem.imapOff =>
      'Email apps are turned off for this Gmail account. In Gmail on the '
          'web, open Settings → See all settings → Forwarding and POP/IMAP, '
          'choose Enable IMAP, save, then try again.',
    GmailProblem.imapOffByAdmin =>
      'Your organisation has turned off email apps (IMAP) for this account. '
          'Ask your administrator to turn on IMAP access.',
    GmailProblem.webSignIn =>
      'Google wants you to sign in on its website once before an email app '
          'can connect. Open Gmail in your browser, sign in, then try again.',
    GmailProblem.busy =>
      'Gmail is busy right now, or saw too many tries. Wait a few minutes, '
          'then try again.',
    GmailProblem.other => SetupText.problem(result, settings),
  };
}
