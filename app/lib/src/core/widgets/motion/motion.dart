// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The app's small animations, kept cheap: each one repaints or lays out
// only what moves, never a whole list per frame, and each is instant when
// the system asks for less motion (CitusMotion.reduced).

export 'folding_sliver.dart';
export 'open_transition.dart';
export 'reader_fade_in.dart';
export 'small_touches.dart';
export 'tab_fade_through.dart';
export 'undo_snack_bar.dart';
