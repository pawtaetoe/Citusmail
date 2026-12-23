// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../theme/palette.dart';

/// The app's mark, as in the app icon (assets/icon/icon.svg): a
/// forward-leaning envelope ("citus" is Latin for fast) with a citrus flap,
/// on a flat lagoon tile. Drawn, so there is no image asset to load.
final class CitusMark extends StatelessWidget {
  const CitusMark({super.key, this.size = 24});

  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(size: Size.square(size), painter: const _MarkPainter()),
  );
}

final class _MarkPainter extends CustomPainter {
  const _MarkPainter();

  @override
  void paint(Canvas canvas, Size size) {
    // The icon's own 512-unit drawing, scaled to fit.
    final scale = size.shortestSide / 512;
    canvas.save();
    canvas.scale(scale);

    // The tile (the icon's 16-unit margin dropped, so it fills the space).
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(0, 0, 512, 512),
        const Radius.circular(120),
      ),
      Paint()..color = CitusPalette.lagoon,
    );

    // The envelope, leaning forward (skewX -14 degrees about the middle):
    // a citrus flap and a white body, the fold between them a gap.
    canvas.transform(
      Float64List.fromList([
        1, 0, 0, 0, //
        -0.2493, 1, 0, 0, //
        0, 0, 1, 0, //
        63.82, 0, 0, 1, //
      ]),
    );
    canvas.clipRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(140, 156, 372, 356),
        const Radius.circular(30),
      ),
    );
    canvas.drawPath(
      Path()..addPolygon(const [
        Offset(100, 100),
        Offset(412, 100),
        Offset(412, 127),
        Offset(256, 249),
        Offset(100, 127),
      ], true),
      Paint()..color = CitusPalette.citrus,
    );
    canvas.drawPath(
      Path()..addPolygon(const [
        Offset(100, 165),
        Offset(256, 287),
        Offset(412, 165),
        Offset(412, 400),
        Offset(100, 400),
      ], true),
      Paint()..color = Colors.white,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MarkPainter oldDelegate) => false;
}
