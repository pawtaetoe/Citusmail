// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:mail_store/mail_store.dart';

import '../../theme/citusmail_theme.dart';
import '../ui/ui_tokens.dart';

/// Phones: the message list, or the open message over it. Opening grows
/// the tapped row into the message (the row's surface fills the screen and
/// the message fades in on it); Back shrinks it into the row again.
///
/// The list stays, hidden, under an open message, so it is where it was
/// on the way back.
final class OpenTransition extends StatefulWidget {
  const OpenTransition({
    super.key,
    required this.message,
    required this.list,
    required this.reader,
  });

  /// The open message's id; null shows the list.
  final MessageId? message;
  final Widget list;
  final Widget reader;

  /// Called by a row about to open [message]: it grows from that row.
  static void growFrom(BuildContext row, MessageId message) =>
      row.findAncestorStateOfType<_OpenTransitionState>()?._from(row, message);

  @override
  State<OpenTransition> createState() => _OpenTransitionState();
}

final class _OpenTransitionState extends State<OpenTransition>
    with SingleTickerProviderStateMixin {
  late final AnimationController _progress = AnimationController(
    vsync: this,
    duration: CitusMotion.medium,
    value: widget.message == null ? 0 : 1,
  )..addStatusListener(_status);
  late final _curve = CurvedAnimation(
    parent: _progress,
    curve: CitusMotion.standard,
  );
  final _reader = GlobalKey();

  /// The row it grows from, in this widget's coordinates, and its message.
  Rect? _origin;
  MessageId? _originOf;

  /// The message as it last looked, while it shrinks back into its row
  /// (the reader itself is empty by then).
  ui.Image? _last;

  void _from(BuildContext row, MessageId message) {
    final box = row.findRenderObject();
    final own = context.findRenderObject();
    if (box is! RenderBox || own is! RenderBox) return;
    if (!box.hasSize || !own.hasSize) return;
    _origin = MatrixUtils.transformRect(
      box.getTransformTo(own),
      Offset.zero & box.size,
    );
    _originOf = message;
  }

  void _status(AnimationStatus status) {
    if (status.isDismissed) _dropLast();
    if (mounted) setState(() {});
  }

  void _dropLast() {
    _last?.dispose();
    _last = null;
  }

  @override
  void didUpdateWidget(OpenTransition old) {
    super.didUpdateWidget(old);
    final opening = old.message == null && widget.message != null;
    final closing = old.message != null && widget.message == null;
    if (!opening && !closing) return;
    // Opened some other way (a notification, a shortcut): no row to grow
    // from, so it rises into place instead.
    if (_originOf != (opening ? widget.message : old.message)) _origin = null;
    _dropLast();
    if (CitusMotion.reduced(context)) {
      _progress.value = opening ? 1 : 0;
      return;
    }
    if (opening) {
      _progress.forward();
    } else {
      _last = _snapshot();
      _progress.reverse();
    }
  }

  /// The reader as painted last, before it empties.
  ui.Image? _snapshot() {
    final boundary = _reader.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary || !boundary.hasSize) return null;
    try {
      return boundary.toImageSync(
        pixelRatio: MediaQuery.devicePixelRatioOf(context),
      );
    } on Object {
      // Not painted yet, or changing: it shrinks away without its content.
      return null;
    }
  }

  @override
  void dispose() {
    _dropLast();
    _curve.dispose();
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final open = widget.message != null;
    final covered = open && _progress.isCompleted;
    return LayoutBuilder(
      builder: (context, constraints) => Stack(
        fit: StackFit.expand,
        children: [
          Visibility(
            visible: !covered,
            maintainState: true,
            child: widget.list,
          ),
          if (open || !_progress.isDismissed)
            _grow(context, Offset.zero & constraints.biggest),
        ],
      ),
    );
  }

  Widget _grow(BuildContext context, Rect full) {
    final tint = ListColors.of(context).selected;
    final surface = Theme.of(context).colorScheme.surface;
    final from = _origin ?? full.translate(0, 48);
    return AnimatedBuilder(
      animation: _progress,
      child: RepaintBoundary(key: _reader, child: widget.reader),
      builder: (context, reader) {
        final done = _progress.isCompleted;
        final closing = widget.message == null;
        final t = _curve.value;
        final linear = _progress.value;
        final rect = Rect.lerp(from, full, t)!;
        // The surface shows at once and turns from the row's tint to the
        // page's; the content comes in once there is room for it.
        final surfaceAlpha = const Interval(0, 0.15).transform(linear);
        final content = const Interval(0.3, 1).transform(linear);
        final color = Color.lerp(
          tint,
          surface,
          const Interval(0, 0.5).transform(t),
        )!.withValues(alpha: done ? 0 : surfaceAlpha);
        // Taps reach the message as it opens; while it closes, the list.
        return IgnorePointer(
          ignoring: closing,
          child: ClipRRect(
            key: const ValueKey('growing-message'),
            clipper: _RRectClipper(
              RRect.fromRectAndRadius(
                rect,
                Radius.circular(CitusTokens.radiusControl * (1 - t)),
              ),
            ),
            clipBehavior: done ? Clip.none : Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: color),
                Transform.translate(
                  offset: done ? Offset.zero : rect.topLeft,
                  child: Opacity(opacity: closing ? 0 : content, child: reader),
                ),
                if (closing && _last != null)
                  Positioned(
                    left: rect.left,
                    top: rect.top,
                    width: full.width,
                    height: full.height,
                    child: RawImage(
                      key: const ValueKey('message-as-it-was'),
                      image: _last,
                      fit: BoxFit.fill,
                      opacity: AlwaysStoppedAnimation(content),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

final class _RRectClipper extends CustomClipper<RRect> {
  const _RRectClipper(this.rrect);

  final RRect rrect;

  @override
  RRect getClip(Size size) => rrect;

  @override
  bool shouldReclip(_RRectClipper oldClipper) => oldClipper.rrect != rrect;
}
