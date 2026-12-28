// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/services.dart';
import 'package:mail_ai/mail_ai.dart';
import 'package:mail_compose/mail_compose.dart';
import 'package:mail_store/mail_store.dart' show Account, AccountId, SignOff;

import '../../../core/state/validation.dart';
import '../../../core/text/mail_text.dart';
import '../../../core/text/problem_text.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../ai/ui/ai_confirm_dialog.dart';
import '../../inbox/ui/mail_shell.dart';
import '../../organise/ui/follow_up_sheet.dart';
import '../state/compose_controller.dart';
import '../state/compose_fields.dart';
import '../state/send_warnings.dart';
import '../state/writing_hints.dart';
import 'recipient_field.dart';
import 'send_button.dart';
import 'send_later_sheet.dart';
import 'sign_off_block.dart';
import 'sign_offs_page.dart';
import 'writing_hint_line.dart';
import 'writing_sheet.dart';

/// The compose window. Closing it keeps the draft (in the Drafts folder);
/// it returns a [ComposeResult] to whoever opened it. Ctrl+Enter (Cmd+Enter
/// on a Mac) sends as the Send button does; Esc closes as Close does,
/// once open suggestions or menus have taken their own Esc.
final class ComposePage extends StatefulWidget {
  const ComposePage({
    super.key,
    required this.controller,
    this.onSignIn,
    this.pickFiles = _openFiles,
  });

  final ComposeController controller;

  /// Asks for the sign-in of an account that waits for it, over this
  /// window; without it, the problem has no button.
  final Future<void> Function(Account account)? onSignIn;

  /// Asks the user for files to attach (tests replace it).
  final Future<List<XFile>> Function() pickFiles;

  static Future<List<XFile>> _openFiles() => openFiles();

  /// From this window width the fields are a bounded column in the
  /// middle; narrower windows use the full width.
  static const wideWidth = 900.0;

  @override
  State<ComposePage> createState() => _ComposePageState();
}

final class _ComposePageState extends State<ComposePage> {
  late final _subject = TextEditingController(
    text: widget.controller.draft.subject,
  );
  late final _body = TextEditingController(text: widget.controller.draft.body);
  late final _quote = TextEditingController(
    text: widget.controller.draft.quote,
  );
  final _bodyFocus = FocusNode();
  final _scroll = ScrollController();
  final _signOffMenu = MenuController();

  ComposeController get _c => widget.controller;

  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // The app hidden, paused or about to end: the last edits are saved now.
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (state != AppLifecycleState.resumed) _c.flush();
      },
    );
    // Replies start above the quote.
    _body.selection = const TextSelection.collapsed(offset: 0);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _c.flush();
    _subject.dispose();
    _body.dispose();
    _quote.dispose();
    _bodyFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Asks first when a typed recipient would be lost.
  Future<void> _close() async {
    final unfinished = _c.unfinishedAddresses;
    if (unfinished.isNotEmpty) {
      final typed = unfinished.map((t) => '“$t”').join(', ');
      final close = await confirmDialog(
        context,
        title: 'Close with an unfinished address?',
        message: unfinished.length == 1
            ? '$typed isn\'t an email address, so it won\'t be kept.'
            : '$typed aren\'t email addresses, so they won\'t be kept.',
        cancel: 'Keep writing',
        confirm: 'Close',
      );
      if (!close || !mounted) return;
    }
    Navigator.of(context).pop(_c.close());
  }

  /// Keys act only while this window is on top: not under a dialog or an
  /// open menu, and not again while it closes.
  void _fromKeys(VoidCallback action) {
    if (CitusMenu.hasKeyboard) return;
    if (ModalRoute.isCurrentOf(context) ?? true) action();
  }

  static const _sendKeys = [
    SingleActivator(
      LogicalKeyboardKey.enter,
      control: true,
      includeRepeats: false,
    ),
    SingleActivator(
      LogicalKeyboardKey.enter,
      meta: true,
      includeRepeats: false,
    ),
    SingleActivator(
      LogicalKeyboardKey.numpadEnter,
      control: true,
      includeRepeats: false,
    ),
    SingleActivator(
      LogicalKeyboardKey.numpadEnter,
      meta: true,
      includeRepeats: false,
    ),
  ];

  Future<void> _send() async {
    if (!_c.readyToSend()) {
      _showProblems();
      return;
    }
    if (!await _confirmWarnings() || !mounted) return;
    final result = _c.send();
    if (result != null) Navigator.of(context).pop(result);
  }

  /// "Sign in" beside the problem that the account isn't signed in here.
  Future<void> _signIn() async {
    final account = _c.account;
    if (account == null) return;
    await widget.onSignIn?.call(account);
    if (mounted) _c.recheckSignIn();
  }

  final _problemBox = GlobalKey();

  /// What stops the message is in the header, which may be scrolled away:
  /// it comes back into view, from the top as far as it fits (with large
  /// text on a small phone, what is above it fills the screen).
  void _showProblems() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final box = _problemBox.currentContext?.findRenderObject();
    if (!mounted || !_scroll.hasClients || box == null) return;
    final to = RenderAbstractViewport.of(box)
        .getOffsetToReveal(box, 1)
        .offset
        .clamp(0.0, _scroll.position.maxScrollExtent);
    if (_scroll.offset == to) return;
    if (CitusMotion.reduced(context)) {
      _scroll.jumpTo(to);
    } else {
      _scroll.animateTo(
        to,
        duration: CitusMotion.medium,
        curve: CitusMotion.standard,
      );
    }
  });

  /// Asks once about likely slips; true to send (also when there are none).
  Future<bool> _confirmWarnings() async {
    final warnings = _c.sendWarnings;
    if (warnings.isEmpty) return true;
    return confirmDialog(
      context,
      title: warnings.length == 1
          ? switch (warnings.single) {
              SendWarning.noSubject => 'Send without a subject?',
              SendWarning.noAttachment => 'Send without an attachment?',
            }
          : 'Send this message?',
      message: [
        for (final w in warnings)
          switch (w) {
            SendWarning.noSubject => 'It has no subject.',
            SendWarning.noAttachment =>
              'It mentions an attachment, but nothing is attached.',
          },
      ].join('\n'),
      confirm: 'Send anyway',
    );
  }

  /// "Send later": choose a time, then it waits in the Outbox. From the
  /// late-hour hint, 8:00 in the morning their time comes first.
  Future<void> _sendLater([LocalTimeHint? hint]) async {
    if (!_c.readyToSend()) {
      _showProblems();
      return;
    }
    if (!await _confirmWarnings() || !mounted) return;
    final at = await SendLaterSheet.pick(
      context,
      suggested: hint == null
          ? null
          : WritingHintLine.suggestion(context, hint),
    );
    if (at == null || !mounted) return;
    final result = _c.send(at: at);
    if (result != null) Navigator.of(context).pop(result);
  }

  /// "Remind me if no reply": when, or no reminder.
  Future<void> _chooseFollowUp() async {
    final picked = await FollowUpSheet.pick(context, current: _c.followUp?.at);
    if (picked == null || !mounted) return;
    _c.setFollowUp(picked);
  }

  /// "Write a new sign-off…": kept in the list unless "Save for later"
  /// is unticked.
  Future<void> _writeSignOff() async {
    final written = await SignOffEditor.show(context, offerSaveForLater: true);
    if (written == null || !mounted) return;
    _c.writeSignOff(
      text: written.text,
      name: written.name,
      separator: written.separator,
      save: written.save,
    );
  }

  Future<void> _manageSignOffs() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SignOffsPage(services: _c.services),
      ),
    );
    if (mounted) _c.signOffsChanged();
  }

  void _pickSignOff(Object picked) => switch (picked) {
    final SignOff s => _c.chooseSignOff(s),
    SignOffAction.none => _c.chooseSignOff(null),
    SignOffAction.write => _writeSignOff(),
    SignOffAction.manage => _manageSignOffs(),
    _ => null,
  };

  /// "Write with AI": asks once whether the feature may send to its
  /// provider, then offers a drafted reply or a rewrite. Only the body
  /// ever changes, and only when the user picks Replace or Insert below.
  Future<void> _writeWithAi() async {
    final ai = _c.services.ai;
    final provider = await ai.providerFor(AiFeatures.writing.id);
    if (!mounted) return;
    if (provider == null) {
      await noticeDialog(
        context,
        title: 'Writing help isn\'t ready',
        message:
            'Its provider or key is missing. Check Settings, AI assistant.',
      );
      return;
    }
    if (!await confirmAiSend(context, provider) || !mounted) return;
    final choice = await WritingSheet.show(
      context,
      provider: provider,
      assistant: _c.writing,
      body: _body.text,
      source: _c.replySource(),
      forward: _c.forwards,
      userName: _c.userName,
      signOff: _c.signOff?.text,
    );
    if (choice == null || !mounted) return;
    final next = _c.useWriting(choice.text, replace: choice.replace);
    _body.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
  }

  void _undoWriting() {
    final before = _c.undoWriting();
    if (before == null) return;
    _body.value = TextEditingValue(
      text: before,
      selection: TextSelection.collapsed(offset: before.length),
    );
  }

  Future<void> _discard() async {
    final confirmed = await confirmDialog(
      context,
      title: 'Discard this draft?',
      message: 'This can\'t be undone.',
      cancel: 'Keep',
      confirm: 'Discard',
      destructive: true,
    );
    if (confirmed == true && mounted) Navigator.of(context).pop(_c.discard());
  }

  Future<void> _attach() async {
    final files = await widget.pickFiles();
    if (files.isEmpty || !mounted) return;
    final added = <DraftAttachment>[];
    final refused = <String>[];
    var total = _c.draft.attachmentBytes;
    for (final file in files) {
      // Removed, not allowed, or a cloud file that won't download.
      try {
        // The size first: a file too large to send is never read.
        switch (ComposeFields.attachment(
          file.name,
          await file.length(),
          alreadyAttached: total,
        )) {
          case Invalid(:final reason):
            refused.add(reason);
          case Valid(value: final name):
            final bytes = await file.readAsBytes();
            total += bytes.length;
            added.add(
              DraftAttachment(
                fileName: name,
                mimeType: _mimeType(name),
                bytes: bytes,
              ),
            );
        }
      } on Exception catch (error) {
        refused.add(problemText('Couldn\'t read ${file.name}.', error));
      }
    }
    if (!mounted) return;
    setState(() => _attachProblem = refused.isEmpty ? null : refused.join(' '));
    if (refused.isNotEmpty) _showProblems();
    if (added.isNotEmpty) _c.addAttachments(added);
  }

  /// Files that couldn't be attached, and why.
  String? _attachProblem;

  /// The type from the file name; unknown types are sent as plain data.
  static String _mimeType(String name) {
    final dot = name.lastIndexOf('.');
    final ext = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
    return const {
          'pdf': 'application/pdf',
          'txt': 'text/plain',
          'csv': 'text/csv',
          'png': 'image/png',
          'jpg': 'image/jpeg',
          'jpeg': 'image/jpeg',
          'gif': 'image/gif',
          'webp': 'image/webp',
          'zip': 'application/zip',
          'doc': 'application/msword',
          'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
          'xls': 'application/vnd.ms-excel',
          'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
          'ppt': 'application/vnd.ms-powerpoint',
          'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
          'odt': 'application/vnd.oasis.opendocument.text',
          'ics': 'text/calendar',
        }[ext] ??
        'application/octet-stream';
  }

  String _problem(ComposeProblem problem) => switch (problem) {
    ComposeProblem.noRecipients => 'Add at least one recipient.',
    ComposeProblem.invalidRecipient =>
      'Check the addresses: one of them isn\'t an email address.',
    ComposeProblem.attachmentsTooLarge =>
      'The attachments are too large to send (at most '
          '${MailText.size(OutgoingMessages.defaultMaxAttachmentBytes)}).',
    ComposeProblem.accountMissing => 'Choose the account to send from.',
    ComposeProblem.accountNeedsSignIn =>
      'Sign in to ${_c.account?.email} on this device before sending from '
          'it.',
  };

  // Esc reaches the window only once suggestions, menus and the text
  // toolbar inside have let it pass.
  @override
  Widget build(BuildContext context) => Actions(
    actions: {
      DismissIntent: CallbackAction<DismissIntent>(
        onInvoke: (_) {
          _fromKeys(_close);
          return null;
        },
      ),
    },
    child: CallbackShortcuts(
      bindings: {
        for (final keys in _sendKeys)
          keys: () => _fromKeys(() => unawaited(_send())),
      },
      child: _window(context),
    ),
  );

  Widget _window(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_close());
      },
      // A plain surface, not a Scaffold: notices ("Sending…", "Saved to
      // Drafts") belong to the main screen, even while this one closes.
      child: Material(
        child: SafeArea(
          child: ListenableBuilder(
            // The AI's switch too: "Write with AI" shows only while on.
            listenable: Listenable.merge([
              _c,
              _c.services.ai.changes,
              _c.hints,
            ]),
            builder: (context, _) {
              final draft = _c.draft;
              final accounts = _c.accounts;
              final writing = _c.services.ai.isOn(AiFeatures.writing.id);
              // Phones: the actions (Send...) at the bottom, just above the
              // keyboard, within reach of the thumb.
              final phone =
                  MediaQuery.sizeOf(context).width < MailShell.mediumWidth;
              final width = MediaQuery.sizeOf(context).width;
              // Phones: buttons that take taps only where they show, so
              // the toggles, Attach, More and Send fit in one row.
              final compact = phone;
              // The narrowest phones: smaller buttons still.
              final size = phone && width < 400 ? CitusSize.sm : CitusSize.md;
              final actions = Padding(
                padding: phone
                    ? const EdgeInsets.fromLTRB(4, 8, 4, 4)
                    : const EdgeInsets.fromLTRB(8, 8, 12, 4),
                child: Row(
                  children: [
                    CitusButton.icon(
                      tooltip: 'Close (keeps the draft)',
                      icon: AppIcons.close,
                      compact: compact,
                      size: size,
                      onPressed: _close,
                    ),
                    if (!phone) const SizedBox(width: 4),
                    // Phones: no room for a title next to the buttons
                    // (the subject field shows it); Send keeps the edge.
                    if (phone)
                      const Spacer()
                    else
                      Expanded(
                        child: Text(
                          draft.subject.trim().isEmpty
                              ? 'New message'
                              : draft.subject,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    _Toggle(
                      tooltip: draft.requestReceipt
                          ? 'Read receipt requested (tap to cancel)'
                          : 'Ask for a read receipt',
                      label: 'Receipt',
                      labelled: !phone,
                      compact: compact,
                      size: size,
                      selected: draft.requestReceipt,
                      icon: AppIcons.receipt,
                      selectedIcon: AppIcons.receiptOn,
                      onPressed: () =>
                          _c.setRequestReceipt(!draft.requestReceipt),
                    ),
                    _Toggle(
                      key: const ValueKey('compose-follow-up'),
                      tooltip: switch (_c.followUp?.at) {
                        final at? =>
                          '${FollowUpSheet.remindsAt(context, at)} '
                              '(tap to change)',
                        null => 'Remind me if no reply',
                      },
                      label: 'Remind me',
                      labelled: !phone,
                      compact: compact,
                      size: size,
                      selected: _c.followUp != null,
                      icon: AppIcons.remind,
                      selectedIcon: AppIcons.remindOn,
                      onPressed: _chooseFollowUp,
                    ),
                    if (writing)
                      _Toggle(
                        key: const ValueKey('compose-write-with-ai'),
                        tooltip: 'Write with AI',
                        label: 'Write with AI',
                        labelled: !phone,
                        compact: compact,
                        size: size,
                        selected: false,
                        icon: AppIcons.writeWithAi,
                        selectedIcon: AppIcons.writeWithAi,
                        onPressed: _writeWithAi,
                      ),
                    CitusButton.icon(
                      tooltip: 'Attach files',
                      icon: AppIcons.attachment,
                      compact: compact,
                      size: size,
                      onPressed: _attach,
                    ),
                    // Phones: in a menu, out of the way of Attach and Send.
                    if (phone)
                      CitusMenu(
                        items: [
                          CitusMenuItem(
                            icon: AppIcons.delete,
                            onSelected: _discard,
                            child: const Text('Discard'),
                          ),
                        ],
                        builder: (context, menu) => CitusButton.icon(
                          tooltip: 'More',
                          icon: AppIcons.more,
                          compact: compact,
                          size: size,
                          onPressed: menu.toggleOpen,
                        ),
                      )
                    else
                      CitusButton.icon(
                        tooltip: 'Discard',
                        icon: AppIcons.delete,
                        compact: compact,
                        size: size,
                        onPressed: _discard,
                      ),
                    SizedBox(width: phone ? 2 : 8),
                    SendButton(
                      compact: compact,
                      size: size,
                      onSend: _send,
                      onSendLater: _sendLater,
                      // The narrowest phones: the paper plane alone
                      // (wider ones too with "Write with AI", or with
                      // larger text).
                      iconOnly:
                          width <
                          (writing ? 430 : 380) *
                              MediaQuery.textScalerOf(context)
                                  .scale(1)
                                  .clamp(1, 2),
                    ),
                  ],
                ),
              );
              // The header (From, To, Cc, Bcc, Subject, notices) scrolls
              // with the text: many recipients, large text or the keyboard
              // never squeeze the text out of sight.
              final header = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (accounts.length > 1)
                    ComposeFieldRow(
                      label: 'From',
                      child: SizedBox(
                        height: ComposeFieldRow.lineHeight(
                          CitusTokens.of(context),
                        ),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: CitusSelect<AccountId>(
                            key: const ValueKey('compose-from'),
                            value: draft.accountId,
                            size: CitusSize.sm,
                            tooltip: 'Send from',
                            options: [
                              for (final a in accounts)
                                CitusSelectOption(a.id, a.email),
                            ],
                            onChanged: _c.setAccount,
                          ),
                        ),
                      ),
                    ),
                  RecipientField(
                    label: 'To',
                    list: _c.to,
                    suggest: _c.suggest,
                    autofocus: draft.to.isEmpty,
                    trailing: CitusButton(
                      variant: CitusButtonVariant.ghost,
                      size: CitusSize.sm,
                      onPressed: _c.toggleCopies,
                      child: const Text('Cc · Bcc'),
                    ),
                  ),
                  if (_c.showCopies) ...[
                    RecipientField(
                      label: 'Cc',
                      list: _c.cc,
                      suggest: _c.suggest,
                    ),
                    RecipientField(
                      label: 'Bcc',
                      list: _c.bcc,
                      suggest: _c.suggest,
                    ),
                  ],
                  if (_c.hints.current case final hint?)
                    WritingHintLine(
                      hint: hint,
                      onClose: _c.hints.close,
                      onSendLater: _sendLater,
                      onUseAddress: _c.useSuggestedAddress,
                    ),
                  const CitusSeparator(indent: CitusSpace.l, spacing: 4),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: CitusFocusRing(
                      always: true,
                      child: TextField(
                        controller: _subject,
                        onChanged: _c.setSubject,
                        // Wraps, but stays one line of text: Enter moves
                        // on, and pasted line breaks become spaces.
                        maxLines: null,
                        keyboardType: TextInputType.text,
                        inputFormatters: [
                          FilteringTextInputFormatter.deny(
                            RegExp(r'[\r\n]+'),
                            replacementString: ' ',
                          ),
                        ],
                        textInputAction: TextInputAction.next,
                        onSubmitted: (_) => _bodyFocus.requestFocus(),
                        decoration: CitusmailTheme.bareField(
                          hintText: 'Subject',
                        ),
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                  ),
                  const Divider(),
                  if (_c.problems.isNotEmpty || _attachProblem != null)
                    Container(
                      key: _problemBox,
                      color: theme.colorScheme.errorContainer,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      // The button goes below the text when it doesn't
                      // fit beside it.
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            [
                              ..._c.problems.map(_problem),
                              ?_attachProblem,
                            ].join(' '),
                            style: TextStyle(
                              color: theme.colorScheme.onErrorContainer,
                            ),
                          ),
                          if (widget.onSignIn != null &&
                              _c.problems.contains(
                                ComposeProblem.accountNeedsSignIn,
                              ))
                            CitusButton(
                              key: const ValueKey('compose-sign-in'),
                              size: CitusSize.sm,
                              onPressed: _signIn,
                              child: const Text('Sign in'),
                            ),
                        ],
                      ),
                    ),
                  if (_c.canUndoWriting)
                    Container(
                      key: const ValueKey('writing-undo'),
                      color: theme.colorScheme.secondaryContainer,
                      padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Written with AI. Read it through before '
                              'sending.',
                              style: TextStyle(
                                color: theme.colorScheme.onSecondaryContainer,
                              ),
                            ),
                          ),
                          CitusButton(
                            variant: CitusButtonVariant.ghost,
                            size: CitusSize.sm,
                            onPressed: _undoWriting,
                            child: const Text('Undo'),
                          ),
                          CitusButton.icon(
                            tooltip: 'Keep it',
                            icon: AppIcons.close,
                            size: CitusSize.sm,
                            onPressed: _c.keepWriting,
                          ),
                        ],
                      ),
                    ),
                  if (draft.attachments.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final file in draft.attachments)
                            CitusChip(
                              icon: AppIcons.attachment,
                              label: Text(
                                '${file.fileName} · ${MailText.size(file.bytes.length)}',
                              ),
                              deleteTooltip: 'Remove ${file.fileName}',
                              onDeleted: () => _c.removeAttachment(file),
                            ),
                        ],
                      ),
                    ),
                ],
              );
              // On a wide window the fields stay a readable column in the
              // middle; the toolbar keeps the full width. Below the header:
              // what the user writes, then the sign-off, then the quote of
              // a reply; the space below focuses the text.
              final fields = CustomScrollView(
                key: const ValueKey('compose-scroll'),
                controller: _scroll,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.manual,
                slivers: [
                  SliverToBoxAdapter(child: header),
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverList.list(
                      children: [
                        CitusFocusRing(
                          always: true,
                          child: TextField(
                            controller: _body,
                            focusNode: _bodyFocus,
                            autofocus: draft.to.isNotEmpty,
                            onChanged: _c.setBody,
                            minLines: 4,
                            maxLines: null,
                            keyboardType: TextInputType.multiline,
                            textAlignVertical: TextAlignVertical.top,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              height: 1.45,
                            ),
                            decoration: CitusmailTheme.bareField(
                              hintText: 'Write your message',
                            ),
                          ),
                        ),
                        SignOffBlock(
                          menu: _signOffMenu,
                          signOff: draft.signOff,
                          signOffs: _c.signOffs,
                          onSelected: _pickSignOff,
                        ),
                        if (_quote.text.isNotEmpty)
                          CitusFocusRing(
                            always: true,
                            child: Semantics(
                              label: 'Quoted text',
                              child: TextField(
                                key: const ValueKey('compose-quote'),
                                controller: _quote,
                                onChanged: _c.setQuote,
                                maxLines: null,
                                keyboardType: TextInputType.multiline,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  height: 1.45,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                                decoration: CitusmailTheme.bareField(),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _bodyFocus.requestFocus,
                      child: const SizedBox(height: 48),
                    ),
                  ),
                ],
              );
              return Padding(
                padding: EdgeInsets.only(
                  bottom: phone ? MediaQuery.viewInsetsOf(context).bottom : 0,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!phone) ...[actions, const Divider()],
                    Expanded(
                      child: Center(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: width >= ComposePage.wideWidth
                                ? CitusmailTheme.writingWidth
                                : double.infinity,
                          ),
                          child: fields,
                        ),
                      ),
                    ),
                    if (phone) ...[const Divider(), actions],
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// A setting of the message that is on or off (a read receipt, a
/// reminder): an icon button on phones, a labelled button where there is
/// room, filled in while it is on.
final class _Toggle extends StatelessWidget {
  const _Toggle({
    super.key,
    required this.tooltip,
    required this.label,
    required this.labelled,
    required this.selected,
    required this.icon,
    required this.selectedIcon,
    required this.onPressed,
    this.compact = false,
    this.size = CitusSize.md,
  });

  final String tooltip;
  final String label;
  final bool labelled;
  final bool selected;
  final IconData icon;
  final IconData selectedIcon;
  final VoidCallback onPressed;
  final bool compact;
  final CitusSize size;

  @override
  Widget build(BuildContext context) {
    // On: the quiet fill of a secondary button.
    final variant = selected
        ? CitusButtonVariant.secondary
        : CitusButtonVariant.ghost;
    return Semantics(
      toggled: selected,
      child: labelled
          ? CitusButton(
              tooltip: tooltip,
              variant: variant,
              compact: compact,
              size: size,
              icon: selected ? selectedIcon : icon,
              onPressed: onPressed,
              child: Text(label),
            )
          : CitusButton.icon(
              tooltip: tooltip,
              variant: variant,
              compact: compact,
              size: size,
              icon: selected ? selectedIcon : icon,
              onPressed: onPressed,
            ),
    );
  }
}
