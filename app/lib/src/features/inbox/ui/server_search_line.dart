// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_store/mail_store.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/ui/ui.dart';
import '../state/mail_controller.dart';
import '../state/mail_location.dart';
import '../state/message_list_model.dart';

/// Above search results, when the device found little: one way to search
/// all mail on the servers (search on the device only sees the mail kept
/// here), then where that stands, in one line however many accounts.
final class ServerSearchLine extends StatelessWidget {
  const ServerSearchLine({super.key, required this.controller});

  final MailController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller.list,
    builder: (context, _) {
      final list = controller.list;
      if (list.location is! SearchLocation) return const SizedBox.shrink();
      final searching = _at(ServerSearchStatus.searching);
      final notAsked = list.offersServerSearch ? _at(null) : const <Account>[];
      final rows = searching.isNotEmpty
          ? [_searching(context, searching)]
          : [if (notAsked.isNotEmpty) _offer(notAsked), ..._outcome(context)];
      if (rows.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: rows,
        ),
      );
    },
  );

  /// The accounts whose server search stands at [status]; null: not asked.
  List<Account> _at(ServerSearchStatus? status) => [
    for (final account in controller.accounts)
      if (controller.list.serverSearches[account.id]?.status == status) account,
  ];

  void _search(List<Account> accounts) {
    for (final account in accounts) {
      controller.searchOnServer(account.id);
    }
  }

  static String _name(List<Account> accounts) => accounts.length == 1
      ? accounts.single.email
      : '${accounts.length} accounts';

  Widget _offer(List<Account> accounts) => Align(
    alignment: Alignment.centerLeft,
    child: CitusButton(
      variant: CitusButtonVariant.link,
      size: CitusSize.sm,
      icon: AppIcons.searchServer,
      onPressed: () => _search(accounts),
      child: Text(
        accounts.length == 1
            ? 'Search all of ${accounts.single.email} on the server'
            : 'Search all ${accounts.length} accounts on the server',
        overflow: TextOverflow.ellipsis,
      ),
    ),
  );

  Widget _searching(BuildContext context, List<Account> accounts) => _line(
    context,
    lead: const SizedBox.square(
      dimension: 14,
      child: CircularProgressIndicator(strokeWidth: 2),
    ),
    text: 'Searching ${_name(accounts)} on the server…',
  );

  /// Once every server answered: how much they found, and which could not
  /// be searched.
  List<Widget> _outcome(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final done = _at(ServerSearchStatus.done);
    final offline = _at(ServerSearchStatus.offline);
    final failed = _at(ServerSearchStatus.failed);
    final problems = [...offline, ...failed];
    final found = done.fold(
      0,
      (sum, a) => sum + controller.list.serverSearches[a.id]!.found,
    );
    return [
      if (found > 0)
        _line(context, text: '$found more from the server.')
      else if (done.isNotEmpty && problems.isEmpty)
        _line(context, text: 'Nothing more on the server.'),
      // One account out of reach while others answered is not "offline".
      if (offline.isNotEmpty && done.isEmpty && failed.isEmpty)
        _line(
          context,
          lead: Icon(
            AppIcons.offline,
            size: 18,
            color: colors.onSurfaceVariant,
          ),
          text:
              'You\'re offline, so the server can\'t be searched. These are '
              'the results on this device.',
          retry: offline,
        )
      else if (problems.isNotEmpty)
        _line(
          context,
          lead: Icon(AppIcons.problem, size: 18, color: colors.error),
          text: 'Couldn\'t search ${_name(problems)} on the server.',
          retry: problems,
        ),
    ];
  }

  Widget _line(
    BuildContext context, {
    Widget? lead,
    required String text,
    List<Account>? retry,
  }) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        spacing: 8,
        children: [
          ?lead,
          // Beside the icon, however many lines the text takes.
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          if (retry != null)
            CitusButton(
              variant: CitusButtonVariant.link,
              size: CitusSize.sm,
              onPressed: () => _search(retry),
              child: const Text('Try again'),
            ),
        ],
      ),
    );
  }
}
