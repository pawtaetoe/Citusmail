// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/widgets.dart';

/// The app's icon vocabulary, in one place: Phosphor Regular everywhere,
/// Fill only for something that is on (a pin that is set, a receipt asked
/// for, an answer given). Pages name what they mean ([archive], [snooze])
/// rather than picking a glyph, and one concept has one icon wherever it
/// shows. `app_icons_test.dart` keeps pages from using `Icons.` directly.
abstract final class AppIcons {
  static const _regular = 'Phosphor';
  static const _fill = 'PhosphorFill';

  // Places.
  static const inbox = IconData(0xe4aa, fontFamily: _regular);
  static const pins = IconData(0xe3e2, fontFamily: _regular);

  /// The phone's tabs: Inbox and Pins as above, what is found in your
  /// mail, and the folders. Filled for the tab that is shown.
  static const inboxOn = IconData(0xe4aa, fontFamily: _fill);
  static const found = IconData(0xec5e, fontFamily: _regular);
  static const foundOn = IconData(0xec5e, fontFamily: _fill);

  /// The phone's Tools tab: what is found in your mail and the tools.
  static const tools = IconData(0xeca0, fontFamily: _regular);
  static const toolsOn = IconData(0xeca0, fontFamily: _fill);
  static const folders = IconData(0xe260, fontFamily: _regular);
  static const foldersOn = IconData(0xe260, fontFamily: _fill);

  /// The calendar: everything dated in your mail (a tab on phones).
  static const calendar = IconData(0xe7b4, fontFamily: _regular);
  static const calendarOn = IconData(0xe7b4, fontFamily: _fill);
  static const outbox = IconData(0xee52, fontFamily: _regular);
  static const snoozed = IconData(0xe5ee, fontFamily: _regular);
  static const waiting = IconData(0xe2b2, fontFamily: _regular);
  static const noReply = IconData(0xe2b6, fontFamily: _regular);
  static const screener = IconData(0xeafa, fontFamily: _regular);
  static const sent = IconData(
    0xe396,
    fontFamily: _regular,
    matchTextDirection: true,
  );
  static const mail = IconData(0xe218, fontFamily: _regular);
  static const subscriptions = IconData(0xe3f6, fontFamily: _regular);
  static const deliveries = IconData(0xe4b4, fontFamily: _regular);
  static const trips = IconData(0xe9b0, fontFamily: _regular);
  static const appointments = IconData(0xe712, fontFamily: _regular);
  static const events = IconData(0xe81a, fontFamily: _regular);
  static const onlineAccounts = IconData(0xe6f6, fontFamily: _regular);
  static const cleanUp = IconData(0xec54, fontFamily: _regular);
  static const privacyReport = IconData(0xe40a, fontFamily: _regular);
  static const allFeatures = IconData(0xe1c8, fontFamily: _regular);
  static const screenedSenders = IconData(0xeadc, fontFamily: _regular);
  static const signOff = IconData(0xebac, fontFamily: _regular);
  static const outOfOffice = IconData(0xe684, fontFamily: _regular);

  // Mail folders and Smart Inbox sections.
  static const drafts = IconData(0xe34c, fontFamily: _regular);
  static const junk = IconData(0xe4e4, fontFamily: _regular);
  static const allMail = IconData(0xe466, fontFamily: _regular);
  static const starred = IconData(0xe46a, fontFamily: _regular);
  static const important = IconData(0xe672, fontFamily: _regular);
  static const folder = IconData(0xe24a, fontFamily: _regular);
  static const codes = IconData(0xe752, fontFamily: _regular);
  static const notifications = IconData(0xe0ce, fontFamily: _regular);
  static const newsletters = IconData(0xe400, fontFamily: _regular);
  static const newSinceAway = IconData(0xe580, fontFamily: _regular);
  static const summaryLine = IconData(
    0xe484,
    fontFamily: _regular,
    matchTextDirection: true,
  );

  // What can be done with a message.
  static const archive = IconData(0xe00c, fontFamily: _regular);
  static const delete = IconData(0xe4a6, fontFamily: _regular);
  static const deleteForever = IconData(0xe4a8, fontFamily: _regular);
  static const move = IconData(0xe5dc, fontFamily: _regular);
  static const snooze = IconData(0xe5ee, fontFamily: _regular);
  static const unsnooze = IconData(0xe0d4, fontFamily: _regular);
  static const remind = IconData(0xe006, fontFamily: _regular);
  static const remindOn = IconData(0xe006, fontFamily: _fill);
  static const remindOff = IconData(0xe0d4, fontFamily: _regular);
  static const reminder = IconData(0xe006, fontFamily: _regular);
  static const pinOff = IconData(0xe3e2, fontFamily: _regular);
  static const pinOn = IconData(0xe3e2, fontFamily: _fill);
  static const peek = IconData(0xe220, fontFamily: _regular);
  static const openMessage = IconData(0xe0a6, fontFamily: _regular);
  static const select = IconData(0xe186, fontFamily: _regular);
  static const markRead = IconData(0xe21a, fontFamily: _regular);
  static const markUnread = IconData(0xe214, fontFamily: _regular);
  static const markAllRead = IconData(0xe53a, fontFamily: _regular);
  static const block = IconData(0xe3de, fontFamily: _regular);
  static const unblock = IconData(0xeafa, fontFamily: _regular);
  static const forwardAsAttachment = IconData(0xe61e, fontFamily: _regular);
  static const save = IconData(0xe20c, fontFamily: _regular);
  static const original = IconData(0xe860, fontFamily: _regular);
  static const reply = IconData(
    0xe024,
    fontFamily: _regular,
    matchTextDirection: true,
  );
  static const replyAll = IconData(
    0xe03a,
    fontFamily: _regular,
    matchTextDirection: true,
  );
  static const forward = IconData(
    0xe026,
    fontFamily: _regular,
    matchTextDirection: true,
  );
  static const attachment = IconData(0xe39a, fontFamily: _regular);
  static const receipt = IconData(0xe21a, fontFamily: _regular);
  static const receiptOn = IconData(0xe21a, fontFamily: _fill);
  static const notSpam = IconData(0xe010, fontFamily: _regular);
  static const truncated = IconData(0xeae0, fontFamily: _regular);
  static const unsubscribe = IconData(0xe3e0, fontFamily: _regular);
  static const allowDomain = IconData(0xe288, fontFamily: _regular);
  static const blockDomain = IconData(0xe286, fontFamily: _regular);
  static const blockSender = IconData(0xe4ce, fontFamily: _regular);
  static const copy = IconData(0xe1ca, fontFamily: _regular);
  static const paste = IconData(0xe196, fontFamily: _regular);
  static const selectAll = IconData(0xe746, fontFamily: _regular);
  static const notNeeded = IconData(0xe32c, fontFamily: _regular);

  // Writing.
  static const compose = IconData(0xe3b4, fontFamily: _regular);
  static const send = IconData(
    0xe396,
    fontFamily: _regular,
    matchTextDirection: true,
  );
  static const sendLater = IconData(0xe19e, fontFamily: _regular);
  static const cancelSend = IconData(0xe4f8, fontFamily: _regular);
  static const dropDown = IconData(0xe136, fontFamily: _regular);
  static const sort = IconData(
    0xe444,
    fontFamily: _regular,
    matchTextDirection: true,
  );
  static const note = IconData(0xe34c, fontFamily: _regular);

  // When: snooze, send later, follow-up reminders.
  static const time = IconData(0xe19a, fontFamily: _regular);
  static const morning = IconData(0xe472, fontFamily: _regular);
  static const tonight = IconData(0xe58e, fontFamily: _regular);
  static const weekend = IconData(0xe7f6, fontFamily: _regular);
  static const week = IconData(0xe108, fontFamily: _regular);
  static const oneDay = IconData(0xe36c, fontFamily: _regular);
  static const threeDays = IconData(0xe37e, fontFamily: _regular);
  static const pickTime = IconData(0xe7b2, fontFamily: _regular);

  // Calendar events and invitations.
  static const event = IconData(0xe10a, fontFamily: _regular);
  static const eventReply = IconData(0xe712, fontFamily: _regular);
  static const eventCancelled = IconData(0xe10c, fontFamily: _regular);
  static const eventChanged = IconData(0xe8b2, fontFamily: _regular);
  static const addToCalendar = IconData(0xe712, fontFamily: _regular);
  static const openInCalendar = IconData(0xe7b2, fontFamily: _regular);
  static const place = IconData(0xe316, fontFamily: _regular);
  static const people = IconData(0xe4d6, fontFamily: _regular);
  static const videoCall = IconData(0xe4da, fontFamily: _regular);
  static const answerYes = IconData(0xe184, fontFamily: _regular);
  static const answerMaybe = IconData(
    0xe3e8,
    fontFamily: _regular,
    matchTextDirection: true,
  );
  static const answerNo = IconData(0xe4f8, fontFamily: _regular);
  static const answeredYes = IconData(0xe184, fontFamily: _fill);
  static const answeredMaybe = IconData(
    0xe3e8,
    fontFamily: _fill,
    matchTextDirection: true,
  );
  static const answeredNo = IconData(0xe4f8, fontFamily: _fill);

  // Found in your mail: deliveries, bills, accounts, appointments, trips.
  static const ordered = IconData(0xe416, fontFamily: _regular);
  static const pickup = IconData(0xe470, fontFamily: _regular);
  static const outForDelivery = IconData(0xe824, fontFamily: _regular);
  static const delivered = IconData(0xe184, fontFamily: _regular);
  static const returns = IconData(0xe07e, fontFamily: _regular);
  static const bill = IconData(0xe3ec, fontFamily: _regular);
  static const trial = IconData(0xe2b4, fontFamily: _regular);
  static const cancelled = IconData(0xe4f8, fontFamily: _regular);
  static const priceUp = IconData(
    0xe4ae,
    fontFamily: _regular,
    matchTextDirection: true,
  );
  static const priceDown = IconData(
    0xe4ac,
    fontFamily: _regular,
    matchTextDirection: true,
  );
  static const signedUp = IconData(0xe580, fontFamily: _regular);
  static const signInCode = IconData(0xe3c8, fontFamily: _regular);
  static const passwordReset = IconData(0xe300, fontFamily: _regular);
  static const securityAlert = IconData(0xe40a, fontFamily: _regular);
  static const accountChange = IconData(0xe4cc, fontFamily: _regular);
  static const accountClosed = IconData(0xe4c8, fontFamily: _regular);
  static const statement = IconData(0xee42, fontFamily: _regular);
  static const health = IconData(0xe570, fontFamily: _regular);
  static const beauty = IconData(0xeae0, fontFamily: _regular);
  static const carRepair = IconData(0xe5d4, fontFamily: _regular);
  static const homeRepair = IconData(0xeca0, fontFamily: _regular);
  static const official = IconData(0xe0b4, fontFamily: _regular);
  static const interview = IconData(0xe0ee, fontFamily: _regular);
  static const school = IconData(0xe62c, fontFamily: _regular);
  static const lesson = IconData(0xed5c, fontFamily: _regular);
  static const flight = IconData(0xe5d6, fontFamily: _regular);
  static const stay = IconData(0xe0cc, fontFamily: _regular);
  static const train = IconData(0xe496, fontFamily: _regular);
  static const bus = IconData(0xe106, fontFamily: _regular);
  static const car = IconData(0xe114, fontFamily: _regular);
  static const table = IconData(0xe262, fontFamily: _regular);
  static const ticket = IconData(0xe490, fontFamily: _regular);

  // Kinds of event: tours, concerts, shows, films, matches...
  static const tour = IconData(0xecf0, fontFamily: _regular);
  static const concert = IconData(0xe33c, fontFamily: _regular);
  static const show = IconData(0xe9f4, fontFamily: _regular);
  static const movie = IconData(0xe8c2, fontFamily: _regular);
  static const sport = IconData(0xe67e, fontFamily: _regular);
  static const festival = IconData(0xe8ba, fontFamily: _regular);
  static const exhibition = IconData(0xe0b4, fontFamily: _regular);
  static const workshop = IconData(0xe600, fontFamily: _regular);
  static const meeting = IconData(0xe68e, fontFamily: _regular);

  // Kinds of file.
  static const file = IconData(0xe230, fontFamily: _regular);
  static const pdf = IconData(0xe702, fontFamily: _regular);
  static const image = IconData(0xe2ca, fontFamily: _regular);
  static const document = IconData(0xe23a, fontFamily: _regular);
  static const spreadsheet = IconData(0xe476, fontFamily: _regular);
  static const zip = IconData(0xe958, fontFamily: _regular);

  // Privacy and safety.
  static const privacy = IconData(0xe40a, fontFamily: _regular);
  static const trackers = IconData(0xe224, fontFamily: _regular);
  static const imagesBlocked = IconData(0xe7a8, fontFamily: _regular);
  static const trackingLinks = IconData(0xe2e4, fontFamily: _regular);
  static const scam = IconData(0xe412, fontFamily: _regular);
  static const untrusted = IconData(0xe410, fontFamily: _regular);
  static const safeBrowsing = IconData(0xe28c, fontFamily: _regular);
  static const virusTotal = IconData(0xe708, fontFamily: _regular);
  static const privacyPolicy = IconData(0xe708, fontFamily: _regular);
  static const showPassword = IconData(0xe220, fontFamily: _regular);
  static const hidePassword = IconData(0xe224, fontFamily: _regular);

  // Settings.
  static const account = IconData(0xe0ac, fontFamily: _regular);
  static const keepMail = IconData(0xe1a0, fontFamily: _regular);
  static const codeCleanup = IconData(0xe492, fontFamily: _regular);
  static const learning = IconData(0xe62c, fontFamily: _regular);
  static const reset = IconData(0xe038, fontFamily: _regular);
  static const appearance = IconData(0xe6c8, fontFamily: _regular);
  static const theme = IconData(0xe330, fontFamily: _regular);
  static const server = IconData(0xe2a0, fontFamily: _regular);
  static const options = IconData(0xe434, fontFamily: _regular);
  static const backgroundChecks = IconData(0xe19a, fontFamily: _regular);
  static const instantMail = IconData(0xe2de, fontFamily: _regular);
  static const whatsNew = IconData(0xe6a2, fontFamily: _regular);
  static const tip = IconData(0xe2dc, fontFamily: _regular);
  static const info = IconData(0xe2ce, fontFamily: _regular);

  // The AI assistant (your own key).
  static const assistant = IconData(0xe74e, fontFamily: _regular);
  static const summarise = IconData(0xe0a8, fontFamily: _regular);
  static const apiKey = IconData(0xe2d6, fontFamily: _regular);
  static const stop = IconData(0xe46e, fontFamily: _regular);
  static const usage = IconData(0xeaa6, fontFamily: _regular);
  static const model = IconData(0xe610, fontFamily: _regular);
  static const writeWithAi = IconData(0xe34c, fontFamily: _regular);
  static const translate = IconData(0xe4a2, fontFamily: _regular);
  static const quickReply = IconData(0xe16c, fontFamily: _regular);

  // Devices, pairing and sync.
  static const devices = IconData(0xeba4, fontFamily: _regular);
  static const pairing = IconData(0xe3e6, fontFamily: _regular);
  static const scanCode = IconData(0xebb6, fontFamily: _regular);
  static const pairingFile = IconData(0xe95c, fontFamily: _regular);
  static const openFile = IconData(0xe256, fontFamily: _regular);
  static const signIn = IconData(0xe428, fontFamily: _regular);
  static const signInWithBrowser = IconData(0xe0f4, fontFamily: _regular);
  static const noNetwork = IconData(0xe4f2, fontFamily: _regular);
  static const turnOn = IconData(0xe3d6, fontFamily: _regular);
  static const syncCode = IconData(0xe2d6, fontFamily: _regular);
  static const syncProblem = IconData(0xea98, fontFamily: _regular);
  static const syncOff = IconData(0xea96, fontFamily: _regular);

  // Around the app.
  static const search = IconData(0xe30c, fontFamily: _regular);
  static const searchOff = IconData(0xe30e, fontFamily: _regular);
  static const searchServer = IconData(0xebe0, fontFamily: _regular);
  static const commandBar = IconData(0xe1c4, fontFamily: _regular);
  static const keyboard = IconData(0xe2d8, fontFamily: _regular);
  static const settings = IconData(0xe270, fontFamily: _regular);
  static const help = IconData(
    0xe3e8,
    fontFamily: _regular,
    matchTextDirection: true,
  );
  static const lock = IconData(0xe2fa, fontFamily: _regular);
  static const fingerprint = IconData(0xe23e, fontFamily: _regular);
  static const sync = IconData(0xe094, fontFamily: _regular);
  static const menu = IconData(0xe2f0, fontFamily: _regular);
  static const more = IconData(0xe208, fontFamily: _regular);
  static const moreHorizontal = IconData(0xe1fe, fontFamily: _regular);
  static const close = IconData(0xe4f6, fontFamily: _regular);
  static const back = IconData(
    0xe058,
    fontFamily: _regular,
    matchTextDirection: true,
  );
  static const expand = IconData(0xe136, fontFamily: _regular);
  static const collapse = IconData(0xe13c, fontFamily: _regular);
  static const chevron = IconData(
    0xe13a,
    fontFamily: _regular,
    matchTextDirection: true,
  );
  static const chevronLeft = IconData(
    0xe138,
    fontFamily: _regular,
    matchTextDirection: true,
  );
  static const addAccount = IconData(0xe4d0, fontFamily: _regular);
  static const folderRules = IconData(0xe266, fontFamily: _regular);
  static const offline = IconData(0xe1b6, fontFamily: _regular);
  static const availableOffline = IconData(0xe1b0, fontFamily: _regular);
  static const problem = IconData(0xe4e2, fontFamily: _regular);
  static const retry = IconData(0xe036, fontFamily: _regular);
  static const openExternal = IconData(
    0xe5de,
    fontFamily: _regular,
    matchTextDirection: true,
  );
  static const hide = IconData(0xe224, fontFamily: _regular);
  static const done = IconData(0xe182, fontFamily: _regular);
  static const undo = IconData(
    0xe08a,
    fontFamily: _regular,
    matchTextDirection: true,
  );
  static const add = IconData(0xe3d4, fontFamily: _regular);
  static const dragHandle = IconData(0xe21c, fontFamily: _regular);
  static const success = IconData(0xe184, fontFamily: _regular);
  static const warning = IconData(0xe4e0, fontFamily: _regular);
  static const downloading = IconData(0xe028, fontFamily: _regular);
  static const person = IconData(0xe4c2, fontFamily: _regular);
}
