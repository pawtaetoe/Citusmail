// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../../../core/state/validation.dart';
import '../../../core/widgets/ui/ui.dart';

/// What a [AiNumbersDialog] gives back: the numbers (null where a field
/// was left empty), or Reset.
typedef AiNumbers = ({bool reset, List<double?> values});

/// Asks for amounts in dollars (the monthly limit, a model's prices).
final class AiNumbersDialog extends StatefulWidget {
  const AiNumbersDialog({
    super.key,
    required this.title,
    required this.fields,
    required this.max,
    this.text,
    this.allowEmpty = false,
    this.canReset = false,
  });

  final String title;
  final String? text;

  /// Each field's label and value.
  final List<(String, double?)> fields;

  /// The highest amount in each field.
  final double max;

  /// Whether a field may be left empty (no limit).
  final bool allowEmpty;
  final bool canReset;

  static String number(double n) =>
      n == n.roundToDouble() ? n.toStringAsFixed(0) : n.toString();

  @override
  State<AiNumbersDialog> createState() => _AiNumbersDialogState();
}

final class _AiNumbersDialogState extends State<AiNumbersDialog> {
  late final _fields = [
    for (final (_, value) in widget.fields)
      TextEditingController(
        text: value == null ? '' : AiNumbersDialog.number(value),
      ),
  ];
  @override
  void initState() {
    super.initState();
    for (final f in _fields) {
      f.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final f in _fields) {
      f.dispose();
    }
    super.dispose();
  }

  /// Never NaN or infinite: a limit of NaN would never be reached.
  Amount get _amount => Amount(max: widget.max);

  /// A field's amount (null when empty and that is allowed), or why not.
  Validated<double?> _check(TextEditingController field) =>
      field.text.trim().isEmpty && widget.allowEmpty
      ? const Valid(null)
      : _amount(field.text);

  /// Every field's amount, or null while one is not an amount.
  List<double?>? get _values {
    final values = <double?>[];
    for (final f in _fields) {
      switch (_check(f)) {
        case Valid(:final value):
          values.add(value);
        case Invalid():
          return null;
      }
    }
    return values;
  }

  void _save() {
    if (_values case final values?) {
      Navigator.pop(context, (reset: false, values: values));
    }
  }

  @override
  Widget build(BuildContext context) => CitusDialog(
    title: Text(widget.title),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.text case final text?) ...[
          Text(text),
          const SizedBox(height: 12),
        ],
        for (final (i, (label, _)) in widget.fields.indexed) ...[
          if (i > 0) const SizedBox(height: 12),
          TextField(
            key: ValueKey('ai-number-$i'),
            controller: _fields[i],
            autofocus: i == 0,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onSubmitted: (_) => _save(),
            decoration: InputDecoration(
              prefixText: '\$ ',
              labelText: label,
              // Nothing typed yet is not a mistake yet.
              errorText: _fields[i].text.trim().isEmpty
                  ? null
                  : _check(_fields[i]).reason,
            ),
          ),
        ],
      ],
    ),
    actions: [
      if (widget.canReset)
        CitusButton(
          variant: CitusButtonVariant.outline,
          onPressed: () =>
              Navigator.pop(context, (reset: true, values: <double?>[])),
          child: const Text('Reset'),
        ),
      CitusButton(
        variant: CitusButtonVariant.outline,
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      CitusButton(
        key: const ValueKey('ai-number-save'),
        onPressed: _values == null ? null : _save,
        child: const Text('Save'),
      ),
    ],
  );
}
