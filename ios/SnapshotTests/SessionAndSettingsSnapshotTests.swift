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

import SnapshotTesting
@testable import Tsurukame
import UIKit
import WaniKaniAPI
import XCTest

private final class DummyReviewDelegate: NSObject, ReviewViewControllerDelegate {
  func allowsCheats(forReviewItem _: ReviewItem) -> Bool { true }
  func allowsCustomFonts() -> Bool { false }
  func showsSuccessRate() -> Bool { true }
  func finishedAllReviewItems(_: ReviewViewController) {}
}

final class SessionAndSettingsSnapshotTests: SnapshotTestCase {
  private func makeReviewQuestionController(delegate: DummyReviewDelegate)
    -> ReviewViewController {
    Settings.groupMeaningReading = true
    Settings.meaningFirst = true
    let items = [makeFixtureReviewItems()[0]]
    let vc = StoryboardScene.Review.initialScene.instantiate()
    vc.setup(services: services,
             items: items,
             showMenuButton: true,
             showSubjectHistory: false,
             delegate: delegate)
    return vc
  }

  func testReviewQuestion() {
    let delegate = DummyReviewDelegate()
    withExtendedLifetime(delegate) {
      let vc = makeReviewQuestionController(delegate: delegate)
      verifySnapshot(of: wrapInNavigationController(vc), named: "light", style: .light)

      if platformTag == "iPhoneDuo" {
        let innerVC = makeReviewQuestionController(delegate: delegate)
        verifySnapshot(of: wrapInNavigationController(innerVC),
                       named: "inner_light",
                       style: .light,
                       config: duoInnerViewImageConfig(style: .light))
      }
    }
  }

  func testReviewWrongAnswer() {
    Settings.showAnswerImmediately = true
    let delegate = DummyReviewDelegate()

    func makeWrongAnswerNav(config: ViewImageConfig) -> UINavigationController {
      let vc = makeReviewQuestionController(delegate: delegate)
      let nav = wrapInNavigationController(vc)
      let window = UIWindow(frame: CGRect(origin: .zero,
                                          size: config.size ?? UIScreen.main.bounds.size))
      window.rootViewController = nav
      window.makeKeyAndVisible()
      nav.view.layoutIfNeeded()
      vc.submitAnswerForTesting("idk")
      nav.view.layoutIfNeeded()
      window.isHidden = true
      window.rootViewController = nil
      return nav
    }

    withExtendedLifetime(delegate) {
      let defaultConfig = defaultViewImageConfig(style: .light)
      verifySnapshot(of: makeWrongAnswerNav(config: defaultConfig),
                     named: "light",
                     style: .light,
                     config: defaultConfig)

      if platformTag == "iPhoneDuo" {
        let innerConfig = duoInnerViewImageConfig(style: .light)
        verifySnapshot(of: makeWrongAnswerNav(config: innerConfig),
                       named: "inner_light",
                       style: .light,
                       config: innerConfig)
      }
    }
  }

  func testLessonsLearningMode() {
    let items = makeFixtureReviewItems()
    let vc = StoryboardScene.Lessons.initialScene.instantiate()
    vc.setup(services: services, items: items)
    verifySnapshot(of: wrapInNavigationController(vc), named: "light", style: .light)
  }

  func testLessonsQuizMode() {
    Settings.groupMeaningReading = true
    Settings.meaningFirst = true
    let items = [makeFixtureReviewItems()[0]]
    let vc = StoryboardScene.Lessons.initialScene.instantiate()
    vc.setup(services: services, items: items)
    vc.loadViewIfNeeded()
    vc.showQuiz()
    verifySnapshot(of: wrapInNavigationController(vc), named: "light", style: .light)
  }

  func testLessonPicker() {
    let subjectIds: [Int64] = [
      293, 294, 295, 296, // radicals (level 24)
      1217, 1218, 1219, 1220, 1221, // kanji (level 24)
      3163, 3164, 3864, // vocabulary
    ]
    fakeClient.assignments = subjectIds.compactMap { id -> TKMAssignment? in
      guard let subject = fakeClient.getSubject(id: id) else { return nil }
      var assignment = TKMAssignment()
      assignment.subjectID = subject.id
      assignment.subjectType = subject.subjectType
      assignment.level = subject.level
      assignment.srsStageNumber = 0
      assignment.availableAt = Int32(Self.fixedNow.timeIntervalSince1970 - 3600)
      return assignment
    }
    let vc = StoryboardScene.LessonPicker.initialScene.instantiate()
    vc.setup(services: services)
    verifySnapshot(of: wrapInNavigationController(vc), named: "light", style: .light)
  }

  func testSettings() {
    if isSplitViewPlatform {
      let vc = SettingsSplitViewController(services: services)
      verifySnapshot(of: vc, named: "light", style: .light)
    } else {
      let vc = StoryboardScene.Settings.initialScene.instantiate()
      vc.setup(services: services)
      verifySnapshot(of: wrapInNavigationController(vc), named: "light", style: .light)
    }
  }
}
