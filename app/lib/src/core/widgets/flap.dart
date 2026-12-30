// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/widgets.dart';

/// The envelope's flap: a shallow V closing a header of [color], with an
/// optional [line] along its edge.
final class Flap extends StatelessWidget {
  const Flap({super.key, required this.color, required this.depth, this.line});

  final Color color;
  final double depth;
  final Color? line;

  static const lineWidth = 1.5;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    height: depth,
    child: CustomPaint(painter: _FlapPainter(color, line)),
  );
}

final class _FlapPainter extends CustomPainter {
  const _FlapPainter(this.color, this.line);

  final Color color;
  final Color? line;

  @override
  void paint(Canvas canvas, Size size) {
    final edge = Path()
      ..lineTo(size.width / 2, size.height)
      ..lineTo(size.width, 0);
    canvas.drawPath(Path.from(edge)..close(), Paint()..color = color);
    if (line case final line?) {
      canvas.drawPath(
        edge,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = Flap.lineWidth
          ..strokeJoin = StrokeJoin.round
          ..color = line,
      );
    }
  }

  @override
  bool shouldRepaint(_FlapPainter old) =>
      old.color != color || old.line != line;
}
