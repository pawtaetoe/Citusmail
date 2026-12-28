// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mail_setup/mail_setup.dart';
import 'package:mail_store/mail_store.dart';

import '../../../app/app.dart' show appName;
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/busy_indicator.dart';
import '../../../core/widgets/ui/ui.dart';
import '../state/setup_controller.dart';
import 'account_forms.dart';
import 'gmail_guide_view.dart';
import 'setup_review.dart';
import 'setup_welcome.dart';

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
      // A check is running: stop and step back, unless it is saving.
      case Discovering() || Verifying():
        widget.controller.cancelCheck();
      case SetupDone():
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
      // Back to the server settings, so they aren't lost.
      case EnteringPassword(:final settings) ||
          VerificationFailed(:final settings):
        widget.controller.editSettings(settings);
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
        EnteringCredentials(:final error) => CredentialsForm(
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
        EnteringOwnClient(:final provider, :final error) => OwnClientForm(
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
        SigningIn(:final provider) => BusyIndicator(
          'Sign in on ${provider.name}\'s page in your browser, then come back '
          'here.',
          key: const ValueKey('signing-in'),
          top: 48,
          onCancel: controller.cancelSignIn,
        ),
        Discovering(:final step) => BusyIndicator(
          SetupText.step(step),
          key: const ValueKey('discovering'),
          top: 48,
          onCancel: controller.cancelCheck,
        ),
        ReviewingSettings(:final settings) => ReviewSettings(
          key: const ValueKey('review'),
          settings: settings,
          onContinue: () => controller.useSettings(settings),
          onEdit: () => controller.editSettings(settings),
        ),
        EditingSettings(:final prefill, :final notice) => SettingsForm(
          key: const ValueKey('edit'),
          email: controller.email,
          prefill: prefill,
          notice: notice,
          onSubmit: controller.useSettings,
          onBack: () => unawaited(_back(controller.state)),
        ),
        EnteringPassword(:final settings, :final appPassword) => PasswordForm(
          key: const ValueKey('password'),
          email: settings.email,
          appPassword: appPassword,
          onSubmit: (password) => controller.usePassword(settings, password),
          onEdit: () => controller.editSettings(settings),
          onRestart: controller.restart,
        ),
        Verifying(:final saving) => BusyIndicator(
          saving ? 'Saving the account…' : 'Signing in to check the settings…',
          key: const ValueKey('verifying'),
          top: 48,
          onCancel: saving ? null : controller.cancelCheck,
        ),
        VerificationFailed(
          :final settings,
          :final result,
          :final hostingServer,
          :final suggestedHost,
        ) =>
          SetupFailed(
            key: const ValueKey('failed'),
            settings: settings,
            result: result,
            hostingServer: hostingServer,
            suggestedHost: suggestedHost,
            onEdit: () => controller.editSettings(settings),
            onRestart: controller.restart,
            onRetry: () => controller.useSettings(settings),
            onPasswordAgain: () => controller.enterPasswordAgain(
              settings,
              appPassword:
                  result.problem == VerificationProblem.appPasswordRequired,
            ),
            onUseSuggested: suggestedHost == null
                ? null
                : () => controller.useSuggestedHost(
                    settings,
                    result.role!,
                    suggestedHost,
                  ),
          ),
        SetupDone() => const BusyIndicator(
          'Account added.',
          key: ValueKey('done'),
          top: 48,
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
                  child: const SetupWelcome(wide: true),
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
                const SetupWelcome(wide: false),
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
