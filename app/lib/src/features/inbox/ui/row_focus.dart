// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:mail_store/mail_store.dart';

import '../../../core/widgets/ui/ui.dart';
import '../../organise/ui/follow_ups_list.dart';
import '../state/mail_controller.dart';
import 'message_tile.dart';

/// The keyboard focus of one message row.
final class RowFocusNode extends FocusNode {
  RowFocusNode(this._message) : super(debugLabel: 'message row');

  final StoredMessage Function() _message;

  StoredMessage get message => _message();
}

/// The message a key is meant for. Not [clear]: a key must do nothing.
typedef KeyAim = ({bool clear, StoredMessage? message});

/// The row the keyboard was on, and the rows around it at that time.
typedef _Place = ({RowFocusNode node, MessageId id, List<MessageId> order});

/// Follows the keyboard through the message rows, so a key acts only on the
/// row with a visible focus ring, or else on the open message.
final class RowFocus {
  RowFocus(this._c, this._shell);

  void follow() => FocusManager.instance.addListener(_track);

  final MailController _c;

  /// The node around the whole mail window.
  final FocusNode _shell;

  _Place? _place;

  /// The row under the keyboard went away by itself (a sync, scrolling).
  _Place? _lost;

  /// The user is acting now: a row that goes, goes by their choice.
  bool _acting = false;

  /// The message open as they acted.
  MessageId? _openThen;

  /// The keyboard was in a dialog, a menu or another page.
  bool _away = false;

  void dispose() => FocusManager.instance.removeListener(_track);

  /// The row in focus, also when a button inside it has the focus.
  RowFocusNode? get _focused {
    final node = FocusManager.instance.primaryFocus;
    if (node == null || !_shell.hasFocus) return null;
    return node is RowFocusNode
        ? node
        : node.ancestors.whereType<RowFocusNode>().firstOrNull;
  }

  /// A "no reply yet" row in focus: it stands for a message too.
  static FollowUpTile? get _followUp => FocusManager
      .instance
      .primaryFocus
      ?.context
      ?.findAncestorWidgetOfExactType<FollowUpTile>();

  static bool _built(RowFocusNode node) => node.context?.mounted ?? false;

  static RenderBox? _boxOf(RowFocusNode node) {
    if (!_built(node)) return null;
    final box = node.context?.findRenderObject();
    return box is RenderBox && box.attached && box.hasSize ? box : null;
  }

  /// The rows built now, from the top down (without the lists' unseen
  /// prototype).
  List<RowFocusNode> get _rows {
    final rows = [
      for (final node in _shell.descendants.whereType<RowFocusNode>())
        if (_boxOf(node) case final box?
            when node.message.id != MessageTile.prototype.id)
          (node: node, top: box.localToGlobal(Offset.zero).dy),
    ]..sort((a, b) => a.top.compareTo(b.top));
    return [for (final row in rows) row.node];
  }

  /// Whether the middle of the row shows, not scrolled away or covered by a
  /// header.
  static bool _inView(RowFocusNode node) {
    final row = _boxOf(node);
    final view = RenderAbstractViewport.maybeOf(row);
    if (row == null || view is! RenderBox) return false;
    final list = view as RenderBox;
    final middle = row.localToGlobal(
      row.size.center(Offset.zero),
      ancestor: list,
    );
    final hit = BoxHitTestResult();
    list.hitTest(hit, position: middle);
    return hit.path.any((entry) => entry.target == row);
  }

  static void _reveal(RowFocusNode node) {
    for (final policy in const [
      ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    ]) {
      unawaited(
        Scrollable.ensureVisible(node.context!, alignmentPolicy: policy),
      );
    }
  }

  _Place _placeOf(RowFocusNode node) => (
    node: node,
    id: node.message.id,
    order: [for (final row in _rows) row.message.id],
  );

  void _goTo(RowFocusNode node) {
    _place = _placeOf(node);
    _lost = null;
    node.requestFocus();
  }

  /// To the open message's row, or off the rows when it isn't in view.
  void _goToOpen() {
    final open = _c.selected?.id;
    final row = _rows
        .where((r) => r.message.id == open && _inView(r))
        .firstOrNull;
    if (row != null) return _goTo(row);
    _place = null;
    _lost = null;
    _shell.requestFocus();
  }

  void _track() {
    // Only a menu's keys go to the menu; its row stays the place.
    if (!_shell.hasFocus || CitusMenu.hasKeyboard) {
      _away = true;
      return;
    }
    final back = _away;
    _away = false;
    final place = _place;
    if (place != null && !_built(place.node)) {
      _place = null;
      return _rowGone(place);
    }
    // What was picked there is done before the next frame.
    if (back) acting();
    final node = _focused;
    if (node == place?.node && node != null) return;
    if (node == null) {
      _place = null;
      if (!_shell.hasPrimaryFocus) _lost = null;
      return;
    }
    _place = _placeOf(node);
    _lost = null;
  }

  void _rowGone(_Place place) {
    final rows = _rows;
    final same = rows.where((r) => r.message.id == place.id).firstOrNull;
    // Only moved, as new mail arrived above it.
    if (same != null) return _goTo(same);
    // Not in the list any more, but still the message being read.
    if (place.id == _c.selected?.id) return _goToOpen();
    if (_acting) {
      if (place.id == _openThen) return _goToOpen();
      final next = _nearest(place, rows);
      if (next == null) return _goToOpen();
      _goTo(next);
      return _reveal(next);
    }
    _shell.requestFocus();
    _lost = place;
  }

  /// The row that came after [place], else the one before it.
  static RowFocusNode? _nearest(_Place place, List<RowFocusNode> rows) {
    final at = place.order.indexOf(place.id);
    for (final id in [
      ...place.order.skip(at + 1),
      ...place.order.take(at < 0 ? 0 : at).toList().reversed,
    ]) {
      final row = rows.where((r) => r.message.id == id).firstOrNull;
      if (row != null) return row;
    }
    return null;
  }

  /// Call as the user acts: if their row goes now, the keyboard moves on to
  /// the next one.
  void acting() {
    if (_place case final place? when _built(place.node)) {
      _place = _placeOf(place.node);
    }
    _acting = true;
    _openThen = _c.selected?.id;
    // Focus changes are told before this completes.
    unawaited(WidgetsBinding.instance.endOfFrame.then((_) => _acting = false));
  }

  /// What a key pressed now is meant for. When that isn't clear, the row it
  /// may be is brought into view, for the next key.
  KeyAim aim() {
    final open = (clear: true, message: _c.selected);
    const unclear = (clear: false, message: null);
    final row = _focused;
    if (!KeyboardRing.shownBeforeKey) {
      _lost = null;
      // Or the ring would now show on a row the key isn't for.
      if (row != null &&
          _c.selected != null &&
          row.message.id != open.message?.id) {
        _goToOpen();
      }
      return open;
    }
    if (_lost case final lost?) {
      final rows = _rows;
      final near =
          rows.where((r) => r.message.id == lost.id).firstOrNull ??
          _nearest(lost, rows) ??
          rows.where(_inView).firstOrNull;
      _lost = null;
      if (near != null) {
        _goTo(near);
        _reveal(near);
      }
      return unclear;
    }
    if (row != null) {
      if (_inView(row)) return (clear: true, message: row.message);
      _reveal(row);
      return unclear;
    }
    if (_followUp case final tile?) {
      return tile.row.message?.id == _c.selected?.id ? open : unclear;
    }
    return open;
  }

  /// After J or K: off the old row, to the one now open.
  void followOpen() {
    if (_focused != null || _lost != null || _followUp != null) _goToOpen();
  }

  /// Opens the menu of [meant]'s row, when the keyboard is on it.
  void openMenu(StoredMessage? meant) {
    // Reading, with nothing else in focus: the open message's row.
    if (_shell.hasPrimaryFocus) _goToOpen();
    final place = _place;
    if (place == null || place.id != meant?.id || !_built(place.node)) return;
    Actions.invoke(place.node.context!, const RowMenuIntent());
  }
}

/// The menu key on a row: its menu.
final class RowMenuIntent extends Intent {
  const RowMenuIntent();
}
