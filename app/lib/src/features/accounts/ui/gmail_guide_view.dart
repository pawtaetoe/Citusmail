// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mail_setup/mail_setup.dart';

import '../../../app/app.dart' show appName;
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/motion/motion.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../reader/ui/link_opener.dart';
import '../state/gmail_guide.dart';
import '../state/setup_controller.dart' show SetupText;

/// The guided Gmail setup ([GmailGuide]): one idea per step, in plain
/// words. Sits in a readable column of its page (setup, or reconnect).
class GmailGuideView extends StatefulWidget {
  const GmailGuideView({
    super.key,
    required this.guide,
    required this.onLeave,
    this.onAdvanced,
  });

  final GmailGuide guide;

  /// Back from the intro: out of the guide.
  final VoidCallback onLeave;

  /// "Change server settings" under Advanced, when the page has a form
  /// for them.
  final VoidCallback? onAdvanced;

  @override
  State<GmailGuideView> createState() => _GmailGuideViewState();
}

class _GmailGuideViewState extends State<GmailGuideView> {
  late final _code = TextEditingController(text: widget.guide.code);
  late final AppLifecycleListener _lifecycle;
  bool _showCode = false;
  bool _why = false;
  bool _notOffered = false;
  bool _advanced = false;

  GmailGuide get _guide => widget.guide;

  @override
  void initState() {
    super.initState();
    _guide.addListener(_onGuide);
    _code.addListener(() => _guide.setCode(_code.text));
    // Back from the browser: the code the user copied there, if any.
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(_guide.returned()),
    );
  }

  @override
  void didUpdateWidget(GmailGuideView old) {
    super.didUpdateWidget(old);
    if (old.guide != widget.guide) {
      old.guide.removeListener(_onGuide);
      widget.guide.addListener(_onGuide);
      _code.text = widget.guide.code;
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _guide.removeListener(_onGuide);
    _code.dispose();
    super.dispose();
  }

  void _onGuide() {
    if (_code.text != _guide.code) {
      _code.value = TextEditingValue(
        text: _guide.code,
        selection: TextSelection.collapsed(offset: _guide.code.length),
      );
    }
    setState(() {});
  }

  void _open(String url) =>
      unawaited(LinkOpener.launch(context, Uri.parse(url)));

  Future<void> _pasteFromClipboard() async {
    final pasted = await _guide.paste();
    if (!pasted && mounted) {
      ScaffoldMessenger.of(context)
          .showNotice('Nothing to paste. Copy the code first.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final step = _guide.step;
    return Column(
      key: ValueKey('gmail-${step.name}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(
          step: step,
          title: _title(step),
          onBack: _guide.saving
              ? null
              : () {
                  if (!_guide.back()) widget.onLeave();
                },
        ),
        const SizedBox(height: 16),
        ...switch (step) {
          GmailStep.intro => _intro(context),
          GmailStep.twoStep => _twoStep(context),
          GmailStep.create => _create(context),
          GmailStep.paste => _pasteStep(context),
          GmailStep.connect => _connect(context),
        },
      ],
    );
  }

  String _title(GmailStep step) => switch (step) {
    GmailStep.intro => GmailGuideText.introTitle,
    GmailStep.twoStep => GmailGuideText.twoStepTitle,
    GmailStep.create => GmailGuideText.createTitle,
    GmailStep.paste => GmailGuideText.pasteTitle,
    GmailStep.connect when _guide.failure != null || _guide.error != null =>
      GmailGuideText.failedTitle,
    GmailStep.connect => GmailGuideText.connectTitle,
  };

  List<Widget> _intro(BuildContext context) {
    final muted = CitusTokens.of(context).mutedForeground;
    return [
      if (_guide.notice case final notice?) ...[
        _Note(text: notice, icon: AppIcons.info),
        const SizedBox(height: 16),
      ],
      Text(
        _guide.email,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: muted),
      ),
      const SizedBox(height: 8),
      Text(
        _guide.workspace ? GmailGuideText.workspaceIntro : GmailGuideText.intro,
        style: Theme.of(context).textTheme.bodyLarge,
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: CitusButton(
          key: const Key('gmail-why'),
          variant: CitusButtonVariant.link,
          flush: true,
          trailingIcon: _why ? AppIcons.collapse : AppIcons.expand,
          onPressed: () => setState(() => _why = !_why),
          child: const Text('Why?'),
        ),
      ),
      if (_why) const _Note(text: GmailGuideText.why, icon: AppIcons.lock),
      const SizedBox(height: 16),
      CitusButton(
        key: const Key('gmail-start'),
        size: CitusSize.lg,
        expand: true,
        onPressed: _guide.begin,
        child: const Text('Start'),
      ),
      const SizedBox(height: 8),
      CitusButton(
        key: const Key('gmail-have-code'),
        variant: CitusButtonVariant.ghost,
        expand: true,
        onPressed: _guide.haveCode,
        child: const Text('I already have an app password'),
      ),
    ];
  }

  List<Widget> _twoStep(BuildContext context) => [
    Text(GmailGuideText.twoStep, style: Theme.of(context).textTheme.bodyLarge),
    const SizedBox(height: 20),
    CitusButton(
      key: const Key('gmail-open-two-step'),
      variant: CitusButtonVariant.outline,
      size: CitusSize.lg,
      expand: true,
      icon: AppIcons.openExternal,
      onPressed: () => _open(GmailGuideText.twoStepUrl),
      child: const Text('Open Google settings'),
    ),
    const SizedBox(height: 12),
    CitusButton(
      key: const Key('gmail-two-step-on'),
      size: CitusSize.lg,
      expand: true,
      onPressed: _guide.next,
      child: const Text('It\'s on — continue'),
    ),
    const SizedBox(height: 12),
    Text(
      GmailGuideText.twoStepNote,
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.bodySmall
          ?.copyWith(color: CitusTokens.of(context).mutedForeground),
    ),
  ];

  List<Widget> _create(BuildContext context) => [
    for (final (i, line) in GmailGuideText.createSteps.indexed)
      _Numbered(number: i + 1, text: line),
    const SizedBox(height: 16),
    if (_guide.hasSuggestion) ...[
      _Suggestion(guide: _guide),
      const SizedBox(height: 12),
    ],
    CitusButton(
      key: const Key('gmail-create'),
      size: CitusSize.lg,
      expand: true,
      icon: AppIcons.openExternal,
      onPressed: () {
        _guide.openedCreatePage();
        _open(GmailGuideText.appPasswordsUrl);
      },
      child: const Text('Create app password'),
    ),
    const SizedBox(height: 12),
    CitusButton(
      key: const Key('gmail-copied'),
      variant: CitusButtonVariant.outline,
      size: CitusSize.lg,
      expand: true,
      onPressed: _guide.next,
      child: const Text('I copied the code — continue'),
    ),
    const SizedBox(height: 8),
    Align(
      alignment: Alignment.centerLeft,
      child: CitusButton(
        key: const Key('gmail-not-offered'),
        variant: CitusButtonVariant.link,
        flush: true,
        trailingIcon: _notOffered ? AppIcons.collapse : AppIcons.expand,
        onPressed: () => setState(() => _notOffered = !_notOffered),
        child: const Text(GmailGuideText.notOfferedTitle),
      ),
    ),
    if (_notOffered)
      _Note(
        icon: AppIcons.help,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (cause, fix) in GmailGuideText.notOffered)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '$cause ',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      TextSpan(text: fix),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
  ];

  List<Widget> _pasteStep(BuildContext context) => [
    Text(GmailGuideText.paste, style: Theme.of(context).textTheme.bodyLarge),
    const SizedBox(height: 16),
    if (_guide.hasSuggestion) ...[
      _Suggestion(guide: _guide),
      const SizedBox(height: 12),
    ],
    CitusInput(
      fieldKey: const Key('gmail-code'),
      controller: _code,
      label: 'App password',
      hint: 'xxxx xxxx xxxx xxxx',
      obscureText: !_showCode,
      autofillHints: const [AutofillHints.password],
      keyboardType: TextInputType.visiblePassword,
      textInputAction: TextInputAction.go,
      description: _guide.codeHint,
      suffix: CitusButton.icon(
        tooltip: _showCode ? 'Hide code' : 'Show code',
        icon: _showCode ? AppIcons.hidePassword : AppIcons.showPassword,
        onPressed: () => setState(() => _showCode = !_showCode),
      ),
      onSubmitted: (_) => unawaited(_guide.connect()),
    ),
    const SizedBox(height: 12),
    Align(
      alignment: Alignment.centerLeft,
      child: CitusButton(
        key: const Key('gmail-paste'),
        variant: CitusButtonVariant.outline,
        icon: AppIcons.paste,
        onPressed: () => unawaited(_pasteFromClipboard()),
        child: const Text('Paste'),
      ),
    ),
    const SizedBox(height: 20),
    CitusButton(
      key: const Key('gmail-connect'),
      size: CitusSize.lg,
      expand: true,
      onPressed: _guide.canConnect ? () => unawaited(_guide.connect()) : null,
      child: const Text('Connect'),
    ),
    const SizedBox(height: 8),
    Align(
      alignment: Alignment.centerLeft,
      child: CitusButton(
        key: const Key('gmail-advanced'),
        variant: CitusButtonVariant.link,
        flush: true,
        trailingIcon: _advanced ? AppIcons.collapse : AppIcons.expand,
        onPressed: () => setState(() => _advanced = !_advanced),
        child: const Text('Advanced'),
      ),
    ),
    if (_advanced) _servers(context),
  ];

  Widget _servers(BuildContext context) {
    final s = _guide.settings;
    String line(ServerCandidate c) =>
        '${c.host}, port ${c.port}, ${SetupText.security(c.security)}';
    return _Note(
      icon: AppIcons.server,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Incoming (IMAP): ${line(s.imap)}'),
          const SizedBox(height: 4),
          Text('Outgoing (SMTP): ${line(s.smtp)}'),
          const SizedBox(height: 4),
          Text('User name: ${s.username}'),
          if (widget.onAdvanced case final onAdvanced?)
            CitusButton(
              key: const Key('gmail-edit-servers'),
              variant: CitusButtonVariant.link,
              flush: true,
              onPressed: onAdvanced,
              child: const Text('Change server settings'),
            ),
        ],
      ),
    );
  }

  List<Widget> _connect(BuildContext context) {
    final failure = _guide.failure;
    final error = _guide.error;
    if (error == null && failure == null) {
      return [
        const SizedBox(height: 24),
        Center(
          child: _guide.connected
              ? Icon(
                  AppIcons.success,
                  size: 40,
                  color: Theme.of(context).colorScheme.primary,
                )
              : const CircularProgressIndicator(),
        ),
        const SizedBox(height: 20),
        Semantics(
          liveRegion: true,
          child: Text(
            _guide.connected
                ? GmailGuideText.connected
                : _guide.saving
                ? GmailGuideText.saving
                : GmailGuideText.checking,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyLarge,
          ),
        ),
        if (_guide.connecting && !_guide.saving) ...[
          const SizedBox(height: 24),
          Center(
            child: CitusButton(
              variant: CitusButtonVariant.outline,
              onPressed: _guide.cancelCheck,
              child: const Text('Cancel'),
            ),
          ),
        ],
      ];
    }
    // A thrown error has no Gmail-specific advice: try again or go back.
    final problem = error == null
        ? GmailProblem.of(failure!)
        : GmailProblem.other;
    final message =
        error ?? GmailGuideText.problem(problem, failure!, _guide.settings);
    Widget main(
      String label,
      VoidCallback onPressed, {
      Key? key,
      IconData? icon,
    }) => CitusButton(
      key: key,
      size: CitusSize.lg,
      expand: true,
      icon: icon,
      onPressed: onPressed,
      child: Text(label),
    );
    Widget other(String label, VoidCallback onPressed, {Key? key}) =>
        CitusButton(
          key: key,
          variant: CitusButtonVariant.outline,
          size: CitusSize.lg,
          expand: true,
          onPressed: onPressed,
          child: Text(label),
        );
    void retry() => unawaited(_guide.connect());
    const gap = SizedBox(height: 12);
    return [
      Semantics(
        liveRegion: true,
        child: _Note(text: message, icon: AppIcons.warning, warning: true),
      ),
      const SizedBox(height: 16),
      ...switch (problem) {
        GmailProblem.normalPassword => [
          main(
            'Back to Step 2',
            _guide.newCode,
            key: const Key('gmail-back-to-create'),
          ),
        ],
        GmailProblem.wrongCode => [
          main(
            'Create a new app password',
            _guide.newCode,
            key: const Key('gmail-back-to-create'),
          ),
          gap,
          other(
            'Paste another code',
            _guide.otherCode,
            key: const Key('gmail-other-code'),
          ),
        ],
        GmailProblem.imapOff => [
          main(
            'Open Gmail settings',
            () => _open(GmailGuideText.gmailImapSettingsUrl),
            icon: AppIcons.openExternal,
          ),
          gap,
          other('Try again', retry, key: const Key('gmail-retry')),
        ],
        GmailProblem.webSignIn => [
          main(
            'Open Gmail',
            () => _open(GmailGuideText.gmailUrl),
            icon: AppIcons.openExternal,
          ),
          gap,
          other('Try again', retry, key: const Key('gmail-retry')),
        ],
        GmailProblem.imapOffByAdmin ||
        GmailProblem.busy ||
        GmailProblem.other => [
          main('Try again', retry, key: const Key('gmail-retry')),
          gap,
          other('Back', _guide.otherCode, key: const Key('gmail-other-code')),
        ],
      },
    ];
  }
}

/// Back, "Step 2 of 4" with its progress, and the step's title, read out
/// together by screen readers when the step changes.
class _Header extends StatelessWidget {
  const _Header({required this.step, required this.title, this.onBack});

  final GmailStep step;
  final String title;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = CitusTokens.of(context);
    final number = step.number;
    final count = 'Step $number of ${GmailStep.count}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Side by side; the step count wraps under Back when the text is
        // large.
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            CitusButton(
              key: const Key('gmail-back'),
              variant: CitusButtonVariant.ghost,
              flush: true,
              icon: AppIcons.back,
              onPressed: onBack,
              child: const Text('Back'),
            ),
            if (number != null)
              ExcludeSemantics(
                child: Text(
                  count,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: tokens.mutedForeground,
                  ),
                ),
              ),
          ],
        ),
        if (number != null) ...[
          const SizedBox(height: 8),
          ExcludeSemantics(child: _Progress(done: number)),
        ],
        const SizedBox(height: 16),
        Semantics(
          header: true,
          liveRegion: true,
          label: number == null ? title : '$count. $title',
          child: ExcludeSemantics(
            child: Text(title, style: theme.textTheme.headlineSmall),
          ),
        ),
      ],
    );
  }
}

/// Four short bars, filled up to the current step.
class _Progress extends StatelessWidget {
  const _Progress({required this.done});

  final int done;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        for (var i = 1; i <= GmailStep.count; i++) ...[
          if (i > 1) const SizedBox(width: 6),
          Expanded(
            child: AnimatedContainer(
              duration: CitusMotion.reduced(context)
                  ? Duration.zero
                  : CitusMotion.short,
              height: 4,
              decoration: BoxDecoration(
                color: i <= done
                    ? scheme.primary
                    : CitusTokens.of(context).border,
                borderRadius: BorderRadius.circular(CitusTokens.radiusMark),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// One numbered instruction, with the words to look for in bold.
class _Numbered extends StatelessWidget {
  const _Numbered({required this.number, required this.text});

  final int number;
  final String text;

  /// The names on Google's page, in bold.
  static final _bold = RegExp('${RegExp.escape(appName)}|Create');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spans = <TextSpan>[];
    var at = 0;
    for (final m in _bold.allMatches(text)) {
      spans
        ..add(TextSpan(text: text.substring(at, m.start)))
        ..add(
          TextSpan(
            text: m.group(0),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        );
      at = m.end;
    }
    spans.add(TextSpan(text: text.substring(at)));
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Container(
              width: 26,
              height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                shape: BoxShape.circle,
              ),
              child: Text(
                '$number',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.onPrimaryContainer,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text.rich(
                TextSpan(children: spans),
                style: theme.textTheme.bodyLarge,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Use the code you copied?" after coming back from Google's page.
class _Suggestion extends StatelessWidget {
  const _Suggestion({required this.guide});

  final GmailGuide guide;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return CitusCard(
      key: const Key('gmail-suggestion'),
      margin: EdgeInsets.zero,
      selected: true,
      child: Semantics(
        liveRegion: true,
        container: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(GmailGuideText.suggestion, style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            const Text(GmailGuideText.suggestionDetail),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                CitusButton(
                  key: const Key('gmail-use-suggestion'),
                  onPressed: guide.useSuggestion,
                  child: const Text('Use it'),
                ),
                CitusButton(
                  variant: CitusButtonVariant.outline,
                  onPressed: guide.dismissSuggestion,
                  child: const Text('No thanks'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A quiet box with an icon: an explanation, or (warning) what went
/// wrong.
class _Note extends StatelessWidget {
  const _Note({this.text, this.child, required this.icon, this.warning = false})
    : assert((text == null) != (child == null));

  final String? text;
  final Widget? child;
  final IconData icon;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = CitusTokens.of(context);
    final background = warning ? scheme.errorContainer : tokens.muted;
    final foreground = warning ? scheme.onErrorContainer : scheme.onSurface;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(CitusTokens.radiusCard),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            icon,
            size: 20,
            color: warning ? foreground : tokens.mutedForeground,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: DefaultTextStyle.merge(
              style: TextStyle(color: foreground),
              child: child ?? Text(text!),
            ),
          ),
        ],
      ),
    );
  }
}
