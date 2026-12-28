// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_setup/mail_setup.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import '../../../core/state/load_state.dart';
import '../../../core/state/validation.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/motion/undo_snack_bar.dart';
import '../../../core/widgets/page_scaffold.dart';
import '../../../core/widgets/skeleton_rows.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../../services/app_services.dart';

/// Settings > Out-of-office reply: an automatic answer the mail server
/// sends while the user is away, per account.
final class VacationPage extends StatefulWidget {
  const VacationPage({super.key, required this.services});

  final AppServices services;

  @override
  State<VacationPage> createState() => _VacationPageState();
}

final class _VacationPageState extends State<VacationPage> {
  late final List<Account> _accounts = widget.services.store.accounts.all();
  late Account _account = _accounts.first;
  LoadState<VacationState> _state = const Loading();

  final _subject = TextEditingController();
  final _message = TextEditingController();
  bool _on = false;
  DateTime? _start;
  DateTime? _end;

  /// Errors show once the user tried to save.
  bool _tried = false;
  bool _saving = false;

  // The form as loaded or last saved; null without a form.
  (String, String, bool, DateTime?, DateTime?)? _saved;

  (String, String, bool, DateTime?, DateTime?) get _typed =>
      (_subject.text, _message.text, _on, _start, _end);

  bool get _changed => _saved != null && _typed != _saved;

  static const _subjectRule = TextInput(empty: 'Write a subject.');
  static const _messageRule = TextInput(
    empty: 'Write the reply.',
    maxLength: 4000,
    multiline: true,
    keepIndent: true,
  );

  bool get _gmail =>
      KnownProvider.forImapHost(_account.imap.host) == KnownProvider.gmail;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _subject.dispose();
    _message.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final account = _account;
    setState(() {
      _state = const Loading();
      _saved = null;
    });
    // Gmail has no ManageSieve: nothing to ask.
    if (_gmail) return;
    final next = await _read(account);
    // The user may have picked another account meanwhile.
    if (!mounted || account != _account) return;
    final reply = next.valueOrNull?.reply;
    setState(() {
      _state = next;
      _tried = false;
      _subject.text = reply?.subject ?? 'Out of office';
      _message.text = reply?.message ?? '';
      _on = reply?.on ?? false;
      _start = reply?.start;
      _end = reply?.end;
      if (next.valueOrNull?.support == VacationSupport.available) {
        _saved = _typed;
      }
    });
  }

  Future<LoadState<VacationState>> _read(Account account) async {
    try {
      return Loaded(await widget.services.vacation.read(account));
    } on MailException catch (e) {
      return LoadFailed(
        'Couldn\'t reach the server of ${account.email}.',
        error: e,
      );
    }
  }

  Future<void> _pickAccount(Account account) async {
    if (account == _account) return;
    if (_changed && !await confirmDiscardChanges(context)) return;
    if (!mounted) return;
    _account = account;
    await _load();
  }

  Validated<String> get _checkedSubject => _subjectRule(_subject.text);
  Validated<String> get _checkedMessage => _messageRule(_message.text);

  String? get _datesProblem => switch ((_start, _end)) {
    (final s?, final e?) when e.isBefore(s) =>
      'The last day is before the first day.',
    _ => null,
  };

  Future<void> _save(bool dates) async {
    setState(() => _tried = true);
    final (subject, message) = (
      _checkedSubject.valueOrNull,
      _checkedMessage.valueOrNull,
    );
    if (subject == null || message == null || _datesProblem != null) return;
    final reply = VacationReply(
      on: _on,
      subject: subject,
      message: message,
      start: dates ? _start : null,
      end: dates ? _end : null,
    );
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    final sent = _typed;
    final done = switch ((reply.on, _saved?.$3)) {
      (true, _) => 'saved',
      (false, true) => 'off',
      (false, _) => 'saved, but not turned on',
    };
    // The notice may show after leaving, so it says what it is about.
    final whose = _accounts.length > 1 ? ' for ${_account.email}' : '';
    var saved = false;
    String notice;
    try {
      await widget.services.vacation.write(
        _account,
        reply,
        zone: DateTime.now().timeZoneOffset,
      );
      saved = true;
      notice = 'Out-of-office reply$whose $done.';
    } on MailProtocolException {
      notice = 'Your mail server refused the out-of-office reply$whose.';
    } on MailException {
      // A lost connection doesn't tell whether the server stored it.
      notice =
          'Couldn\'t confirm that the out-of-office reply$whose was saved. '
          'Check the connection and try again.';
    }
    messenger.showNotice(notice);
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (saved) _saved = sent;
    });
  }

  Future<void> _pickDate({required bool first}) async {
    final today = DateUtils.dateOnly(DateTime.now());
    final current = first ? _start : _end;
    final earliest = current != null && current.isBefore(today)
        ? current
        : today;
    final picked = await showDatePicker(
      context: context,
      initialDate: current ?? (first ? today : _start ?? today),
      firstDate: earliest,
      lastDate: DateTime(today.year + 2, today.month, today.day),
      helpText: first ? 'First day away' : 'Last day away',
    );
    if (picked == null || !mounted) return;
    setState(() => first ? _start = picked : _end = picked);
  }

  @override
  Widget build(BuildContext context) => DiscardChangesScope(
    // Discard couldn't stop a running save; its notice tells how it ends.
    changed: _changed && !_saving,
    child: PageScaffold(
      title: 'Out-of-office reply',
      boundBody: true,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_accounts.length > 1)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: CitusSelect<Account>(
                  label: 'Account',
                  value: _account,
                  options: [
                    for (final a in _accounts) CitusSelectOption(a, a.email),
                  ],
                  onChanged: _saving ? null : _pickAccount,
                ),
              ),
            ),
          Expanded(child: _body()),
        ],
      ),
    ),
  );

  Widget _body() {
    if (_gmail) {
      return const EmptyState(
        icon: AppIcons.outOfOffice,
        text: 'Set it in Gmail',
        hint:
            'Gmail does not let other apps set its out-of-office reply. '
            'Turn on "Vacation responder" in Gmail\'s settings on the web.',
      );
    }
    return switch (_state) {
      Loading() => const SkeletonRows(
        count: 4,
        avatar: false,
        label: 'Loading the out-of-office reply…',
      ),
      LoadFailed(:final reason) => EmptyState(
        icon: AppIcons.offline,
        text: reason,
        hint: 'Check the connection, then try again.',
        action: 'Try again',
        onAction: _load,
      ),
      Loaded(:final value) => switch (value.support) {
        VacationSupport.notSupported => const EmptyState(
          icon: AppIcons.outOfOffice,
          text: 'Not supported by this server',
          hint:
              'This mail server does not let apps manage its rules '
              '(ManageSieve). Your provider may offer an out-of-office '
              'reply on its website.',
        ),
        VacationSupport.noVacation => const EmptyState(
          icon: AppIcons.outOfOffice,
          text: 'Not supported by this server',
          hint:
              'This mail server has rules, but no out-of-office reply. '
              'Your provider may offer one on its website.',
        ),
        VacationSupport.available => _form(value.dates),
      },
    };
  }

  Widget _form(bool dates) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return ListView(
      padding: const EdgeInsets.all(CitusSpace.l),
      children: [
        SwitchListTile(
          key: const ValueKey('vacation-on'),
          contentPadding: EdgeInsets.zero,
          value: _on,
          onChanged: _saving ? null : (on) => setState(() => _on = on),
          title: const Text('Send an automatic reply'),
          subtitle: Text(switch ((_on, _state.valueOrNull?.reply)) {
            (true, _) => 'Each sender gets it at most once a day.',
            (false, null) => 'Off. Senders get no reply.',
            (false, _) => 'Off. The text is kept for next time.',
          }),
        ),
        const SizedBox(height: CitusSpace.m),
        CitusInput(
          fieldKey: const ValueKey('vacation-subject'),
          controller: _subject,
          label: 'Subject',
          enabled: !_saving,
          error: _tried ? _checkedSubject.reason : null,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: CitusSpace.m),
        CitusInput(
          fieldKey: const ValueKey('vacation-message'),
          controller: _message,
          label: 'Message',
          hint: 'I am away until Monday and will answer when I am back.',
          enabled: !_saving,
          keyboardType: TextInputType.multiline,
          minLines: 4,
          maxLines: 12,
          error: _tried ? _checkedMessage.reason : null,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: CitusSpace.l),
        if (dates) ...[
          Text('Dates (optional)', style: theme.textTheme.titleSmall),
          const SizedBox(height: CitusSpace.s),
          _dateRow(first: true),
          const SizedBox(height: CitusSpace.s),
          _dateRow(first: false),
          if (_datesProblem case final problem?)
            Padding(
              padding: const EdgeInsets.only(top: CitusSpace.xs),
              child: Text(
                problem,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
        ] else
          Text(
            'This server sends the reply until you turn it off: it cannot '
            'limit it to dates.',
            style: TextStyle(color: muted),
          ),
        const SizedBox(height: CitusSpace.xl),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: CitusButton(
            key: const ValueKey('vacation-save'),
            loading: _saving,
            onPressed: _saving ? null : () => _save(dates),
            child: const Text('Save reply'),
          ),
        ),
      ],
    );
  }

  Widget _dateRow({required bool first}) {
    final day = first ? _start : _end;
    final name = first ? 'First day' : 'Last day';
    final unset = first ? 'From now' : 'Until I turn it off';
    final shown = day == null
        ? unset
        : MaterialLocalizations.of(context).formatMediumDate(day);
    return Row(
      children: [
        CitusButton(
          key: ValueKey(first ? 'vacation-start' : 'vacation-end'),
          variant: CitusButtonVariant.outline,
          icon: AppIcons.calendar,
          onPressed: _saving ? null : () => _pickDate(first: first),
          child: Text('$name: $shown'),
        ),
        if (day != null)
          IconButton(
            tooltip: 'Clear the ${name.toLowerCase()}',
            icon: const Icon(AppIcons.close),
            onPressed: _saving
                ? null
                : () => setState(() => first ? _start = null : _end = null),
          ),
      ],
    );
  }
}
