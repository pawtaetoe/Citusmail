// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/ui/ui.dart';

/// The earlier message repeated under a reply, folded behind "Show quoted
/// text". Only the view folds: replying and forwarding keep it all.
final class QuotedText extends StatefulWidget {
  const QuotedText({super.key, required this.child});

  final Widget child;

  @override
  State<QuotedText> createState() => _QuotedTextState();
}

final class _QuotedTextState extends State<QuotedText>
    with AutomaticKeepAliveClientMixin {
  bool _shown = false;

  /// Unfolded, it stays so when scrolled away.
  @override
  bool get wantKeepAlive => _shown;

  void _toggle() {
    setState(() => _shown = !_shown);
    updateKeepAlive();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          expanded: _shown,
          child: CitusButton(
            variant: CitusButtonVariant.outline,
            icon: _shown ? AppIcons.collapse : AppIcons.expand,
            onPressed: _toggle,
            child: Text(_shown ? 'Hide quoted text' : 'Show quoted text'),
          ),
        ),
        const SizedBox(height: 10),
        if (_shown) widget.child,
      ],
    );
  }
}
