// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:html/dom.dart' as dom;

/// Tells data tables from layout tables, and lists a table's rows and cells.
final class HtmlTables {
  const HtmlTables({required this.maxDepth, required this.maxCells});

  final int maxDepth;

  /// Data tables with more cells are flattened instead.
  final int maxCells;

  /// A table with header cells and a sensible size is shown as a table;
  /// layout tables (most email HTML) are flattened.
  bool isData(dom.Element table) {
    final tableRows = rows(table);
    if (tableRows.isEmpty) return false;
    var cellCount = 0;
    var headers = false;
    for (final row in tableRows) {
      for (final cell in cells(row)) {
        cellCount++;
        if (cell.localName?.toLowerCase() == 'th') headers = true;
        // Nested tables mean layout.
        if (_containsTable(cell, 0)) return false;
      }
    }
    return headers && cellCount <= maxCells;
  }

  /// Whether [element] has a table inside, looking at most [maxDepth]
  /// levels deep (the DOM library's own search is unbounded recursion).
  bool _containsTable(dom.Element element, int depth) {
    if (depth >= maxDepth) return true; // too deep to be a data table
    for (final child in element.children) {
      if (child.localName == 'table' || _containsTable(child, depth + 1)) {
        return true;
      }
    }
    return false;
  }

  static List<dom.Element> rows(dom.Element table) => [
    for (final child in table.children)
      if (child.localName == 'tr')
        child
      else if (const {'thead', 'tbody', 'tfoot'}.contains(child.localName))
        ...child.children.where((r) => r.localName == 'tr'),
  ];

  static Iterable<dom.Element> cells(dom.Element row) =>
      row.children.where((c) => c.localName == 'td' || c.localName == 'th');
}
