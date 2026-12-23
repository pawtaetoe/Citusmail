// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../theme/citusmail_theme.dart';

/// A sliver that folds away and back out: when [open] changes, its height
/// animates (and it fades) over [CitusMotion.fold]. [builder] makes the
/// sliver; it is not built at all while folded.
///
/// Fast with hundreds of rows: only the part that can be on screen takes
/// part (see [SliverFold]), and the rows are not rebuilt per frame.
final class FoldingSliver extends StatefulWidget {
  const FoldingSliver({super.key, required this.open, required this.builder});

  final bool open;
  final WidgetBuilder builder;

  @override
  State<FoldingSliver> createState() => _FoldingSliverState();
}

final class _FoldingSliverState extends State<FoldingSliver>
    with SingleTickerProviderStateMixin {
  late final AnimationController _progress = AnimationController(
    vsync: this,
    duration: CitusMotion.fold,
    value: widget.open ? 1 : 0,
  )..addStatusListener(_status);
  late final _curve = CurvedAnimation(
    parent: _progress,
    curve: CitusMotion.standard,
  );

  void _status(AnimationStatus status) {
    if (mounted && status.isDismissed) setState(() {});
  }

  @override
  void didUpdateWidget(FoldingSliver old) {
    super.didUpdateWidget(old);
    if (old.open == widget.open) return;
    if (CitusMotion.reduced(context)) {
      _progress.value = widget.open ? 1 : 0;
    } else if (widget.open) {
      _progress.forward();
    } else {
      _progress.reverse();
    }
  }

  @override
  void dispose() {
    _curve.dispose();
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.open && _progress.isDismissed) {
      return const SliverToBoxAdapter();
    }
    return SliverFold(
      fold: _curve,
      sliver: SliverFadeTransition(
        opacity: _progress,
        sliver: widget.builder(context),
      ),
    );
  }
}

/// Shows [fold] (0 to 1) of its sliver's height, clipped. Only the part
/// from the sliver's start to the bottom of the viewport folds; the rest
/// (off screen) goes at once, so a long section folds as fast as a short
/// one. Listens to [fold] itself: nothing is rebuilt as it moves.
final class SliverFold extends SingleChildRenderObjectWidget {
  const SliverFold({super.key, required this.fold, required Widget sliver})
    : super(child: sliver);

  final Animation<double> fold;

  @override
  RenderSliverFold createRenderObject(BuildContext context) =>
      RenderSliverFold(fold);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderSliverFold renderObject,
  ) => renderObject.fold = fold;
}

final class RenderSliverFold extends RenderProxySliver {
  RenderSliverFold(this._fold);

  Animation<double> _fold;
  final _clip = LayerHandle<ClipRectLayer>();

  set fold(Animation<double> value) {
    if (value == _fold) return;
    if (attached) {
      _fold.removeListener(markNeedsLayout);
      value.addListener(markNeedsLayout);
    }
    _fold = value;
    markNeedsLayout();
  }

  bool get _folding =>
      _fold.value < 1 && constraints.axisDirection == AxisDirection.down;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _fold.addListener(markNeedsLayout);
  }

  @override
  void detach() {
    _fold.removeListener(markNeedsLayout);
    super.detach();
  }

  @override
  void dispose() {
    _clip.layer = null;
    super.dispose();
  }

  @override
  void performLayout() {
    final child = this.child!;
    child.layout(constraints, parentUsesSize: true);
    final full = child.geometry!;
    if (!_folding || full.scrollOffsetCorrection != null) {
      geometry = full;
      return;
    }
    final seen = math.min(
      full.scrollExtent,
      constraints.scrollOffset + constraints.remainingPaintExtent,
    );
    final extent = seen * _fold.value.clamp(0, 1);
    final paint = calculatePaintOffset(constraints, from: 0, to: extent);
    geometry = SliverGeometry(
      scrollExtent: extent,
      paintExtent: math.min(paint, full.paintExtent),
      layoutExtent: math.min(paint, full.layoutExtent),
      maxPaintExtent: extent,
      hitTestExtent: math.min(paint, full.hitTestExtent),
      cacheExtent: math.min(
        calculateCacheOffset(constraints, from: 0, to: extent),
        full.cacheExtent,
      ),
      hasVisualOverflow: true,
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null || !geometry!.visible) {
      _clip.layer = null;
      return;
    }
    if (!_folding) {
      _clip.layer = null;
      context.paintChild(child!, offset);
      return;
    }
    _clip.layer = context.pushClipRect(
      needsCompositing,
      offset,
      Offset.zero & Size(constraints.crossAxisExtent, geometry!.paintExtent),
      (context, offset) => context.paintChild(child!, offset),
      oldLayer: _clip.layer,
    );
  }
}
