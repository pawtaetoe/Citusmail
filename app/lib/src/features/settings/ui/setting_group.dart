// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../../services/ai_assistant.dart';
import '../../reader/ui/link_opener.dart';

/// How the AI assistant is set up, in one line.
final class AiStatus extends StatelessWidget {
  const AiStatus({super.key, required this.ai});

  final AiAssistant ai;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: ai.changes,
    builder: (context, _, _) => Text(switch (ai.features.defaultChoice) {
      final c? when ai.providerSettings.isConfigured(c.provider) =>
        'With ${c.provider.label}, ${c.model}',
      _ => 'Off. Your own key for Claude, GPT, Gemini, Meta Muse, or a local model',
    }),
  );
}

/// A heading that names a group of settings, and says what is in it.
final class SettingGroup extends StatelessWidget {
  const SettingGroup(
    this.text, {
    super.key,
    this.description,
    this.first = false,
  });

  final String text;
  final String? description;

  /// The first group has no line above it.
  final bool first;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!first) const Divider(height: 1, indent: 16, endIndent: 16),
        Semantics(
          header: true,
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, first ? 8 : 20, 16, 6),
            child: Text(
              text,
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
          ),
        ),
        if (description case final description?)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Text(
              description,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }
}

/// A setting's explanation: one short line, and the rest folded behind
/// "Learn more", so the page reads as a list of settings rather than a
/// wall of text.
final class SettingExplained extends StatefulWidget {
  const SettingExplained(this.summary, {super.key, this.more, this.about});

  final String summary;
  final String? more;

  /// The setting's name, so "Learn more" says what it is about to a
  /// screen reader (a page can hold several).
  final String? about;

  @override
  State<SettingExplained> createState() => _ExplainedState();
}

final class _ExplainedState extends State<SettingExplained> {
  bool _open = false;

  void _toggle() => setState(() => _open = !_open);

  @override
  Widget build(BuildContext context) {
    final more = widget.more;
    if (more == null) return Text(widget.summary);
    final label = _open ? 'Show less' : 'Learn more';
    final spoken = switch (widget.about) {
      final about? => '$label about $about',
      null => label,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.summary),
        if (_open)
          Padding(padding: const EdgeInsets.only(top: 4), child: Text(more)),
        // The tile merges everything in it into one node whose double-tap
        // flips the switch, so a screen reader reaches this as one of the
        // tile's actions instead of as a button of its own.
        Semantics(
          customSemanticsActions: {
            CustomSemanticsAction(label: spoken): _toggle,
          },
          child: ExcludeSemantics(
            // Not compact: a finger gets the full 48dp, so a near miss
            // doesn't flip the switch.
            child: CitusButton(
              variant: CitusButtonVariant.link,
              size: CitusSize.sm,
              flush: true,
              onPressed: _toggle,
              child: Text(label),
            ),
          ),
        ),
      ],
    );
  }
}

/// The privacy policy on the app's website (also in docs/privacy-policy.md).
final privacyPolicyUrl = Uri.parse(
  'https://citusmail.fluminaris.com/privacy-policy',
);

/// The terms of service on the app's website (docs/terms-of-service.md).
final termsOfServiceUrl = Uri.parse(
  'https://citusmail.fluminaris.com/terms-of-service',
);

/// A page on the app's website, opened in the browser after the usual
/// "Open this link?" question.
final class WebPageTile extends StatelessWidget {
  const WebPageTile({
    super.key,
    required this.icon,
    required this.title,
    required this.page,
  });

  final IconData icon;
  final String title;
  final Uri page;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon),
    title: Text(title),
    subtitle: Text(
      '${page.host}${page.path}',
      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
    trailing: const Icon(AppIcons.openExternal),
    onTap: () => LinkOpener.open(context, page, onMailto: (_) {}),
  );
}
