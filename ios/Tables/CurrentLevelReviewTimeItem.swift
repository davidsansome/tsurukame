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
import WaniKaniAPI

func createCurrentLevelReviewTimeItem(services: TKMServices,
                                      currentLevelAssignments: [TKMAssignment]) -> TableModelItem {
  let finish = calculateCurrentLevelReviewTime(services: services,
                                               currentLevelAssignments: currentLevelAssignments)

  let title = "Next level-up review"
  let now = services.dateProvider.now
  var subtitle: String
  if finish < now {
    subtitle = "Now"
  } else if finish == Date.distantFuture {
    subtitle = "N/A"
  } else {
    subtitle = intervalString(finish, dateProvider: services.dateProvider)
  }

  return BasicModelItem(style: .value1, title: title, subtitle: subtitle)
}

private func calculateCurrentLevelReviewTime(services: TKMServices,
                                             currentLevelAssignments: [TKMAssignment]) -> Date {
  var guruDates = [Date]()
  var reviewDates = [Date]()

  for assignment in currentLevelAssignments {
    if assignment.subjectType != .kanji {
      continue
    }
    if !assignment.hasAvailableAt {
      // This kanji is locked, but it might not be essential for level-up
      guruDates.append(Date.distantFuture)
      continue
    }
    guard let subject = services.localCachingClient.getSubject(id: assignment.subjectID),
          let guruDate = assignment.guruDate(subject: subject,
                                             now: services.dateProvider.now,
                                             calendar: services.dateProvider.calendar) else {
      continue
    }
    guruDates.append(guruDate)
  }

  // Sort the list of dates and remove the most distant 10%.
  guruDates = Array(guruDates.sorted().dropLast(Int(Double(guruDates.count) * 0.1)))
  let levelKanjiUnlocked = guruDates.last != nil ? (guruDates.last! != Date.distantFuture) : true

  for assignment in currentLevelAssignments {
    if assignment.hasPassedAt || assignment
      .subjectType == .vocabulary || (levelKanjiUnlocked && assignment.subjectType == .radical) {
      continue
    }
    if let reviewDate = assignment.reviewDate(now: services.dateProvider.now,
                                              calendar: services.dateProvider.calendar) {
      if !assignment.isLessonStage {
        reviewDates.append(reviewDate)
      }
    }
  }

  // Sort the list of dates
  reviewDates.sort()

  if let firstReviewDate = reviewDates.first {
    return firstReviewDate
  }
  return Date.distantFuture
}

private func intervalString(_ date: Date, dateProvider: DateProvider) -> String {
  let formatter = dateProvider.dateComponentsFormatter(unitsStyle: .abbreviated)

  let componentsBitMask: Set = [Calendar.Component.day, Calendar.Component.hour,
                                Calendar.Component.minute]
  var components = dateProvider.calendar.dateComponents(componentsBitMask, from: dateProvider.now,
                                                        to: date)

  if !Settings.showMinutesForNextLevelUpReview {
    // Only show minutes after there are no hours left.
    if let hour = components.hour, hour > 0 {
      components.minute = 0
    }
  }

  return formatter.string(from: components)!
}
