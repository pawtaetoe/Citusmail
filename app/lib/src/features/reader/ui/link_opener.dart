// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mail_lookup/mail_lookup.dart';
import 'package:mail_trust/mail_trust.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/widgets/motion/motion.dart';
import '../../../core/widgets/ui/ui.dart';
import 'trust_banner.dart';
import 'virus_total_check.dart';

/// Opens links from mail only after showing where they really go: the
/// text of a link can say one thing and point somewhere else.
abstract final class LinkOpener {
  /// Opens [link] after confirmation; `mailto:` links go to [onMailto]
  /// (the compose window).
  ///
  /// [trust] is the message's check report. A link it flags, or any link
  /// in a message that looks like a scam, gets a warning, and "Don't open"
  /// becomes the main button. The link itself is always checked here too
  /// (lookalike and imitating hosts, hidden destinations), so a link that
  /// came from a message's data rather than its text, such as a tracking
  /// or booking page, gets the same warning as it would in the reader.
  ///
  /// [safety] is given only while Google Safe Browsing is on: with no
  /// verdict from it, the dialog says the link wasn't checked.
  ///
  /// [offline]: no account can connect. The checks on the device still
  /// run; Google Safe Browsing's confirmation and VirusTotal need a
  /// connection, and the dialog says so rather than waiting for them.
  static Future<void> open(
    BuildContext context,
    Uri link, {
    required void Function(Uri mailto) onMailto,
    TrustReport? trust,
    Future<SafeBrowsingVerdict?> Function(Uri link)? safety,
    Future<VirusTotalReport> Function(Uri link)? virusTotal,
    bool offline = false,
  }) async {
    if (link.scheme == 'mailto') return onMailto(link);
    final reasons = <String>[];
    var level = TrustLevel.ok;
    for (final verdict in [trust?.link(link), TrustChecker.checkLink(link)]) {
      if (verdict == null) continue;
      level = level.max(verdict.level);
      for (final reason in verdict.reasons) {
        if (!reasons.contains(reason)) reasons.add(reason);
      }
    }
    // Google Safe Browsing, when the user turned it on: checked on the
    // device, so this is quick unless a match must be confirmed (which
    // needs a connection: offline, it isn't tried).
    String? notChecked;
    if (safety != null && offline) {
      notChecked =
          'You\'re offline, so Google Safe Browsing can\'t check this link. '
          'It needs a connection.';
    } else if (safety != null) {
      final verdict = await safety(link);
      if (!context.mounted) return;
      if (verdict == null) {
        notChecked = 'Google Safe Browsing couldn\'t check this link.';
      } else if (verdict.threat case final threat?) {
        level = TrustLevel.danger;
        reasons.add(threatReason(threat));
      }
    }
    if (trust?.level == TrustLevel.danger) {
      level = TrustLevel.danger;
      reasons.add('This message may be a scam.');
    }
    if (hasUnusualHost(link) && reasons.isEmpty) {
      level = level.max(TrustLevel.caution);
      reasons.add(
        'The address uses unusual characters that can imitate a familiar '
        'site. Check it carefully.',
      );
    }
    if (link.scheme == 'http') reasons.add('This link is not encrypted.');
    final risky = level != TrustLevel.ok;
    // Opened without the parameters that only report the click.
    final (link: cleaned, :removed) = LinkCleaner.clean(link);

    final open = await showDialog<bool>(
      context: context,
      builder: (context) => CitusDialog(
        title: Text(risky ? 'Open this link anyway?' : 'Open this link?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _host(link),
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            SelectableText(
              cleaned.toString(),
              maxLines: 6,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (removed.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'Tracking removed from the link: ${removed.take(4).join(', ')}'
                '${removed.length > 4 ? ' and ${removed.length - 4} more' : ''}.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (reasons.isNotEmpty) ...[
              const SizedBox(height: 12),
              if (risky)
                TrustReasons(level: level, reasons: reasons)
              else
                for (final reason in reasons) Text(reason),
            ],
            if (notChecked != null) ...[
              const SizedBox(height: 12),
              Text(notChecked),
            ],
            // Only for a link the checks flagged, and only when asked.
            if (risky && virusTotal != null) ...[
              const SizedBox(height: 8),
              VirusTotalCheck(
                what: 'link',
                lookup: () => virusTotal(cleaned),
                offline: offline,
              ),
            ],
          ],
        ),
        // The safe choice is the prominent one when something is wrong.
        actions: risky
            ? [
                CitusButton(
                  variant: CitusButtonVariant.outline,
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Open anyway'),
                ),
                CitusButton(
                  onPressed: () => Navigator.pop(context, false),
                  autofocus: true,
                  child: const Text('Don\'t open'),
                ),
              ]
            : [
                CitusButton(
                  variant: CitusButtonVariant.outline,
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Cancel'),
                ),
                CitusButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Open in browser'),
                ),
              ],
      ),
    );
    if (open != true || !context.mounted) return;
    await launch(context, cleaned);
  }

  /// What a Safe Browsing match says about a site.
  static String threatReason(ThreatType threat) => switch (threat) {
    ThreatType.socialEngineering =>
      'Google Safe Browsing lists this site as deceptive (phishing).',
    ThreatType.malware =>
      'Google Safe Browsing lists this site as spreading malware.',
    ThreatType.unwantedSoftware =>
      'Google Safe Browsing lists this site for unwanted software.',
  };

  /// Opens [link] in the browser without asking (the caller already
  /// showed where it goes). Returns whether a browser took it.
  static Future<bool> launch(BuildContext context, Uri link) async {
    final messenger = ScaffoldMessenger.of(context);
    var launched = false;
    try {
      launched = await launchUrl(link, mode: LaunchMode.externalApplication);
    } on PlatformException {
      // Some platforms throw when nothing takes the link.
    }
    if (!launched) {
      messenger.showNotice('No app could open this link.');
    }
    return launched;
  }

  /// Whether the host has letters outside plain ASCII, written out or as
  /// punycode (`xn--`). Dart's [Uri] percent-encodes a non-ASCII host, so
  /// the host is decoded before looking.
  static bool hasUnusualHost(Uri link) {
    final host = _decodedHost(link);
    return host.runes.any((r) => r > 0x7E) ||
        host.toLowerCase().split('.').any((l) => l.startsWith('xn--'));
  }

  static String _decodedHost(Uri link) {
    try {
      return Uri.decodeComponent(link.host);
    } on Object {
      return link.host;
    }
  }

  /// The host as people read it: international names decoded, so a
  /// lookalike shows its true letters next to the punycode.
  static String _host(Uri link) {
    final host = _decodedHost(link);
    final readable = Domains.normalize(host);
    if (readable == null || readable == host) return host;
    return '$readable ($host)';
  }
}
