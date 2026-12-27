// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_lookup/mail_lookup.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_trust/mail_trust.dart';
import 'package:mail_unsubscribe/mail_unsubscribe.dart';

import '../../../app/app.dart' show appName;
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/motion/motion.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../inbox/state/mail_controller.dart';
import '../../reader/ui/link_opener.dart';
import '../../reader/ui/trust_banner.dart';
import 'block_dialog.dart';

/// Asks before unsubscribing, says exactly what will happen, and offers
/// the next method if one fails.
final class UnsubscribeDialog extends StatefulWidget {
  const UnsubscribeDialog({
    super.key,
    required this.controller,
    required this.reader,
  });

  final MailController controller;
  final ReaderReady reader;

  static Future<void> show(
    BuildContext context,
    MailController controller,
    ReaderReady reader,
  ) => showDialog<void>(
    context: context,
    builder: (_) => UnsubscribeDialog(controller: controller, reader: reader),
  );

  @override
  State<UnsubscribeDialog> createState() => _UnsubscribeDialogState();
}

final class _UnsubscribeDialogState extends State<UnsubscribeDialog> {
  late UnsubscribeMethod _method = widget.reader.unsubscribe.preferred!;
  late final int _inInbox = widget.controller.sameList(widget.reader).length;
  bool _archive = false;
  bool _busy = false;

  /// Why the last attempt failed.
  String? _problem;

  /// Safe Browsing's check of the page [_method] opens, started when the
  /// page is offered. Null: no page, or the checks are off.
  Future<SafeBrowsingVerdict?>? _pageCheck;

  /// The page's check gave no answer, and the dialog says so.
  bool _notChecked = false;
  static const _notCheckedText =
      'Google Safe Browsing couldn\'t check this page.';

  /// The sender's email text can run past the window.
  final _scroll = ScrollController();

  UnsubscribePlan get _plan => widget.reader.unsubscribe;
  String get _name => _plan.listName;

  @override
  void initState() {
    super.initState();
    _startPageCheck();
  }

  void _startPageCheck() {
    _notChecked = false;
    _pageCheck = switch (_method) {
      WebPageMethod(:final url)
          when widget.controller.services.linkSafety.enabled =>
        _checkPage(url),
      _ => null,
    };
  }

  Future<SafeBrowsingVerdict?> _checkPage(Uri url) async {
    final verdict = await widget.controller.services.linkSafety.check(url);
    if (verdict == null && mounted) setState(() => _notChecked = true);
    return verdict;
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return CitusDialog(
      title: Text('Unsubscribe from $_name?'),
      width: 440,
      scrollController: _scroll,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_problem case final problem?) ...[
            TrustReasons(level: TrustLevel.caution, reasons: [problem]),
            const SizedBox(height: 12),
          ],
          if (_plan.warnings.isNotEmpty) ...[
            TrustReasons(level: TrustLevel.caution, reasons: _plan.warnings),
            const SizedBox(height: 12),
          ],
          Text(_explanation(), style: text.bodyMedium),
          if (_notChecked) ...[
            const SizedBox(height: 8),
            Text(_notCheckedText, style: text.bodyMedium),
          ],
          if (widget.reader.trust.level == TrustLevel.caution &&
              _plan.warnings.isEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'This sender couldn\'t be fully checked. Unsubscribing tells '
              'them your address is read; if you never signed up, deleting '
              'the message is safer.',
              style: text.bodySmall,
            ),
          ],
          if (_inInbox > 0) ...[
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _archive,
              onChanged: _busy
                  ? null
                  : (v) => setState(() => _archive = v ?? false),
              title: Text(
                _inInbox == 1
                    ? 'Also archive this message'
                    : 'Also archive the $_inInbox messages from this list in your inbox',
              ),
            ),
          ],
          if (_busy) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
          ],
        ],
      ),
      actions: [
        CitusButton(
          variant: CitusButtonVariant.outline,
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        CitusButton(
          onPressed: _busy ? null : _go,
          child: Text(switch (_method) {
            WebPageMethod() => 'Open page',
            EmailMethod() => 'Send email',
            OneClickMethod() => 'Unsubscribe',
          }),
        ),
      ],
    );
  }

  String _explanation() => switch (_method) {
    OneClickMethod(:final url) =>
      '$appName asks ${url.host} to stop sending you this list. Nothing else '
          'about you is sent.',
    EmailMethod(:final request) =>
      '$appName sends an unsubscribe email from your address to '
          '${request.address}. A copy goes to your Sent folder.'
          '${_emailText(request)}',
    WebPageMethod(:final url) =>
      'This list unsubscribes on its website, ${url.host}. The page opens '
          'in your browser; finish there.\n\n${url.toString()}',
  };

  /// The sender wrote the email: shown when it says more than "unsubscribe".
  static String _emailText(MailtoRequest request) {
    final subject = request.sentSubject, body = request.sentBody;
    if (subject == 'unsubscribe' && body == 'unsubscribe') return '';
    return '\n\nSubject: $subject\nMessage:\n$body';
  }

  /// Opens an unsubscribe page unless Safe Browsing lists it, waiting for
  /// a check still running. Returns whether a browser took it.
  Future<bool> _openPage(Uri url) async {
    if (_pageCheck case final check?) {
      final told = _notChecked;
      final verdict = await check;
      if (!mounted) return false;
      if (verdict?.threat case final threat?) {
        setState(
          () => _problem =
              '${LinkOpener.threatReason(threat)} The page wasn\'t opened.',
        );
        return false;
      }
      // Tapped before the answer: the dialog closes before it can say so.
      if (verdict == null && !told) {
        ScaffoldMessenger.of(context).showNotice(_notCheckedText);
      }
    }
    return LinkOpener.launch(context, url);
  }

  Future<void> _go() async {
    final method = _method;
    setState(() {
      _busy = true;
      _problem = null;
    });
    if (method is WebPageMethod && !await _openPage(method.url)) {
      if (mounted) setState(() => _busy = false);
      return;
    }
    if (!mounted) return;
    final problem = await widget.controller.unsubscribe(
      widget.reader,
      method,
      archiveList: _archive,
    );
    if (!mounted) return;
    if (problem == null) {
      Navigator.pop(context);
      return;
    }
    // Offer the next way, if there is one.
    final next = _plan.after(method).firstOrNull;
    setState(() {
      _busy = false;
      _problem = next == null ? problem : '$problem ${_fallbackHint(next)}';
      if (next != null) {
        _method = next;
        _startPageCheck();
      }
    });
  }

  static String _fallbackHint(UnsubscribeMethod next) => switch (next) {
    EmailMethod() => 'You can send an unsubscribe email instead.',
    WebPageMethod() => 'You can use their unsubscribe page instead.',
    OneClickMethod() => '',
  };
}

/// "Unsubscribe", or what happened before, under the sender.
final class UnsubscribeStatus extends StatelessWidget {
  const UnsubscribeStatus({
    super.key,
    required this.controller,
    required this.reader,
  });

  final MailController controller;
  final ReaderReady reader;

  /// Lists must stop within two days (what large providers require of
  /// bulk senders); later mail means the unsubscribe was ignored.
  static const grace = Duration(days: 2);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final record = reader.unsubscribed;
    if (record != null) {
      final ignored = reader.message.receivedAt.isAfter(record.at.add(grace));
      final when = MaterialLocalizations.of(context)
          .formatMediumDate(record.at.toLocal());
      final said = switch (record.kind) {
        UnsubscribeKind.webPage => 'You opened the unsubscribe page on $when.',
        _ => 'You unsubscribed on $when.',
      };
      if (!ignored) {
        return Text(
          said,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        );
      }
      final hint = record.kind == UnsubscribeKind.webPage
          ? ' The page may need another step.'
          : '';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TrustReasons(
            level: TrustLevel.caution,
            reasons: [
              '$said ${reader.unsubscribe.listName} is still sending.$hint',
            ],
          ),
          if (controller.blockFor(reader.message) == null &&
              controller.canBlock(reader.message))
            CitusButton(
              variant: CitusButtonVariant.link,
              icon: AppIcons.block,
              onPressed: () =>
                  BlockDialog.show(context, controller, reader.message),
              child: const Text('Block sender'),
            ),
        ],
      );
    }
    // Asked for while offline: it goes once back online.
    if (controller.unsubscribeController.waitsForConnection(reader)) {
      return Text(
        'You\'ll be unsubscribed once you\'re back online.',
        key: const ValueKey('unsubscribe-queued'),
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      );
    }
    if (!reader.unsubscribe.available) {
      final reason = reader.unsubscribe.reason;
      if (reason == null) return const SizedBox.shrink();
      // Say why there is no Unsubscribe, instead of leaving it out.
      return Row(
        key: const ValueKey('unsubscribe-refused'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            AppIcons.unsubscribe,
            size: 16,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Unsubscribe isn\'t offered. $reason',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      );
    }
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: CitusButton(
        variant: CitusButtonVariant.link,
        size: CitusSize.sm,
        icon: AppIcons.unsubscribe,
        onPressed: () => UnsubscribeDialog.show(context, controller, reader),
        child: const Text('Unsubscribe'),
      ),
    );
  }
}
