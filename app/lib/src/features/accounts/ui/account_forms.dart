// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_oauth/mail_oauth.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_setup/mail_setup.dart';

import '../../../app/app.dart' show appName;
import '../../../core/state/validation.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/citus_mark.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../reader/ui/link_opener.dart';
import '../state/account_fields.dart';
import '../state/setup_controller.dart';
import 'setup_review.dart';

/// Why a form's last try failed, announced to screen readers.
final class _FormError extends StatelessWidget {
  const _FormError(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    liveRegion: true,
    child: Text(
      text,
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    ),
  );
}

/// A password, hidden until asked to show it.
final class _PasswordField extends StatefulWidget {
  const _PasswordField({
    required this.controller,
    required this.onSubmitted,
    this.label = 'Password',
    this.autofocus = false,
  });

  final TextEditingController controller;
  final VoidCallback onSubmitted;
  final String label;
  final bool autofocus;

  @override
  State<_PasswordField> createState() => _PasswordFieldState();
}

final class _PasswordFieldState extends State<_PasswordField> {
  bool _show = false;

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: widget.controller,
    autofocus: widget.autofocus,
    obscureText: !_show,
    autofillHints: const [AutofillHints.password],
    autocorrect: false,
    enableSuggestions: false,
    decoration: InputDecoration(
      labelText: widget.label,
      suffixIcon: IconButton(
        tooltip: _show ? 'Hide password' : 'Show password',
        icon: Icon(_show ? AppIcons.hidePassword : AppIcons.showPassword),
        onPressed: () => setState(() => _show = !_show),
      ),
    ),
    validator: (v) => (v ?? '').isEmpty ? 'Enter your password' : null,
    onFieldSubmitted: (_) => widget.onSubmitted(),
  );
}

/// The password alone, to check the same settings again.
final class PasswordForm extends StatefulWidget {
  const PasswordForm({
    super.key,
    required this.email,
    required this.appPassword,
    required this.onSubmit,
    required this.onEdit,
    required this.onRestart,
  });

  final String email;
  final bool appPassword;
  final void Function(String password) onSubmit;
  final VoidCallback onEdit;
  final VoidCallback onRestart;

  @override
  State<PasswordForm> createState() => _PasswordFormState();
}

final class _PasswordFormState extends State<PasswordForm> {
  final _password = TextEditingController();

  @override
  void initState() {
    super.initState();
    // "Check and continue" follows what is typed.
    _password.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  void _submit() {
    if (_password.text.isNotEmpty) widget.onSubmit(_password.text);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        widget.appPassword
            ? 'Enter an app password'
            : 'Enter the password again',
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      const SizedBox(height: 8),
      Text('For ${widget.email}. Your server settings are kept.'),
      const SizedBox(height: 24),
      _PasswordField(
        controller: _password,
        label: widget.appPassword ? 'App password' : 'Password',
        autofocus: true,
        onSubmitted: _submit,
      ),
      const SizedBox(height: 24),
      CitusButton(
        onPressed: _password.text.isEmpty ? null : _submit,
        child: const Text('Check and continue'),
      ),
      const SizedBox(height: 8),
      CitusButton(
        variant: CitusButtonVariant.outline,
        onPressed: widget.onEdit,
        child: const Text('Edit settings'),
      ),
      const SizedBox(height: 8),
      CitusButton(
        variant: CitusButtonVariant.outline,
        onPressed: widget.onRestart,
        child: const Text('Start over'),
      ),
    ],
  );
}

final class CredentialsForm extends StatefulWidget {
  const CredentialsForm({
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
  State<CredentialsForm> createState() => _CredentialsFormState();
}

final class _CredentialsFormState extends State<CredentialsForm> {
  final _form = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.initialEmail);
  final _password = TextEditingController();
  final _name = TextEditingController();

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
            _PasswordField(controller: _password, onSubmitted: _submit),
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
            _FormError(widget.error!),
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
final class OwnClientForm extends StatefulWidget {
  const OwnClientForm({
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
  State<OwnClientForm> createState() => _OwnClientFormState();
}

final class _OwnClientFormState extends State<OwnClientForm> {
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
          _FormError(error),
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

/// Manual settings. Defaults follow the most common layout for the domain.
final class SettingsForm extends StatefulWidget {
  const SettingsForm({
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
  State<SettingsForm> createState() => _SettingsFormState();
}

final class _SettingsFormState extends State<SettingsForm> {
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
        if (widget.notice != null) SetupNotice(text: widget.notice!),
        const SetupNotice(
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
