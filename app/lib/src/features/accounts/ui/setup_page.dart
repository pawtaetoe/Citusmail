// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mail_oauth/mail_oauth.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_setup/mail_setup.dart';
import 'package:mail_store/mail_store.dart';

import '../../../app/app.dart' show appName;
import '../../../core/state/validation.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../reader/ui/link_opener.dart';
import '../state/account_fields.dart';
import '../state/setup_controller.dart';
import 'gmail_guide_view.dart';

/// The add-account flow. Calls [onDone] with the saved account.
class SetupPage extends StatefulWidget {
  const SetupPage({
    super.key,
    required this.controller,
    required this.onDone,
    this.onCancel,
    this.onAddFromPhone,
  });

  final SetupController controller;
  final void Function(Account account) onDone;

  /// Shown as a close button when there is somewhere to go back to.
  /// Without it this is the first run, and the page says what $appName
  /// is before asking for an account.
  final VoidCallback? onCancel;

  /// On computers: "Add accounts from your phone" (scan a QR code with
  /// the phone app), offered under the first step.
  final VoidCallback? onAddFromPhone;

  /// From this width the first run shows its welcome beside the form.
  static const twoColumnWidth = 840.0;

  @override
  State<SetupPage> createState() => _SetupPageState();
}

class _SetupPageState extends State<SetupPage> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChange);
  }

  @override
  void didUpdateWidget(SetupPage old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onChange);
      widget.controller.addListener(_onChange);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    final state = widget.controller.state;
    if (state is SetupDone) widget.onDone(state.account);
    setState(() {});
  }

  Future<bool> _askMozilla(String domain) async {
    final allowed = await showDialog<bool>(
      context: context,
      builder: (context) => CitusDialog(
        title: const Text('Ask Mozilla\'s database?'),
        description:
            '$appName couldn\'t find the settings itself. Mozilla keeps a public list of mail settings.\n\n'
            'Only the domain "$domain" is sent to Mozilla, never your email address.',
        actions: [
          CitusButton(
            variant: CitusButtonVariant.outline,
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Don\'t ask'),
          ),
          CitusButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Ask Mozilla'),
          ),
        ],
      ),
    );
    return allowed ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.controller.state;
    return PopScope(
      // Only the first step of the first run lets Back leave the app.
      // Elsewhere Back (Android's gesture or button) steps back inside
      // setup, like the page's own Back button, instead of closing the
      // app and losing what was entered.
      canPop: state is EnteringCredentials && widget.onCancel == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_back(state));
      },
      child: _page(context),
    );
  }

  /// The system Back on [state].
  Future<void> _back(SetupState state) async {
    switch (state) {
      // A check is running: wait for its answer.
      case Discovering() || Verifying() || SetupDone():
        return;
      // Waiting for the browser: stop and step back.
      case SigningIn():
        widget.controller.cancelSignIn();
      // A step back inside the guide; out of it from its intro.
      case SettingUpGmail(:final guide):
        if (guide.connecting) return;
        if (!guide.back()) widget.controller.restart();
      case EnteringCredentials():
        widget.onCancel?.call();
        return;
      case EditingSettings():
        final leave = await showDialog<bool>(
          context: context,
          builder: (context) => CitusDialog(
            title: const Text('Leave the server settings?'),
            description: 'What you typed here will be lost.',
            actions: [
              CitusButton(
                variant: CitusButtonVariant.outline,
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Stay'),
              ),
              CitusButton(
                variant: CitusButtonVariant.outline,
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Leave'),
              ),
            ],
          ),
        );
        if (leave != true || !mounted) return;
        if (widget.controller.state != state) return;
        widget.controller.restart();
      case _:
        widget.controller.restart();
    }
  }

  Widget _page(BuildContext context) {
    final controller = widget.controller;
    final firstRun = widget.onCancel == null;
    final Widget form = AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      child: switch (controller.state) {
        EnteringCredentials(:final error) => _CredentialsForm(
          key: const ValueKey('credentials'),
          showMark: !firstRun,
          initialEmail: controller.email,
          error: error,
          canSignInWith: controller.canSignInWith,
          canOffer: controller.canOffer,
          providerFor: controller.providerFor,
          optionalProviderFor: (email) =>
              switch (controller.optionalProviderFor(email)) {
                final p? when controller.canOffer(p) => p,
                _ => null,
              },
          onOptionalOAuth: (provider, email, name) => controller.signInWithAny(
            provider,
            email: email,
            displayName: name,
          ),
          onOwnClient: (provider, email, name) => controller.enterOwnClient(
            provider,
            email: email,
            displayName: name,
          ),
          onSubmit: (email, password, name) => controller.start(
            email: email,
            password: password,
            displayName: name,
            askMozillaConsent: _askMozilla,
          ),
          onGmail: (email, name) =>
              controller.startGmail(email: email, displayName: name),
          // Built-in sign-in, or the user's own registration.
          onOAuth: (provider, email, name) => controller.signInWithAny(
            provider,
            email: email,
            displayName: name,
          ),
        ),
        EnteringOwnClient(:final provider, :final error) => _OwnClientForm(
          key: const ValueKey('own-client'),
          provider: provider,
          error: error,
          onSubmit: (registration) =>
              controller.useOwnClient(provider, registration),
          onBack: controller.restart,
        ),
        SettingUpGmail(:final guide) => GmailGuideView(
          key: const ValueKey('gmail'),
          guide: guide,
          onLeave: controller.restart,
          onAdvanced: controller.editGmailSettings,
        ),
        SigningIn(:final provider) => _Busy(
          key: const ValueKey('signing-in'),
          text:
              'Sign in on ${provider.name}\'s page in your browser, then come back '
              'here.',
          onCancel: controller.cancelSignIn,
        ),
        Discovering(:final step) => _Busy(
          key: const ValueKey('discovering'),
          text: SetupText.step(step),
        ),
        ReviewingSettings(:final settings) => _ReviewSettings(
          key: const ValueKey('review'),
          settings: settings,
          onContinue: () => controller.useSettings(settings),
          onEdit: () => controller.editSettings(settings),
        ),
        EditingSettings(:final prefill, :final notice) => _SettingsForm(
          key: const ValueKey('edit'),
          email: controller.email,
          prefill: prefill,
          notice: notice,
          onSubmit: controller.useSettings,
          onBack: controller.restart,
        ),
        Verifying() => const _Busy(
          key: ValueKey('verifying'),
          text: 'Signing in to check the settings…',
        ),
        VerificationFailed(
          :final settings,
          :final result,
          :final hostingServer,
          :final suggestedHost,
        ) =>
          _Failed(
            key: const ValueKey('failed'),
            settings: settings,
            result: result,
            hostingServer: hostingServer,
            suggestedHost: suggestedHost,
            onEdit: () => controller.editSettings(settings),
            onRestart: controller.restart,
            onUseSuggested: suggestedHost == null
                ? null
                : () => controller.useSuggestedHost(
                    settings,
                    result.role!,
                    suggestedHost,
                  ),
          ),
        SetupDone() => const _Busy(
          key: ValueKey('done'),
          text: 'Account added.',
        ),
      },
    );
    final fromPhone = widget.onAddFromPhone;
    final Widget content =
        fromPhone == null || controller.state is! EnteringCredentials
        ? form
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              form,
              const SizedBox(height: 24),
              const Divider(),
              const SizedBox(height: 12),
              const Text(
                'Already use $appName on your phone? Bring all your accounts '
                'over by scanning a code.',
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: CitusButton(
                  key: const Key('add-from-phone'),
                  variant: CitusButtonVariant.outline,
                  icon: AppIcons.pairing,
                  onPressed: fromPhone,
                  child: const Text('Add accounts from your phone'),
                ),
              ),
            ],
          );
    // The form in a readable column, in the middle of the space it has;
    // the Gmail guide from the top, so its steps don't move about.
    final top = controller.state is SettingUpGmail;
    Widget column(Widget child) => SafeArea(
      child: Align(
        alignment: top ? Alignment.topCenter : Alignment.center,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: child,
          ),
        ),
      ),
    );
    if (!firstRun) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('Add account'),
          automaticallyImplyLeading: false,
          actions: [
            CitusButton.icon(
              tooltip: 'Cancel',
              icon: AppIcons.close,
              onPressed: widget.onCancel,
            ),
          ],
        ),
        body: column(content),
      );
    }
    // The first thing a new user sees: what the app is, then the form.
    return Scaffold(
      body: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth >= SetupPage.twoColumnWidth) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: box.maxWidth * 0.42,
                  child: const _Welcome(wide: true),
                ),
                Expanded(child: column(content)),
              ],
            );
          }
          // Narrow: above the form, only on its first step.
          if (controller.state is! EnteringCredentials) return column(content);
          return column(
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _Welcome(wide: false),
                const SizedBox(height: 24),
                content,
              ],
            ),
          );
        },
      ),
    );
  }
}

class _CredentialsForm extends StatefulWidget {
  const _CredentialsForm({
    super.key,
    required this.initialEmail,
    required this.onSubmit,
    required this.onOAuth,
    required this.canSignInWith,
    required this.providerFor,
    required this.canOffer,
    required this.optionalProviderFor,
    required this.onOptionalOAuth,
    required this.onOwnClient,
    required this.onGmail,
    this.error,
    this.showMark = true,
  });

  /// The app's mark over the heading; the first run shows it larger in
  /// its welcome instead.
  final bool showMark;

  final String initialEmail;
  final String? error;
  final void Function(String email, String password, String name) onSubmit;
  final void Function(OAuthProvider provider, String email, String name)
  onOAuth;
  final bool Function(OAuthProvider provider) canSignInWith;
  final OAuthProvider? Function(String email) providerFor;

  /// A provider the address may sign in with instead of a password.
  final OAuthProvider? Function(String email) optionalProviderFor;

  /// Whether sign-in with a provider can be offered at all (built in, or
  /// with the user's own registration).
  final bool Function(OAuthProvider provider) canOffer;
  final void Function(OAuthProvider provider, String email, String name)
  onOptionalOAuth;
  final void Function(OAuthProvider provider, String email, String name)
  onOwnClient;

  /// A Gmail address: the guided app password setup.
  final void Function(String email, String name) onGmail;

  @override
  State<_CredentialsForm> createState() => _CredentialsFormState();
}

class _CredentialsFormState extends State<_CredentialsForm> {
  final _form = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.initialEmail);
  final _password = TextEditingController();
  final _name = TextEditingController();
  bool _showPassword = false;

  /// The provider the typed address must sign in with, if any.
  OAuthProvider? _provider;

  /// A built-in provider for the typed address (Gmail: app passwords).
  KnownProvider? _known;

  /// A sign-in the address may use instead of a password (Gmail: Google).
  OAuthProvider? _optional;

  @override
  void initState() {
    super.initState();
    _provider = widget.providerFor(_email.text);
    _known = KnownProvider.forEmail(_email.text);
    _optional = widget.optionalProviderFor(_email.text);
    _email.addListener(() {
      final provider = widget.providerFor(_email.text);
      final known = KnownProvider.forEmail(_email.text);
      final optional = widget.optionalProviderFor(_email.text);
      setState(() {
        _provider = provider;
        _known = known;
        _optional = optional;
      });
    });
    // Continue follows what is typed.
    _password.addListener(() => setState(() {}));
    _name.addListener(() => setState(() {}));
  }

  /// The address, checked: what goes on to the controller.
  Validated<String> get _checkedEmail => AccountFields.email(_email.text);

  /// The name, checked ('' when none).
  Validated<String> get _checkedName => AccountFields.displayName(_name.text);

  /// Whether everything Continue needs is valid.
  bool get _valid =>
      _checkedEmail.isValid &&
      _checkedName.isValid &&
      (_provider != null || _gmail || _password.text.isNotEmpty);

  /// A Gmail address: no password here, the guide asks for an app
  /// password step by step.
  bool get _gmail => _known?.needsAppPassword ?? false;

  /// Signing in on the provider's page needs only a valid address.
  void _withProvider(
    void Function(OAuthProvider provider, String email, String name) action,
  ) {
    final (email, name) = (_checkedEmail, _checkedName);
    if (email case Valid(value: final address)) {
      if (name case Valid(value: final displayName)) {
        return action(_optional!, address, displayName);
      }
    }
    _form.currentState!.validate();
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_form.currentState!.validate() || !_valid) return;
    final email = _checkedEmail.valueOrNull!;
    final name = _checkedName.valueOrNull!;
    if (_provider case final provider?) {
      widget.onOAuth(provider, email, name);
    } else if (_gmail) {
      widget.onGmail(email, name);
    } else {
      widget.onSubmit(email, _password.text, name);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _form,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.showMark) ...[
            const Align(
              alignment: Alignment.centerLeft,
              child: CitusMark(size: 36),
            ),
            const SizedBox(height: 20),
          ],
          Text(
            'Sign in to your email',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          const Text(
            '$appName connects directly to your mail provider. Your password is stored only in this '
            'device\'s keychain.',
          ),
          const SizedBox(height: 24),
          TextFormField(
            controller: _email,
            decoration: const InputDecoration(labelText: 'Email address'),
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            autocorrect: false,
            validator: AccountFields.email.field,
          ),
          if (_provider case final provider?) ...[
            const SizedBox(height: 12),
            Text(
              widget.canSignInWith(provider)
                  ? '${provider.name} asks you to sign in on its own page. Your browser opens '
                        'for that; $appName never sees your password.'
                  : widget.canOffer(provider)
                  ? '${provider.name} asks you to sign in on its own page. This copy of '
                        '$appName has no ${provider.name} sign-in of its own, so you sign in '
                        'through your own free app registration with ${provider.name}.'
                  : '${provider.name} accounts need ${provider.name} sign-in, which this copy '
                        'of $appName can\'t do yet.',
            ),
            if (!provider.configured && widget.canOffer(provider))
              Align(
                alignment: Alignment.centerLeft,
                child: CitusButton(
                  key: const Key('own-client-required'),
                  variant: CitusButtonVariant.link,
                  onPressed: () => switch ((_checkedEmail, _checkedName)) {
                    (Valid(value: final email), Valid(value: final name)) =>
                      widget.onOwnClient(provider, email, name),
                    _ => _form.currentState!.validate(),
                  },
                  child: Text('Use your own ${provider.name} client ID'),
                ),
              ),
          ] else if (_gmail) ...[
            const SizedBox(height: 12),
            Text(
              key: const Key('gmail-hint'),
              'Gmail connects with an app password. $appName shows you how, '
              'step by step.',
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: CitusTokens.of(context).mutedForeground),
            ),
          ] else ...[
            const SizedBox(height: 16),
            TextFormField(
              controller: _password,
              obscureText: !_showPassword,
              autofillHints: const [AutofillHints.password],
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'Password',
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
              validator: (v) =>
                  (v ?? '').isEmpty ? 'Enter your password' : null,
              onFieldSubmitted: (_) => _submit(),
            ),
          ],
          const SizedBox(height: 16),
          TextFormField(
            controller: _name,
            decoration: const InputDecoration(
              labelText: 'Your name (optional)',
              helperText: 'Shown to people you write to',
            ),
            validator: AccountFields.displayName.field,
          ),
          if (widget.error != null) ...[
            const SizedBox(height: 16),
            Text(
              widget.error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 24),
          CitusButton(
            onPressed:
                _valid &&
                    (_provider == null ||
                        widget.canSignInWith(_provider!) ||
                        widget.canOffer(_provider!))
                ? _submit
                : null,
            child: Text(
              _provider == null
                  ? 'Continue'
                  : 'Continue with ${_provider!.name}',
            ),
          ),
          // Tester builds only (CITUSMAIL_GOOGLE_SIGN_IN): the app password
          // guide stays the main way.
          if (_provider == null && _optional != null) ...[
            const SizedBox(height: 12),
            const CitusSeparator(label: 'or'),
            const SizedBox(height: 12),
            CitusButton(
              key: const Key('optional-sign-in'),
              variant: CitusButtonVariant.outline,
              icon: AppIcons.signInWithBrowser,
              onPressed: () => _withProvider(widget.onOptionalOAuth),
              child: Text('Sign in with ${_optional!.name} (testers)'),
            ),
            const SizedBox(height: 4),
            Text(
              'You sign in on ${_optional!.name}\'s page in your browser, and $appName never '
              'sees your password.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (!_optional!.configured)
              CitusButton(
                key: const Key('own-client'),
                variant: CitusButtonVariant.link,
                onPressed: () => _withProvider(widget.onOwnClient),
                child: Text('Use your own ${_optional!.name} client ID'),
              ),
          ],
        ],
      ),
    );
  }
}

/// The user's own registration with a provider ("bring your own client
/// ID"), for builds without one. Steps are written for Google.
class _OwnClientForm extends StatefulWidget {
  const _OwnClientForm({
    super.key,
    required this.provider,
    required this.onSubmit,
    required this.onBack,
    this.error,
  });

  final OAuthProvider provider;
  final String? error;
  final void Function(OAuthRegistration registration) onSubmit;
  final VoidCallback onBack;

  @override
  State<_OwnClientForm> createState() => _OwnClientFormState();
}

class _OwnClientFormState extends State<_OwnClientForm> {
  static const _googleSteps = [
    'Create a project, and turn on the Gmail API for it.',
    'Set up the OAuth consent screen ("External"), and add your own address as a test user.',
    'Create an OAuth client ID of type "Desktop app".',
    'Copy its client ID and client secret here.',
  ];

  static const _entraRegister =
      'App registrations > New registration. Supported account types: personal Microsoft '
      'accounts and accounts in any organizational directory.';
  static const _entraPlatform =
      'Authentication > Add a platform > Mobile and desktop applications, with the redirect '
      'URIs http://127.0.0.1 and com.fluminaris.citusmail://oauth. Turn on "Allow public '
      'client flows".';
  static const _entraPermissions =
      'API permissions > Add a permission > APIs my organization uses > Office 365 Exchange '
      'Online > Delegated: IMAP.AccessAsUser.All and SMTP.Send.';
  static const _microsoftSteps = [
    _entraRegister,
    _entraPlatform,
    _entraPermissions,
    'Copy the Application (client) ID from Overview here.',
  ];

  final _clientId = TextEditingController();
  final _secret = TextEditingController();

  static final _googleConsole = Uri.parse(
    'https://console.cloud.google.com/apis/credentials',
  );
  static final _entra = Uri.parse(
    'https://entra.microsoft.com/#view/Microsoft_AAD_RegisteredApps/ApplicationsListBlade',
  );

  bool get _google => widget.provider.id == 'google';

  @override
  void initState() {
    super.initState();
    _clientId.addListener(() => setState(() {}));
    _secret.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _clientId.dispose();
    _secret.dispose();
    super.dispose();
  }

  /// What was typed, as a registration.
  OAuthRegistration get _registration =>
      OAuthRegistration(_clientId.text, _secret.text);

  /// Why it isn't one for the provider (mail_oauth's own check), or null.
  String? get _problem => _registration.problemFor(widget.provider);

  @override
  Widget build(BuildContext context) {
    final name = widget.provider.name;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Your own $name client ID',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 8),
        Text(
          _google
              ? 'This copy of $appName has no $name sign-in of its own yet. You can sign in '
                    'through your own free Google Cloud project instead:'
              : 'This copy of $appName has no $name sign-in of its own yet. You can sign in '
                    'through your own free app registration in Microsoft Entra instead:',
        ),
        const SizedBox(height: 8),
        for (final (i, step)
            in (_google ? _googleSteps : _microsoftSteps).indexed)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('${i + 1}. $step'),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: CitusButton(
            variant: CitusButtonVariant.link,
            icon: AppIcons.openExternal,
            onPressed: () =>
                LinkOpener.launch(context, _google ? _googleConsole : _entra),
            child: Text(
              _google
                  ? 'Open Google Cloud (${_googleConsole.host})'
                  : 'Open Microsoft Entra (${_entra.host})',
            ),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _clientId,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: _google ? 'Client ID' : 'Application (client) ID',
            hintText: _google
                ? '…apps.googleusercontent.com'
                : '00000000-0000-0000-0000-000000000000',
          ),
        ),
        if (_google) ...[
          const SizedBox(height: 16),
          TextField(
            controller: _secret,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(labelText: 'Client secret'),
          ),
        ],
        const SizedBox(height: 8),
        Text(
          _google
              ? 'Both stay in this device\'s keychain. While the project is in testing, Google '
                    'ends the sign-in after 7 days, and you sign in again.'
              : 'It stays in this device\'s keychain. No client secret is needed.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        // Once something is typed, what is still wrong with it; before
        // that, why the last try failed.
        if ((_clientId.text.trim().isEmpty ? null : _problem) ?? widget.error
            case final error?) ...[
          const SizedBox(height: 16),
          Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        const SizedBox(height: 24),
        CitusButton(
          onPressed: _problem == null
              ? () => widget.onSubmit(_registration)
              : null,
          child: Text('Continue with $name'),
        ),
        const SizedBox(height: 8),
        CitusButton(
          variant: CitusButtonVariant.outline,
          onPressed: widget.onBack,
          child: const Text('Back'),
        ),
      ],
    );
  }
}

class _Busy extends StatelessWidget {
  const _Busy({super.key, required this.text, this.onCancel});

  final String text;

  /// Shown as a Cancel button when the wait can be stopped.
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const SizedBox(height: 48),
      const CircularProgressIndicator(),
      const SizedBox(height: 24),
      Text(text, textAlign: TextAlign.center),
      if (onCancel case final cancel?) ...[
        const SizedBox(height: 24),
        CitusButton(
          variant: CitusButtonVariant.outline,
          onPressed: cancel,
          child: const Text('Cancel'),
        ),
      ],
    ],
  );
}

class _ServerSummary extends StatelessWidget {
  const _ServerSummary({required this.label, required this.server});

  final String label;
  final ServerCandidate server;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: const Icon(AppIcons.server),
    title: Text('$label: ${server.host}'),
    subtitle: Text(
      'Port ${server.port} · ${SetupText.security(server.security)}',
    ),
  );
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text, this.warning = false});

  final String text;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: warning ? scheme.errorContainer : scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(CitusmailTheme.radiusCard),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            warning ? AppIcons.warning : AppIcons.info,
            color: warning
                ? scheme.onErrorContainer
                : scheme.onSecondaryContainer,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: warning
                    ? scheme.onErrorContainer
                    : scheme.onSecondaryContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReviewSettings extends StatelessWidget {
  const _ReviewSettings({
    super.key,
    required this.settings,
    required this.onContinue,
    required this.onEdit,
  });

  final DiscoveredSettings settings;
  final VoidCallback onContinue;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('Settings found', style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 4),
      Text('For ${settings.email}, ${SetupText.source(settings.source)}.'),
      const SizedBox(height: 16),
      for (final warning in settings.warnings)
        _Notice(text: SetupText.warning(warning, settings), warning: true),
      _ServerSummary(label: 'Incoming (IMAP)', server: settings.imap),
      _ServerSummary(label: 'Outgoing (SMTP)', server: settings.smtp),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(AppIcons.person),
        title: Text('User name: ${settings.username}'),
      ),
      const SizedBox(height: 16),
      CitusButton(
        onPressed: onContinue,
        child: Text(
          settings.needsConfirmation ? 'I\'ve checked, continue' : 'Continue',
        ),
      ),
      const SizedBox(height: 8),
      CitusButton(
        variant: CitusButtonVariant.outline,
        onPressed: onEdit,
        child: const Text('Edit settings'),
      ),
    ],
  );
}

class _Failed extends StatelessWidget {
  const _Failed({
    super.key,
    required this.settings,
    required this.result,
    required this.onEdit,
    required this.onRestart,
    this.hostingServer,
    this.suggestedHost,
    this.onUseSuggested,
  });

  final DiscoveredSettings settings;
  final VerificationResult result;

  /// The shared hosting server's own (checked) name, if found.
  final String? hostingServer;

  /// The name [onUseSuggested] switches to.
  final String? suggestedHost;
  final VoidCallback onEdit;
  final VoidCallback onRestart;
  final VoidCallback? onUseSuggested;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'Couldn\'t sign in',
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      const SizedBox(height: 16),
      _Notice(
        text: SetupText.problem(result, settings, hostingServer: hostingServer),
        warning: true,
      ),
      if (onUseSuggested != null) ...[
        CitusButton(
          onPressed: onUseSuggested,
          child: Text(
            hostingServer != null
                ? 'Use $hostingServer'
                : 'Use $suggestedHost instead',
          ),
        ),
        const SizedBox(height: 8),
      ],
      if (result.problem == VerificationProblem.appPasswordRequired)
        CitusButton(
          onPressed: onRestart,
          child: const Text('Enter an app password'),
        )
      else if (result.problem == VerificationProblem.credentials)
        CitusButton(
          onPressed: onRestart,
          child: const Text('Enter the password again'),
        )
      else
        CitusButton(
          variant: CitusButtonVariant.outline,
          onPressed: onRestart,
          child: const Text('Start over'),
        ),
      const SizedBox(height: 8),
      CitusButton(
        variant: CitusButtonVariant.outline,
        onPressed: onEdit,
        child: const Text('Edit settings'),
      ),
    ],
  );
}

/// Manual settings. Defaults follow the most common layout for the domain.
class _SettingsForm extends StatefulWidget {
  const _SettingsForm({
    super.key,
    required this.email,
    required this.onSubmit,
    required this.onBack,
    this.prefill,
    this.notice,
  });

  final String email;
  final DiscoveredSettings? prefill;
  final String? notice;
  final void Function(DiscoveredSettings settings) onSubmit;
  final VoidCallback onBack;

  @override
  State<_SettingsForm> createState() => _SettingsFormState();
}

class _SettingsFormState extends State<_SettingsForm> {
  final _form = GlobalKey<FormState>();
  late final String _domain = widget.email.substring(
    widget.email.lastIndexOf('@') + 1,
  );
  late final _imapHost = TextEditingController(
    text: widget.prefill?.imap.host ?? 'imap.$_domain',
  );
  late final _imapPort = TextEditingController(
    text: '${widget.prefill?.imap.port ?? 993}',
  );
  late var _imapSecurity =
      widget.prefill?.imap.security ?? ConnectionSecurity.implicitTls;
  late final _smtpHost = TextEditingController(
    text: widget.prefill?.smtp.host ?? 'smtp.$_domain',
  );
  late final _smtpPort = TextEditingController(
    text: '${widget.prefill?.smtp.port ?? 465}',
  );
  late var _smtpSecurity =
      widget.prefill?.smtp.security ?? ConnectionSecurity.implicitTls;
  late final _username = TextEditingController(
    text: widget.prefill?.username ?? widget.email,
  );

  List<TextEditingController> get _fields => [
    _imapHost,
    _imapPort,
    _smtpHost,
    _smtpPort,
    _username,
  ];

  @override
  void initState() {
    super.initState();
    // "Check and continue" follows what is typed.
    for (final c in _fields) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final c in _fields) {
      c.dispose();
    }
    super.dispose();
  }

  /// The settings as typed, each field checked; null while one isn't
  /// valid.
  DiscoveredSettings? get _settings {
    final imapHost = AccountFields.host(_imapHost.text).valueOrNull;
    final imapPort = AccountFields.port(_imapPort.text).valueOrNull;
    final smtpHost = AccountFields.host(_smtpHost.text).valueOrNull;
    final smtpPort = AccountFields.port(_smtpPort.text).valueOrNull;
    final username = AccountFields.username(_username.text).valueOrNull;
    if (imapHost == null ||
        imapPort == null ||
        smtpHost == null ||
        smtpPort == null ||
        username == null) {
      return null;
    }
    return DiscoveredSettings(
      email: widget.email,
      imap: ServerCandidate(imapHost, imapPort, _imapSecurity),
      smtp: ServerCandidate(smtpHost, smtpPort, _smtpSecurity),
      username: username,
      source: DiscoverySource.manual,
    );
  }

  void _submit() {
    if (!_form.currentState!.validate()) return;
    if (_settings case final settings?) widget.onSubmit(settings);
  }

  Widget _server(
    String title,
    TextEditingController host,
    TextEditingController port,
    ConnectionSecurity security,
    void Function(ConnectionSecurity) onSecurity,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        TextFormField(
          controller: host,
          decoration: const InputDecoration(labelText: 'Server'),
          validator: AccountFields.host.field,
          autocorrect: false,
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            SizedBox(
              width: 120,
              child: TextFormField(
                controller: port,
                decoration: const InputDecoration(labelText: 'Port'),
                keyboardType: TextInputType.number,
                validator: AccountFields.port.field,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              // Long labels shorten instead of overflowing a narrow column.
              child: CitusSelect<ConnectionSecurity>(
                variant: CitusSelectVariant.field,
                label: 'Security',
                value: security,
                options: [
                  for (final s in ConnectionSecurity.values)
                    CitusSelectOption(s, SetupText.security(s)),
                ],
                onChanged: (s) => setState(() => onSecurity(s)),
              ),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Form(
    key: _form,
    autovalidateMode: AutovalidateMode.onUserInteraction,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Server settings',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 16),
        if (widget.notice != null) _Notice(text: widget.notice!),
        const _Notice(
          text:
              '$appName only connects with encryption. Unencrypted servers are not offered.',
        ),
        _server(
          'Incoming (IMAP)',
          _imapHost,
          _imapPort,
          _imapSecurity,
          (s) => _imapSecurity = s,
        ),
        const SizedBox(height: 24),
        _server(
          'Outgoing (SMTP)',
          _smtpHost,
          _smtpPort,
          _smtpSecurity,
          (s) => _smtpSecurity = s,
        ),
        const SizedBox(height: 24),
        TextFormField(
          controller: _username,
          decoration: const InputDecoration(labelText: 'User name'),
          validator: AccountFields.username.field,
          autocorrect: false,
        ),
        const SizedBox(height: 24),
        CitusButton(
          onPressed: _settings == null ? null : _submit,
          child: const Text('Check and continue'),
        ),
        const SizedBox(height: 8),
        CitusButton(
          variant: CitusButtonVariant.outline,
          onPressed: widget.onBack,
          child: const Text('Back'),
        ),
      ],
    ),
  );
}

/// The first run's welcome: the mark, the name and what $appName does,
/// in a few words. Beside the form on a wide window (on the sidebar's
/// spruce), above it on a phone.
final class _Welcome extends StatelessWidget {
  const _Welcome({required this.wide});

  final bool wide;

  static const promises = [
    (AppIcons.privacy, 'Blocks trackers and hides remote images'),
    (AppIcons.deliveries, 'Finds deliveries, bills and trips in your mail'),
    (AppIcons.lock, 'Your password stays on this device'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = wide ? Colors.white : theme.colorScheme.onSurface;
    final muted = wide
        ? Colors.white.withValues(alpha: 0.78)
        : theme.colorScheme.onSurfaceVariant;
    final accent = wide ? CitusPalette.citrus : theme.colorScheme.primary;
    final body = Column(
      key: const ValueKey('welcome'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CitusMark(size: wide ? 96 : 64),
        const SizedBox(height: 24),
        Text(
          'Welcome to $appName',
          style:
              (wide
                      ? theme.textTheme.headlineMedium
                      : theme.textTheme.headlineSmall)
                  ?.copyWith(color: ink),
        ),
        const SizedBox(height: 8),
        Text(
          'A calm, private mail app. It works with the email address you '
          'already have.',
          style: theme.textTheme.bodyLarge?.copyWith(color: muted),
        ),
        const SizedBox(height: 24),
        for (final (icon, text) in promises)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              children: [
                Icon(icon, size: 20, color: accent),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    text,
                    style: theme.textTheme.bodyMedium?.copyWith(color: ink),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
    if (!wide) return body;
    return ColoredBox(
      color: CitusPalette.spruce,
      child: SafeArea(
        right: false,
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(48),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: body,
            ),
          ),
        ),
      ),
    );
  }
}
