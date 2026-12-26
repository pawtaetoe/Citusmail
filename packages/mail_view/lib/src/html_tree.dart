// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
// The parser has no limits of its own; these three let it be stopped.
// ignore: implementation_imports
import 'package:html/src/token.dart';
// ignore: implementation_imports
import 'package:html/src/tokenizer.dart';
// ignore: implementation_imports
import 'package:html/src/treebuilder.dart';

/// Bounds on the work of reading one HTML source, far above real mail.
final class HtmlTreeLimits {
  const HtmlTreeLimits({
    this.maxOpenElements = 300,
    this.maxElements = 300000,
    this.maxSteps = 50000000,
  });

  /// Elements nested in each other.
  final int maxOpenElements;

  /// Elements and attributes in the tree, with the copies the parser adds
  /// to repair wrongly nested tags. Bounds memory.
  final int maxElements;

  /// Elements looked at while placing tags and text, and characters copied
  /// while reading names. Bounds time.
  final int maxSteps;
}

/// An email's HTML as a tree that is never rendered.
final class HtmlTree {
  const HtmlTree._(this.document, {required this.truncated});

  /// Reads [source]. At a limit it stops and keeps the part read so far.
  factory HtmlTree.parse(
    String source, {
    HtmlTreeLimits limits = const HtmlTreeLimits(),
  }) {
    final builder = _BoundedTreeBuilder(limits);
    final parser = html.HtmlParser(
      _BoundedTokenizer(source, builder),
      tree: builder,
    );
    try {
      return HtmlTree._(parser.parse(), truncated: false);
    } on _LimitReached {
      return HtmlTree._(builder.document, truncated: true);
    }
  }

  final dom.Document document;

  /// Whether a limit cut the document.
  final bool truncated;
}

final class _LimitReached implements Exception {
  const _LimitReached();
}

/// Counts the work of each tag and text where the parser does it. Counting
/// tags in the source instead would miss the copies and the ignored ones.
final class _BoundedTreeBuilder extends TreeBuilder {
  _BoundedTreeBuilder(this._limits) : super(true);

  final HtmlTreeLimits _limits;
  int _elements = 0;
  int _steps = 0;

  // Repairing tags copies elements past insertElement; each copy goes here.
  late final _formatting = _CountedFormattingElements(this);

  @override
  ActiveFormattingElements get activeFormattingElements => _formatting;

  void countSteps(int steps) {
    _steps += steps;
    if (_steps > _limits.maxSteps) throw const _LimitReached();
  }

  void countElement(int attributes) {
    _elements += 1 + attributes;
    if (_elements > _limits.maxElements) throw const _LimitReached();
  }

  @override
  dom.Element insertElement(StartTagToken token) {
    countElement(token.data.length);
    if (openElements.length >= _limits.maxOpenElements) {
      throw const _LimitReached();
    }
    countSteps(openElements.length);
    return super.insertElement(token);
  }

  @override
  bool elementInScope(dynamic target, {String? variant}) {
    countSteps(openElements.length);
    return super.elementInScope(target, variant: variant);
  }

  // Content misplaced in a table goes before it: the caller searches the
  // siblings for the table.
  @override
  List<dom.Node?> getTableMisnestedNodePosition() {
    final position = super.getTableMisnestedNodePosition();
    countSteps(position.first?.nodes.length ?? 0);
    return position;
  }
}

final class _CountedFormattingElements extends ActiveFormattingElements {
  _CountedFormattingElements(this._builder);

  final _BoundedTreeBuilder _builder;

  @override
  void insert(int index, dom.Element? element) {
    _count(element);
    super.insert(index, element);
  }

  @override
  void operator []=(int index, dom.Element? value) {
    _count(value);
    super[index] = value;
  }

  void _count(dom.Element? element) =>
      _builder.countElement(element?.attributes.length ?? 0);
}

/// Counts a search of the open elements for every token: an end tag that
/// matches none inserts nothing. Counts names and doctype identifiers too:
/// the parser copies the whole name for each character of it.
final class _BoundedTokenizer extends HtmlTokenizer {
  _BoundedTokenizer(String super.source, this._builder);

  final _BoundedTreeBuilder _builder;
  int _nameLength = 0;

  @override
  bool moveNext() {
    _builder.countSteps(_builder.openElements.length);
    return super.moveNext();
  }

  static final _digits = '0123456789'.codeUnits.toSet();
  static final _hexDigits = '0123456789abcdefABCDEF'.codeUnits.toSet();

  /// `&#65;` and `&#x41;`. The parser reads the number as an int; one too
  /// long for that is no character, like any above U+10FFFF.
  @override
  String consumeNumberEntity(bool isHex) {
    final digits = stream.charsUntil(isHex ? _hexDigits : _digits, true);
    if (int.tryParse(digits, radix: isHex ? 16 : 10) == null) {
      if (stream.peekChar() == ';') stream.char();
      return '\uFFFD';
    }
    // Put back one by one: the stream takes no more at once.
    for (var i = digits.length - 1; i >= 0; i--) {
      stream.unget(digits[i]);
    }
    return super.consumeNumberEntity(isHex);
  }

  @override
  bool tagNameState() => _readName(super.tagNameState);

  @override
  bool doctypeNameState() => _readName(super.doctypeNameState);

  @override
  bool doctypePublicIdentifierDoubleQuotedState() =>
      _readName(super.doctypePublicIdentifierDoubleQuotedState);

  @override
  bool doctypePublicIdentifierSingleQuotedState() =>
      _readName(super.doctypePublicIdentifierSingleQuotedState);

  @override
  bool doctypeSystemIdentifierDoubleQuotedState() =>
      _readName(super.doctypeSystemIdentifierDoubleQuotedState);

  @override
  bool doctypeSystemIdentifierSingleQuotedState() =>
      _readName(super.doctypeSystemIdentifierSingleQuotedState);

  // End tags inside a title, a style and a script.
  @override
  bool rcdataEndTagNameState() => _readName(super.rcdataEndTagNameState);

  @override
  bool rawtextEndTagNameState() => _readName(super.rawtextEndTagNameState);

  @override
  bool scriptDataEndTagNameState() =>
      _readName(super.scriptDataEndTagNameState);

  @override
  bool scriptDataEscapedEndTagNameState() =>
      _readName(super.scriptDataEscapedEndTagNameState);

  /// Each call of [readCharacter] reads one; the name ends when it changes
  /// the state.
  bool _readName(bool Function() readCharacter) {
    _builder.countSteps(++_nameLength);
    final nameState = state;
    final more = readCharacter();
    if (state != nameState) _nameLength = 0;
    return more;
  }
}
