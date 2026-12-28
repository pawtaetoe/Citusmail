// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/state/validation.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/ui/ui.dart';
import '../state/mail_controller.dart';
import '../state/mail_location.dart';
import 'search_field_controller.dart';

/// Under the search field while searching: filters by sender, unread,
/// attachments and date, alone or with what was typed.
final class SearchFilterBar extends StatefulWidget {
  const SearchFilterBar({
    super.key,
    required this.controller,
    required this.searchFocus,
    required this.searchText,
  });

  final MailController controller;

  /// Focused, the bar shows before anything is searched.
  final FocusNode searchFocus;

  /// What is typed, submitted or not: the filters search for it too.
  final SearchFieldController searchText;

  @override
  State<SearchFilterBar> createState() => _SearchFilterBarState();
}

final class _SearchFilterBarState extends State<SearchFilterBar> {
  // Picking a date unfocuses the search field; the bar stays meanwhile.
  bool _menuOpen = false;

  MailController get _c => widget.controller;

  // A label too long for its row wraps rather than being cut.
  Widget _label(String text) => Text(text, maxLines: 10);

  void _filter(SearchChoices choices) =>
      _c.filterSearch(choices, text: widget.searchText.query);

  Future<void> _pickFrom(SearchChoices choices) async {
    final from = await showDialog<String>(
      context: context,
      builder: (context) => _FromDialog(initial: choices.from ?? ''),
    );
    if (from == null) return;
    _filter(choices.withFrom(from.isEmpty ? null : from));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_c.location, widget.searchFocus]),
    builder: (context, _) {
      final location = _c.location.value;
      if (location is! SearchLocation &&
          !widget.searchFocus.hasFocus &&
          !_menuOpen) {
        return const SizedBox.shrink();
      }
      final choices = location is SearchLocation
          ? location.choices
          : const SearchChoices();
      final from = choices.from;
      final period = choices.period;
      return TextFieldTapRegion(
        child: Semantics(
          container: true,
          label: 'Search filters',
          // Scrolls only when the pane is too short for every line.
          child: SingleChildScrollView(
            primary: false,
            padding: const EdgeInsets.fromLTRB(
              CitusSpace.l,
              CitusSpace.xs,
              CitusSpace.l,
              CitusSpace.xs,
            ),
            // Wraps: every filter stays in reach of a mouse.
            child: Wrap(
              spacing: CitusSpace.s,
              runSpacing: CitusSpace.s,
              children: [
                if (choices.inbox case (:final accountId))
                  CitusChip(
                    icon: AppIcons.inbox,
                    label: _label(switch (_c.accounts
                        .where((a) => a.id == accountId)
                        .firstOrNull) {
                      final account? => 'In Inbox of ${account.email}',
                      null => 'In Inbox',
                    }),
                    onDeleted: () => _filter(choices.inEveryFolder()),
                    deleteTooltip: 'Every folder',
                  ),
                CitusChip(
                  icon: AppIcons.person,
                  label: _label(from == null ? 'From…' : 'From $from'),
                  tooltip: 'Only mail from a sender',
                  onPressed: () => _pickFrom(choices),
                  onDeleted: from == null
                      ? null
                      : () => _filter(choices.withFrom(null)),
                  deleteTooltip: 'Any sender',
                ),
                CitusChip(
                  label: _label('Unread'),
                  icon: AppIcons.markUnread,
                  selected: choices.unread,
                  onSelected: (on) => _filter(choices.withUnread(on)),
                ),
                CitusChip(
                  label: _label('Has attachment'),
                  icon: AppIcons.attachment,
                  selected: choices.hasAttachment,
                  onSelected: (on) => _filter(choices.withAttachment(on)),
                ),
                CitusMenu(
                  onOpen: () => setState(() => _menuOpen = true),
                  onClose: () {
                    if (mounted) setState(() => _menuOpen = false);
                  },
                  items: [
                    CitusMenuItem(
                      checked: period == null,
                      onSelected: () => _filter(choices.withPeriod(null)),
                      child: const Text('Any time'),
                    ),
                    for (final p in SearchPeriod.values)
                      CitusMenuItem(
                        checked: period == p,
                        onSelected: () => _filter(choices.withPeriod(p)),
                        child: Text(p.label),
                      ),
                  ],
                  builder: (context, menu) => CitusChip(
                    icon: AppIcons.week,
                    label: _label(period?.label ?? 'Any time'),
                    tooltip: 'When it arrived',
                    onPressed: menu.toggleOpen,
                    onDeleted: period == null
                        ? null
                        : () => _filter(choices.withPeriod(null)),
                    deleteTooltip: 'Any time',
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Asks whose mail to show: a name or an address, or part of one.
final class _FromDialog extends StatefulWidget {
  const _FromDialog({required this.initial});

  final String initial;

  @override
  State<_FromDialog> createState() => _FromDialogState();
}

final class _FromDialogState extends State<_FromDialog> {
  late final _from = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _from.dispose();
    super.dispose();
  }

  // Empty clears the filter.
  void _done() => Navigator.pop(
    context,
    (const SearchText()(_from.text).valueOrNull ?? '').trim(),
  );

  @override
  Widget build(BuildContext context) => CitusDialog(
    title: const Text('Mail from'),
    content: TextField(
      controller: _from,
      autofocus: true,
      textInputAction: TextInputAction.search,
      inputFormatters: [
        LengthLimitingTextInputFormatter(SearchText.defaultMaxLength),
      ],
      onSubmitted: (_) => _done(),
      decoration: const InputDecoration(
        labelText: 'Name or address',
        hintText: 'Like Ada or shop.example',
      ),
    ),
    actions: [
      CitusButton(
        variant: CitusButtonVariant.outline,
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      CitusButton(onPressed: _done, child: const Text('Show')),
    ],
  );
}
