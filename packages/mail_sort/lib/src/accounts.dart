// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_store/mail_store.dart';

import 'forwards.dart';
import 'subscriptions.dart';
import 'verification_codes.dart';

/// One email that may show the user has an account somewhere: a welcome,
/// a sign-in code, a password reset, a security alert, a receipt.
final class AccountEmail {
  const AccountEmail({
    required this.messageId,
    required this.company,
    required this.subject,
    required this.text,
    required this.at,
    this.senderName,
    this.recipients = const [],
    this.accountAddress,
    this.fromPerson = false,
    this.newsletter = false,
    this.code = false,
  });

  /// The stored message, to open it.
  final MessageId messageId;

  /// The sender's registrable domain (`google.com` for
  /// `no-reply@accounts.google.com`). Notification domains are mapped to
  /// their company by [AccountFinder].
  final String company;

  /// The sender's display name, if any ("Google").
  final String? senderName;
  final String subject;

  /// What is known of the body: the preview, or the whole text once the
  /// message was downloaded. May be empty.
  final String text;
  final DateTime at;

  /// The To and Cc addresses, lower case.
  final List<String> recipients;

  /// The address of the user's mail account it arrived in, used when none
  /// of [recipients] is the user's (a Bcc).
  final String? accountAddress;

  /// From a person: a free mail address (gmail.com...) or someone the
  /// user writes to. Never a service's account mail.
  final bool fromPerson;

  /// Sorted as a newsletter (mailing list mail).
  final bool newsletter;

  /// In the Codes section: a code, a sign-in link or a reset.
  final bool code;
}

/// What an email shows about an account.
enum AccountEvidence {
  /// A welcome, "confirm your email", "thanks for creating an account".
  signedUp,

  /// A code or link to sign in.
  signInCode,
  passwordReset,

  /// "New sign-in", "security alert", "unusual activity".
  securityAlert,

  /// The email address, password or phone number changed, or accounts
  /// were linked ("your accounts are now connected").
  accountChange,

  /// A bank, card or broker statement is ready ("Your March statement is
  /// ready", an e-statement).
  statement,

  /// Any other mail about "your account".
  notice,

  /// A receipt, or a paid subscription.
  paid,

  /// "Your account has been deleted".
  closed,
}

/// One email, as understood.
final class AccountRecord {
  const AccountRecord(this.email, this.evidence);

  final AccountEmail email;
  final AccountEvidence evidence;
}

/// When an [AccountEvidence] was seen: first, latest, how many times.
final class EvidenceSpan {
  const EvidenceSpan(this.first, this.latest, this.count);

  final DateTime first;
  final DateTime latest;
  final int count;
}

/// An online service the user has an account with, found in the mail.
final class OnlineAccount {
  const OnlineAccount({
    required this.company,
    required this.name,
    required this.records,
    required this.addresses,
    required this.evidence,
  });

  /// The company's domain (`github.com`).
  final String company;

  /// What to call it: the sender name most used, else the domain.
  final String name;

  /// Its account emails, newest first.
  final List<AccountRecord> records;

  /// The user's addresses it writes to, most used first (with any
  /// `+tag`, as it was given to the service).
  final List<String> addresses;

  /// Each kind of evidence seen.
  final Map<AccountEvidence, EvidenceSpan> evidence;

  /// The newest account email.
  DateTime get lastActivity => records.first.email.at;

  /// The oldest account email.
  DateTime get firstSeen => records.last.email.at;

  /// When the user signed up, if a welcome or confirmation was found.
  DateTime? get signedUp => evidence[AccountEvidence.signedUp]?.first;

  /// The latest email is about the account being closed (nothing came
  /// after it but receipts and notices).
  bool get closed {
    final closedAt = evidence[AccountEvidence.closed]?.latest;
    if (closedAt == null) return false;
    return !records.any(
      (r) =>
          r.email.at.isAfter(closedAt) &&
          r.evidence != AccountEvidence.paid &&
          r.evidence != AccountEvidence.notice &&
          r.evidence != AccountEvidence.statement &&
          r.evidence != AccountEvidence.closed,
    );
  }

  bool has(AccountEvidence e) => evidence.containsKey(e);

  /// Why it is listed: the strongest kind of evidence seen. A sign-up
  /// first; statements, other account mail and a closure last.
  AccountEvidence get reason => _byStrength.firstWhere(has);

  static const _byStrength = [
    AccountEvidence.signedUp,
    AccountEvidence.signInCode,
    AccountEvidence.passwordReset,
    AccountEvidence.securityAlert,
    AccountEvidence.accountChange,
    AccountEvidence.paid,
    AccountEvidence.statement,
    AccountEvidence.notice,
    AccountEvidence.closed,
  ];
}

/// Finds the online services the user has an account with, in welcome,
/// sign-in, password and security mail, on the device.
///
/// A company counts when at least one of its emails shows an account
/// (a receipt alone does not: a one-off shop order needs no account, but
/// a paid subscription does). Mail from people, replies and forwards, the
/// user's own domains and newsletters without account wording are left
/// out.
abstract final class AccountFinder {
  /// Subject words of mail worth looking at (also used to pick it from
  /// the store; receipts come with [SubscriptionFinder.subjectWords]).
  static const subjectWords = [
    'welcome',
    'verify',
    'verification',
    'confirm',
    'activate',
    'account',
    'password',
    'sign-in',
    'sign in',
    'signin',
    'signed in',
    'log in',
    'login',
    'log-in',
    'logged in',
    'code',
    'security',
    'new device',
    'registration',
    'sign up',
    'signed up',
    'signing up',
    'email address',
    'e-mail address',
    'deleted',
    'closed',
    'deactivated',
    'statement',
    '2-step',
    'two-factor',
    // Other languages.
    'willkommen',
    'bienvenue',
    'bienvenid',
    'benvenut',
    'passwort',
    'anmeldung',
    'mot de passe',
    'connexion',
    'contraseña',
    '欢迎',
    '歡迎',
    '密码',
    '密碼',
    '登录',
    '登入',
    '验证',
    '驗證',
    '认证',
    '認證',
    '新裝置',
    '新设备',
    '注册',
    '註冊',
    'ようこそ',
    'パスワード',
    'ログイン',
  ];

  /// Notification domains that belong to another company's domain.
  /// Sub-domains (`accounts.google.com`, `mail.instagram.com`) need no
  /// entry: the registrable domain already groups them.
  static const aliases = {
    'facebookmail.com': 'facebook.com',
    'googlemail.com': 'google.com',
    'youtube.com': 'google.com',
    'redditmail.com': 'reddit.com',
    'twitter.com': 'x.com',
    'microsoftonline.com': 'microsoft.com',
    'live.com': 'microsoft.com',
    'linkedinmail.com': 'linkedin.com',
    'amazon.co.uk': 'amazon.com',
    'amazon.de': 'amazon.com',
    'paypal.co.uk': 'paypal.com',
    'paypal.com.sg': 'paypal.com',
    'grab.com.sg': 'grab.com',
    'grabtaxi.com': 'grab.com',
  };

  /// Names for companies whose senders go by many names ("Google
  /// Accounts", "The Google Account Team"...).
  static const names = {
    'google.com': 'Google',
    'apple.com': 'Apple',
    'microsoft.com': 'Microsoft',
    'facebook.com': 'Facebook',
    'instagram.com': 'Instagram',
    'github.com': 'GitHub',
    'amazon.com': 'Amazon',
    'x.com': 'X (Twitter)',
    'linkedin.com': 'LinkedIn',
    'reddit.com': 'Reddit',
    'paypal.com': 'PayPal',
    'netflix.com': 'Netflix',
    'grab.com': 'Grab',
  };

  /// Companies whose one account serves all their country sites
  /// (`amazon.sg`, `paypal.de`, `ebay.co.uk`).
  static const _global = {
    'amazon',
    'paypal',
    'ebay',
    'airbnb',
    'uber',
    'booking',
    'grab',
    'google',
    'apple',
    'microsoft',
    'netflix',
    'spotify',
  };

  static final _countryDomain = RegExp(r'^([a-z0-9-]+)\.(?:com?\.)?[a-z]{2}$');

  /// The company a registrable sender domain belongs to.
  static String companyOf(String registrable) {
    final domain = registrable.toLowerCase();
    if (aliases[domain] case final alias?) return alias;
    if (_countryDomain.firstMatch(domain) case final m?
        when _global.contains(m[1])) {
      return '${m[1]}.com';
    }
    return domain;
  }

  static final _closed = RegExp(
    r'\b(?:account (?:has been|was|is now|is) (?:permanently )?'
    r'(?:deleted|closed|deactivated|terminated|removed)|'
    r'(?:deleted|closed|deactivated) your (?:\w+ )?account|'
    r'account (?:deletion|closure) (?:confirmed|complete[d]?|confirmation))\b',
    caseSensitive: false,
  );

  /// "Sorry to see you go": the account closed, unless a plan, trial or
  /// membership is what ended (the account is still there).
  static final _sorryToSeeYouGo = RegExp(
    r'\bsorry to see you go\b',
    caseSensitive: false,
  );
  static final _planEnded = RegExp(
    r'\b(?:expired|expires|re-?subscribe|subscription|plan|trial|'
    r'membership|renew\w*)\b',
    caseSensitive: false,
  );

  /// A one-time password for a card payment (3-D Secure), not for
  /// signing in.
  static final _paymentCode = RegExp(
    r'\b(?:3-?d ?s(?:ecure)?|safekey|secure ?code|'
    r'for (?:your|this|the) (?:card )?(?:transaction|purchase|payment)|'
    r'transaction (?:otp|code|password))\b',
    caseSensitive: false,
  );

  /// An order's confirmation ("Thanks for your order").
  static final _order = RegExp(
    r'\b(?:ordering|thanks? (?:you )?for (?:your )?(?:order|purchase)|'
    r'your order (?:has been |is |was )?(?:placed|confirmed|received)|'
    r'order (?:confirmation|number|no\.?|#))',
    caseSensitive: false,
  );

  /// A registration for a webinar, meeting or event: not an account.
  static final _eventMail = RegExp(
    r'\b(?:webinar|meeting id|join (?:the |this )?(?:meeting|webinar|session|event)|'
    r'add to (?:your )?calendar|zoom meeting|teams meeting)\b|'
    r'thanks? (?:you )?for (?:joining|registering for|attending) '
    r'(?:the |our |this )?(?:\w+ )?(?:webinar|meeting|call|event|session|class|'
    r'workshop|seminar|conference|talk|livestream|stream)\b',
    caseSensitive: false,
  );

  static final _reset = RegExp(
    r'\b(?:password reset|reset (?:your |my )?(?:\w+ ){0,2}password|'
    r'forgot (?:your )?password|new password request|'
    r'password (?:recovery|reset request)|recover your account|'
    r'passwort (?:zurücksetzen|vergessen)|'
    r'réinitialis\w* (?:de |du )?(?:votre |ton )?mot de passe|'
    r'restablec\w* (?:tu |su |la )?contraseña|redefini\w* (?:a |sua )*senha)'
    r'|密码重置|密碼重置|重[置设]密码|重[置設]密碼|找回密码|'
    r'パスワード(?:の)?(?:再設定|リセット)',
    caseSensitive: false,
  );

  static final _change = RegExp(
    r'\b(?:(?:password|e-?mail(?: address)?|phone(?: number)?|username|'
    r'recovery (?:email|phone)|security (?:info|information|question)) '
    r'(?:has been |was |is )?(?:changed|updated|added|removed)|'
    r'(?:changed|updated) your (?:\w+ )?(?:password|e-?mail(?: address)?|phone number)|'
    r'(?:new|updated) (?:e-?mail address|recovery (?:email|phone))|'
    r'(?:two-factor|2-step|two-step) (?:authentication |verification )?'
    r'(?:is |has been |was )?(?:enabled|disabled|turned (?:on|off)|on|off)|'
    r'(?:ssh|gpg|api|security) key (?:was |has been )?(?:added|removed|deleted)|'
    r'a new (?:ssh|gpg|public) key|personal access token|'
    r'accounts? (?:are|is|have been|has been) (?:now )?(?:connected|linked))\b',
    caseSensitive: false,
  );

  static final _alert = RegExp(
    r'\b(?:new (?:sign-in|sign in|signin|login|log-in|log in|device)|'
    r'security alert|security notice|security notification|'
    r'(?:suspicious|unusual|unrecognized|unrecognised) '
    r'(?:sign-in|sign in|login|log-in|activity|device)|'
    r'(?:signed|logged) in (?:from|on) (?:a )?new|'
    r'sign-in (?:attempt|from)|login attempt|'
    r'was this you|someone (?:signed|logged) in|'
    r'your (?:\w+ )?(?:id|account) was used to sign in|'
    r'neue anmeldung|nouvelle connexion|nuevo inicio de sesión)\b'
    r'|登录提醒|登入通知|异地登录|異常登入|登入.{0,8}錯誤|登录.{0,8}错误|'
    r'登入成功|登录成功|成功登入|成功登录|新裝置|新设备|'
    r'新しい(?:端末|デバイス)|ログイン(?:通知|のお知らせ)',
    caseSensitive: false,
  );

  static final _signedUp = RegExp(
    r'\b(?:welcome to|welcome aboard|welcome,|'
    r'(?:verify|confirm|activate) (?:your |this )?(?:new )?'
    r"(?:[\w.&'-]+ ){0,3}(?:e-?mail|e-?mail address|account|registration)|"
    r'(?:e-?mail|account) (?:verification|confirmation)|'
    r'thanks? (?:you )?for (?:signing up|joining|registering|creating)|'
    r'(?:your|new) (?:\w+ )?account (?:has been |is |was )?(?:created|ready|activated|set up)|'
    r'account (?:created|activated)|'
    r'complete your (?:registration|sign[- ]?up|account)|'
    r'finish (?:setting up|creating) your (?:\w+ )?account|'
    r'registration (?:confirmed|successful|complete))',
    caseSensitive: false,
  );

  /// Sign-up wording in other languages ("Willkommen bei", "Bienvenue
  /// chez", "欢迎加入").
  static final _signedUpElsewhere = RegExp(
    r'\b(?:willkommen (?:bei|an bord|zu)|bienvenue (?:à|a|chez|sur|dans)|'
    r'bienvenid[oa]s? (?:a|al)|benvenut[oa] (?:in|su|a)|'
    r'bem-vind[oa] (?:a|ao)|konto (?:erstellt|bestätigen|aktivieren)|'
    r'bestätige (?:deine|ihre) e-mail|confirmez votre (?:adresse|compte)|'
    r'confirma tu (?:correo|cuenta))'
    r'|(?:欢迎|歡迎)(?:加入|注册|註冊|使用|来到|來到)|注册成功|註冊成功|'
    r'ようこそ|登録(?:完了|が完了)',
    caseSensitive: false,
  );

  static bool _saysSignedUp(String s) =>
      _signedUp.hasMatch(s) || _signedUpElsewhere.hasMatch(s);

  /// "Welcome back" is a sign-in, not a sign-up.
  static final _welcomeBack = RegExp(r'\bwelcome back\b', caseSensitive: false);

  /// The subject speaks of the user's account.
  static final _accountSubject = RegExp(
    r"\b(?:your (?:[\w.&'-]+ ){0,2}(?:account|id|profile|membership)|"
    r'account (?:update|notice|information|summary|activity))\b',
    caseSensitive: false,
  );

  /// The subject says a statement of the user's account is ready ("Your
  /// March statement", "Account statement", an e-statement).
  static final _statementSubject = RegExp(
    r'\b(?:account statement|'
    r"your (?:[\w.&'-]+ ){0,3}(?:e-?)?statements?|e-?statements?)\b",
    caseSensitive: false,
  );

  /// The text speaks of an account the user holds there.
  static final _accountText = RegExp(
    r"\b(?:your (?:[\w.&'-]+ ){0,2}account|sign in to your|log in to your|"
    r'manage your account|account settings)\b',
    caseSensitive: false,
  );

  /// A newsletter's own sign-up: no account.
  static final _newsletterWords = RegExp(
    r'\b(?:newsletters?|mailing list|digest|subscribe|subscription to our|'
    r'our list|updates from)\b',
    caseSensitive: false,
  );

  /// Marketing that borrows account words ("Welcome to summer savings").
  static final _promotion = RegExp(
    r'\b(?:\d+% off|sale|deals?|discount|promo|voucher|coupon|offer)\b',
    caseSensitive: false,
  );

  /// What [email] shows about an account, or null.
  static AccountEvidence? evidenceOf(AccountEmail email) {
    final subject = email.subject;
    if (SubscriptionFinder.isReplyOrForward(subject) || email.fromPerson) {
      return null;
    }
    final text = email.text;
    final both = '$subject\n$text';
    if (_closed.hasMatch(both)) return AccountEvidence.closed;
    if (_sorryToSeeYouGo.hasMatch(both)) {
      if (!_planEnded.hasMatch(both)) return AccountEvidence.closed;
      // A plan or trial ended: the account is still there.
      if (!email.newsletter) return AccountEvidence.notice;
    }
    if (_reset.hasMatch(subject)) return AccountEvidence.passwordReset;
    if (_change.hasMatch(subject)) return AccountEvidence.accountChange;
    if (_alert.hasMatch(subject)) return AccountEvidence.securityAlert;
    final promotion = _promotion.hasMatch(subject);
    if (!promotion && _isSignUp(subject, text, email.newsletter)) {
      return AccountEvidence.signedUp;
    }
    if (email.code ||
        VerificationCodes.isVerificationSubject(subject) ||
        (!promotion &&
            VerificationCodes.inMessage(subject, text) != null &&
            VerificationCodes.isVerificationText(text))) {
      if (_reset.hasMatch(text)) return AccountEvidence.passwordReset;
      // A card payment's code shows a card account, not a sign-in.
      if (_paymentCode.hasMatch(both)) return AccountEvidence.notice;
      return AccountEvidence.signInCode;
    }
    if (_isReceipt(email)) return AccountEvidence.paid;
    if (promotion || email.newsletter) return null;
    if (_statementSubject.hasMatch(subject)) return AccountEvidence.statement;
    if (_accountSubject.hasMatch(subject)) return AccountEvidence.notice;
    // A body that names the change or alert, under a plain subject
    // ("Security update", "Important notice").
    if (_plainSubject.hasMatch(subject)) {
      if (_change.hasMatch(text)) return AccountEvidence.accountChange;
      if (_alert.hasMatch(text)) return AccountEvidence.securityAlert;
    }
    return null;
  }

  static bool _isSignUp(String subject, String text, bool newsletter) {
    if (_welcomeBack.hasMatch(subject)) return false;
    if (!_saysSignedUp(subject) && !(subject.isEmpty && _saysSignedUp(text))) {
      // "Thanks for creating an account" may be in the text only.
      if (!_signedUpText.hasMatch(text)) return false;
    }
    // An order's "Email Confirmation", or a webinar's "Thank you for
    // registering": only these words, about an order or an event.
    final both = '$subject\n$text';
    if ((_order.hasMatch(both) || _eventMail.hasMatch(both)) &&
        !_saysSignedUp(subject.replaceAll(_weakSignUp, '')) &&
        !_accountCreated.hasMatch(both)) {
      return false;
    }
    // A newsletter's welcome ("Welcome to the Weekly Digest", "Confirm
    // your subscription") is not an account, unless its text says so.
    if (newsletter || _newsletterWords.hasMatch(subject)) {
      return _accountText.hasMatch(text) && !_newsletterWords.hasMatch(subject);
    }
    return true;
  }

  /// Sign-up words that an order or an event registration uses too.
  static final _weakSignUp = RegExp(
    r'\b(?:(?:e-?mail|account) (?:verification|confirmation)|'
    r'thanks? (?:you )?for (?:registering|joining)|'
    r'registration (?:confirmed|successful|complete))\b',
    caseSensitive: false,
  );

  /// The account itself was created or is to be confirmed.
  static final _accountCreated = RegExp(
    r'\b(?:creating (?:an|your) (?:\w+ )?account|'
    r'(?:your|new) (?:\w+ )?account (?:has been |is |was )?(?:created|activated)|'
    r'(?:verify|confirm|activate) your (?:\w+ )?(?:account|e-?mail)|'
    r'(?:sign(?:ing|ed)? up|create) (?:for )?(?:an|your) (?:\w+ )?account)\b',
    caseSensitive: false,
  );

  /// Sign-up wording strong enough in the text alone.
  static final _signedUpText = RegExp(
    r'\b(?:thanks? (?:you )?for (?:signing up|creating (?:an|your) (?:\w+ )?account|registering|joining)|'
    r'(?:your|new) (?:\w+ )?account (?:has been |is |was )?(?:created|activated)|'
    r'(?:verify|confirm) your (?:e-?mail|e-?mail address) to (?:finish|complete|activate|get started))',
    caseSensitive: false,
  );

  static bool _isReceipt(AccountEmail email) =>
      SubscriptionFinder.eventOf(_asSubscriptionEmail(email)) ==
          SubscriptionEvent.charge &&
      _receiptSubject.hasMatch(email.subject);

  static final _receiptSubject = RegExp(
    '\\b(?:${SubscriptionFinder.subjectWords.map(RegExp.escape).join('|')})',
    caseSensitive: false,
  );

  static SubscriptionEmail _asSubscriptionEmail(AccountEmail e) =>
      SubscriptionEmail(
        messageId: e.messageId,
        company: companyOf(e.company),
        senderName: e.senderName,
        subject: e.subject,
        text: e.text,
        at: e.at,
      );

  static final _plainSubject = RegExp(
    r'\b(?:security|important|alert|update|notice|action required)\b',
    caseSensitive: false,
  );

  /// Whether [email] may show an account once its whole text is read:
  /// a welcome or account mail whose preview says too little.
  static bool worthReading(AccountEmail email) {
    if (email.fromPerson ||
        SubscriptionFinder.isReplyOrForward(email.subject)) {
      return false;
    }
    if (evidenceOf(email) != null) return false;
    return RegExp(
      r'\b(?:welcome|account|registration|signed up)\b',
      caseSensitive: false,
    ).hasMatch(email.subject);
  }

  /// The accounts in [emails] (any order), most recently active first.
  ///
  /// [ownAddresses] are the user's mail addresses (lower case): mail sent
  /// from their domains is left out (unless it is a free mail service),
  /// and the address each account uses is picked among them (with any
  /// `+tag`); [freeMailDomains] are never the user's own. [now] is
  /// today.
  static List<OnlineAccount> find(
    Iterable<AccountEmail> emails, {
    Set<String> ownAddresses = const {},
    Set<String> freeMailDomains = const {},
    DateTime? now,
  }) {
    final own = {for (final a in ownAddresses) a.toLowerCase()};
    final ownDomains = {
      for (final a in own)
        if (a.contains('@')) a.substring(a.lastIndexOf('@') + 1),
    }..removeAll(freeMailDomains);
    bool ownDomain(String company) =>
        ownDomains.any((d) => d == company || d.endsWith('.$company'));

    final byCompany = <String, List<AccountEmail>>{};
    for (final raw in emails) {
      final e = _original(raw, own, freeMailDomains);
      if (e == null) continue;
      final domain = companyOf(e.company);
      if (domain.isEmpty || ownDomain(domain)) continue;
      // A payment service's receipt for another company is that
      // company's.
      final company = SubscriptionFinder.billerOf(domain, e.senderName);
      byCompany.putIfAbsent(company, () => []).add(e);
    }

    // Paid subscriptions: an account by themselves.
    final subscribed = {
      for (final s in SubscriptionFinder.find([
        for (final list in byCompany.values)
          for (final e in list)
            if (!e.fromPerson && _receiptSubject.hasMatch(e.subject))
              _asSubscriptionEmail(e),
      ], now: now ?? DateTime.now().toUtc()))
        s.company,
    };

    final found = <OnlineAccount>[];
    for (final MapEntry(key: company, value: list) in byCompany.entries) {
      final records = <AccountRecord>[
        for (final e in list)
          if (evidenceOf(e) case final evidence?) AccountRecord(e, evidence),
      ]..sort((a, b) => b.email.at.compareTo(a.email.at));
      // A receipt alone may be a one-off order: it shows an account only
      // for a subscription, or when it speaks of the account.
      final shows = records.any(
        (r) =>
            r.evidence != AccountEvidence.paid ||
            subscribed.contains(company) ||
            _accountText.hasMatch(r.email.text),
      );
      if (!shows) continue;
      final evidence = <AccountEvidence, EvidenceSpan>{};
      for (final r in records.reversed) {
        final at = r.email.at;
        final span = evidence[r.evidence];
        evidence[r.evidence] = span == null
            ? EvidenceSpan(at, at, 1)
            : EvidenceSpan(span.first, at, span.count + 1);
      }
      found.add(
        OnlineAccount(
          company: company,
          name: _name(company, records),
          records: List.unmodifiable(records),
          addresses: _addresses(records, own),
          evidence: Map.unmodifiable(evidence),
        ),
      );
    }
    found.sort((a, b) => b.lastActivity.compareTo(a.lastActivity));
    return found;
  }

  /// [email] as its first sender wrote it: itself, or for a forward the
  /// email it forwards, from its first sender, when that was sent to one
  /// of the user's [own] addresses (a rule forwarding their other
  /// mailbox). A forward of someone else's mail shows their account,
  /// not the user's: null, as for one that cannot be read.
  static AccountEmail? _original(
    AccountEmail email,
    Set<String> own,
    Set<String> freeMailDomains,
  ) {
    if (!Forwards.isForward(email.subject)) return email;
    final f = Forwards.unwrap(email.subject, email.text);
    final to = f?.to;
    if (f == null || to == null || Forwards.isReply(f.subject)) return null;
    if (!own.contains(withoutTag(to))) return null;
    final domain = f.domain ?? email.company;
    return AccountEmail(
      messageId: email.messageId,
      company: domain,
      senderName: f.address == null
          ? f.senderName ?? email.senderName
          : f.senderName,
      subject: f.subject,
      text: f.text,
      at: f.sent ?? email.at,
      recipients: [to],
      accountAddress: email.accountAddress,
      fromPerson: freeMailDomains.contains(domain),
    );
  }

  /// The user's addresses [records] were sent to, most used first.
  static List<String> _addresses(List<AccountRecord> records, Set<String> own) {
    final counts = <String, int>{};
    for (final r in records) {
      final to = r.email.recipients
          .map((a) => a.toLowerCase())
          .where((a) => own.isEmpty || own.contains(withoutTag(a)))
          .firstOrNull;
      final address = to ?? r.email.accountAddress?.toLowerCase();
      if (address == null || address.isEmpty) continue;
      counts[address] = (counts[address] ?? 0) + 1;
    }
    return counts.keys.toList()
      ..sort((a, b) => counts[b]!.compareTo(counts[a]!));
  }

  /// `name+shop@example.com` -> `name@example.com`.
  static String withoutTag(String address) {
    final at = address.lastIndexOf('@');
    if (at < 0) return address;
    final local = address.substring(0, at);
    final plus = local.indexOf('+');
    return plus < 0
        ? address
        : '${local.substring(0, plus)}${address.substring(at)}';
  }

  static final _genericName = RegExp(
    r'^(?:no[-_. ]?reply|do[-_. ]?not[-_. ]?reply|support|customer (?:service|support)|'
    r'team|info|hello|notifications?|security|accounts?|billing|admin)$',
    caseSensitive: false,
  );

  /// "Robin from Example": a person writing for the brand.
  static final _personFrom = RegExp(
    r'^\p{Lu}\p{Ll}+(?: \p{Lu}\.?)? (?:from|at|@) (?=\S{2})',
    unicode: true,
  );

  /// "Example - No Reply", "Example (Do not reply)".
  static final _noReplySuffix = RegExp(
    r'(?<!\s)\s*(?:[-|–—:,]\s*)?[(\[]?(?:no[-_. ]?reply|do[-_. ]?not[-_. ]?reply)[)\]]?$',
    caseSensitive: false,
  );

  /// The sender name most used (not "noreply" or an address), else the
  /// known name, else the domain.
  static String _name(String company, List<AccountRecord> records) {
    if (names[company] case final known?) return known;
    final counts = <String, int>{};
    for (final r in records) {
      final raw = r.email.senderName
          ?.trim()
          .replaceFirst(_personFrom, '')
          .replaceFirst(_noReplySuffix, '')
          .trim();
      if (raw == null || _genericName.hasMatch(raw)) continue;
      final n = SubscriptionFinder.companyName(raw);
      if (n == null || _genericName.hasMatch(n)) continue;
      counts[n] = (counts[n] ?? 0) + 1;
    }
    if (counts.isEmpty) return company;
    return counts.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  }
}
