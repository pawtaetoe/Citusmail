// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:mail_ai/mail_ai.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import '../../../app/app.dart' show appName;
import '../../../background/background_mail.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/appearance.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/motion/motion.dart';
import '../../../core/widgets/page_scaffold.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../../services/app_services.dart';
import '../../../services/latest_code.dart';
import '../../accounts/ui/receive_accounts_page.dart';
import '../../accounts/ui/send_accounts_page.dart';
import '../../ai/ui/ai_feature_tiles.dart';
import '../../ai/ui/ai_settings_page.dart';
import '../../ai/ui/ai_usage_tiles.dart';
import '../../compose/ui/sign_offs_page.dart';
import '../../discover/state/feature_id.dart';
import '../../discover/ui/discover_page.dart';
import '../../discover/ui/features.dart';
import '../../discover/ui/whats_new.dart';
import '../../inbox/state/mail_controller.dart';
import '../../inbox/ui/command_bar.dart';
import '../../organise/ui/block_dialog.dart';
import '../../organise/ui/code_cleanup_banner.dart';
import '../../organise/ui/privacy_report_page.dart';
import '../../security/state/app_lock.dart';
import '../../security/ui/pin_dialogs.dart';
import '../state/settings_data.dart';
import 'advanced_settings_page.dart';
import 'background_checks.dart';
import 'device_sync_page.dart';
import 'feature_settings.dart';
import 'image_senders_page.dart';
import 'offline_settings.dart';
import 'setting_group.dart';
import 'settings_catalog.dart';
import 'settings_nav.dart';
import 'vacation_page.dart';

/// App settings, grouped by what people want to do ([SettingsCatalog]),
/// with a search that knows other words for them ("dark mode", "PIN").
///
/// Phones list the groups, each on a page of its own; wider screens show
/// the groups beside all the settings, which scroll as one.
final class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.services,
    this.controller,
    this.isAndroid,
    this.onShowMail,
    this.onAddAccount,
    this.show,
    this.batteryLimited = BackgroundMail.batteryLimited,
    this.requestCodeTile = LatestCode.requestTile,
  });

  final AppServices services;

  /// The mail screen, refreshed after settings that change what it shows
  /// (the Screener, mail that came while you were away).
  final MailController? controller;

  /// Shows mail matching a search (from the Privacy report's senders).
  final void Function(String query)? onShowMail;

  /// Starts adding an account (Accounts, "Add account").
  final VoidCallback? onAddAccount;

  /// A setting to show and mark on opening: a [SettingEntry.id], so a
  /// feature can open its own setting.
  final SettingId? show;

  /// Overrides the platform (tests).
  final bool? isAndroid;

  /// Whether Android holds background checks back to save battery.
  final Future<bool> Function() batteryLimited;

  /// Asks Android to add the "Latest code" tile to Quick Settings.
  final Future<TileRequest> Function() requestCodeTile;

  /// From this width the groups and the settings are side by side.
  static const twoPaneWidth = 720.0;

  /// What the "Latest code" tile does, and what it keeps.
  static const codeTileExplanation =
      'A tap on the tile copies the newest verification code from the last '
      '10 minutes. The tile shows who sent it, never the code, and asks you '
      'to unlock your phone first. The code is kept on this phone, '
      'encrypted, only while the tile is added, and not while the app '
      'lock is on.';

  /// How to add the tile where Android can't be asked (before Android 13).
  static const codeTileHowTo =
      'Swipe down from the top of the screen twice, tap the pencil to edit '
      'your tiles, and drag “Latest code” up among them.';

  /// Opens Settings, showing the setting [show] if given.
  static Future<void> open(
    BuildContext context, {
    required MailController controller,
    SettingId? show,
  }) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => SettingsPage(
        services: controller.services,
        controller: controller,
        onShowMail: controller.search,
        show: show,
      ),
    ),
  );

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

final class _SettingsPageState extends State<SettingsPage> {
  bool get _android => widget.isAndroid ?? Platform.isAndroid;

  AppLock get _lock => widget.services.lock;
  late final _data = SettingsData(widget.services);
  bool _biometricsAvailable = false;

  /// Where each setting and group is, to scroll to it.
  final _anchors = <String, GlobalKey>{};
  final _content = GlobalKey();
  final _scroll = ScrollController();

  /// Rebuilds a group's own page (phones) when a setting changes.
  final _revision = ValueNotifier(0);

  /// The setting found by a search (or [SettingsPage.show]), marked.
  SettingId? _highlight;

  /// The group in view (wide screens).
  String _current = SettingsCatalog.sections.first.id;

  /// The group just chosen: kept while the page scrolls to it.
  String? _target;

  /// Whether the groups and the settings are side by side (as last laid
  /// out: the page's own width, not the window's).
  bool _twoPane = false;

  @override
  void initState() {
    super.initState();
    widget.services.settings.syncedChanges.addListener(_syncedElsewhere);
    _lock.biometrics.isAvailable().then((available) {
      if (mounted) setState(() => _biometricsAvailable = available);
    });
    if (widget.show case final id?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reveal(id);
      });
    }
  }

  @override
  void dispose() {
    widget.services.settings.syncedChanges.removeListener(_syncedElsewhere);
    _scroll.dispose();
    _revision.dispose();
    super.dispose();
  }

  /// A preference changed on another device and was applied here.
  void _syncedElsewhere() {
    if (mounted) setState(() {});
  }

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _revision.value++;
  }

  GlobalKey _key(String id) =>
      _anchors.putIfAbsent(id, () => GlobalKey(debugLabel: id));

  /// Whether tiles are being built for a group's own page (phones), which
  /// may be open while the window grows wide: its tiles have keys of
  /// their own.
  bool _onPage = false;

  /// [tile], findable by the search as [id].
  Widget _find(SettingId id, Widget tile) =>
      _onPage ? _findOnPage(id, tile) : _findHere(id, tile);

  Widget _findHere(SettingId id, Widget tile) => KeyedSubtree(
    key: _key(id.id),
    child: SettingHighlight(on: _highlight == id, child: tile),
  );

  Widget _findOnPage(SettingId id, Widget tile) => KeyedSubtree(
    key: _key('page:${id.id}'),
    child: SettingHighlight(on: _highlight == id, child: tile),
  );

  // ------------------------------------------------------------ search

  Future<void> _search() async {
    final route = _twoPane
        ? DialogRoute<SettingId>(
            context: context,
            builder: (_) => Dialog(
              alignment: Alignment.topCenter,
              insetPadding: const EdgeInsets.fromLTRB(24, 72, 24, 24),
              child: SizedBox(
                width: 560,
                height: 480,
                child: SettingsSearch(
                  android: _android,
                  canDiscover: widget.controller != null,
                ),
              ),
            ),
          )
        : MaterialPageRoute<SettingId>(
            fullscreenDialog: true,
            builder: (_) => Scaffold(
              appBar: AppBar(title: const Text('Search settings')),
              body: SettingsSearch(
                android: _android,
                canDiscover: widget.controller != null,
              ),
            ),
          );
    final id = await Navigator.of(context).push(route);
    if (id == null || !mounted) return;
    if (id == SettingsSearch.discover) {
      _openDiscover();
    } else {
      _reveal(id);
    }
  }

  /// Scrolls to setting [id] (on phones, opens its group) and marks it.
  void _reveal(SettingId id) {
    final entry = SettingsCatalog.available(android: _android)
        .where((e) => e.id == id)
        .firstOrNull;
    final section = entry?.section ?? id.id;
    if (entry != null && entry.advanced) {
      _openAdvanced(highlight: id);
      return;
    }
    if (!SettingsCatalog.sections.any((s) => s.id == section)) return;
    setState(() => _highlight = id);
    if (!_twoPane) {
      _openSection(section, reveal: id);
      return;
    }
    setState(() {
      _current = section;
      _target = section;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target =
          _anchors[id.id]?.currentContext ??
          _anchors['section:$section']?.currentContext;
      if (target != null && target.mounted) {
        Scrollable.ensureVisible(
          target,
          alignment: 0.2,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  // ------------------------------------------------------- navigation

  void _jump(String section) {
    setState(() {
      _current = section;
      _target = section;
      _highlight = null;
    });
    final target = _anchors['section:$section']?.currentContext;
    if (target != null) {
      Scrollable.ensureVisible(
        target,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  }

  /// Wide screens: the group whose heading was last scrolled past.
  bool _scrolled(ScrollNotification n) {
    if (n is ScrollStartNotification && n.dragDetails != null) {
      _target = null;
    }
    if (n is! ScrollUpdateNotification || _target != null) return false;
    final view = _content.currentContext?.findRenderObject() as RenderBox?;
    if (view == null) return false;
    final top = view.localToGlobal(Offset.zero).dy;
    var current = SettingsCatalog.sections.first.id;
    for (final s in SettingsCatalog.sections) {
      final box =
          _anchors['section:${s.id}']?.currentContext?.findRenderObject()
              as RenderBox?;
      if (box == null) continue;
      if (box.localToGlobal(Offset.zero).dy - top <= 48) current = s.id;
    }
    if (current != _current) setState(() => _current = current);
    return false;
  }

  /// Phones: one group's settings on a page of their own.
  void _openSection(String section, {SettingId? reveal}) {
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => _SectionPage(
              page: this,
              section: SettingsCatalog.section(section),
              reveal: reveal,
            ),
          ),
        )
        .then((_) {
          if (mounted) setState(() => _highlight = null);
        });
  }

  void _openAdvanced({SettingId? highlight}) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          AdvancedSettingsPage(services: widget.services, highlight: highlight),
    ),
  );

  void _openDiscover() {
    final controller = widget.controller;
    if (controller == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DiscoverPage(controller: controller),
      ),
    );
  }

  // ------------------------------------------------- settings actions

  Future<void> _setLock(bool on) async {
    if (on) {
      final pin = await PinDialogs.choose(context);
      if (pin == null) return;
      await _lock.setPin(pin);
    } else {
      if (!await PinDialogs.confirm(
        context,
        title: 'Turn off the app lock?',
        check: _lock.disable,
      )) {
        return;
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _changePin() async {
    if (!await PinDialogs.confirm(
      context,
      title: 'Change PIN',
      check: _lock.verify,
    )) {
      return;
    }
    if (!mounted) return;
    final pin = await PinDialogs.choose(context, title: 'Choose a new PIN');
    if (pin == null) return;
    await _lock.setPin(pin);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showNotice('PIN changed');
  }

  Future<void> _setBiometrics(bool on) async {
    // Turning it on asks once, so it is known to work for this person.
    if (on &&
        !await _lock.biometrics.authenticate(
          'Confirm to unlock $appName this way',
        )) {
      return;
    }
    setState(() => _lock.useBiometrics = on);
  }

  Future<void> _setInstant(bool on) async {
    setState(() => widget.services.settings.instantMail = on);
    await InstantMail.turn(
      context,
      widget.services,
      on,
      batteryLimited: widget.batteryLimited,
    );
    if (mounted) setState(() {});
  }

  static String _keepLabel(KeepMail keep) => switch (keep) {
    KeepMail.threeMonths => 'The last 3 months',
    KeepMail.year => 'The last year',
    KeepMail.twoYears => 'The last 2 years',
    KeepMail.everything => 'Everything',
  };

  /// How far back mail is downloaded (headers and previews; whole
  /// messages when opened). Going further back fills in over the next
  /// checks for mail.
  Future<void> _chooseKeepMail() async {
    final current = _data.keepMail;
    final chosen = await showDialog<KeepMail>(
      context: context,
      builder: (context) => CitusDialog(
        title: const Text('Keep mail from'),
        width: 440,
        // The rows run to the dialog's edges; their own padding aligns them.
        contentPadding: const EdgeInsets.only(top: CitusSpace.s),
        content: RadioGroup<KeepMail>(
          groupValue: current,
          onChanged: (k) => Navigator.pop(context, k),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final k in KeepMail.values)
                RadioListTile<KeepMail>(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: CitusSpace.l,
                  ),
                  value: k,
                  title: Text(_keepLabel(k)),
                  subtitle: k == KeepMail.everything
                      ? const Text('Uses more space on large mailboxes')
                      : null,
                ),
            ],
          ),
        ),
        actions: [
          CitusButton(
            variant: CitusButtonVariant.outline,
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (chosen == null || chosen == current) return;
    _data.keepMail = chosen;
    setState(() {});
    try {
      await widget.services.worker.syncNow();
    } on SyncWorkerException {
      // Filled in with the next check for mail.
    }
  }

  Future<void> _addFromPhone() async {
    final added = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ReceiveAccountsPage(services: widget.services),
      ),
    );
    if (added == true) widget.controller?.refresh();
  }

  void _openPrivacyReport() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PrivacyReportPage(
        services: widget.services,
        onShowMail: widget.onShowMail,
      ),
    ),
  );

  // ----------------------------------------------------- the settings

  /// The settings of group [section], in order ([onPage]: for its own
  /// page).
  List<Widget> _tiles(String section, {bool onPage = false}) {
    _onPage = onPage;
    try {
      return switch (section) {
        'notifications' => _notificationSettings(),
        'inbox' => _inboxSettings(),
        'writing' => _writingSettings(),
        'accounts' => _accountSettings(),
        'privacy' => _privacySettings(),
        'devices' => _deviceSettings(),
        'ai' => _aiSettings(),
        'appearance' => _appearanceSettings(),
        'about' => _aboutSettings(),
        _ => const [],
      };
    } finally {
      _onPage = false;
    }
  }

  List<Widget> _notificationSettings() {
    final settings = widget.services.settings;
    return [
      _find(
        SettingId.notifications,
        SwitchListTile(
          title: const Text('New mail notifications'),
          subtitle: const SettingExplained(
            about: 'New mail notifications',
            'One for each new email; newsletters never notify',
            more:
                'For new mail in Verification, Important, General and '
                'Notifications, with a Copy code button for codes. The '
                'lock screen shows only that there is new mail.',
          ),
          value: settings.notifications,
          onChanged: (on) => setState(() => settings.notifications = on),
        ),
      ),
      _find(
        SettingId.notifyServices,
        SwitchListTile(
          title: const Text('Also for mail from services'),
          subtitle: const SettingExplained(
            about: 'Also for mail from services',
            'Mail from services such as your bank or GitHub',
            more:
                'Emails from services such as GitHub, your bank or a '
                'delivery company. Turn off to notify only for mail from '
                'people.',
          ),
          value: settings.notifications && settings.notifyNotificationsSection,
          onChanged: settings.notifications
              ? (on) => setState(() => settings.notifyNotificationsSection = on)
              : null,
        ),
      ),
      _find(
        SettingId.previews,
        SwitchListTile(
          title: const Text('Show message previews'),
          subtitle: const SettingExplained(
            about: 'Show message previews',
            'The first lines of each email, in the notification',
            more:
                'When off, notifications show only the sender and the '
                'subject, without codes; Copy code still works.',
          ),
          value: settings.notifications && settings.notificationPreviews,
          onChanged: settings.notifications
              ? (on) => setState(() => settings.notificationPreviews = on)
              : null,
        ),
      ),
      _find(
        SettingId.reminders,
        SwitchListTile(
          title: const Text('Bill and trial reminders'),
          subtitle: const SettingExplained(
            about: 'Bill and trial reminders',
            'A few days before a bill is due or a trial ends',
            more:
                'Also before a free trial starts charging, a yearly '
                'subscription renews or a return window closes, and the '
                'day before an appointment. Found in your mail on this '
                'device.',
          ),
          value: settings.notifications && settings.reminders,
          onChanged: settings.notifications
              ? (on) => setState(() => settings.reminders = on)
              : null,
        ),
      ),
      _find(
        SettingId.monthlyRenewals,
        SwitchListTile(
          title: const Text('Also remind me of monthly renewals'),
          subtitle: const Text(
            'Subscriptions you pay every month, not just yearly ones.',
          ),
          // Shown off, and greyed, while reminders are off; the stored
          // choice comes back when they are turned on again.
          value:
              settings.notifications &&
              settings.reminders &&
              settings.monthlyRenewals,
          onChanged: settings.notifications && settings.reminders
              ? (on) => setState(() => settings.monthlyRenewals = on)
              : null,
        ),
      ),
      _find(
        SettingId.followUps,
        SwitchListTile(
          title: const Text('Follow-up reminders'),
          subtitle: const SettingExplained(
            about: 'Follow-up reminders',
            'When nobody has replied by the time you chose',
            more:
                'For emails you sent with “Remind me if no reply”. The '
                'email comes back to the top of your inbox either way.',
          ),
          value: settings.notifications && settings.followUpNotifications,
          onChanged: settings.notifications
              ? (on) => setState(() => settings.followUpNotifications = on)
              : null,
        ),
      ),
      if (_android)
        _find(
          SettingId.instantMail,
          SwitchListTile(
            title: const Text('Instant mail'),
            subtitle: const SettingExplained(
              about: 'Instant mail',
              'New mail at once, also while your phone sleeps',
              more:
                  'Keeps a live connection to your mail server. Android '
                  'requires a quiet, permanent "$appName is connected" '
                  'notification, and it uses a little more battery. When '
                  'off, $appName checks about every 5 minutes, or less '
                  'often when Android saves battery.',
            ),
            value: settings.instantMail,
            onChanged: _setInstant,
          ),
        ),
      if (_android && !settings.instantMail)
        _find(
          SettingId.backgroundChecks,
          BackgroundChecks(data: _data, batteryLimited: widget.batteryLimited),
        ),
      if (_android)
        _find(
          SettingId.codeTile,
          ListTile(
            leading: const Icon(AppIcons.codes),
            title: const Text('Add “Latest code” to Quick Settings'),
            subtitle: const SettingExplained(
              about: 'Latest code',
              'Copy a new code from Quick Settings, without opening the app',
              more: SettingsPage.codeTileExplanation,
            ),
            trailing: CitusButton(
              variant: CitusButtonVariant.link,
              onPressed: _addCodeTile,
              child: const Text('Add'),
            ),
          ),
        ),
    ];
  }

  /// Asks Android to add the tile; where it can't be asked, says how.
  Future<void> _addCodeTile() async {
    final answer = await widget.requestCodeTile();
    if (!mounted) return;
    final done = switch (answer) {
      TileRequest.added => 'Added to Quick Settings',
      TileRequest.alreadyAdded => '“Latest code” is already in Quick Settings',
      TileRequest.notAdded => null,
      TileRequest.unsupported => null,
    };
    if (done != null) {
      ScaffoldMessenger.of(context).showNotice(done);
      return;
    }
    if (answer != TileRequest.unsupported) return;
    await showDialog<void>(
      context: context,
      builder: (context) => CitusDialog(
        title: const Text('Add “Latest code”'),
        content: const Text(SettingsPage.codeTileHowTo),
        actions: [
          CitusButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  List<Widget> _inboxSettings() {
    final settings = widget.services.settings;
    return [
      _find(
        SettingId.newSinceAway,
        SwitchListTile(
          secondary: const Icon(AppIcons.newSinceAway),
          title: const Text('New since you were away'),
          subtitle: const SettingExplained(
            about: 'New since you were away',
            'Mail that came while you were away, together at the top',
            more:
                'When you come back to the app, the emails that arrived '
                'while you were away are shown together at the top of your '
                'inbox.',
          ),
          value: settings.newSinceAway,
          onChanged: (on) {
            setState(() => settings.newSinceAway = on);
            widget.controller?.refresh();
          },
        ),
      ),
      _find(
        SettingId.summaryLine,
        SwitchListTile(
          secondary: const Icon(AppIcons.summaryLine),
          title: const Text('Summary line'),
          subtitle: const SettingExplained(
            about: 'Summary line',
            'One line at the top of your inbox: new mail, a code, today',
            more:
                'Says how many emails are new, which code just came, and '
                'what is on today: parcels arriving, an appointment or a '
                'trip, a bill due. Made on this device from your mail.',
          ),
          value: settings.summaryLine,
          onChanged: (on) {
            setState(() => settings.summaryLine = on);
            widget.controller?.refresh();
          },
        ),
      ),
      ScreenerSettings(
        services: widget.services,
        controller: widget.controller,
        wrap: _onPage ? _findOnPage : _findHere,
      ),
      _find(
        SettingId.autoRead,
        SwitchListTile(
          secondary: const Icon(AppIcons.bill),
          title: const Text('Read receipts and bookings automatically'),
          subtitle: const SettingExplained(
            about: 'Read receipts and bookings automatically',
            'So Paid subscriptions, Deliveries and Trips fill in by themselves',
            more:
                'Downloads receipts, bills and booking emails from your '
                'mail server. They stay unread.',
          ),
          value: settings.autoRead,
          onChanged: (on) {
            setState(() => settings.autoRead = on);
            if (on) widget.services.autoRead.request();
          },
        ),
      ),
      _find(SettingId.codeCleanup, _codeCleanupTile()),
    ];
  }

  /// Old codes leave the inbox. Choosing an age here is the user's OK
  /// (otherwise the Verification section asks first).
  Widget _codeCleanupTile() {
    final cleanup = _data.codeCleanup;
    final age = cleanup.age;
    final choice = age == CodeCleanupAge.off
        ? CodeCleanupText.age(age)
        : '${CodeCleanupText.age(age)}: '
              '${CodeCleanupText.action(cleanup.action)}';
    final waiting = age != CodeCleanupAge.off && !cleanup.agreed;
    return ListTile(
      leading: const Icon(AppIcons.codeCleanup),
      title: const Text('Clean up old codes'),
      subtitle: SettingExplained(
        about: 'Clean up old codes',
        '$choice.'
        '${waiting ? ' Verification asks you first.' : ''}',
        more: CodeCleanupText.explanation,
      ),
      trailing: const Icon(AppIcons.chevron),
      onTap: () async {
        await showDialog<void>(
          context: context,
          builder: (_) => CodeCleanupDialog(settings: cleanup),
        );
        if (mounted) setState(() {});
      },
    );
  }

  List<Widget> _writingSettings() => [
    _find(
      SettingId.writing,
      const ListTile(
        leading: Icon(AppIcons.sendLater),
        title: Text('Send later, reminders and read receipts'),
        subtitle: Text('In the new message window, next to Send'),
      ),
    ),
    _find(
      SettingId.writingHints,
      SwitchListTile(
        secondary: const Icon(AppIcons.tip),
        title: const Text('Writing hints'),
        subtitle: const SettingExplained(
          about: 'Writing hints',
          'Their local time, how fast they reply, a likely typo',
          more:
              'A quiet line under the recipients: when it is night for '
              'them, how quickly they usually answer you, or a near miss '
              'of an address you know. Worked out on this device from '
              'your own mail; nothing is sent anywhere.',
        ),
        value: widget.services.settings.writingHints,
        onChanged: (on) =>
            setState(() => widget.services.settings.writingHints = on),
      ),
    ),
    _find(
      SettingId.signOffs,
      ListTile(
        leading: const Icon(AppIcons.signOff),
        title: const Text('Sign-offs'),
        subtitle: const Text(
          'The text that ends your emails, like a signature',
        ),
        trailing: const Icon(AppIcons.chevron),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => SignOffsPage(services: widget.services),
          ),
        ),
      ),
    ),
  ];

  List<Widget> _accountSettings() {
    final accounts = _data.accounts;
    Widget tile(int i, Account account) => _find(
      i == 0 ? SettingId.accounts : SettingId.account(account.id),
      ListTile(
        leading: const Icon(AppIcons.account),
        title: Text(account.email),
        subtitle: Text(
          i == 0 && accounts.length > 1
              ? 'Top account: new messages are sent from it'
              : 'Folders, password, remove: ⋮ in the sidebar',
        ),
        trailing: accounts.length > 1
            ? ReorderableDragStartListener(
                index: i,
                child: Tooltip(
                  message: 'Drag to reorder ${account.email}',
                  child: const SizedBox(
                    width: 48,
                    height: 48,
                    child: Icon(AppIcons.dragHandle),
                  ),
                ),
              )
            : null,
      ),
    );
    return [
      if (accounts.length > 1)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Text(
            'Drag to change the order. The sidebar and the From choice '
            'follow it, and new messages are sent from the top account.',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      if (accounts.length > 1)
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          onReorderItem: (from, to) {
            final ids = [for (final a in accounts) a.id];
            // [to] already counts without the moved one.
            ids.insert(to, ids.removeAt(from));
            final controller = widget.controller;
            if (controller != null) {
              controller.reorderAccounts(ids);
            } else {
              _data.reorderAccounts(ids);
            }
            setState(() {});
          },
          children: [
            for (final (i, account) in accounts.indexed)
              KeyedSubtree(
                key: ValueKey('account-order-${account.id.value}'),
                child: tile(i, account),
              ),
          ],
        )
      else
        for (final (i, account) in accounts.indexed) tile(i, account),
      if (widget.onAddAccount case final add?)
        _find(
          SettingId.addAccount,
          ListTile(
            leading: const Icon(AppIcons.addAccount),
            title: const Text('Add account'),
            trailing: const Icon(AppIcons.chevron),
            onTap: () {
              Navigator.of(context).popUntil((route) => route.isFirst);
              add();
            },
          ),
        ),
      if (accounts.isNotEmpty)
        _find(
          SettingId.outOfOffice,
          ListTile(
            leading: const Icon(AppIcons.outOfOffice),
            title: const Text('Out-of-office reply'),
            subtitle: const Text('Answer new mail for you while you are away'),
            trailing: const Icon(AppIcons.chevron),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => VacationPage(services: widget.services),
              ),
            ),
          ),
        ),
      _find(
        SettingId.keepMail,
        ListTile(
          leading: const Icon(AppIcons.keepMail),
          title: const Text('Keep mail from'),
          subtitle: SettingExplained(
            about: 'Keep mail from',
            '${_keepLabel(_data.keepMail)}.',
            more:
                'Older mail still loads when you scroll down. Search and '
                'Paid subscriptions see what is on this device.',
          ),
          trailing: const Icon(AppIcons.chevron),
          onTap: _chooseKeepMail,
        ),
      ),
      _find(
        SettingId.offlineMail,
        OfflineMailSettings(
          offline: widget.services.offlineMail,
          explained: (summary, more) =>
              SettingExplained(about: 'Available offline', summary, more: more),
        ),
      ),
    ];
  }

  List<Widget> _privacySettings() {
    final enabled = _lock.enabled;
    return [
      _find(
        SettingId.appLock,
        SwitchListTile(
          secondary: const Icon(AppIcons.lock),
          title: const Text('App lock'),
          subtitle: const SettingExplained(
            about: 'App lock',
            'Ask for a PIN to open $appName',
            more:
                'While locked, notifications show only that there is new '
                'mail.',
          ),
          value: enabled,
          onChanged: _setLock,
        ),
      ),
      if (enabled) ...[
        _find(
          SettingId.lockAfter,
          ListTile(
            contentPadding: const EdgeInsets.only(left: 72, right: 16),
            title: const Text('Lock'),
            subtitle: const Text('After leaving the app'),
            trailing: CitusSelect<LockTimeout>(
              value: _lock.timeout,
              options: [
                for (final t in LockTimeout.values)
                  CitusSelectOption(t, t.label),
              ],
              onChanged: (t) => setState(() => _lock.timeout = t),
            ),
          ),
        ),
        if (_biometricsAvailable)
          _find(
            SettingId.biometrics,
            SwitchListTile(
              contentPadding: const EdgeInsets.only(left: 72, right: 16),
              title: Text('Unlock with ${_lock.biometrics.name}'),
              value: _lock.useBiometrics,
              onChanged: _setBiometrics,
            ),
          ),
        _find(
          SettingId.changePin,
          ListTile(
            contentPadding: const EdgeInsets.only(left: 72, right: 16),
            title: const Text('Change PIN'),
            onTap: _changePin,
          ),
        ),
      ],
      _find(
        SettingId.images,
        ListTile(
          leading: const Icon(AppIcons.image),
          title: const Text('Images'),
          subtitle: const Text('Senders whose images load automatically'),
          trailing: const Icon(AppIcons.chevron),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => ImageSendersPage(services: widget.services),
            ),
          ),
        ),
      ),
      _find(
        SettingId.blockedSenders,
        ListTile(
          leading: const Icon(AppIcons.block),
          title: const Text('Blocked senders'),
          subtitle: const Text('Their mail goes straight to Spam'),
          trailing: const Icon(AppIcons.chevron),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => BlockedSendersPage(services: widget.services),
            ),
          ),
        ),
      ),
    ];
  }

  List<Widget> _deviceSettings() => [
    _find(SettingId.deviceSync, DeviceSyncTile(services: widget.services)),
    if (_android)
      _find(
        SettingId.pairing,
        ListTile(
          leading: const Icon(AppIcons.scanCode),
          title: const Text('Send accounts to a computer'),
          subtitle: const Text(
            'Scan the code on your computer to sign in there',
          ),
          trailing: const Icon(AppIcons.chevron),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => SendAccountsPage(services: widget.services),
            ),
          ),
        ),
      )
    else if (widget.isAndroid != null || ReceiveAccountsPage.supported)
      _find(
        SettingId.pairing,
        ListTile(
          leading: const Icon(AppIcons.pairing),
          title: const Text('Add accounts from your phone'),
          subtitle: const Text('Scan a code with $appName on your phone'),
          trailing: const Icon(AppIcons.chevron),
          onTap: _addFromPhone,
        ),
      ),
  ];

  Future<void> _openAi() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AiSettingsPage(
          ai: widget.services.ai,
          summaries: widget.services.summaries,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  /// The AI assistant: how it is set up (on its own page), then each
  /// feature's switch ([aiFeatureTiles]).
  List<Widget> _aiSettings() {
    final ai = widget.services.ai;
    return [
      _find(
        SettingId.aiAssistant,
        ListTile(
          leading: const Icon(AppIcons.assistant),
          title: const Text('AI assistant'),
          subtitle: AiStatus(ai: ai),
          trailing: const Icon(AppIcons.chevron),
          onTap: _openAi,
        ),
      ),
      for (final feature in AiFeatures.all)
        if (aiFeatureTiles[feature.id] case final tile?)
          _find(SettingId.aiFeature(feature.id), tile(ai)),
      _find(
        SettingId.aiLimit,
        ValueListenableBuilder(
          valueListenable: ai.changes,
          builder: (context, _, _) => AiMonthlyLimitTile(ai: ai),
        ),
      ),
    ];
  }

  List<Widget> _appearanceSettings() {
    return [
      _find(
        SettingId.theme,
        ListTile(
          leading: const Icon(AppIcons.theme),
          title: const Text('Theme'),
          subtitle: const Text('Light, dark, or as your device is set'),
          trailing: CitusSelect<ThemeMode>(
            value: Appearance.read(widget.services.store),
            options: [
              for (final mode in [
                ThemeMode.system,
                ThemeMode.light,
                ThemeMode.dark,
              ])
                CitusSelectOption(mode, Appearance.label(mode)),
            ],
            onChanged: (mode) =>
                setState(() => Appearance.choose(widget.services.store, mode)),
          ),
        ),
      ),
    ];
  }

  List<Widget> _aboutSettings() {
    final theme = Theme.of(context);
    return [
      if (widget.controller != null)
        _find(
          SettingId.discover,
          ListTile(
            leading: const Icon(AppIcons.allFeatures),
            title: const Text('All features'),
            subtitle: const Text('Everything $appName can do, in one place'),
            trailing: const Icon(AppIcons.chevron),
            onTap: _openDiscover,
          ),
        ),
      if (widget.controller case final c? when !_android)
        _find(
          SettingId.commandBar,
          ListTile(
            leading: const Icon(AppIcons.commandBar),
            title: const Text('Command bar'),
            subtitle: Text(
              'Press ${CommandBar.keys} to find emails, folders, settings '
              'and actions',
            ),
            trailing: const Icon(AppIcons.chevron),
            onTap: () => Features.byId(FeatureId.commandBar)!.open(context, c),
          ),
        ),
      _find(
        SettingId.singleKeys,
        SwitchListTile(
          secondary: const Icon(AppIcons.keyboard),
          title: const Text('Single-key shortcuts'),
          subtitle: const Text(
            'One letter or symbol acts on an email, like E for Archive',
          ),
          value: widget.services.settings.singleKeyShortcuts,
          onChanged: (on) =>
              setState(() => widget.services.settings.singleKeyShortcuts = on),
        ),
      ),
      _find(
        SettingId.whatsNew,
        ListTile(
          leading: const Icon(AppIcons.whatsNew),
          title: const Text('What\'s new'),
          subtitle: const Text('In version $appVersion'),
          trailing: const Icon(AppIcons.chevron),
          onTap: () => WhatsNewDialog.show(context, widget.controller),
        ),
      ),
      _find(
        SettingId.tips,
        SwitchListTile(
          secondary: const Icon(AppIcons.tip),
          title: const Text('Show tips'),
          subtitle: const Text('A short tip when a feature could help'),
          value: _data.tipsOn,
          onChanged: (on) => setState(() => _data.tipsOn = on),
        ),
      ),
      _find(
        SettingId.privacy,
        ListTile(
          leading: const Icon(AppIcons.privacy),
          title: const Text('Privacy'),
          subtitle: const SettingExplained(
            about: 'Privacy',
            '$appName has no servers and collects nothing',
            more:
                'Mail is stored encrypted on this device and goes only to '
                'your own mail servers. Remote images and trackers are '
                'blocked. See what was kept from senders in the Privacy '
                'report.',
          ),
          trailing: const Icon(AppIcons.chevron),
          onTap: _openPrivacyReport,
        ),
      ),
      _find(
        SettingId.privacyPolicy,
        WebPageTile(
          icon: AppIcons.privacyPolicy,
          title: 'Privacy policy',
          page: privacyPolicyUrl,
        ),
      ),
      _find(
        SettingId.terms,
        WebPageTile(
          icon: AppIcons.document,
          title: 'Terms of service',
          page: termsOfServiceUrl,
        ),
      ),
      _find(
        SettingId.licences,
        ListTile(
          leading: const Icon(AppIcons.info),
          title: const Text('Licences'),
          subtitle: Text(
            '$appName is free software under the Mozilla Public License 2.0.',
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
          ),
          trailing: const Icon(AppIcons.chevron),
          onTap: () =>
              showLicensePage(context: context, applicationName: appName),
        ),
      ),
      const Divider(height: 24),
      ListTile(
        leading: const Icon(AppIcons.options),
        title: const Text('Advanced'),
        subtitle: const Text(
          'Outside link and file checks, rules on your mail server',
        ),
        trailing: const Icon(AppIcons.chevron),
        onTap: _openAdvanced,
      ),
    ];
  }

  // ----------------------------------------------------------- layout

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      _twoPane = constraints.maxWidth >= SettingsPage.twoPaneWidth;
      return _twoPane ? _sideBySide(context) : _groupList(context);
    },
  );

  /// Phones: the search, then the groups.
  Widget _groupList(BuildContext context) => PageScaffold(
    title: 'Settings',
    boundBody: true,
    body: ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: SettingsSearchButton(onTap: _search),
        ),
        for (final s in SettingsCatalog.sections)
          ListTile(
            key: ValueKey('settings-group-${s.id}'),
            leading: Icon(s.icon),
            title: Text(s.title),
            subtitle: Text(s.description),
            trailing: const Icon(AppIcons.chevron),
            onTap: () => _openSection(s.id),
          ),
      ],
    ),
  );

  /// Wider screens: the groups at the left, every setting at the right.
  Widget _sideBySide(BuildContext context) => PageScaffold(
    title: 'Settings',
    maxWidth: 1080,
    boundBody: true,
    body: LayoutBuilder(
      builder: (context, constraints) => Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            // Grows with the text, up to a share of the page.
            width: math.min(
              MediaQuery.textScalerOf(context).scale(_railWidth),
              math.max(_railWidth, constraints.maxWidth * _railShare),
            ),
            child: SettingsRail(
              current: _current,
              onSearch: _search,
              onSelect: _jump,
            ),
          ),
          const VerticalDivider(width: 1),
          Expanded(child: _everySetting(context)),
        ],
      ),
    ),
  );

  static const _railWidth = 256.0;
  static const _railShare = 0.4;

  Widget _everySetting(BuildContext context) => ListTileTheme.merge(
    // A row's contents sit as far from one end of its box as the other.
    contentPadding: const EdgeInsets.symmetric(horizontal: CitusSpace.l),
    child: NotificationListener<ScrollNotification>(
      onNotification: _scrolled,
      child: SingleChildScrollView(
        key: _content,
        controller: _scroll,
        // Clear of the line, so a row's box never touches it.
        padding: const EdgeInsetsDirectional.only(
          start: CitusSpace.s,
          bottom: CitusSpace.xl,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, s) in SettingsCatalog.sections.indexed) ...[
              KeyedSubtree(
                key: _key('section:${s.id}'),
                child: SettingGroup(
                  s.title,
                  description: s.description,
                  first: i == 0,
                ),
              ),
              ..._tiles(s.id),
            ],
          ],
        ),
      ),
    ),
  );
}

/// A group's settings on a page of their own (phones).
final class _SectionPage extends StatefulWidget {
  const _SectionPage({required this.page, required this.section, this.reveal});

  final _SettingsPageState page;
  final SettingsSection section;

  /// The setting to scroll to.
  final SettingId? reveal;

  @override
  State<_SectionPage> createState() => _SectionPageState();
}

final class _SectionPageState extends State<_SectionPage> {
  @override
  void initState() {
    super.initState();
    if (widget.reveal case final id?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = widget.page._anchors['page:$id']?.currentContext;
        if (target != null && target.mounted) {
          Scrollable.ensureVisible(target, alignment: 0.2);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PageScaffold(
      title: widget.section.title,
      boundBody: true,
      body: ListenableBuilder(
        listenable: widget.page._revision,
        builder: (context, _) => SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 16, 8),
                child: Text(
                  widget.section.description,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              ...widget.page._tiles(widget.section.id, onPage: true),
            ],
          ),
        ),
      ),
    );
  }
}
