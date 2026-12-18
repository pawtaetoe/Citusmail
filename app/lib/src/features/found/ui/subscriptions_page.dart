// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_sort/mail_sort.dart';

import '../../../core/state/load_state.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/avatar.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/motion/motion.dart';
import '../../../core/widgets/page_scaffold.dart';
import '../../../core/widgets/section_title.dart';
import '../../../core/widgets/skeleton_rows.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../../services/app_services.dart';
import '../../inbox/state/mail_controller.dart';
import '../../reader/ui/email_page.dart';
import '../../settings/ui/feature_settings.dart';
import '../../settings/ui/read_ahead.dart';
import '../state/subscriptions_model.dart';
import 'found_parts.dart';
import 'subscription_detail_page.dart';
import 'subscription_spend.dart';
import 'subscription_tiles.dart';

/// Paid subscriptions found in the user's receipts and renewal mail: what
/// each costs, how often, and when it charges next; and what is coming up
/// (bills due, free trials ending, renewals). Found on the device.
final class SubscriptionsPage extends StatefulWidget {
  const SubscriptionsPage({super.key, required this.controller, this.now});

  final MailController controller;

  /// Today (tests).
  final DateTime Function()? now;

  @override
  State<SubscriptionsPage> createState() => _SubscriptionsPageState();
}

final class _SubscriptionsPageState extends State<SubscriptionsPage>
    with ReadsAhead {
  late final SubscriptionsModel _model = SubscriptionsModel(
    widget.controller.services,
    now: widget.now,
  );
  bool _showHidden = false;

  DateTime get _today => (widget.now ?? DateTime.now)();

  @override
  AppServices get services => widget.controller.services;

  @override
  Future<void> reload() => _model.load();

  @override
  void initState() {
    super.initState();
    _model.load().then((_) => loadedWith(_model.toRead));
  }

  @override
  void dispose() {
    _model.stopReading();
    _model.dispose();
    super.dispose();
  }

  /// The subscription's own page; "Not a subscription" there comes back
  /// here, with Undo.
  Future<void> _select(Subscription s) async {
    _model.opened(s);
    final notOne = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => SubscriptionDetailPage(
          subscription: s,
          controller: widget.controller,
          messageById: _model.message,
        ),
      ),
    );
    if (notOne == true && mounted) _hide(s);
  }

  /// The bill, trial email or last receipt, read in place.
  Future<void> _openReminder(Reminder r) async {
    final message = _model.message(r.messageId);
    if (message == null) return;
    await EmailPage.open(
      context,
      widget.controller,
      message,
      title: switch (r.kind) {
        ReminderKind.billDue => 'Bill',
        ReminderKind.trialEnds => 'Free trial',
        ReminderKind.renewal => 'Receipt',
        ReminderKind.returnBy => 'Order',
        ReminderKind.appointment => 'Appointment',
      },
    );
  }

  /// "Done" or "Not needed": gone from the list, with Undo.
  void _dismiss(Reminder r) {
    _model.dismiss(r);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        undoSnackBar(
          content: Text('${r.name} removed from Coming up'),
          onUndo: () => _model.undismiss(r),
        ),
      );
  }

  void _hide(Subscription s) {
    _model.hide(s.company);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        undoSnackBar(
          content: Text('${s.name} won\'t be listed as a subscription'),
          onUndo: () => _model.unhide(s.company),
        ),
      );
  }

  @override
  Widget build(BuildContext context) => PageScaffold(
    title: 'Subscriptions',
    help: (
      tooltip: 'How is this found?',
      onPressed: () => _HowDialog.show(context, services).then((_) {
        if (mounted) setState(() {});
      }),
    ),

    body: SafeArea(
      top: false,
      child: ListenableBuilder(
        listenable: _model,
        builder: (context, _) => switch (_model.state) {
          // As before, a first load that failed leaves the page looking.
          Loading() || LoadFailed() => const SkeletonRows(
            label: 'Finding subscriptions…',
            maxWidth: PageScaffold.width,
          ),
          Loaded() => _list(context),
        },
      ),
    ),
  );

  Widget _list(BuildContext context) {
    final all = _model.subscriptions;
    final soon = _model.renewingSoon.toSet();
    final comingUp = _model.comingUp;
    final active = [
      for (final s in all)
        if (s.status == SubscriptionStatus.active) s,
    ];
    final ended = [
      for (final s in all)
        if (s.status != SubscriptionStatus.active) s,
    ];
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            // What needs doing soon, first.
            if (comingUp.isNotEmpty) ...[
              const SectionTitle('Coming up', top: 8),
              for (final r in comingUp)
                ReminderTile(
                  reminder: r,
                  now: _today,
                  onOpen: () => _openReminder(r),
                  onDismiss: () => _dismiss(r),
                ),
            ],
            if (all.isEmpty && comingUp.isEmpty)
              const EmptyState(
                icon: AppIcons.subscriptions,
                text: 'No subscriptions found',
                hint:
                    'Subscriptions show here once receipts or renewal emails for them '
                    'are in your mail.',
              )
            else if (all.isNotEmpty)
              SubscriptionsOverview(
                model: _model,
                soon: soon.length,
                onSelect: _select,
                today: _today,
              ),
            if (_model.reading case final r?)
              ReadingEmails(
                what: 'receipts',
                done: r.done,
                total: r.total,
                onStop: _model.stopReading,
              )
            else if (_model.toRead.isNotEmpty && !readsAhead)
              ReadEmailsOffer(
                icon: AppIcons.bill,
                text:
                    'Some subscriptions, prices or dates may be missing. '
                    'They can be found in ${_model.toRead.length} receipt${_model.toRead.length == 1 ? '' : 's'} '
                    'not on this device yet, downloaded from your mail server '
                    '(they stay unread).',
                button: 'Read receipts',
                onRead: _model.readEmails,
              )
            else if (_model.toRead.isNotEmpty && readingAhead)
              ReadingQuietly(
                'Reading ${_model.toRead.length} receipt'
                '${_model.toRead.length == 1 ? '' : 's'}…',
              ),
            if (active.isNotEmpty) ...[
              const SectionTitle('Active'),
              // Renewing within a week first.
              for (final s in [
                ...active.where(soon.contains),
                ...active.where((s) => !soon.contains(s)),
              ])
                SubscriptionTile(
                  subscription: s,
                  today: _today,
                  soon: soon.contains(s),
                  onSelect: () => _select(s),
                ),
            ],
            if (ended.isNotEmpty) ...[
              const SectionTitle('Ended or cancelled'),
              for (final s in ended)
                SubscriptionTile(
                  subscription: s,
                  today: _today,
                  onSelect: () => _select(s),
                ),
            ],
            if (_model.hiddenOnes.isNotEmpty)
              LeftOutList(
                marked: 'not a subscription',
                plural: 'subscriptions',
                open: _showHidden,
                onToggle: () => setState(() => _showHidden = !_showHidden),
                oneLine: false,
                items: [
                  for (final s in _model.hiddenOnes)
                    (
                      leading: Avatar(name: s.name, address: s.biller),
                      title: s.name,
                      about: s.biller,
                      learned: _model.learned.contains(s.company),
                      onListAgain: () => _model.unhide(s.company),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

final class _HowDialog extends StatelessWidget {
  const _HowDialog(this.services);

  final AppServices services;

  static Future<void> show(BuildContext context, AppServices services) =>
      showDialog<void>(context: context, builder: (_) => _HowDialog(services));

  @override
  Widget build(BuildContext context) => CitusDialog(
    title: const Text('How is this found?'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Citusmail looks at receipts, invoices, bills and renewal emails from '
          'the last two years, on this device. A company is listed once it has '
          'charged you, and when its mail speaks of a subscription, membership, '
          'renewal or billing period, or it charged you at a regular interval at '
          'least three times. A free trial shows once it charges; one-off '
          'orders and account statements are left out.\n\n'
          'Prices, how often you pay and the next charge are read from those '
          'emails, so they are estimates: check the receipt when it matters. '
          'Nothing is sent anywhere. If something listed is not a subscription, '
          'open it and choose "Not a subscription".\n\n'
          'Coming up lists bills that say when they are due (until a payment '
          'to the same company arrives), free trials that say when they end, '
          'and yearly subscriptions renewing within a week. Choose "Done" or '
          '"Not needed" to remove one.',
        ),
        const SizedBox(height: 12),
        // Its own switch, here where it fills the page.
        AutoReadSwitch(services: services),
      ],
    ),
    actions: [
      CitusButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('OK'),
      ),
    ],
  );
}
