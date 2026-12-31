// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

/// The Monday of [day]'s week, at local midnight.
DateTime mondayOf(DateTime day) =>
    DateTime(day.year, day.month, day.day - (day.weekday - 1));

/// The month a [week] (its Monday) goes under: [today]'s when today is in
/// it, else the Monday's.
DateTime monthOfWeek(DateTime week, {required DateTime today}) {
  final day = mondayOf(today) == week ? today : week;
  return DateTime(day.year, day.month);
}
