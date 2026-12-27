// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../../core/state/validation.dart';
import '../state/mail_location.dart';

// The search box's words, shared with the filters beside it.
// - Kept while the box loses focus or is rebuilt.
// - A search started elsewhere writes its words here.
// - Leaving the search empties it.
final class SearchFieldController extends TextEditingController {
  SearchFieldController(this._location) {
    _location.addListener(_follow);
    _follow();
  }

  final ValueListenable<MailLocation> _location;

  // The words as a search takes them.
  String get query => (const SearchText()(text).valueOrNull ?? '').trim();

  void _follow() {
    switch (_location.value) {
      case SearchLocation(text: final searched):
        if (searched != query) text = searched;
      case _:
        clear();
    }
  }

  @override
  void dispose() {
    _location.removeListener(_follow);
    super.dispose();
  }
}
