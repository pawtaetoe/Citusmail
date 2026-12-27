// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_sort/mail_sort.dart';
import 'package:mail_store/mail_store.dart';
import 'package:test/test.dart';

var _id = 0;

SubscriptionEmail mail(
  String company,
  String subject,
  DateTime at, {
  String text = '',
  String? name,
}) => SubscriptionEmail(
  messageId: MessageId(_id++),
  company: company,
  senderName: name,
  subject: subject,
  text: text,
  at: at,
);

DateTime day(int month, int d, [int year = 2026]) =>
    DateTime.utc(year, month, d);

const _stripeReceipt = '''
Anthropic, PBC
Receipt from Anthropic, PBC
\$202.39
Paid September 28, 2026
Download invoice
Receipt number
2813-4113-5333
Payment method
Mastercard - 0232
Receipt #2813-4113-5333
Sep 28, 2026–Sep 28, 2027
Claude Pro
Qty 1
\$200.00
Unused time on Claude Pro after 28 Sep 2026
Qty 1
-\$14.32
Subtotal
\$185.68
Total excluding tax
\$185.68
GST - Singapore (9%)
\$16.71
Total
\$202.39
Amount paid
\$202.39
''';

void main() {
  final now = DateTime.utc(2026, 11, 1);

  group('amounts', () {
    test('currencies and number shapes', () {
      final cases = {
        'Total: S\$12.98': const Money(1298, 'SGD'),
        'You paid \$9.99 for Premium': const Money(999, r'$'),
        'Amount charged USD 1,234.50': const Money(123450, 'USD'),
        'Prix total 4,99 €': const Money(499, 'EUR'),
        'Price £7': const Money(700, 'GBP'),
        'RM 15.90 per month': const Money(1590, 'MYR'),
      };
      for (final MapEntry(key: text, value: money) in cases.entries) {
        expect(SubscriptionFinder.amountIn(text), money, reason: text);
      }
    });

    for (final (written, money) in [
      // Four digits or more without a separator, currency first.
      ('Total: \$1500.00', const Money(150000, r'$')),
      ('\$12345', const Money(1234500, r'$')),
      ('USD 1500', const Money(150000, 'USD')),
      ('¥15000', const Money(1500000, 'JPY')),
      ('€1500,50', const Money(150050, 'EUR')),
      ('\$1500.5', const Money(150050, r'$')),
      ('\$1000000', const Money(100000000, r'$')),
      ('\$1000001', null),
      // A date or a reference after the amount is not part of it.
      ('\$10 2026-10-01', const Money(1000, r'$')),
      ('\$200\n2813-4113', const Money(20000, r'$')),
      // Three digits or fewer, or separators.
      ('\$999', const Money(99900, r'$')),
      ('\$150.00', const Money(15000, r'$')),
      ('\$1,500', const Money(150000, r'$')),
      ('\$1,234,567.89', null),
      ('\$234,567.89', const Money(23456789, r'$')),
      ('€1.234,56', const Money(123456, 'EUR')),
      ('€4,99', const Money(499, 'EUR')),
      ('SEK 1 500,00', const Money(150000, 'SEK')),
      ('Paid \$1500.', const Money(150000, r'$')),
      // The currency after the number.
      ('1500 USD', const Money(150000, 'USD')),
      ('1500.00 USD', const Money(150000, 'USD')),
      ('1500,50 €', const Money(150050, 'EUR')),
      ('1.234,56 EUR', const Money(123456, 'EUR')),
      ('12345€', const Money(1234500, 'EUR')),
    ]) {
      test('"$written" is read as $money', () {
        expect(SubscriptionFinder.amountIn(written), money);
      });
    }

    test('the total wins over other amounts', () {
      expect(
        SubscriptionFinder.amountIn(
          'Was S\$19.98, discount S\$5.00. Total S\$14.98',
        ),
        const Money(1498, 'SGD'),
      );
    });

    test('the amount paid, not the total before tax', () {
      expect(
        SubscriptionFinder.amountIn(_stripeReceipt),
        const Money(20239, r'$'),
      );
      expect(
        SubscriptionFinder.amountIn('Subtotal S\$10.00\nTotal S\$10.90'),
        const Money(1090, 'SGD'),
      );
    });

    test('billing periods', () {
      expect(
        SubscriptionFinder.billingPeriodIn('Sep 28, 2026–Sep 28, 2027'),
        const Duration(days: 365),
      );
      expect(
        SubscriptionFinder.billingPeriodIn('Period: 1 Oct 2026 - 1 Nov 2026'),
        const Duration(days: 31),
      );
      expect(
        SubscriptionFinder.billingPeriodIn('2026-10-01 to 2026-10-31'),
        const Duration(days: 30),
      );
      expect(SubscriptionFinder.billingPeriodIn('Sep 28, 2026'), isNull);
    });

    test('no amount: null', () {
      expect(
        SubscriptionFinder.amountIn('Thanks for your order 12345'),
        isNull,
      );
      expect(SubscriptionFinder.amountIn(''), isNull);
    });
  });

  group('finding subscriptions', () {
    test('monthly receipts: cadence, amount, next charge', () {
      final found = SubscriptionFinder.find([
        for (final m in [8, 9, 10])
          mail(
            'netflix.com',
            'Your Netflix receipt',
            day(m, 14),
            name: 'Netflix',
            text: 'Your membership has been renewed. Total S\$17.98',
          ),
      ], now: now);
      final s = found.single;
      expect(s.name, 'Netflix');
      expect(s.cadence, Cadence.monthly);
      expect(s.amount, const Money(1798, 'SGD'));
      expect(s.status, SubscriptionStatus.active);
      // Billed on the 14th: next on the 14th, not 30 days later.
      expect(s.nextCharge, day(11, 14));
      expect(s.monthly, const Money(1798, 'SGD'));
    });

    test('a bill sent twice is one charge, due on the same day next month', () {
      // MyRepublic: the e-Bill with the amount, then a second email about
      // the same bill a day later without it. Local times: a charge is due
      // on the user's own day.
      List<Subscription> find(DateTime at) => SubscriptionFinder.find([
        mail(
          'myrepublic.net',
          'Your MyRepublic e-Bill is ready',
          DateTime(2026, 10, 29, 9),
          name: 'MyRepublic',
          text: 'Your monthly bill. Amount due S\$6.00',
        ),
        mail(
          'myrepublic.net',
          'Your MyRepublic e-Bill',
          DateTime(2026, 10, 30, 9),
          name: 'MyRepublic',
          text: 'Your monthly e-Bill is attached.',
        ),
      ], now: at);
      final s = find(DateTime(2026, 11, 27, 12)).single;
      expect(
        s.records.where((r) => r.event == SubscriptionEvent.charge),
        hasLength(1),
      );
      expect(s.amount, const Money(600, 'SGD'));
      expect(s.nextCharge, day(11, 29));
      // On the day it is due it is still due, all day; it does not move
      // on to another "tomorrow".
      expect(find(DateTime(2026, 11, 29, 20)).single.nextCharge, day(11, 29));
      expect(find(DateTime(2026, 11, 30, 8)).single.nextCharge, day(12, 29));
    });

    test('the 31st comes again on the month\'s last day', () {
      expect(Cadence.monthly.after(day(1, 31)), day(2, 28));
      expect(Cadence.monthly.after(day(1, 31), 3), day(4, 30));
      expect(Cadence.yearly.after(day(2, 29, 2028)), day(2, 28, 2029));
      expect(Cadence.quarterly.after(day(11, 30)), day(2, 28, 2027));
      expect(Cadence.weekly.after(day(11, 30)), day(12, 7));
    });

    test('one yearly receipt: cadence from the wording', () {
      final s = SubscriptionFinder.find([
        mail(
          'example-cloud.com',
          'Receipt for your subscription',
          day(3, 2),
          text: 'Pro plan, billed yearly. Total US\$120.00',
        ),
      ], now: now).single;
      expect(s.cadence, Cadence.yearly);
      expect(s.nextCharge, day(3, 2, 2027));
      expect(s.monthly, const Money(1000, 'USD'));
    });

    test('cancelled after the last charge', () {
      final s = SubscriptionFinder.find([
        mail(
          'music.example',
          'Your receipt',
          day(9, 1),
          text: 'subscription \$10',
        ),
        mail(
          'music.example',
          'Your receipt',
          day(10, 1),
          text: 'subscription \$10',
        ),
        mail(
          'music.example',
          'Your subscription has been cancelled',
          day(10, 5),
        ),
      ], now: now).single;
      expect(s.status, SubscriptionStatus.cancelled);
      expect(s.nextCharge, isNull);
    });

    test('no charge for a long while: probably ended', () {
      final s = SubscriptionFinder.find([
        mail('gym.example', 'Membership payment received', day(1, 10)),
        mail('gym.example', 'Membership payment received', day(2, 10)),
      ], now: now).single;
      expect(s.status, SubscriptionStatus.lapsed);
    });

    test('regular charges without the word still count', () {
      final found = SubscriptionFinder.find([
        for (final m in [7, 8, 9, 10])
          mail('telco.example', 'Your invoice is ready', day(m, 3)),
      ], now: now);
      expect(found.single.cadence, Cadence.monthly);
    });

    test('one-off orders and plan talk without payment do not count', () {
      final found = SubscriptionFinder.find([
        // Irregular shop orders.
        mail('shop.example', 'Your order receipt', day(2, 1)),
        mail('shop.example', 'Your order receipt', day(2, 20)),
        mail('shop.example', 'Your order receipt', day(7, 9)),
        // Mentions a plan, nothing paid or started.
        mail('news.example', 'Payment methods for your plan', day(10, 1)),
      ], now: now);
      expect(found, isEmpty);
    });

    test('a receipt with a billing period is a subscription', () {
      final found = SubscriptionFinder.find([
        mail(
          'anthropic.com',
          'Your receipt from Anthropic, PBC #2813-4113-5333',
          day(9, 28),
          text: _stripeReceipt,
          name: 'Anthropic, PBC',
        ),
      ], now: now);
      expect(found, hasLength(1));
      final s = found.single;
      expect(s.name, 'Anthropic, PBC');
      expect(s.cadence, Cadence.yearly);
      expect(s.amount, const Money(20239, r'$'));
      expect(s.status, SubscriptionStatus.active);
      expect(s.nextCharge, day(9, 28, 2027));
    });

    test('a trial does not turn one-off receipts into a subscription', () {
      final found = SubscriptionFinder.find([
        mail(
          'grab.com',
          'Your Grab E-Receipt',
          day(9, 28),
          text: 'Total S\$31.80 GrabFood',
        ),
        mail('grab.com', 'Sorry, your order was cancelled', day(9, 28)),
        mail(
          'grab.com',
          'Your Grab E-Receipt',
          day(10, 4),
          text: 'Total S\$37.80 GrabCar',
        ),
        mail(
          'grab.com',
          'You\'re on the free trial 🎉',
          day(10, 5),
          text: 'GrabUnlimited: S\$59.88 a year after your free trial',
        ),
        mail(
          'grab.com',
          'Your Grab E-Receipt',
          day(10, 5),
          text: 'Total S\$35.08 GrabFood',
        ),
        mail(
          'grab.com',
          'Your Grab E-Receipt',
          day(10, 9),
          text: 'Total S\$18.00 GrabCar',
        ),
      ], now: now);
      // No ride or food receipt counts, and a free trial alone is not a
      // subscription until it charges.
      expect(found, isEmpty);
    });

    test('a free trial counts once it charges', () {
      final trial = [
        mail(
          'foodpanda.sg',
          'Your pandapro free trial has started.',
          day(7, 12),
        ),
        mail('foodpanda.sg', 'Your free trial is ending.', day(8, 9)),
        mail(
          'foodpanda.sg',
          'Your order was canceled.',
          day(9, 10),
          text: 'Total S\$13.99',
        ),
      ];
      expect(SubscriptionFinder.find(trial, now: now), isEmpty);
      final found = SubscriptionFinder.find([
        ...trial,
        mail(
          'foodpanda.sg',
          'Your pandapro subscription receipt',
          day(8, 12),
          text: 'pandapro monthly S\$5.99',
        ),
      ], now: now);
      expect(found.single.amount, const Money(599, 'SGD'));
      expect(found.single.lastCharge, day(8, 12));
    });

    test('phone and broadband bills', () {
      final found = SubscriptionFinder.find([
        mail(
          'myrepublic.net',
          'Your MyRepublic e-Bill is ready!',
          day(10, 29),
          name: 'MyRepublic',
          text:
              'Your e-bill is ready! The monthly bill for your MyRepublic '
              'mobile is now ready! The outstanding amount for your account '
              'A1234567 is: \$6.00',
        ),
        mail(
          'myrepublic.com.sg',
          'Your monthly invoice is ready!',
          day(10, 6),
          name: 'MyRepublic',
          text:
              'Your e-bill is ready! View bill on MyAccount. The outstanding '
              'amount for your account RA2328693 is: \$32.99 PayNow QR',
        ),
      ], now: now);
      expect(found, hasLength(2));
      final mobile = found.firstWhere((s) => s.company == 'myrepublic.net');
      expect(mobile.amount, const Money(600, r'$'));
      expect(mobile.cadence, Cadence.monthly);
      expect(mobile.status, SubscriptionStatus.active);
      final home = found.firstWhere((s) => s.company == 'myrepublic.com.sg');
      expect(home.amount, const Money(3299, r'$'));
      expect(home.cadence, Cadence.monthly);
      expect(
        SubscriptionFinder.subjectWords.any(
          (w) => 'Your MyRepublic e-Bill is ready!'.toLowerCase().contains(w),
        ),
        isTrue,
      );
    });

    test('account statements are not charges', () {
      final found = SubscriptionFinder.find([
        for (final m in [5, 6, 7, 8, 9, 10])
          mail(
            'sgx.com',
            'Your CDP account statement is ready for viewing on SGX Investor '
                'Portal',
            day(m, 4),
            name: 'CDP Online (Do not reply)',
            text:
                'Your latest account statement for CDP Securities Account '
                'ending 7513 is available online via your Portfolio. You may '
                'access your past account statements (up to 24 months) and '
                'notifications (up to 60 days) online, at no charge.',
          ),
        for (final m in [8, 9, 10])
          mail('bank.example', 'Your e-Statement is ready', day(m, 1)),
      ], now: now);
      expect(found, isEmpty);
      expect(
        SubscriptionFinder.eventOf(
          mail('x.example', 'Your monthly statement is ready', day(10, 1)),
        ),
        SubscriptionEvent.notice,
      );
      // A bill that calls itself a statement is still a bill.
      expect(
        SubscriptionFinder.eventOf(
          mail('telco.example', 'Your bill statement is ready', day(10, 1)),
        ),
        SubscriptionEvent.charge,
      );
    });

    test('a varying bill paid every month: active, an average price', () {
      SubscriptionEmail sp(
        int month,
        int d,
        String subject, [
        String? amount,
      ]) => mail(
        'spdigital.sg',
        subject,
        day(month, d),
        text: amount == null ? '' : 'Amount paid \$$amount',
      );
      final found = SubscriptionFinder.find([
        sp(2, 4, 'Payment Receipt for Your Utilities Account(s)', '158.13'),
        sp(3, 7, 'Payment Receipt for Your Utilities Account(s)', '210.06'),
        sp(3, 7, '<Recurring Payment> Successful Set Up of Recurring Payment'),
        sp(4, 16, '<Recurring Payment> Unsuccessful Bill Payment', '106.99'),
        sp(4, 17, '<Recurring Payment> Successful Payment', '106.99'),
        sp(5, 18, '<Recurring Payment> Successful Payment', '90.44'),
        sp(6, 16, '<Recurring Payment> Successful Payment', '126.16'),
        sp(7, 16, '<Recurring Payment> Successful Payment', '105.82'),
        sp(8, 17, '<Recurring Payment> Successful Payment', '119.59'),
        sp(9, 16, '<Recurring Payment> Successful Payment', '73.17'),
        sp(10, 16, '<Recurring Payment> Successful Payment', '132.01'),
      ], now: now);
      final s = found.single;
      expect(s.status, SubscriptionStatus.active);
      expect(s.cadence, Cadence.monthly);
      expect(s.lastCharge, day(10, 16));
      expect(s.variable, isTrue);
      // The last six charges: 132.01 73.17 119.59 105.82 126.16 90.44.
      expect(s.amount, const Money(10787, r'$'));
      // The failed payment was not a charge.
      expect(
        s.records
            .where((r) => r.email.subject.contains('Unsuccessful'))
            .single
            .event,
        SubscriptionEvent.notice,
      );
    });

    test('several domains renewing yearly on their own dates', () {
      SubscriptionEmail pb(int y, int m, int d, String subject, [String? t]) =>
          mail(
            'porkbun.com',
            'porkbun.com | $subject',
            day(m, d, y),
            text: t ?? 'If your domain is not renewed it will be expired.',
          );
      final found = SubscriptionFinder.find([
        pb(2025, 1, 12, 'Auto Renewal Invoice', 'Total \$10.00'),
        pb(
          2025,
          4,
          27,
          'Domain Renewal Notice - domains expiring in 5 days or less',
        ),
        pb(2025, 6, 5, 'Auto Renewal Invoice', 'Total \$21.09'),
        pb(
          2025,
          12,
          11,
          'Domain Renewal Notice - expiration date approaching in 60 days or less',
        ),
        pb(2025, 12, 24, 'Auto Renewal Invoice - Success!', 'Total \$8.55'),
        pb(2026, 1, 2, 'Auto Renewal Invoice - Success!', 'Total \$11.08'),
        pb(2026, 3, 17, 'Auto Renewal Invoice - Success!', 'Total \$11.08'),
        pb(
          2026,
          5,
          21,
          'Domain Renewal Notice - expiration date approaching in 60 days or less',
        ),
        pb(2026, 6, 5, 'Auto Renewal Invoice - Success!', 'Total \$21.11'),
      ], now: now);
      final s = found.single;
      expect(s.status, SubscriptionStatus.active);
      expect(s.cadence, Cadence.yearly);
      expect(s.variable, isTrue);
      // Renewal notices are reminders, not cancellations.
      expect(
        s.records.where((r) => r.event == SubscriptionEvent.cancelled),
        isEmpty,
      );
      // The year since 1 Nov 2025: 8.55 + 11.08 + 11.08 + 21.11.
      expect(s.yearly, const Money(5182, r'$'));
      expect(s.monthly, const Money(432, r'$'));
      // The soonest coming renewal: the domain renewed on 24 Dec.
      expect(s.nextCharge, day(12, 24));
    });

    test('a shop order\'s invoice is not a subscription', () {
      // A sports shop's "invoice available" email for one order: its links
      // and footer name "Membership", which is not about this order.
      const text = '''
Trouble viewing this email? View in browser.
Your invoice
Order no. SG00EXAMPLE1
Order status :
In transit
Download my invoice
Hello Sam,
You may download the invoice for your order SG00EXAMPLE1 in the Purchase History page.
Free 2 hours Click & Collect*
Return & Exchange Free
Find a store
FAQ
Do you have a question?
Contact us
Our services Membership Terms of sale Privacy Policy
''';
      final found = SubscriptionFinder.find([
        mail(
          'sportshop.example',
          'Your invoice is available - SG00EXAMPLE1',
          day(10, 18),
          name: 'Sport Shop',
          text: text,
        ),
      ], now: now);
      expect(found, isEmpty);
    });

    test('a membership named in the subject still counts', () {
      final found = SubscriptionFinder.find([
        mail(
          'gym.example',
          'Your membership invoice',
          day(10, 18),
          name: 'Gym',
          text: 'Order no. 1234. Membership, monthly. Total S\$59.00',
        ),
      ], now: now);
      expect(found.single.name, 'Gym');
    });

    test('replies and forwards are not receipts', () {
      final found = SubscriptionFinder.find([
        mail(
          'github.com',
          'Re: [pawtaetoe/Citusmail] Subscriptions: a page per subscription '
              'with every receipt',
          day(10, 30),
          text: 'Your subscription receipt is shown monthly',
        ),
        mail(
          'github.com',
          'Re: [x/y] Subscriptions found (PR #13)',
          day(10, 30),
        ),
        mail(
          'shop.example',
          'Fwd: Your membership receipt',
          day(10, 1),
          text: 'Total S\$9.00 monthly',
        ),
      ], now: now);
      expect(found, isEmpty);
    });

    test('active first, then ended; newest first within each', () {
      final found = SubscriptionFinder.find([
        mail('a.example', 'Subscription receipt', day(10, 20), text: 'monthly'),
        mail('b.example', 'Subscription receipt', day(10, 25), text: 'monthly'),
        mail('c.example', 'Subscription receipt', day(1, 1), text: 'monthly'),
      ], now: now);
      expect(found.map((s) => s.company), [
        'b.example',
        'a.example',
        'c.example',
      ]);
      expect(found.last.status, SubscriptionStatus.lapsed);
    });
  });

  group('billing periods in words and dates', () {
    test('stated periods', () {
      final cases = {
        'Your plan renews every 30 days.': const BillingPeriod.days(30),
        'Pro, billed every 2 weeks': const BillingPeriod(2, PeriodUnit.week),
        'Your 6-month plan is active.': BillingPeriod.halfYearly,
        'Billed quarterly. Total \$30.00': BillingPeriod.quarterly,
        'Annual plan · \$99.00': BillingPeriod.yearly,
        'Semi-annual membership fee': BillingPeriod.halfYearly,
        'renews every year on 4 March': BillingPeriod.yearly,
        'Period: 4 Mar 2026 - 4 Sep 2026': BillingPeriod.halfYearly,
        'Period: 1 Mar 2026 - 31 Mar 2026': BillingPeriod.monthly,
        'Plan 10 Jan 2026 – 9 Feb 2026, 30-day pass': const BillingPeriod.days(
          30,
        ),
      };
      for (final MapEntry(key: text, value: period) in cases.entries) {
        expect(SubscriptionFinder.statedPeriodIn(text), period, reason: text);
      }
    });

    test('promotions, returns and vouchers state no period', () {
      for (final text in [
        'Save 30% for 6 months when you upgrade today!',
        'Enjoy 30-day free returns on every order.',
        'This voucher is valid for 30 days.',
        'Switch to an annual plan and save 20%.',
        'Compare plans: monthly plan or annual plan.',
        'Try it free: 30-day trial membership, cancel any time.',
        'Get 3 months for the price of 2 on our quarterly plan, 15% off',
      ]) {
        expect(SubscriptionFinder.statedPeriodIn(text), isNull, reason: text);
      }
    });

    test('a 30-day plan comes again 30 days later, not on the same day', () {
      final s = SubscriptionFinder.find([
        mail(
          'roam.example',
          'Your receipt',
          day(10, 10),
          name: 'Roam',
          text: 'Data plan, renews every 30 days. Total S\$12.00',
        ),
      ], now: now).single;
      expect(s.period, const BillingPeriod.days(30));
      expect(s.cadence, Cadence.monthly);
      expect(s.nextCharge, day(11, 9));
      expect(s.period!.label, 'Every 30 days');
    });

    test('receipts 30 days apart drift against the calendar', () {
      final s = SubscriptionFinder.find([
        for (final d in [day(7, 5), day(8, 4), day(9, 3), day(10, 3)])
          mail(
            'pass.example',
            'Your pass has been renewed',
            d,
            text: 'Thanks for your payment of S\$9.90.',
          ),
      ], now: now).single;
      expect(s.period, const BillingPeriod.days(30));
      expect(s.nextCharge, day(11, 2));
    });

    test('monthly receipts a day apart are still monthly', () {
      final s = SubscriptionFinder.find([
        for (final d in [day(7, 5), day(8, 6), day(9, 5), day(10, 5)])
          mail('tv.example', 'Your subscription receipt', d, text: '\$8.00'),
      ], now: now).single;
      expect(s.period, BillingPeriod.monthly);
      expect(s.nextCharge, day(11, 5));
    });

    test('a 6-month plan', () {
      final s = SubscriptionFinder.find([
        mail(
          'vpn.example',
          'Receipt for your subscription',
          day(6, 15),
          text: 'Your 6-month plan. Total US\$30.00',
        ),
      ], now: now).single;
      expect(s.cadence, Cadence.halfYearly);
      expect(s.nextCharge, day(12, 15));
      expect(s.monthly, const Money(500, 'USD'));
      expect(s.status, SubscriptionStatus.active);
    });

    test('a quarterly plan, from three receipts', () {
      final s = SubscriptionFinder.find([
        for (final m in [2, 5, 8])
          mail('box.example', 'Your invoice', day(m, 10), text: 'S\$45.00'),
      ], now: now).single;
      expect(s.cadence, Cadence.quarterly);
      expect(s.nextCharge, day(11, 10));
      expect(s.monthly, const Money(1500, 'SGD'));
    });

    test('"renews on" a date: the next charge, and the period from it', () {
      final s = SubscriptionFinder.find([
        mail(
          'notes.example',
          'Your Notes Pro receipt',
          day(10, 20),
          text: 'Amount paid \$14.99. Your subscription renews on 20 Jan 2027.',
        ),
      ], now: now).single;
      expect(s.nextCharge, day(1, 20, 2027));
      expect(s.period, BillingPeriod.quarterly);
    });

    test('a plan renewed with its next renewal date', () {
      // A prepaid mobile plan: the renewal email has no price, only the
      // next date.
      final s = SubscriptionFinder.find([
        mail(
          'telco.example',
          'RoamPlus Renewal',
          day(9, 26),
          name: 'Telco Support Team',
          text:
              '27-09-2026 Dear Customer Your RoamPlus 80000000 is renewed. '
              'Your next renewal date is 27-10-2026.',
        ),
        mail(
          'telco.example',
          'RoamPlus Renewal',
          day(10, 26),
          name: 'Telco Support Team',
          text:
              '27-10-2026 Dear Customer Your RoamPlus 80000000 is renewed. '
              'Your next renewal date is 26-11-2026.',
        ),
      ], now: now).single;
      expect(
        s.records.map((r) => r.event),
        everyElement(SubscriptionEvent.charge),
      );
      expect(s.status, SubscriptionStatus.active);
      expect(s.nextCharge, day(11, 26));
      expect(s.cadence, Cadence.monthly);
    });

    test('a promotion from the same company does not change the period', () {
      final s = SubscriptionFinder.find([
        for (final m in [8, 9, 10])
          mail(
            'music.example',
            'Your Premium receipt',
            day(m, 3),
            text: 'Premium, billed monthly. Total \$9.99',
          ),
        mail(
          'music.example',
          'Go yearly and save',
          day(10, 20),
          text: 'Switch to the annual plan and save 25%. 12 months for less.',
        ),
      ], now: now).single;
      expect(s.period, BillingPeriod.monthly);
      expect(s.nextCharge, day(11, 3));
    });

    test('a trial that turned paid is a charge, not a cancellation', () {
      final e = mail(
        'food.example',
        'Your Plus journey begins!',
        day(8, 11),
        text:
            "Your free trial has ended, and you're now a paid Plus member! "
            'Your plan ends 2026/09/11.',
      );
      expect(SubscriptionFinder.eventOf(e), SubscriptionEvent.charge);
      expect(
        SubscriptionFinder.eventOf(
          mail(
            'food.example',
            'We miss you',
            day(8, 11),
            text: 'Your free trial has ended.',
          ),
        ),
        isNot(SubscriptionEvent.cancelled),
      );
    });

    test('one-off purchases a month apart are not a subscription', () {
      // A supermarket's app receipts: about a month apart, each a
      // different basket.
      expect(
        SubscriptionFinder.find([
          mail(
            'grocer.example',
            'Your app receipt',
            day(8, 21),
            text: 'Your payment is complete. Total \$10.71',
          ),
          mail(
            'grocer.example',
            'Your app receipt',
            day(9, 21),
            text: 'Your payment is complete. Total \$7.92',
          ),
          mail(
            'grocer.example',
            'Your app receipt',
            day(10, 20),
            text: 'Your payment is complete. Total \$9.80',
          ),
        ], now: now),
        isEmpty,
      );
      // Two shop orders a month apart.
      expect(
        SubscriptionFinder.find([
          mail(
            'shop.example',
            'Your order receipt',
            day(9, 1),
            text: 'Order number 123456. Total \$20.00',
          ),
          mail(
            'shop.example',
            'Your order receipt',
            day(10, 1),
            text: 'Order number 123999. Total \$20.00',
          ),
        ], now: now),
        isEmpty,
      );
    });
  });

  group('who charges', () {
    test('companies billed through one payment service stay apart', () {
      final found = SubscriptionFinder.find([
        for (final m in [9, 10])
          mail(
            'stripe.com',
            'Your receipt from Acme Render #1000-200$m',
            day(m, 18),
            name: 'Acme Render',
            text:
                'Receipt from Acme Render \$6.00 Paid. '
                '${m == 9 ? 'Sep 18, 2026 – Oct 18, 2026' : 'Oct 18, 2026 – Nov 18, 2026'} '
                'Pro Qty 1 Total \$6.00 Amount paid \$6.00',
          ),
        mail(
          'stripe.com',
          'Your Notely receipt [#3000-4000]',
          day(9, 1),
          name: 'Notely',
          text:
              'Receipt from Notely Amount paid \$16.99. '
              'Sep 1, 2026 – Sep 1, 2027 Notely Pro (yearly)',
        ),
        // A one-off fee paid through the same service.
        mail(
          'stripe.com',
          'Your City Permits receipt [#5000-6000]',
          day(10, 2),
          name: 'City Permits',
          text: 'Receipt from City Permits Amount paid S\$50.00',
        ),
      ], now: now);
      expect(
        {for (final s in found) s.name: s.company},
        {
          'Acme Render': 'Acme Render via stripe.com',
          'Notely': 'Notely via stripe.com',
        },
      );
      final render = found.firstWhere((s) => s.name == 'Acme Render');
      expect(render.cadence, Cadence.monthly);
      expect(render.amount, const Money(600, r'$'));
      final notes = found.firstWhere((s) => s.name == 'Notely');
      expect(notes.cadence, Cadence.yearly);
    });

    test('the service\'s own mail is the service', () {
      expect(SubscriptionFinder.billerOf('stripe.com', 'Stripe'), 'stripe.com');
      expect(SubscriptionFinder.billerOf('stripe.com', null), 'stripe.com');
      expect(
        SubscriptionFinder.billerOf('example.com', 'Example Billing'),
        'example.com',
      );
    });

    test('a company\'s name without its department', () {
      final cases = {
        'Example Support Dept.': 'Example',
        'Example Client Services': 'Example',
        'Example Support Team': 'Example',
        'Example Notifications': 'Example',
        'Example Renewals': 'Example',
        'Example account team': 'Example',
        'Support at Example': 'Example',
        'Example Online (Do not reply)': 'Example Online',
        'Ministry (via FileBox)': 'Ministry',
        '【Example Air】': 'Example Air',
        'Example': 'Example',
        'Support': 'Support',
      };
      for (final MapEntry(key: raw, value: name) in cases.entries) {
        expect(SubscriptionFinder.companyName(raw), name, reason: raw);
      }
      expect(SubscriptionFinder.companyName('billing@example.com'), isNull);
      final s = SubscriptionFinder.find([
        for (final m in [9, 10])
          mail(
            'domains.example',
            'Auto Renewal Invoice - Success!',
            day(m, 2),
            name: 'Domains Example Support Dept.',
            text: 'Domain renewal. Total \$11.08',
          ),
      ], now: now).single;
      expect(s.name, 'Domains Example');
    });
  });
}
