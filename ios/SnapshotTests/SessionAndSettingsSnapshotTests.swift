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
  private func makeReviewQuestionController(delegate: DummyReviewDelegate,
                                            meaningFirst: Bool = true)
    -> ReviewViewController {
    Settings.groupMeaningReading = true
    Settings.meaningFirst = meaningFirst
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
    }
  }

  func testReviewQuestionDark() {
    let delegate = DummyReviewDelegate()
    withExtendedLifetime(delegate) {
      let vc = makeReviewQuestionController(delegate: delegate)
      verifySnapshot(of: wrapInNavigationController(vc), named: "dark", style: .dark)
    }
  }

  func testReviewQuestionReadingLight() {
    let delegate = DummyReviewDelegate()
    withExtendedLifetime(delegate) {
      let vc = makeReviewQuestionController(delegate: delegate, meaningFirst: false)
      verifySnapshot(of: wrapInNavigationController(vc), named: "light", style: .light)
    }
  }

  func testReviewQuestionReadingDark() {
    let delegate = DummyReviewDelegate()
    withExtendedLifetime(delegate) {
      let vc = makeReviewQuestionController(delegate: delegate, meaningFirst: false)
      verifySnapshot(of: wrapInNavigationController(vc), named: "dark", style: .dark)
    }
  }

  func testReviewWrongAnswer() {
    Settings.showAnswerImmediately = true
    let delegate = DummyReviewDelegate()

    withExtendedLifetime(delegate) {
      let vc = makeReviewQuestionController(delegate: delegate)
      let nav = wrapInNavigationController(vc)
      let defaultConfig = defaultViewImageConfig(style: .light)
      let window = UIWindow(frame: CGRect(origin: .zero,
                                          size: defaultConfig.size ?? UIScreen.main.bounds.size))
      window.rootViewController = nav
      window.makeKeyAndVisible()
      nav.view.layoutIfNeeded()
      vc.submitAnswerForTesting("idk")
      nav.view.layoutIfNeeded()
      window.isHidden = true
      window.rootViewController = nil

      verifySnapshot(of: nav, named: "light", style: .light)
    }
  }

  func testReviewShakeAnimatesSubmitButtonWithAnswerField() throws {
    let delegate = DummyReviewDelegate()
    try withExtendedLifetime(delegate) {
      let vc = makeReviewQuestionController(delegate: delegate, meaningFirst: false)
      let nav = wrapInNavigationController(vc)
      let defaultConfig = defaultViewImageConfig(style: .light)
      let window = UIWindow(frame: CGRect(origin: .zero,
                                          size: defaultConfig.size ?? UIScreen.main.bounds.size))
      window.rootViewController = nav
      window.makeKeyAndVisible()
      nav.view.layoutIfNeeded()
      defer {
        window.isHidden = true
        window.rootViewController = nil
      }

      let answerField = try XCTUnwrap(vc.view.subviews.first { $0 is AnswerTextField })
      let submitButton = try XCTUnwrap(vc.view.subviews.first {
        ($0 as? UIButton)?.accessibilityLabel == "Confirm"
      })

      vc.submitAnswerForTesting("abc")

      let fieldAnim = try XCTUnwrap(answerField.layer
        .animation(forKey: "shake") as? CABasicAnimation)
      let buttonAnim = try XCTUnwrap(submitButton.layer
        .animation(forKey: "shake") as? CABasicAnimation)
      XCTAssertEqual(fieldAnim.keyPath, "transform.translation.x")
      XCTAssertEqual(buttonAnim.keyPath, "transform.translation.x")
      XCTAssertEqual(fieldAnim.fromValue as? Double, -10.0)
      XCTAssertEqual(buttonAnim.fromValue as? Double, -10.0)
      XCTAssertEqual(fieldAnim.toValue as? Double, 10.0)
      XCTAssertEqual(buttonAnim.toValue as? Double, 10.0)
      XCTAssertEqual(fieldAnim.duration, buttonAnim.duration)
      XCTAssertEqual(fieldAnim.repeatCount, buttonAnim.repeatCount)
      XCTAssertEqual(fieldAnim.autoreverses, buttonAnim.autoreverses)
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
    // Synthetic vocabulary exercising 2-line wrapped meanings, 2-line truncation, long Japanese
    // 2-column spanning, and dense backfill on both 4-column (iPhone) and 6-column (iPad/Mac).
    let extraVocab: [(id: Int64, japanese: String, meaning: String)] = [
      (90001, "毎日", "Every Single Day"),
      (90002, "一生懸命", "With All One's Might"),
      (90003, "手紙", "Letter"),
      (90004, "おはようございます", "Good Morning"),
      (90005, "私自身", "Personally"),
      (90006, "携帯電話", "Mobile Telephone Device"),
      (90007, "図書館", "Very Long Public Reference Library"),
    ]
    for item in extraVocab {
      var subject = TKMSubject()
      subject.id = item.id
      subject.level = 10
      subject.japanese = item.japanese
      var meaning = TKMMeaning()
      meaning.meaning = item.meaning
      meaning.type = .primary
      subject.meanings = [meaning]
      subject.vocabulary = TKMVocabulary()
      fakeClient.subjectsById[item.id] = subject
    }

    let subjectIds: [Int64] = [
      3163, 3164, 90001, 90002, 90003, 90004, 90005, 90006, 90007, // vocabulary (level 10)
      293, 294, 295, 296, // radicals (level 24)
      1217, 1218, 1219, 1220, 1221, // kanji (level 24)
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

  func testAvatarPicker() {
    let vc = AvatarPickerViewController(avatarStore: services.userAvatar)
    verifySnapshot(of: wrapInNavigationController(vc), named: "light", style: .light)
  }
}
