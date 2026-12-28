// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:math' show min;
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:mail_oauth/mail_oauth.dart';
import 'package:mail_setup/mail_setup.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';
import 'package:mail_web/mail_web.dart';

import '../../../background/background_mail.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/motion/motion.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../../services/app_services.dart';
import '../../../services/mail_notifier.dart';
import '../../../services/new_mail_announcer.dart';
import '../../../services/notice_actions.dart';
import '../../../services/secret_store.dart';
import '../../accounts/state/oauth_browser.dart';
import '../../accounts/state/reconnect.dart';
import '../../accounts/ui/reconnect_dialog.dart';
import '../../compose/ui/compose_launcher.dart';
import '../../discover/ui/keyboard_shortcuts.dart';
import '../../reader/ui/reader_pane.dart';
import '../state/foreground_sync.dart';
import '../state/mail_controller.dart';
import '../state/mail_location.dart';
import '../state/unsent_mail.dart';
import 'message_list_pane.dart';
import 'phone_home.dart';
import 'search_field_controller.dart';
import 'sidebar.dart';

/// The main screen, laid out for the space available:
///
/// - wide (desktop): sidebar, message list and reader side by side;
/// - medium (tablet, narrow window): list and reader, sidebar in a drawer;
/// - narrow (phone): one pane at a time, with a navigation bar for the
///   Inbox, Pins, what is found in your mail and the folders
///   ([PhoneHome]).
///
/// Each pane listens only to the state it shows, so opening a message does
/// not rebuild the sidebar, and a sync does not rebuild the reader.
final class MailShell extends StatefulWidget {
  const MailShell({
    super.key,
    required this.services,
    required this.onAddAccount,
    required this.onAccountsChanged,
    this.notifications = true,
    this.reconnector,
  });

  final AppServices services;
  final VoidCallback onAddAccount;
  final VoidCallback onAccountsChanged;

  /// Off in tests, which must not reach the desktop's notification service.
  final bool notifications;

  /// Checks and saves new passwords and sign-ins (tests use a stand-in).
  final Reconnector? reconnector;

  static const wideWidth = 1100.0;
  static const mediumWidth = 720.0;

  @override
  State<MailShell> createState() => _MailShellState();
}

final class _MailShellState extends State<MailShell> {
  late final MailController _controller = MailController(
    widget.services,
    foreground: _foreground,
  );

  /// The sync engine: paused while the app stays hidden on a phone.
  late final ForegroundSync _foreground = ForegroundSync(
    start: _startSync,
    stop: _stopSync,
  );
  final _scaffold = GlobalKey<ScaffoldState>();
  final _searchFocus = FocusNode(debugLabel: 'search');
  // Held here: the words outlast a layout change and a hidden search box.
  late final _searchText = SearchFieldController(_controller.location);
  final _shellFocus = FocusNode(debugLabel: 'mail shell');
  NewMailAnnouncer? _announcer;

  /// Null where the system shows no notifications, and until started.
  MailNotifier? _notifier;

  /// Coming back to the app brings back snoozed mail that is due.
  late final AppLifecycleListener _lifecycle;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    widget.services.actions.undoWindow = undoTime(
      context,
      usual: const Duration(seconds: 5),
    );
  }

  @override
  void initState() {
    super.initState();
    // Once the window closes, the lists show what it changed (the Outbox,
    // a follow-up reminder).
    _controller.onCompose = (draft) => unawaited(
      ComposeLauncher.open(
        context,
        widget.services,
        draft,
        onSignIn: _reconnect,
        isOffline: () => _controller.offlineStatus.offline,
        onSent: _controller.outboxController.expectSent,
      ).then((_) => _controller.refresh()),
    );
    _controller.onSendStatus = _sendStatus;
    _controller.onNotice = _notice;
    _controller.onSendFailed = _sendFailed;
    _controller.working.addListener(_working);
    _controller.onReconnect = (account) => unawaited(_reconnect(account));
    _controller.onBackFromSnooze = (back) => _announcer?.backFromSnooze(back);
    _controller.onFollowUpsBack = () => _announcer?.followUpsBack();
    _lifecycle = AppLifecycleListener(
      onResume: _controller.onResume,
      onHide: _controller.onHide,
      // Closing counts as going away too ("New since you were away").
      onDetach: _controller.onHide,
      onExitRequested: () async {
        _controller.onHide();
        return AppExitResponse.exit;
      },
    );
    widget.services.settings.singleKeysChanged.addListener(_rebuild);
    unawaited(_foreground.begin());
    widget.services.linkSafety.start();
    widget.services.autoRead.start(widget.services.worker.events);
    widget.services.offlineMail.start(widget.services.worker.events);
    widget.services.aiSort.start(widget.services.worker.events);
    if (widget.notifications) {
      unawaited(_startNotifications());
      unawaited(_startBackground());
    }
  }

  /// The tooltips gain or lose their keys.
  void _rebuild() => setState(() {});

  /// Android: while this engine syncs, the background check and Instant
  /// mail leave the mail to it (one set of connections per account).
  Future<void> _startSync() async {
    await widget.services.worker.start();
    await BackgroundMail.setAppSyncing(
      true,
      check: _checkForBackground,
      prefetch: widget.services.offlineMail.request,
    );
  }

  /// Paused: connections closed first, then the background path takes over.
  Future<void> _stopSync() async {
    await widget.services.worker.stop();
    await BackgroundMail.setAppSyncing(false);
  }

  /// The periodic background check, done by this engine while the app
  /// runs: every account synced; new mail is announced as after any sync.
  Future<bool> _checkForBackground() async {
    try {
      await widget.services.worker.syncNow();
      return true;
    } on Object {
      return false;
    }
  }

  @override
  void dispose() {
    _foreground.dispose();
    unawaited(BackgroundMail.setAppSyncing(false));
    unawaited(_announcer?.dispose());
    _controller.working.removeListener(_working);
    widget.services.settings.singleKeysChanged.removeListener(_rebuild);
    _lifecycle.dispose();
    widget.services.linkSafety.stop();
    widget.services.autoRead.stop();
    widget.services.offlineMail.stop();
    widget.services.aiSort.stop();
    _searchText.dispose();
    _controller.dispose();
    _searchFocus.dispose();
    _shellFocus.dispose();
    super.dispose();
  }

  /// The notice of an action on thousands of messages while it runs.
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _workNotice;
  String _workText = '';

  /// An action on thousands of messages runs in steps: one notice says
  /// how far it got ("Moving to Trash… 2,400 of 7,080"), updated in
  /// place, until the action's own notice (with Undo) replaces it.
  void _working() {
    if (!mounted) return;
    final text = _controller.working.value;
    if (text == null) {
      // Also when it is still waiting for the notice before it to go.
      if (_workNotice != null) ScaffoldMessenger.of(context).clearSnackBars();
      _workNotice = null;
      return;
    }
    _workText = text;
    if (_workNotice != null) return;
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    _workNotice = messenger.showSnackBar(
      SnackBar(
        content: ValueListenableBuilder(
          valueListenable: _controller.working,
          builder: (context, text, _) => Text(text ?? _workText),
        ),
        duration: const Duration(minutes: 10),
      ),
    );
  }

  /// How a message sent here gets on, at the bottom like [_notice]. It
  /// waits its turn: it must not take away another notice's Undo.
  void _sendStatus(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text), duration: const Duration(seconds: 3)),
    );
  }

  /// Takes down the notice on screen, its Undo by key, and any waiting: a
  /// "Sent" in between would show the next Undo after its time.
  ScaffoldMessengerState _clearNotices() {
    _controller.undoNotice = null;
    return ScaffoldMessenger.of(context)..clearSnackBars();
  }

  /// A short notice at the bottom; with [undo], an Undo button (also on
  /// Z and Ctrl+Z while it shows).
  void _notice(String text, {VoidCallback? undo}) {
    if (!mounted) return;
    final messenger = _clearNotices();
    if (undo == null) {
      messenger.showSnackBar(
        SnackBar(content: Text(text), duration: const Duration(seconds: 3)),
      );
      return;
    }
    final shown = messenger.showSnackBar(
      undoSnackBar(
        context,
        content: Text(text),
        onUndo: undo,
        // The server changes after that.
        limit: widget.services.actions.undoWindow,
      ),
    );
    void byKey() {
      // Not close(): this one may still wait for the last to slide out.
      _clearNotices();
      undo();
    }

    _controller.undoNotice = byKey;
    unawaited(
      shown.closed.then((_) {
        if (_controller.undoNotice == byKey) _controller.undoNotice = null;
      }),
    );
  }

  /// A message that could not be sent; [open] takes it back to compose.
  void _sendFailed(String text, VoidCallback? open) {
    if (!mounted) return;
    _clearNotices().showSnackBar(
      SnackBar(
        content: Text(text),
        // Longer than a notice: it asks the user to do something.
        duration: const Duration(seconds: 8),
        persist: false,
        action: open == null
            ? null
            : SnackBarAction(label: 'Open', onPressed: open),
      ),
    );
  }

  Future<void> _startBackground() async {
    try {
      // The periodic check is scheduled by Android itself at launch.
      // Instant mail is on unless turned off; Android is asked once, with
      // its one-tap dialog, to let it run while the phone sleeps.
      if (widget.services.settings.instantMail) {
        await BackgroundMail.setInstant(true);
        await _controller.askBackgroundOnce();
      }
    } on Object {
      // Not fatal: mail still syncs while the app is open.
    }
  }

  Future<void> _startNotifications() async {
    final notifier = await MailNotifier.create(
      onOpen: (id) {
        final message = _controller.messageById(id);
        if (message != null && mounted) unawaited(_controller.open(message));
      },
      onAction: (action, id) async {
        final services = widget.services;
        // No undo: the notification is gone.
        final accountId = NoticeActions(
          services.store,
          MailActions(services.store),
        ).perform(action, id);
        if (accountId != null) services.worker.requestSync(accountId);
      },
    );
    if (!mounted) return;
    _notifier = notifier;
    _announcer = NewMailAnnouncer(widget.services, notifier);
    if (widget.services.settings.notifications) {
      await notifier?.requestPermission();
    }
  }

  late final Reconnector _reconnector =
      widget.reconnector ?? _defaultReconnector(widget.services);

  static Reconnector _defaultReconnector(AppServices services) {
    const verifier = AccountVerifier();
    final browser = OAuthBrowser(TokenClient(WebClient()));
    return Reconnector(
      verify: verifier.verify,
      verifyOAuth: (settings, token) =>
          verifier.verify(settings, token, oauth: true),
      oauthSignIn: browser.signIn,
      cancelOAuthSignIn: browser.cancel,
      readSecret: services.secrets.read,
      save: services.replaceSecret,
      ownClient: OwnOAuthClients(services.secrets).read,
      useAppPassword: services.useAppPassword,
    );
  }

  /// A new password, or a new sign-in, for [account].
  Future<void> _reconnect(Account account) async {
    final fixed = await ReconnectDialog.show(context, account, _reconnector);
    if (fixed && mounted) {
      // The open message that waited for it.
      if (_controller.reader.value
          case ReaderFailed(:final message, refused: Account(:final id))
          when id == account.id) {
        unawaited(_controller.open(message));
      }
      _notice(
        account.usesOAuth
            ? 'Signed in again to ${account.email}'
            : 'Password updated for ${account.email}',
      );
    }
  }

  Future<void> _removeAccount(Account account) async {
    final lost = UnsentMail.of(widget.services.store, account.id).description;
    final confirmed = await confirmDialog(
      context,
      title: 'Remove ${account.email}?',
      message:
          'Its mail is removed from this device and its password from the keychain. '
          'Nothing is deleted on the server.'
          '${lost == null ? '' : '\n\nOnly on this device, and will be lost: $lost.'}',
      confirm: 'Remove',
      destructive: true,
    );
    if (confirmed != true) return;
    await widget.services.removeAccount(account, notifier: _notifier);
    _controller.syncStatusController.forget(account.id);
    _controller.goTo(const InboxLocation());
    widget.onAccountsChanged();
  }

  /// Sidebar's cap at 100% text: a 20-letter address and "999+" fit.
  static const _sidebarFullWidth = 340.0;

  @override
  Widget build(BuildContext context) => MailKeyboardShortcuts(
    controller: _controller,
    searchFocus: _searchFocus,
    focusNode: _shellFocus,
    onAddAccount: widget.onAddAccount,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final wide = width >= MailShell.wideWidth;
        Widget sidebar({bool inDrawer = false, bool asTab = false}) => Sidebar(
          controller: _controller,
          onAddAccount: widget.onAddAccount,
          onRemoveAccount: _removeAccount,
          onReconnectAccount: _reconnect,
          onNavigated: inDrawer
              ? () => _scaffold.currentState?.closeDrawer()
              : null,
          // Wide: a labelled button where the eye starts; else the list's.
          onCompose: inDrawer || asTab ? null : _controller.compose,
          asTab: asTab,
        );
        // Phones: tabs at the bottom, within reach of one thumb.
        if (width < MailShell.mediumWidth) {
          return PhoneHome(
            controller: _controller,
            searchFocus: _searchFocus,
            searchText: _searchText,
            onAddAccount: widget.onAddAccount,
            folders: sidebar(asTab: true),
          );
        }
        final menu = CitusButton.icon(
          tooltip: 'Folders',
          icon: AppIcons.menu,
          onPressed: () => _scaffold.currentState?.openDrawer(),
        );
        final list = MessageListPane(
          controller: _controller,
          onCompose: wide ? null : _controller.compose,
          searchFocus: _searchFocus,
          searchText: _searchText,
          leading: wide ? null : menu,
        );

        final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final Widget body;
        if (wide) {
          final listWidth = (width * 0.30).clamp(360.0, 440.0);
          body = Row(
            children: [
              SizedBox(
                // Grows with the window and the text, never past the list.
                width: min(
                  min(width * 0.26, _sidebarFullWidth) * textScale,
                  listWidth,
                ),
                child: sidebar(),
              ),
              SizedBox(width: listWidth, child: list),
              const VerticalDivider(width: 1),
              Expanded(child: ReaderPane(controller: _controller)),
            ],
          );
        } else {
          body = Row(
            children: [
              SizedBox(width: (width * 0.42).clamp(320, 420), child: list),
              const VerticalDivider(width: 1),
              Expanded(child: ReaderPane(controller: _controller)),
            ],
          );
        }
        return Scaffold(
          key: _scaffold,
          drawer: wide
              ? null
              : Drawer(
                  // Leaves room beside it for a tap that closes it.
                  width: min(_sidebarFullWidth * textScale, width * 0.8),
                  child: sidebar(inDrawer: true),
                ),
          body: SafeArea(left: false, child: body),
        );
      },
    ),
  );
}
