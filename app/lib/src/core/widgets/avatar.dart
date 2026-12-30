// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_icons.dart';
import '../theme/citusmail_theme.dart';

/// The sender's stamp: initials on a color picked from their address. Never
/// a downloaded picture: services like Gravatar would learn who you read.
final class Avatar extends StatelessWidget {
  const Avatar({
    super.key,
    required this.name,
    required this.address,
    this.size = _width,
    this.selected = false,
  }) : icon = null;

  /// A grey stamp with an icon, where there is no sender.
  const Avatar.blank({
    super.key,
    required IconData this.icon,
    this.size = _width,
  }) : name = '',
       address = '',
       selected = false;

  final String name;
  final String address;

  /// The width beside 16 px text.
  final double size;

  /// A lagoon stamp with a check.
  final bool selected;

  /// The blank stamp's icon.
  final IconData? icon;

  static const _width = 40.0;

  // The stamp grows with text up to this.
  static const _maxScale = 1.4;

  /// The space a stamp takes at the current text size.
  static Size sizeOf(BuildContext context, [double size = _width]) {
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final width = size * math.min(scale, _maxScale);
    return Size(width, width * 6 / 5);
  }

  String get _initials {
    final words = name
        .replaceAll(RegExp(r'[<>"@].*'), '')
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) {
      return address.isEmpty ? '?' : address.characters.first.toUpperCase();
    }
    final first = words.first.characters.first;
    final last = words.length > 1 ? words.last.characters.first : '';
    return (first + last).toUpperCase();
  }

  // A stable color per address (not Object.hash, which differs per run).
  Color get _hue {
    var hash = 0;
    for (final unit in address.toLowerCase().codeUnits) {
      hash = (hash * 31 + unit) & 0x7FFFFFFF;
    }
    return CitusPalette.avatars[hash % CitusPalette.avatars.length];
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final box = sizeOf(context, size);
    final (fill, ink) = icon != null
        ? (colors.envelope, colors.onSurfaceVariant)
        : selected
        ? (colors.primary, colors.onPrimary)
        : (_hue, CitusPalette.onStamp);
    final mark = icon ?? (selected ? AppIcons.done : null);
    return ExcludeSemantics(
      // Keeps the shape where a parent allows less room.
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: CustomPaint(
          size: box,
          painter: _StampPainter(
            fill: fill,
            frame: icon != null ? colors.outline : ink.withValues(alpha: 0.4),
          ),
          child: SizedBox.fromSize(
            size: box,
            child: Padding(
              // Inside the frame.
              padding: EdgeInsets.all(box.width / 8 + 1),
              child: Center(
                child: mark != null
                    ? Icon(mark, size: box.width / 2, color: ink)
                    : FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          _initials,
                          maxLines: 1,
                          // The stamp's size already follows the text scale.
                          textScaler: TextScaler.noScaling,
                          style: CitusmailTheme.condensed(
                            TextStyle(
                              color: ink,
                              fontSize: box.width * 0.42,
                              fontWeight: FontWeight.w700,
                              height: 1.2,
                            ),
                          ),
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A perforated stamp with a thin frame. The notches are cut out of the
/// fill, so whatever lies behind shows through.
final class _StampPainter extends CustomPainter {
  const _StampPainter({required this.fill, required this.frame});

  final Color fill;
  final Color frame;

  @override
  void paint(Canvas canvas, Size size) {
    // Notches sit about a seventh of the width apart, corners included.
    final across = size.width / 7;
    final rows = (size.height / across).round();
    final down = size.height / rows;
    final radius = size.width * 0.0425;
    final notches = Path();
    void notch(double x, double y) =>
        notches.addOval(Rect.fromCircle(center: Offset(x, y), radius: radius));
    for (var i = 0; i <= 7; i++) {
      notch(i * across, 0);
      notch(i * across, size.height);
    }
    for (var i = 1; i < rows; i++) {
      notch(0, i * down);
      notch(size.width, i * down);
    }
    canvas.drawPath(
      Path.combine(
        PathOperation.difference,
        Path()..addRect(Offset.zero & size),
        notches,
      ),
      Paint()..color = fill,
    );
    canvas.drawRect(
      (Offset.zero & size).deflate(size.width / 8 + 0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..color = frame,
    );
  }

  @override
  bool shouldRepaint(_StampPainter old) =>
      old.fill != fill || old.frame != frame;
}
