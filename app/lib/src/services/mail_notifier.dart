// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:background_clipboard/background_clipboard.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:mail_compose/mail_compose.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import '../app/app.dart' show appName;
import '../background/background_notice_actions.dart';
import '../features/organise/state/follow_up_times.dart';
import '../features/security/state/app_lock.dart';
import 'app_settings.dart';
import 'mail_notices.dart';
import 'notice_actions.dart';
import 'notice_previews.dart';
import 'reminders.dart';
import 'shown_notices.dart';

/// Shows new-mail notifications through the system: one per message with
/// the sender, the subject and a short preview, a Copy code button for
/// verification codes, and Archive, Mark as read and Delete buttons
/// ([NoticeAction]). On Android they are bundled per account under a
/// summary, and the lock screen shows only that there is new mail; with
/// the app lock on, nothing but that there is new mail is shown anywhere.
/// A notification goes once its mail is read, moved or deleted
/// ([withdrawHandled]).
final class MailNotifier {
  MailNotifier._(this._plugin, this._layout);

  /// A notifier posting to [plugin] (a fake in tests).
  @visibleForTesting
  MailNotifier.forTesting(this._plugin, this._layout);

  final FlutterLocalNotificationsPlugin _plugin;
  final NoticeLayout _layout;

  static const _channelId = 'new_mail';
  static const _appName = appName;

  /// Fixed ids identifying the app to Windows (not secret).
  static const _windowsAppId = 'Fluminaris.Citusmail.Mail';
  static const _windowsGuid = 'f3792bc8-af63-47a7-914b-a8425569fc47';

  /// Starts the notification system. [onOpen] gets the stored message id
  /// when a notification is tapped while the app runs; [onAction] gets a
  /// mail button pressed on Linux and Windows, and on Android while the
  /// app's engine syncs (Android runs buttons in the background,
  /// [notificationActionInBackground], which hands them over).
  static Future<MailNotifier?> create({
    void Function(MessageId messageId)? onOpen,
    Future<void> Function(NoticeAction action, MessageId messageId)? onAction,
  }) async {
    if (!(Platform.isAndroid || Platform.isLinux || Platform.isWindows)) {
      return null;
    }
    final plugin = FlutterLocalNotificationsPlugin();
    try {
      await plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@drawable/ic_notification'),
          linux: LinuxInitializationSettings(defaultActionName: 'Open'),
          windows: WindowsInitializationSettings(
            appName: _appName,
            appUserModelId: _windowsAppId,
            guid: _windowsGuid,
          ),
        ),
        onDidReceiveNotificationResponse: (response) async {
          // Linux and Windows: buttons arrive here, in the running app.
          try {
            final copied = await CopyCodeAction.handle(
              response.actionId,
              response.payload,
              copy: _copy,
              dismiss: (id) => plugin.cancel(id: id),
            );
            if (copied) return;
          } on Object catch (e) {
            debugPrint('copy code: ${e.runtimeType}');
            return;
          }
          final button = NoticeAction.parse(response.actionId);
          if (button != null) {
            try {
              await onAction?.call(button.action, button.messageId);
              await plugin.cancel(id: MailNotices.idFor(button.messageId));
            } on Object catch (e) {
              debugPrint('notification action: ${e.runtimeType}');
            }
            return;
          }
          final id = MailNotices.messageIdOf(response.payload);
          if (id != null) onOpen?.call(id);
        },
        // Android: buttons run in a background engine, without opening
        // the app.
        onDidReceiveBackgroundNotificationResponse:
            notificationActionInBackground,
      );
    } on Object catch (e) {
      // No notification service (e.g. a minimal Linux desktop): mail still
      // works, just without notifications.
      debugPrint('notifications unavailable: ${e.runtimeType}');
      return null;
    }
    if (Platform.isAndroid && onAction != null) {
      AppNoticeActions.handleWith(onAction);
    }
    await openLaunchedFrom(plugin, onOpen);
    return MailNotifier._(
      plugin,
      Platform.isAndroid ? NoticeLayout.grouped : NoticeLayout.separate,
    );
  }

  /// The app was started by tapping a notification (it wasn't running):
  /// [onOpen] gets the message it was about. Taps while the app runs
  /// arrive in onDidReceiveNotificationResponse instead.
  @visibleForTesting
  static Future<void> openLaunchedFrom(
    FlutterLocalNotificationsPlugin plugin,
    void Function(MessageId messageId)? onOpen,
  ) async {
    if (onOpen == null) return;
    final NotificationAppLaunchDetails? details;
    try {
      details = await plugin.getNotificationAppLaunchDetails();
    } on Object catch (e) {
      debugPrint('notification launch: ${e.runtimeType}');
      return;
    }
    final response = details?.notificationResponse;
    if (details == null || !details.didNotificationLaunchApp) return;
    // Buttons never open the app.
    if (CopyCodeAction.parse(response?.actionId) != null ||
        NoticeAction.parse(response?.actionId) != null) {
      return;
    }
    final id = MailNotices.messageIdOf(response?.payload);
    if (id != null) onOpen(id);
  }

  /// Asks for permission where the system requires it (Android 13+).
  Future<bool> requestPermission() async =>
      await _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.requestNotificationsPermission() ??
      true;

  /// Announces [mail] of [account] as the settings in [store] say: with
  /// previews or not, and only "New mail" while the app lock is on. Notes
  /// what it posted ([ShownNotices]), to take it down later. [loadText]
  /// downloads the text of mail without a preview, only when it is shown.
  Future<void> announce(
    MailStore store,
    Account account,
    NewMail mail, {
    NoticeTextLoader? loadText,
  }) async {
    if (mail.isEmpty) return;
    final previews = AppSettings(store).notificationPreviews;
    final texts = await _textsOf(store, mail.messages, previews, loadText);
    mail = _stillUnread(store, mail);
    // Read after the wait: the lock may have been turned on meanwhile.
    final hide = AppLock.isEnabledIn(store);
    final posted = await show(
      account,
      mail,
      hideContent: hide,
      previews: previews,
      texts: texts,
      actions: NoticeAction.availableIn(store, account.id),
    );
    if (posted.isEmpty) return;
    ShownNotices(store).add(
      account.id,
      // With "And N more", also the mail it counts.
      [
        for (final m in mail.messages)
          if (!MailNotices.quiet(m)) m.id,
      ],
      summary: !posted.any((n) => n.isSummary)
          ? ShownSummary.none
          : hide
          ? ShownSummary.locked
          : ShownSummary.list,
    );
  }

  /// The texts to show for [messages]: none when no text will be shown.
  static Future<Map<MessageId, String>> _textsOf(
    MailStore store,
    List<StoredMessage> messages,
    bool previews,
    NoticeTextLoader? loadText,
  ) async => !previews || AppLock.isEnabledIn(store)
      ? const {}
      : NoticePreviews.of(store, [
          for (final m in messages)
            if (!MailNotices.quiet(m)) m,
        ], load: loadText);

  /// [mail] without what was handled while its text was downloaded, and
  /// with any code found in that text.
  static NewMail _stillUnread(MailStore store, NewMail mail) {
    final unread = ShownNotices(store)
        .stillUnread(mail.accountId, [for (final m in mail.messages) m.id]);
    return NewMail(
      mail.accountId,
      unread,
      total: mail.total - (mail.messages.length - unread.length),
    );
  }

  /// Takes down every notification of [accountId] and lets go of what was
  /// noted about them: the account is being removed, so it never syncs
  /// again to take them down itself.
  Future<void> forgetAccount(MailStore store, AccountId accountId) async {
    try {
      for (final id in ShownNotices(store).forget(accountId)) {
        await _plugin.cancel(id: MailNotices.idFor(id));
      }
      await _plugin.cancel(id: MailNotices.summaryId(accountId));
    } on Object catch (e) {
      debugPrint('forget notifications: ${e.runtimeType}');
    }
  }

  /// Takes down the notifications of [accountId]'s mail handled since it
  /// was announced: read, archived, deleted, moved or snoozed, here or on
  /// another device. The summary goes with the last of them; on Android,
  /// until then it is updated quietly. Cheap when nothing is up (one
  /// small read), so it runs on every sync.
  Future<void> withdrawHandled(MailStore store, AccountId accountId) async {
    final HandledNotices? done;
    try {
      done = ShownNotices(store).settle(accountId);
    } on Object catch (e) {
      debugPrint('withdraw notifications: ${e.runtimeType}');
      return;
    }
    if (done == null) return;
    for (final id in done.handled) {
      await _plugin.cancel(id: MailNotices.idFor(id));
    }
    if (done.summary == ShownSummary.none) return;
    final summaryId = MailNotices.summaryId(accountId);
    if (done.remaining.isEmpty) {
      await _plugin.cancel(id: summaryId);
      return;
    }
    // Desktop: "And N more" stays until none is left. Android: cancelling
    // a summary would also take down the mail still in its group.
    final account = store.accounts.byId(accountId);
    if (_layout != NoticeLayout.grouped || account == null) return;
    final remaining = NewMail(
      accountId,
      done.remaining,
      total: done.remaining.length,
    );
    final notice =
        done.summary == ShownSummary.locked || AppLock.isEnabledIn(store)
        ? MailNotices.locked(accountId, remaining.total)
        : MailNotices.summary(
            account,
            remaining,
            previews: AppSettings(store).notificationPreviews,
          );
    await _plugin.show(
      id: notice.id,
      title: notice.title,
      body: notice.body,
      notificationDetails: detailsFor(account, notice, silent: true),
      payload: notice.payload,
    );
  }

  /// Announces [mail] of [account] (see [MailNotices.build]). With
  /// [hideContent] (the app lock is on), only that there is new mail.
  /// Each message gets the buttons of [actions]. Returns what it posted.
  Future<List<MailNotice>> show(
    Account account,
    NewMail mail, {
    bool hideContent = false,
    bool previews = true,
    Map<MessageId, String> texts = const {},
    List<NoticeAction> actions = const [],
  }) async {
    final notices = MailNotices.build(
      account,
      mail,
      layout: _layout,
      hideContent: hideContent,
      previews: previews,
      texts: texts,
    );
    final summarized = notices.any((n) => n.isSummary);
    for (final notice in notices) {
      await _plugin.show(
        id: notice.id,
        title: notice.title,
        body: _layout == NoticeLayout.grouped ? notice.body : notice.text,
        notificationDetails: detailsFor(
          account,
          notice,
          bundled: summarized && !notice.isSummary,
          actions: actions,
        ),
        payload: notice.payload,
      );
    }
    return notices;
  }

  /// Announces snoozed mail that came back, one notification each, as
  /// the settings in [store] say (previews, the app lock). [loadText] as
  /// in [announce].
  Future<void> announceBackFromSnooze(
    MailStore store,
    BackFromSnooze back, {
    NoticeTextLoader? loadText,
  }) async {
    if (back.isEmpty) return;
    final previews = AppSettings(store).notificationPreviews;
    final texts = await _textsOf(
      store,
      [for (final woken in back.messages) woken.message],
      previews,
      loadText,
    );
    final hide = AppLock.isEnabledIn(store);
    final shown = <AccountId, List<MessageId>>{};
    for (final woken in back.messages) {
      final account = store.accounts.byId(woken.message.accountId);
      if (account == null) continue;
      final notice = MailNotices.backFromSnooze(
        woken.message,
        layout: _layout,
        hideContent: hide,
        previews: previews,
        text: texts[woken.message.id],
      );
      await _plugin.show(
        id: notice.id,
        title: notice.title,
        body: _layout == NoticeLayout.grouped ? notice.body : notice.text,
        notificationDetails: detailsFor(
          account,
          notice,
          actions: NoticeAction.availableIn(store, account.id),
        ),
        payload: notice.payload,
      );
      (shown[account.id] ??= []).add(woken.message.id);
    }
    for (final MapEntry(key: accountId, value: ids) in shown.entries) {
      ShownNotices(store).add(accountId, ids);
    }
  }

  /// Posts reminders (a bill due, a free trial ending, a renewal) on a
  /// channel of their own, apart from new mail; tapping one opens its
  /// email. With [hideContent] (the app lock is on), only that there are
  /// reminders.
  Future<void> showReminders(
    List<ReminderNotice> notices, {
    bool hideContent = false,
  }) async {
    if (notices.isEmpty) return;
    if (hideContent) {
      await _plugin.show(
        id: _reminderSummaryId,
        title: notices.length == 1
            ? 'A reminder'
            : '${notices.length} reminders',
        body: 'Unlock $_appName to see ${notices.length == 1 ? 'it' : 'them'}.',
        notificationDetails: _reminderDetails,
      );
      return;
    }
    for (final n in notices) {
      await _plugin.show(
        id: n.id,
        title: n.title,
        body: n.text,
        notificationDetails: _reminderDetails,
        payload: 'message:${n.reminder.messageId.value}',
      );
    }
  }

  static const _reminderSummaryId = 0x2FFFFFFF;

  /// Tells the user, quietly and once, about each message that could not
  /// be sent (it waits in the Outbox, with Try again and Edit). With the
  /// app lock on, only that one was not sent.
  Future<void> announceFailedSends(MailStore store) async {
    final List<OutboxEntry> failed;
    try {
      failed = FailedSends(store).claim();
    } on Object catch (e) {
      debugPrint('failed sends: ${e.runtimeType}');
      return;
    }
    final hide = AppLock.isEnabledIn(store);
    for (final entry in failed) {
      final scheduled = ScheduledSend.of(entry) != null;
      await _plugin.show(
        id: _failedSendBase | (entry.id & 0x0FFFFFFF),
        title: scheduled
            ? 'A scheduled email wasn\'t sent'
            : 'An email wasn\'t sent',
        body: hide
            ? 'Unlock $_appName to see it in the Outbox.'
            : '“${failedSubject(entry)}” is in your Outbox. '
                  'Open it to try again or edit it.',
        notificationDetails: _failedSendDetails,
      );
    }
  }

  /// The subject of a message that was not sent, for telling the user.
  static String failedSubject(OutboxEntry entry) {
    final data = entry.data;
    final subject = data == null
        ? null
        : const MimeParser().parse(data).subject?.trim();
    return subject == null || subject.isEmpty ? '(no subject)' : subject;
  }

  /// Notification ids of failed sends, apart from mail's.
  static const _failedSendBase = 0x30000000;

  static const _failedSendDetails = NotificationDetails(
    android: AndroidNotificationDetails(
      'send_failures',
      'Emails not sent',
      channelDescription: 'A message could not be sent',
      // Quiet: no sound, no pop-up.
      importance: Importance.low,
      priority: Priority.low,
      category: AndroidNotificationCategory.error,
      visibility: NotificationVisibility.private,
    ),
  );

  /// Tells the user about sent mail back with "No reply yet" ("No reply
  /// from Ana to “Quote for the kitchen” — sent 3 days ago"), once each,
  /// on a channel of its own. Like bill reminders, only in the daytime:
  /// at night they wait for the morning. None with notifications or
  /// follow-up notifications off, nor while [inFront] (the inbox shows
  /// them); those are not posted later either. With the app lock on, only
  /// that an email is waiting for a reply.
  Future<void> announceFollowUps(
    MailStore store, {
    bool inFront = false,
    DateTime? now,
  }) async {
    final List<MailNotice> notices;
    try {
      notices = followUpNotices(store, inFront: inFront, now: now);
    } on Object catch (e) {
      debugPrint('follow-ups: ${e.runtimeType}');
      return;
    }
    for (final n in notices) {
      await _plugin.show(
        id: n.id,
        title: n.title,
        body: n.body,
        notificationDetails: _followUpDetails,
        payload: n.payload,
      );
    }
  }

  /// After a background sync: sent mail that got no reply in time comes
  /// back in the inbox, announced by [notifier]. Without one
  /// (notifications off) it is claimed all the same, so turning
  /// notifications on later does not post every one at once.
  static Future<void> followUpsDue(
    MailStore store,
    MailNotifier? notifier, {
    DateTime? now,
  }) async {
    FollowUpReminders(store).check(now: now);
    if (notifier != null) {
      await notifier.announceFollowUps(store, now: now);
    } else {
      FollowUpReminders(store).claimUnnotified();
    }
  }

  /// The follow-up notifications to post now (see [announceFollowUps]);
  /// each returned follow-up is claimed once, whether posted or not,
  /// except at night, when they wait.
  @visibleForTesting
  static List<MailNotice> followUpNotices(
    MailStore store, {
    bool inFront = false,
    DateTime? now,
  }) {
    final at = now ?? DateTime.now();
    final settings = AppSettings(store);
    final followUps = FollowUpReminders(store);
    final post = settings.notifications && settings.followUpNotifications;
    if (post &&
        (at.hour < ReminderCheck.fromHour ||
            at.hour > ReminderCheck.untilHour)) {
      return const []; // in the morning
    }
    final claimed = followUps.claimUnnotified();
    if (!post || inFront) return const [];
    final hide = AppLock.isEnabledIn(store);
    return [
      for (final f in claimed)
        hide
            ? MailNotice(
                id: followUpId(f.messageId),
                title: 'An email is waiting for a reply',
                body: 'Unlock $_appName to see it.',
              )
            : MailNotice(
                id: followUpId(f.messageId),
                title: 'No reply yet',
                body: FollowUpWords.notification(f, at),
                messageId: followUps.sentCopy(f)?.id,
              ),
    ];
  }

  /// A notification id of its own for each follow-up, stable across runs,
  /// apart from new mail, reminders (0x20000000) and failed sends
  /// (0x30000000): 0x40000000 to 0x4FFFFFFF.
  static int followUpId(String messageId) {
    var hash = 0x811C9DC5;
    for (final unit in messageId.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xFFFFFFFF;
    }
    return 0x40000000 | (hash & 0x0FFFFFFF);
  }

  static const _followUpDetails = NotificationDetails(
    android: AndroidNotificationDetails(
      'follow_ups',
      'Follow-up reminders',
      channelDescription:
          'An email you sent got no reply by the time you chose',
      category: AndroidNotificationCategory.reminder,
      // The lock screen shows only that there is a notification.
      visibility: NotificationVisibility.private,
      groupKey: 'follow_ups',
    ),
  );

  /// Checks for reminders to post after a sync ([ReminderCheck] decides
  /// whether it is time), honouring the app lock.
  Future<void> remind(MailStore store) async {
    try {
      await ReminderCheck.run(
        store,
        (notices) =>
            showReminders(notices, hideContent: AppLock.isEnabledIn(store)),
      );
    } on Object catch (e) {
      debugPrint('reminders: ${e.runtimeType}');
    }
  }

  static const _reminderDetails = NotificationDetails(
    android: AndroidNotificationDetails(
      'reminders',
      'Bill and trial reminders',
      channelDescription:
          'Bills due, free trials ending, subscriptions renewing and '
          'appointments tomorrow',
      category: AndroidNotificationCategory.reminder,
      // The lock screen shows only that there is a notification.
      visibility: NotificationVisibility.private,
      groupKey: 'reminders',
    ),
  );

  /// How [notice] looks on each system. When [bundled], its summary makes
  /// the sound (Android), not each message. A message's notice gets Copy
  /// code (with a code), then the buttons of [actions], at most three.
  /// [silent] for an update (Android): no sound, no pop-up.
  @visibleForTesting
  static NotificationDetails detailsFor(
    Account account,
    MailNotice notice, {
    bool bundled = false,
    List<NoticeAction> actions = const [],
    bool silent = false,
  }) {
    final messageId = notice.messageId;
    final copyAction = notice.copyActionId;
    final buttons = [
      if (copyAction != null) (id: copyAction, label: CopyCodeAction.label),
      if (messageId != null && !notice.isSummary)
        for (final a in actions) (id: a.idFor(messageId), label: a.label),
    ].take(_maxButtons);
    return NotificationDetails(
      android: AndroidNotificationDetails(
        _channelId,
        'New mail',
        channelDescription: 'Sender, subject and a short preview of new mail',
        importance: Importance.high,
        priority: Priority.high,
        category: AndroidNotificationCategory.email,
        // The lock screen shows only that there is new mail ("Contents
        // hidden"); the details show once the phone is unlocked.
        visibility: NotificationVisibility.private,
        groupKey: 'account.${account.id.value}',
        setAsGroupSummary: notice.isSummary && notice.lines.isNotEmpty,
        groupAlertBehavior: bundled
            ? GroupAlertBehavior.summary
            : GroupAlertBehavior.all,
        silent: silent,
        subText: account.email,
        when: notice.receivedAt?.millisecondsSinceEpoch,
        showWhen: notice.receivedAt != null,
        styleInformation: notice.lines.isNotEmpty
            ? InboxStyleInformation(
                notice.lines,
                contentTitle: notice.title,
                summaryText: notice.more,
              )
            : notice.preview != null
            ? BigTextStyleInformation(notice.text, contentTitle: notice.title)
            : null,
        actions: [
          for (final b in buttons)
            AndroidNotificationAction(
              b.id,
              b.label,
              // Runs in the background: the app does not open.
              showsUserInterface: false,
              cancelNotification: true,
            ),
        ],
      ),
      linux: LinuxNotificationDetails(
        category: LinuxNotificationCategory.emailArrived,
        actions: [
          for (final b in buttons)
            LinuxNotificationAction(key: b.id, label: b.label),
        ],
      ),
      windows: WindowsNotificationDetails(
        timestamp: notice.receivedAt,
        actions: [
          for (final b in buttons)
            WindowsAction(content: b.label, arguments: b.id),
        ],
      ),
    );
  }

  /// Android shows at most three buttons.
  static const _maxButtons = 3;

  static Future<void> _copy(String code) => BackgroundClipboard.copy(
    code,
    label: 'Verification code',
    sensitive: true,
    confirmation: 'Code copied',
  );
}

/// Android: a button pressed (in a background engine Android starts for
/// it, also while the app is closed); the plugin has already removed the
/// notification. Copy code copies the code; Archive, Mark as read and
/// Delete act on the message ([BackgroundNoticeActions]).
@pragma('vm:entry-point')
Future<void> notificationActionInBackground(
  NotificationResponse response,
) async {
  try {
    final copied = await CopyCodeAction.handle(
      response.actionId,
      response.payload,
      copy: MailNotifier._copy,
    );
    if (copied) return;
    final button = NoticeAction.parse(response.actionId);
    if (button == null) return;
    await BackgroundNoticeActions.run(
      button.action,
      button.messageId,
      // The summary goes with the last message, or shows one fewer.
      done: (store, accountId) async =>
          (await MailNotifier.create())?.withdrawHandled(store, accountId),
    );
  } on Object catch (e) {
    debugPrint('notification action: ${e.runtimeType}');
  }
}
