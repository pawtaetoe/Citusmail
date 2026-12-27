// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/text/problem_text.dart';
import '../core/theme/app_icons.dart';
import '../core/theme/appearance.dart';
import '../core/theme/citusmail_theme.dart';
import '../core/theme/scrolling.dart';
import '../core/widgets/compact_notices.dart';
import '../core/widgets/ui/ui.dart';
import '../features/accounts/state/new_setup.dart';
import '../features/accounts/state/setup_controller.dart';
import '../features/accounts/ui/receive_accounts_page.dart';
import '../features/accounts/ui/setup_page.dart';
import '../features/discover/ui/whats_new.dart';
import '../features/inbox/ui/mail_shell.dart';
import '../features/security/ui/lock_screen.dart';
import '../services/app_services.dart';

/// The product name, in one place so user-facing text never hard-codes it.
const String appName = 'Citusmail';

/// The app: opens the encrypted store, then shows setup or the home page.
class CitusmailApp extends StatefulWidget {
  const CitusmailApp({
    super.key,
    this.startup = AppStartup.open,
    this.resetLocalData = AppStartup.resetLocalData,
  });

  /// Replaced in tests.
  final Future<StartupResult> Function() startup;

  /// "Start fresh" on unreadable local data. Replaced in tests.
  final Future<void> Function(String databasePath) resetLocalData;

  @override
  State<CitusmailApp> createState() => _CitusmailAppState();
}

class _CitusmailAppState extends State<CitusmailApp> {
  final _lockHost = LockHost();

  @override
  void dispose() {
    _lockHost.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    // Settings, Appearance.
    valueListenable: Appearance.theme,
    builder: (context, mode, _) => MaterialApp(
      title: appName,
      debugShowCheckedModeBanner: false,
      theme: CitusmailTheme.light(),
      darkTheme: CitusmailTheme.dark(),
      themeMode: mode,
      scrollBehavior: const CitusScrollBehavior(),
      // Above the navigator: the lock covers every page and dialog.
      builder: (context, child) => CompactNotices(
        child: LockGate(
          host: _lockHost,
          // Under the lock, which covers it like the pages.
          child: CitusRowRing(child: child ?? const SizedBox.shrink()),
        ),
      ),
      home: _StartupGate(
        startup: widget.startup,
        resetLocalData: widget.resetLocalData,
        lockHost: _lockHost,
      ),
    ),
  );
}

class _StartupGate extends StatefulWidget {
  const _StartupGate({
    required this.startup,
    required this.resetLocalData,
    required this.lockHost,
  });

  final Future<StartupResult> Function() startup;
  final Future<void> Function(String databasePath) resetLocalData;
  final LockHost lockHost;

  @override
  State<_StartupGate> createState() => _StartupGateState();
}

class _StartupGateState extends State<_StartupGate> {
  late Future<StartupResult> _result = _start();

  /// "Forgot PIN" runs so far: after one, nothing of the last result stays.
  int _resets = 0;

  /// Starts up, reporting an unexpected failure to the console (and the
  /// screen) instead of losing it. The lock is handed to the gate before
  /// the mail screen is ever built, so mail never shows unlocked.
  Future<StartupResult> _start() => widget
      .startup()
      .then((result) {
        if (result case StartupReady(:final services)) {
          Appearance.load(services.store);
          widget.lockHost.attach(
            services.lock,
            reset: () async {
              // Open pages and the mail screen go first (nothing may read
              // the store while it is wiped), then everything is removed,
              // then a fresh start.
              final restarted = Completer<StartupResult>();
              _closePages();
              setState(() {
                _resets++;
                _result = restarted.future;
              });
              await WidgetsBinding.instance.endOfFrame;
              try {
                await services.resetEverything();
              } on Object catch (error, stack) {
                _report(error, stack, 'while resetting');
                widget.lockHost.clear();
                restarted.completeError(error, stack);
                return;
              }
              restarted.complete(_start());
            },
          );
        } else {
          widget.lockHost.clear();
        }
        return result;
      })
      .catchError((Object error, StackTrace stack) {
        widget.lockHost.clear();
        _report(error, stack, 'while starting up');
        Error.throwWithStackTrace(error, stack);
      });

  void _report(Object error, StackTrace stack, String during) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'citusmail',
        context: ErrorDescription(during),
      ),
    );
  }

  /// Removes every page and dialog above this one, without animation: none
  /// may show again once the lock is gone.
  void _closePages() {
    final navigator = Navigator.of(context);
    late Route<dynamic> top;
    bool isTop(Route<dynamic> route) {
      top = route;
      return true;
    }

    for (navigator.popUntil(isTop); !top.isFirst; navigator.popUntil(isTop)) {
      navigator.removeRoute(top);
    }
  }

  void _retry() {
    final next = _start();
    setState(() {
      _result = next;
    });
  }

  /// "Start fresh" is wiping the local data.
  bool _resetting = false;

  /// Why the last "Start fresh" failed.
  String? _resetProblem;

  Future<void> _startFresh(String databasePath) async {
    setState(() {
      _resetting = true;
      _resetProblem = null;
    });
    try {
      await widget.resetLocalData(databasePath);
    } on Object catch (error, stack) {
      _report(error, stack, 'while deleting the local data');
      if (mounted) {
        setState(() {
          _resetting = false;
          _resetProblem = problemText(
            'The local data couldn\'t be deleted.',
            error,
          );
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() => _resetting = false);
    _retry();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<StartupResult>(
    key: ValueKey(_resets),
    future: _result,
    builder: (context, snapshot) => switch (snapshot.data) {
      null when snapshot.hasError => _Problem(
        title: '$appName couldn\'t start',
        message: problemText(
          'Something unexpected went wrong.',
          snapshot.error!,
        ),
        details: '${snapshot.error.runtimeType}: ${snapshot.error}',
        actionLabel: 'Try again',
        onAction: _retry,
      ),
      null => const Scaffold(body: Center(child: CircularProgressIndicator())),
      StartupReady(:final services) => _Home(services: services),
      StartupKeychainUnavailable() => _Problem(
        title: 'A keychain is needed',
        message:
            '$appName stores passwords only in your system\'s keychain, and couldn\'t reach it. '
            'On Linux, make sure GNOME Keyring or KWallet is installed and unlocked, then try again.',
        actionLabel: 'Try again',
        onAction: _retry,
      ),
      StartupDataUnreadable(:final databasePath) => _Problem(
        title: 'Local data can\'t be opened',
        message:
            '$appName\'s local data is encrypted, and its key is missing or doesn\'t match. Your mail is '
            'safe on the server. Starting fresh deletes the local copy (and any changes not yet sent); you '
            'will add your accounts again.',
        problem: _resetProblem,
        actionLabel: 'Start fresh',
        busy: _resetting,
        onAction: () => _startFresh(databasePath),
      ),
      StartupEncryptionUnavailable(:final detail) => _Problem(
        title: 'Encryption unavailable',
        message:
            '$appName won\'t store mail without encryption, and the encryption library is missing. ($detail)',
      ),
    },
  );
}

class _Home extends StatefulWidget {
  const _Home({required this.services});

  final AppServices services;

  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  bool _adding = false;

  /// The add-account flow on screen, kept across rebuilds: the app
  /// rebuilds this widget for many reasons (theme, lock, window focus),
  /// and a new flow would throw the user back to the first step.
  SetupController? _setup;

  void _closeSetup() => setState(() {
    _adding = false;
    _setup = null;
  });

  SetupController _newSetup() => newSetupController(widget.services);

  @override
  void initState() {
    super.initState();
    // A fresh install has nothing "new" to show.
    if (widget.services.store.accounts.all().isEmpty) {
      WhatsNew(widget.services.store).markSeen();
    }
  }

  /// Desktops: adds the accounts from the user's phone (QR code).
  Future<void> _addFromPhone() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ReceiveAccountsPage(services: widget.services),
      ),
    );
    if (!mounted) return;
    if (widget.services.store.accounts.all().isNotEmpty) _closeSetup();
  }

  @override
  Widget build(BuildContext context) {
    final hasAccounts = widget.services.store.accounts.all().isNotEmpty;
    if (!hasAccounts || _adding) {
      return SetupPage(
        controller: _setup ??= _newSetup(),
        onDone: (_) => _closeSetup(),
        onCancel: hasAccounts ? _closeSetup : null,
        onAddFromPhone: ReceiveAccountsPage.supported ? _addFromPhone : null,
      );
    }
    return MailShell(
      services: widget.services,
      onAddAccount: () => setState(() => _adding = true),
      onAccountsChanged: () => setState(() {}),
    );
  }
}

class _Problem extends StatelessWidget {
  const _Problem({
    required this.title,
    required this.message,
    this.problem,
    this.details,
    this.actionLabel,
    this.busy = false,
    this.onAction,
  });

  final String title;
  final String message;

  /// Why the last [onAction] failed, shown in the error colour.
  final String? problem;

  /// Technical text for a bug report, behind "Copy details".
  final String? details;

  final String? actionLabel;

  /// [onAction] is under way: the button shows a spinner and is disabled.
  final bool busy;

  final VoidCallback? onAction;

  Future<void> _copyDetails(BuildContext context, String details) async {
    await Clipboard.setData(ClipboardData(text: details));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('Details copied'), persist: false),
      );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Icon(
                  AppIcons.lock,
                  size: 48,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(height: 16),
                Text(
                  title,
                  style: Theme.of(context).textTheme.headlineSmall,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                Text(message, textAlign: TextAlign.center),
                if (problem case final problem?) ...[
                  const SizedBox(height: 12),
                  Text(
                    problem,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                if (actionLabel != null) ...[
                  const SizedBox(height: 24),
                  CitusButton(
                    onPressed: onAction,
                    loading: busy,
                    child: Text(actionLabel!),
                  ),
                ],
                if (details case final details?) ...[
                  const SizedBox(height: 8),
                  CitusButton(
                    variant: CitusButtonVariant.ghost,
                    onPressed: () => _copyDetails(context, details),
                    child: const Text('Copy details'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
