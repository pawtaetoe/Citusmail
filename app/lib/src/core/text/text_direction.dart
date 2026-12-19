// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/widgets.dart';
import 'package:mail_view/mail_view.dart';

/// Mail text direction for Flutter: Hebrew or Arabic mail runs right to
/// left whatever the app's own language.
extension WritingDirectionText on WritingDirection {
  TextDirection get textDirection => switch (this) {
    WritingDirection.ltr => TextDirection.ltr,
    WritingDirection.rtl => TextDirection.rtl,
  };
}

/// The direction of a line such as a subject, by its first letter; null
/// (follow the app) when it has no letters.
TextDirection? textDirectionOf(String text) =>
    WritingDirection.firstStrong(text)?.textDirection;
