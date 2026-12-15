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

import WaniKaniAPI
import XCTest

final class DateProviderAndFakeClientTest: XCTestCase {
  func testFixedDateProviderFormattingIsDeterministic() {
    // 2025-06-15 14:30:00 UTC
    let fixedDate = Date(timeIntervalSince1970: 1_749_997_800)
    let provider = FixedDateProvider(now: fixedDate)

    XCTAssertEqual(provider.now, fixedDate)
    XCTAssertEqual(provider.timeZone.secondsFromGMT(), 0)

    let hourFormatter = provider.dateFormatter(template: "ha")
    let formattedHour = hourFormatter.string(from: fixedDate)
      .replacingOccurrences(of: "\u{202F}", with: " ")
    XCTAssertEqual(formattedHour, "2 PM")

    let componentsFormatter = provider.dateComponentsFormatter(unitsStyle: .abbreviated)
    let target = fixedDate.addingTimeInterval(2 * 86400 + 3 * 3600)
    let components = provider.calendar.dateComponents([.day, .hour], from: fixedDate, to: target)
    XCTAssertEqual(componentsFormatter.string(from: components), "2d 3h")
  }

  func testFakeLocalCachingClientDefaultsAndMutations() {
    let client = FakeLocalCachingClient()

    XCTAssertEqual(client.getUserInfo()?.username, "Fred")
    XCTAssertEqual(client.availableLessonCount, 10)
    XCTAssertEqual(client.availableReviewCount, 4)
    XCTAssertEqual(client.guruKanjiCount, 864)
    XCTAssertEqual(client.apprenticeCount, 86)
    XCTAssertEqual(client.srsCategoryCounts, [86, 120, 485, 786, 2056])
    XCTAssertEqual(client.recentLessonCount, 0)
    XCTAssertEqual(client.leechCount, 0)
    XCTAssertEqual(client.excludedCount(), 0)
    XCTAssertEqual(client.getRecentMistakesCount(), 0)
    XCTAssertTrue(client.getAllBurnedAssignments().isEmpty)
    XCTAssertTrue(client.getAllLevelProgressions().isEmpty)
    XCTAssertTrue(client.hasCompletedPreviousLevel())
    XCTAssertFalse(client.getAllSubjects().isEmpty)
    XCTAssertNotNil(client.getSubject(id: 743))
    XCTAssertEqual(client.getSubject(japanese: "酒", type: .kanji)?.id, 743)
    XCTAssertEqual(client.levelOf(subjectId: 743), 10)
    XCTAssertTrue(client.isValid(subjectId: 743))

    // Mutating fixture properties invalidates @Cached values.
    client.lessonCount = 0
    client.reviewComposition = []
    client.apprentice = 150
    client.guruKanji = 100
    XCTAssertEqual(client.availableLessonCount, 0)
    XCTAssertEqual(client.availableReviewCount, 0)
    XCTAssertEqual(client.apprenticeCount, 150)
    XCTAssertEqual(client.guruKanjiCount, 100)

    var material = TKMStudyMaterials()
    material.subjectID = 743
    material.meaningNote = "Test note"
    _ = client.updateStudyMaterial(material)
    XCTAssertEqual(client.getStudyMaterial(subjectId: 743)?.meaningNote, "Test note")
  }
}
