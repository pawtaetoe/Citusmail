// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

/// The [characters] (as in a character class) a text ends with. Tried only
/// where a run of them starts: a plain `[...]+$` tries each character of
/// every run, so one long run takes its length squared.
RegExp trailingRun(String characters) =>
    RegExp('(?<![$characters])[$characters]+\$');
