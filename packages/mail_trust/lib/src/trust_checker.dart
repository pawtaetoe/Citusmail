// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_view/mail_view.dart';

import 'attachments.dart';
import 'authentication_results.dart';
import 'brands.dart';
import 'content_signals.dart';
import 'domains.dart';
import 'link_wrappers.dart';
import 'links.dart';
import 'trust_report.dart';

/// What the checker knows besides the message itself.
final class TrustContext {
  const TrustContext({this.trustedAuthServId, this.ownDomains = const {}});

  /// The user's own server's name in `Authentication-Results` (see
  /// [AuthServIds.learn]); null until it is known, and then sender
  /// verification is skipped.
  final String? trustedAuthServId;

  /// Registrable domains of the user's own addresses, to spot lookalikes
  /// such as `foqlane.cc` for `foglane.cc`.
  final Set<String> ownDomains;
}

/// Checks a message for the signs of phishing, on the device. Never
/// touches the network and never moves mail: it only reports.
final class TrustChecker {
  const TrustChecker();

  /// Checks [view]. [fileNames]: the names of files the message has that
  /// are not in [view] (only its text was downloaded, its files listed
  /// from the server's structure), checked like its attachments.
  TrustReport check(
    MessageView view, [
    TrustContext context = const TrustContext(),
    List<String> fileNames = const [],
  ]) {
    final check = _Check(view, context, fileNames)
      ..sender()
      ..displayName()
      ..links()
      ..content()
      ..attachments();
    return check.report();
  }

  /// The same checks as for links in a message, for an address the
  /// message gives elsewhere (such as its `List-Unsubscribe` header):
  /// hidden destinations, numeric addresses, other alphabets and
  /// imitated brands. Null when nothing is wrong (or it isn't a web link).
  static LinkVerdict? checkLink(Uri link) => _Check._checkLink(link, null);
}

/// One run of the checks over one message.
final class _Check {
  _Check(this.view, this.context, [this.fileNames = const []])
    : from = view.message.from.firstOrNull,
      fromDomain = _domainOf(view.message.from.firstOrNull),
      fromRegistrable = view.message.from.firstOrNull == null
          ? null
          : Domains.registrable(view.message.from.first.domain);

  final MessageView view;
  final TrustContext context;

  /// Files listed but not downloaded.
  final List<String> fileNames;
  final MailAddress? from;
  final String? fromDomain;
  final String? fromRegistrable;

  final _findings = <TrustFinding>[];
  final _links = <String, LinkVerdict>{};
  final _attachments = <String, AttachmentVerdict>{};
  var _verified = false;

  /// A government wrote it: its domain is the one the user's own server
  /// confirmed, not just any that passed.
  var _provenGovernment = false;
  final _dkimPasses = <AuthResult>[];

  /// Brands already reported as imitated, so one trick gives one finding.
  final _imitated = <Brand>{};

  static String? _domainOf(MailAddress? address) =>
      address == null ? null : Domains.normalize(address.domain);

  void _add(FindingKind kind, TrustLevel level, String message) =>
      _findings.add(TrustFinding(kind, level, message));

  // ------------------------------------------------------------- sender

  /// Verification by the user's server, and the look of the domain.
  void sender() {
    _verification();
    final domain = fromDomain;
    final registrable = fromRegistrable;
    if (domain == null || registrable == null) return;

    final deceptive = domain.split('.').where(Lookalikes.isDeceptive);
    final brand = Brands.imitatedBy(registrable);
    if (brand != null) _imitated.add(brand);
    if (deceptive.isNotEmpty) {
      _add(
        FindingKind.mixedScripts,
        TrustLevel.danger,
        'The sender\'s address uses letters from another alphabet to look like '
        '"${Lookalikes.skeleton(registrable)}"'
        '${brand == null ? '' : ' (${brand.name})'}.',
      );
    } else if (brand != null) {
      _add(
        FindingKind.lookalikeDomain,
        TrustLevel.danger,
        'The sender\'s address ($registrable) imitates ${brand.name}.',
      );
    }

    for (final own in context.ownDomains) {
      if (own != registrable &&
          Lookalikes.skeleton(own, digits: true) ==
              Lookalikes.skeleton(registrable, digits: true)) {
        _add(
          FindingKind.lookalikeDomain,
          TrustLevel.danger,
          'The sender\'s address ($registrable) looks like your own domain, $own.',
        );
      }
    }
  }

  void _verification() {
    final values = view.message.headers
        .all('authentication-results')
        .map((f) => f.value);
    final results = AuthServIds.trusted(values, context.trustedAuthServId);
    if (results.isEmpty) return;

    final registrable = fromRegistrable;
    AuthResult? dmarc, spf, arc;
    for (final r in results) {
      dmarc ??= r.dmarc;
      spf ??= r.spf;
      arc ??= r.arc;
      for (final dkim in r.dkim) {
        if (dkim.passed) _dkimPasses.add(dkim);
        final d = dkim.domain;
        if (dkim.passed &&
            registrable != null &&
            d != null &&
            Domains.registrable(d) == registrable) {
          _verified = true;
        }
      }
    }
    if (dmarc?.passed ?? false) _verified = true;
    _provenGovernment =
        registrable != null &&
        Domains.isGovernment(registrable) &&
        !(dmarc?.failed ?? false) &&
        // With several authors, the server may have checked another one.
        view.message.from.length == 1 &&
        view.message.headers.all('from').length == 1 &&
        [..._dkimPasses, if (dmarc?.passed ?? false) dmarc!].any(
          (r) =>
              r.domain != null && Domains.registrable(r.domain!) == registrable,
        );

    final shown = fromDomain ?? 'the address it shows';
    if (dmarc != null && dmarc.failed) {
      // Mailing lists that keep the author's address, and forwarding
      // (another mailbox passing mail on), break DMARC honestly; still
      // worth a warning, but not an alarm. Forwarding counts only when the
      // user's own server checked the forwarders' ARC chain (RFC 8617).
      final list = view.message.headers.contains('list-id');
      final forwarded = arc?.passed ?? false;
      _add(
        FindingKind.failedVerification,
        list || forwarded ? TrustLevel.caution : TrustLevel.danger,
        'Your mail server couldn\'t confirm this came from $shown. '
        '${list
            ? 'Mailing lists sometimes cause this.'
            : forwarded
            ? 'It was forwarded, which often causes this, and the forwarding servers\' checks passed.'
            : 'The sender may be forged.'}',
      );
    } else if (dmarc == null &&
        !_verified &&
        spf != null &&
        spf.failed &&
        registrable != null &&
        spf.domain != null &&
        Domains.registrable(spf.domain!) == registrable) {
      _add(
        FindingKind.failedVerification,
        TrustLevel.caution,
        'Your mail server couldn\'t confirm this came from $shown.',
      );
    }
  }

  // -------------------------------------------------------- display name

  void displayName() {
    final address = from;
    final registrable = fromRegistrable;
    if (address == null || registrable == null) return;
    // Only the start: matching a very long name takes seconds.
    final full = address.displayName;
    final name = full != null && full.length > _maxNameLength
        ? full.substring(0, _maxNameLength)
        : full;

    final claimed = Brands.claimedBy(name);
    if (claimed != null && !claimed.owns(registrable)) {
      if (_imitated.add(claimed)) {
        _add(
          FindingKind.impersonatedBrand,
          claimed.distinctive ? TrustLevel.danger : TrustLevel.caution,
          'The sender calls itself ${claimed.name}, but writes from '
          '$registrable, which ${claimed.name} doesn\'t use.',
        );
      }
    }

    // "service@paypal.com" <someone@elsewhere.example>
    final shown = _emailInName.firstMatch(name ?? '');
    if (shown != null) {
      final shownRegistrable = Domains.registrable(shown.group(1)!);
      if (shownRegistrable != null && shownRegistrable != registrable) {
        final owner = Brands.owner(shownRegistrable);
        _add(
          FindingKind.addressInName,
          owner != null ? TrustLevel.danger : TrustLevel.caution,
          'The name shows the address ${shown.group(0)}, but the mail came '
          'from ${address.address}.',
        );
      }
    }
  }

  static const _maxNameLength = 300;

  static final _emailInName = RegExp(
    '[^\\s<>"@()]+@([a-zA-Z0-9\\u00a1-\\uffff-]+(?:\\.[a-zA-Z0-9\\u00a1-\\uffff-]+)+)',
  );

  // --------------------------------------------------------------- links

  late final _shown = DocumentLinks.collect(view.body);

  void links() {
    if (_shown.truncated) {
      _add(
        FindingKind.uncheckedLinks,
        TrustLevel.caution,
        'It has too many links to check them all.',
      );
    }
    for (final shown in _shown.links) {
      final verdict = _checkLink(shown.link, shown.text);
      if (verdict == null) continue;
      final key = shown.link.toString();
      final previous = _links[key];
      _links[key] = previous == null
          ? verdict
          : LinkVerdict(
              shown.link,
              previous.level.max(verdict.level),
              // The first reason is quoted: the worse verdict's leads.
              verdict.level.index > previous.level.index
                  ? {...verdict.reasons, ...previous.reasons}.toList()
                  : {...previous.reasons, ...verdict.reasons}.toList(),
            );
    }
    final dangerous = _links.values.where((v) => v.level == TrustLevel.danger);
    if (dangerous.isNotEmpty) {
      _add(
        FindingKind.deceptiveLink,
        TrustLevel.danger,
        dangerous.first.reasons.first,
      );
    }
  }

  static LinkVerdict? _checkLink(Uri wrapped, String? shownText) {
    var level = TrustLevel.ok;
    final reasons = <String>[];
    void flag(TrustLevel l, String reason) {
      // The reason that raises the level goes first.
      final raises = l.index > level.index;
      level = level.max(l);
      if (!reasons.contains(reason)) {
        reasons.insert(raises ? 0 : reasons.length, reason);
      }
    }

    // Where it really goes, under any link protection the provider added.
    final destinations = LinkWrappers.unwrap(wrapped);
    if (destinations.length > _maxDestinations) {
      flag(
        TrustLevel.danger,
        'The link hides where it goes: it names too many addresses.',
      );
    }
    for (final link in destinations.take(_maxDestinations)) {
      _checkDestination(link, shownText, flag);
    }
    return reasons.isEmpty ? null : LinkVerdict(wrapped, level, reasons);
  }

  // Ordinary links name one, hostile ones could name thousands.
  static const _maxDestinations = 10;

  static void _checkDestination(
    Uri link,
    String? shownText,
    void Function(TrustLevel, String) flag,
  ) {
    if (link.scheme != 'http' && link.scheme != 'https') return;
    final host = _decoded(link.host);
    if (host.isEmpty) return;

    if (link.userInfo.isNotEmpty) {
      flag(
        TrustLevel.danger,
        'The link hides where it goes: it opens $host, not '
        '${_decoded(link.userInfo)}.',
      );
    }
    if (Domains.isIpAddress(host)) {
      flag(
        TrustLevel.caution,
        'The link goes to a numeric internet address, not a named site.',
      );
    }

    final normalized = Domains.normalize(host);
    final registrable = Domains.registrable(host);
    final imitated = registrable == null
        ? null
        : Brands.imitatedBy(registrable);
    if (normalized != null &&
        normalized.split('.').any(Lookalikes.isDeceptive)) {
      flag(
        TrustLevel.danger,
        'The link\'s address uses letters from another alphabet to look like '
        '"${Lookalikes.skeleton(normalized)}".',
      );
    } else if (imitated != null) {
      flag(
        TrustLevel.danger,
        'The link goes to $registrable, which imitates ${imitated.name}.',
      );
    }

    final text = shownText == null ? null : DocumentLinks.shownHost(shownText);
    final textRegistrable = text == null ? null : Domains.registrable(text);
    if (textRegistrable != null && textRegistrable != registrable) {
      final brand = Brands.owner(textRegistrable);
      final sameOwner =
          brand != null && registrable != null && brand.owns(registrable);
      if (!sameOwner) {
        flag(
          brand != null ? TrustLevel.danger : TrustLevel.caution,
          'The link shows $text but goes to ${registrable ?? host}.',
        );
      }
    }
  }

  /// Percent-decoded (Dart's Uri encodes non-ASCII hosts); as written if
  /// the encoding is broken.
  static String _decoded(String s) {
    try {
      return Uri.decodeComponent(s);
    } on ArgumentError {
      return s;
    } on FormatException {
      return s; // percent-encoded bytes that are not UTF-8
    }
  }

  // ------------------------------------------------------------- content

  /// What the message says and whom it was sent to. Scams from hijacked
  /// accounts pass every sender check, but give themselves away here: they
  /// claim to speak for the reader's own organisation or a big company,
  /// go to a hidden list of people, and collect details through a free
  /// form. A claim alone is worth a look (amber); a claim together with a
  /// hidden list or a form is typical of scams (red). A proven government
  /// may name anyone: agencies write about companies.
  void content() {
    final message = view.message;
    final sender = fromRegistrable;
    final shownSender = sender ?? 'an unknown address';

    // Free forms behind the links, flagged on the link too.
    ShownLink? form;
    String? formName;
    String? formHost;
    for (final shown in _shown.links) {
      // Behind link protection too.
      final destination = LinkWrappers.unwrap(shown.link)
          .take(_maxDestinations)
          .where((d) => ContentSignals.formService(d) != null)
          .firstOrNull;
      if (destination == null) continue;
      final service = ContentSignals.formService(destination)!;
      final reason =
          'This opens a $service form (${destination.host}), not an official '
          'site. Anyone can make one to collect details.';
      final key = shown.link.toString();
      final previous = _links[key];
      _links[key] = LinkVerdict(
        shown.link,
        (previous?.level ?? TrustLevel.ok).max(TrustLevel.caution),
        {...?previous?.reasons, reason}.toList(),
      );
      if (form == null) {
        form = shown;
        formName = service;
        formHost = destination.host;
      }
    }

    final hidden =
        ContentSignals.hidesRecipients(message) &&
        !message.headers.contains('list-id') &&
        !context.ownDomains.contains(sender); // the user's own Bcc mail
    final suspicious = hidden || form != null;
    final level = suspicious ? TrustLevel.danger : TrustLevel.caution;

    final recipientHosts = <String>{
      for (final a in [...message.to, ...message.cc, ...message.bcc])
        ?Domains.normalize(a.domain),
      ...context.ownDomains,
    };
    final organisation = ContentSignals.namedOrganisation(
      message.subject,
      recipientHosts,
    );
    if (organisation != null &&
        !_provenGovernment &&
        sender != Domains.registrable(organisation.host)) {
      _add(
        FindingKind.namesOwnOrganisation,
        level,
        'It names ${organisation.name}, the organisation of your '
        '${organisation.host} address, but comes from $shownSender, outside '
        'it.',
      );
    }
    if (sender != null && !_provenGovernment) {
      final brands = ContentSignals.speaksFor(
        message.subject,
        view.body.plainText,
        sender,
      ).where((b) => !_imitated.contains(b)).toList();
      if (brands.isNotEmpty) {
        final names = brands.length == 1
            ? brands.single.name
            : '${brands.sublist(0, brands.length - 1).map((b) => b.name).join(', ')}'
                  ' and ${brands.last.name}';
        _add(
          FindingKind.speaksForBrand,
          level,
          'It writes in the name of $names, but comes from $sender.',
        );
      }
    }
    if (hidden) {
      _add(
        FindingKind.hiddenRecipients,
        TrustLevel.caution,
        'It was sent to a hidden list of people, not to you by name.',
      );
    }
    if (form case final shown?) {
      final label = shown.text.isEmpty ? 'A link' : 'The link "${shown.text}"';
      _add(
        FindingKind.formLink,
        TrustLevel.caution,
        '$label opens a $formName form ($formHost), not an official '
        'site. Anyone can make one to collect details.',
      );
    }
  }

  // --------------------------------------------------------- attachments

  void attachments() {
    for (final name in [
      for (final attachment in view.attachments) attachment.fileName,
      ...fileNames,
    ]) {
      final verdict = RiskyFiles.check(name);
      if (verdict != null) _attachments[name] = verdict;
    }
    if (_attachments.isEmpty) return;
    final worst = _attachments.values.reduce(
      (a, b) => b.level.index > a.level.index ? b : a,
    );
    _add(
      FindingKind.riskyAttachment,
      worst.level,
      _attachments.length == 1
          ? '${worst.fileName}: ${worst.reason}'
          : '${_attachments.length} attachments could harm your device, '
                'including ${worst.fileName}.',
    );
  }

  TrustReport report() {
    // Most serious first; ties keep the order found.
    final ordered = [
      for (final level in TrustLevel.values.reversed)
        ..._findings.where((f) => f.level == level),
    ];
    return TrustReport(
      findings: ordered,
      links: _links,
      attachments: _attachments,
      verified: _verified,
      dkimPasses: _dkimPasses,
    );
  }
}
