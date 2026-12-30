// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_trust/mail_trust.dart';

import '../../../app/app.dart' show appName;
import '../../../core/text/mail_text.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../inbox/state/mail_controller.dart';
import '../../settings/ui/image_senders_page.dart';
import 'trust_banner.dart';

// Who the message is from, and what the app kept from the sender.
// Folds once the message has been read, never hiding a warning.
final class ProvenancePanel extends StatefulWidget {
  const ProvenancePanel({
    super.key,
    required this.controller,
    required this.message,
    this.reader,
  });

  final MailController controller;
  final StoredMessage message;

  // Null until the message is read and checked: only the address shows.
  final ReaderReady? reader;

  @override
  State<ProvenancePanel> createState() => _ProvenancePanelState();
}

final class _ProvenancePanelState extends State<ProvenancePanel> {
  bool _unfolded = false;

  TrustFinding? get _failure => widget.reader?.trust.findings
      .where((f) => f.kind == FindingKind.failedVerification)
      .firstOrNull;

  bool get _verified =>
      _failure == null && (widget.reader?.senderVerified ?? false);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final reader = widget.reader;
    final body = reader?.view.body;
    final trackers = body?.trackers ?? 0;
    final images = body?.remoteImages ?? 0;
    final links = body == null ? 0 : MessagePrivacy.trackingLinksIn(body);
    final held = reader != null && images > 0 && !reader.imagesShown;
    final canLoad = held && reader.imagesAllowed;
    final scam = held && !reader.imagesAllowed;
    // Not on the user's own mail that asked for one (a receipt line).
    final receipt =
        reader != null &&
        reader.view.message.headers.contains('disposition-notification-to') &&
        widget.controller.receiptsFor(reader.message) == null;

    final trackersTitle = trackers == 1
        ? '1 tracker blocked'
        : '$trackers trackers blocked';
    final imagesTitle = images == 1
        ? '1 image held back'
        : '$images images held back';
    final linksTitle = links == 1
        ? '1 link carries tracking tags'
        : '$links links carry tracking tags';
    final summary = [
      if (trackers > 0) trackersTitle,
      // A possible scam keeps its images line in full instead.
      if (canLoad) imagesTitle,
      if (links > 0) linksTitle,
      if (receipt) 'Read receipt not sent',
    ].join(' · ');
    final foldable = (reader?.readBefore ?? false) && summary.isNotEmpty;
    final folded = foldable && !_unfolded;
    // No shield beside a warning banner.
    final shield = _verified && reader!.trust.level == TrustLevel.ok;
    // Kept while the facts are folded, so the text doesn't shift.
    final iconColumn = shield || held || summary.isNotEmpty;

    final imagesFact = _Fact(
      icon: AppIcons.imagesBlocked,
      title: imagesTitle,
      details: [
        if (canLoad)
          'Loading them shows the sender your IP address and that you '
              'opened this.'
        else
          'Images are hidden because this message may be a scam.',
      ],
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      decoration: BoxDecoration(
        color: colors.primaryContainer,
        borderRadius: BorderRadius.circular(CitusTokens.radiusCard),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _from(context, shield: shield, iconColumn: iconColumn),
          if (foldable)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: MergeSemantics(
                child: Semantics(
                  expanded: !folded,
                  child: _onContainer(
                    context,
                    CitusButton(
                      variant: CitusButtonVariant.link,
                      flush: true,
                      icon: folded ? AppIcons.expand : AppIcons.collapse,
                      onPressed: () => setState(() => _unfolded = !_unfolded),
                      child: Text(summary),
                    ),
                  ),
                ),
              ),
            ),
          if (folded) ...[
            if (scam) imagesFact,
            if (canLoad) _indented(_links(context, [_loadImages(reader)])),
          ] else ...[
            if (trackers > 0)
              _Fact(
                icon: AppIcons.trackers,
                title: trackersTitle,
                details: [
                  if (body!.trackerHosts.isNotEmpty) _hosts(body.trackerHosts),
                ],
              ),
            if (held) imagesFact,
            if (canLoad || (images > 0 && (reader?.imagesShown ?? false)))
              _indented(
                _links(context, [
                  if (canLoad) ...[
                    _loadImages(reader),
                    if (_verified)
                      _link(
                        'Always from this sender',
                        () =>
                            widget.controller.showImages(reader, always: true),
                      ),
                  ],
                  // The senders whose images load, where images are.
                  _link(
                    'Image settings',
                    () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => ImageSendersPage(
                          services: widget.controller.services,
                        ),
                      ),
                    ),
                  ),
                ]),
                iconColumn: iconColumn,
              ),
            if (links > 0)
              _Fact(
                icon: AppIcons.trackingLinks,
                title: linksTitle,
                details: const ['The tags come off when you open a link.'],
              ),
            if (receipt)
              const _Fact(
                icon: AppIcons.receipt,
                title: 'The sender asked to be told when you read this.',
                details: ['$appName didn\'t tell them.'],
              ),
          ],
        ],
      ),
    );
  }

  // The address, and what the mail server's check says about it.
  Widget _from(
    BuildContext context, {
    required bool shield,
    required bool iconColumn,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final muted = TextStyle(color: colors.onSurfaceVariant);
    final from = widget.message.from;
    final failed = _failure;
    final verified = _verified;
    // Named as the finding names it.
    final domain =
        (from == null ? null : Domains.normalize(from.domain)) ??
        'the address it shows';
    return _Row(
      icon: shield ? AppIcons.privacy : null,
      iconColumn: iconColumn,
      children: [
        Text('From', style: theme.textTheme.bodyMedium?.merge(muted)),
        if (from == null)
          Text(
            MailText.sender(widget.message),
            style: theme.textTheme.bodyLarge,
          )
        else
          _address(context, from.address, from.domain),
        if (failed != null)
          _failed(
            context,
            failed.level,
            'Your mail server couldn\'t confirm this came from $domain',
          )
        else if (widget.reader case final reader? when !reader.ownMail)
          Text(
            verified
                ? 'Verified by your mail server'
                : 'Not verified. No check from your mail server confirms '
                      '$domain',
            style: theme.textTheme.bodyLarge?.copyWith(
              color: verified ? colors.onSurface : colors.onSurfaceVariant,
            ),
          ),
      ],
    );
  }

  // The registrable domain in bold, the rest muted.
  static Widget _address(BuildContext context, String address, String domain) {
    final theme = Theme.of(context);
    final registrable = Domains.registrable(domain);
    var split = address.length;
    if (registrable != null) {
      // By label count, as international domains are decoded.
      final labels = domain.replaceFirst(RegExp(r'\.$'), '').split('.');
      final count = registrable.split('.').length;
      final tail = labels.sublist(labels.length - count).join('.');
      final at = address.lastIndexOf(tail);
      if (at >= 0) split = at;
    }
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: address.substring(0, split),
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
          ),
          if (split < address.length)
            TextSpan(
              text: address.substring(split),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
        ],
      ),
      style: theme.textTheme.bodyLarge,
    );
  }

  static Widget _failed(BuildContext context, TrustLevel level, String text) {
    final style = TrustStyle.of(context, level);
    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: style.background,
        borderRadius: BorderRadius.circular(CitusTokens.radiusControl),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(AppIcons.warning, size: 20, color: style.foreground),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: TextStyle(color: style.foreground)),
          ),
        ],
      ),
    );
  }

  // Links take the container's text colour: lagoon is too faint on it.
  static Widget _onContainer(BuildContext context, Widget child) {
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        colorScheme: theme.colorScheme.copyWith(
          primary: theme.colorScheme.onPrimaryContainer,
        ),
      ),
      child: child,
    );
  }

  static Widget _links(BuildContext context, List<Widget> children) =>
      _onContainer(context, Wrap(spacing: 24, children: children));

  // Lined up with the facts' text.
  static Widget _indented(Widget child, {bool iconColumn = true}) => Padding(
    padding: EdgeInsetsDirectional.only(start: iconColumn ? 32 : 0, bottom: 8),
    child: child,
  );

  static Widget _link(String label, VoidCallback onPressed) => CitusButton(
    variant: CitusButtonVariant.link,
    flush: true,
    onPressed: onPressed,
    child: Text(
      label,
      style: const TextStyle(decoration: TextDecoration.underline),
    ),
  );

  Widget _loadImages(ReaderReady reader) =>
      _link('Load images', () => widget.controller.showImages(reader));

  static String _hosts(Set<String> hosts) {
    final list = hosts.take(2).toList();
    return list.length < hosts.length
        ? '${list.join(', ')} and others'
        : list.join(' and ');
  }
}

// Lines of text, beside an icon column unless no row has an icon.
final class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.children,
    this.iconColumn = true,
  });

  final IconData? icon;
  final bool iconColumn;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (iconColumn) ...[
          SizedBox(
            width: 20,
            child: icon == null
                ? null
                : Icon(
                    icon,
                    size: 20,
                    color: Theme.of(context).colorScheme.primary,
                  ),
          ),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: children,
          ),
        ),
      ],
    ),
  );
}

// A bold fact with muted detail.
final class _Fact extends StatelessWidget {
  const _Fact({required this.icon, required this.title, required this.details});

  final IconData icon;
  final String title;
  final List<String> details;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _Row(
      icon: icon,
      children: [
        Text(
          title,
          style: theme.textTheme.bodyLarge?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        for (final detail in details)
          Text(
            detail,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }
}
