// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ui_tokens.dart';

/// A text field with its [label] above it (a form's), a muted
/// [description] or an [error] under it, and the shared look: a 1px
/// border, 8dp corners, as tall as a button, and the focus ring while
/// typing in it.
///
/// Every [TextField] in the app has the same box through the theme
/// ([decorationTheme]); use this where a field has a label.
final class CitusInput extends StatelessWidget {
  const CitusInput({
    super.key,
    this.controller,
    this.focusNode,
    this.label,
    this.hint,
    this.description,
    this.error,
    this.icon,
    this.suffix,
    this.obscureText = false,
    this.autofocus = false,
    this.enabled = true,
    this.readOnly = false,
    this.keyboardType,
    this.textInputAction,
    this.autofillHints,
    this.inputFormatters,
    this.maxLines = 1,
    this.minLines,
    this.maxLength,
    this.onChanged,
    this.onSubmitted,
    this.fieldKey,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String? label;
  final String? hint;
  final String? description;
  final String? error;

  /// An icon at the start of the box.
  final IconData? icon;

  /// A widget at the end of the box (a "show password" button).
  final Widget? suffix;
  final bool obscureText;
  final bool autofocus;
  final bool enabled;
  final bool readOnly;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final Iterable<String>? autofillHints;
  final List<TextInputFormatter>? inputFormatters;
  final int? maxLines;
  final int? minLines;
  final int? maxLength;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// A key for the [TextField] itself.
  final Key? fieldKey;

  /// The box of every text field: the theme's input decoration.
  static InputDecorationTheme decorationTheme(
    ColorScheme colors,
    TextTheme text,
    CitusTokens tokens,
  ) {
    OutlineInputBorder border(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: const BorderRadius.all(
            Radius.circular(CitusTokens.radiusControl),
          ),
          borderSide: BorderSide(color: color, width: width),
        );
    // As tall as a button of the same density, for one line of body
    // text (14 x 1.45): the padding makes up the rest.
    final vertical = (tokens.height() - 20) / 2;
    return InputDecorationTheme(
      filled: true,
      fillColor: colors.brightness == Brightness.light
          ? colors.surfaceContainerLowest
          : colors.surfaceContainerLow,
      hoverColor: Colors.transparent,
      isDense: true,
      contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: vertical),
      hintStyle: text.bodyMedium?.copyWith(color: tokens.mutedForeground),
      helperStyle: text.bodySmall?.copyWith(color: tokens.mutedForeground),
      prefixIconColor: tokens.mutedForeground,
      suffixIconColor: tokens.mutedForeground,
      prefixIconConstraints: BoxConstraints(
        minWidth: tokens.height(),
        minHeight: tokens.height(CitusSize.sm),
      ),
      border: border(tokens.input),
      enabledBorder: border(tokens.input),
      disabledBorder: border(tokens.border),
      focusedBorder: border(colors.primary, CitusTokens.ringWidth),
      errorBorder: border(colors.error),
      focusedErrorBorder: border(colors.error, CitusTokens.ringWidth),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = CitusTokens.of(context);
    final field = TextField(
      key: fieldKey,
      controller: controller,
      focusNode: focusNode,
      obscureText: obscureText,
      autofocus: autofocus,
      enabled: enabled,
      readOnly: readOnly,
      keyboardType: keyboardType,
      textInputAction: textInputAction,
      autofillHints: autofillHints,
      inputFormatters: inputFormatters,
      maxLines: obscureText ? 1 : maxLines,
      minLines: minLines,
      maxLength: maxLength,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      style: theme.textTheme.bodyMedium,
      decoration: InputDecoration(
        hintText: hint,
        helperText: error == null ? description : null,
        helperMaxLines: 3,
        errorText: error,
        errorMaxLines: 3,
        prefixIcon: icon == null ? null : Icon(icon, size: tokens.iconSize()),
        suffixIcon: suffix,
      ),
    );
    if (label == null) return field;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label!,
          style: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 6),
        Semantics(label: label, child: field),
      ],
    );
  }
}
