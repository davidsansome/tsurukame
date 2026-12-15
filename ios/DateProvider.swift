// Copyright David Sansome
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import Foundation

protocol DateProvider {
  var now: Date { get }
  var calendar: Calendar { get }
  var timeZone: TimeZone { get }
  var locale: Locale { get }
}

extension DateProvider {
  func dateFormatter(dateStyle: DateFormatter.Style = .none,
                     timeStyle: DateFormatter.Style = .none) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.timeZone = timeZone
    formatter.locale = locale
    formatter.dateStyle = dateStyle
    formatter.timeStyle = timeStyle
    return formatter
  }

  func dateFormatter(template: String) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.timeZone = timeZone
    formatter.locale = locale
    formatter.setLocalizedDateFormatFromTemplate(template)
    return formatter
  }

  func dateComponentsFormatter(unitsStyle: DateComponentsFormatter.UnitsStyle = .abbreviated)
    -> DateComponentsFormatter {
    let formatter = DateComponentsFormatter()
    formatter.calendar = calendar
    formatter.unitsStyle = unitsStyle
    return formatter
  }
}

struct SystemDateProvider: DateProvider {
  var now: Date { Date() }
  var calendar: Calendar { Calendar.current }
  var timeZone: TimeZone { TimeZone.current }
  var locale: Locale { Locale.current }
}

struct FixedDateProvider: DateProvider {
  var now: Date
  var calendar: Calendar
  var timeZone: TimeZone
  var locale: Locale

  init(now: Date,
       timeZone: TimeZone = TimeZone(secondsFromGMT: 0)!,
       locale: Locale = Locale(identifier: "en_US_POSIX")) {
    self.now = now
    self.timeZone = timeZone
    self.locale = locale
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = timeZone
    cal.locale = locale
    calendar = cal
  }
}
