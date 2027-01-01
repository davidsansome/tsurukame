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

  func testLevelUpBillboardTargetCenterGeometry() {
    let origin = CGPoint(x: 201, y: 506)
    let guruSize = CGSize(width: 48, height: 32)
    let enlightenedSize = CGSize(width: 100, height: 32)
    let maxAngle = CGFloat.pi * 0.1

    // Without a clearance target, preserves the original distance-based rise and angle.
    let defaultCenter = SuccessAnimation.billboardTargetCenter(originCenter: origin,
                                                               billboardSize: guruSize,
                                                               angleRadians: maxAngle,
                                                               defaultDistance: 100,
                                                               clearanceY: nil,
                                                               minTopY: 67)
    XCTAssertEqual(defaultCenter.x, origin.x + 100 * sin(maxAngle), accuracy: 0.01)
    XCTAssertEqual(defaultCenter.y, origin.y - 100 * cos(maxAngle), accuracy: 0.01)

    // With visible information bubbles at y = 377 (typical iPhone portrait with keyboard), the
    // rotated billboard's lowest corner clears the bubbles for both short and long labels across
    // the full rotation range.
    let chipsTopY: CGFloat = 377
    for size in [guruSize, enlightenedSize] {
      for angle in [-maxAngle, 0, maxAngle] {
        let target = SuccessAnimation.billboardTargetCenter(originCenter: origin,
                                                            billboardSize: size,
                                                            angleRadians: angle,
                                                            defaultDistance: 100,
                                                            clearanceY: chipsTopY,
                                                            minTopY: 67,
                                                            horizontalBounds: 8 ... 394)
        let rotatedHalfHeight = (size.height / 2) * cos(abs(angle)) +
          (size.width / 2) * sin(abs(angle))
        let rotatedHalfWidth = (size.width / 2) * cos(abs(angle)) +
          (size.height / 2) * sin(abs(angle))
        XCTAssertLessThanOrEqual(target.y + rotatedHalfHeight, chipsTopY - 16 + 0.01)
        XCTAssertGreaterThanOrEqual(target.y - rotatedHalfHeight, 67 - 0.01)
        XCTAssertGreaterThanOrEqual(target.x - rotatedHalfWidth, 8 - 0.01)
        XCTAssertLessThanOrEqual(target.x + rotatedHalfWidth, 394 + 0.01)
      }
    }

    // Large Dynamic Type (larger gap between answerField center and chips top) still clears chips.
    let tallOrigin = CGPoint(x: 201, y: 560)
    let tallTarget = SuccessAnimation.billboardTargetCenter(originCenter: tallOrigin,
                                                            billboardSize: enlightenedSize,
                                                            angleRadians: maxAngle,
                                                            defaultDistance: 100,
                                                            clearanceY: 377,
                                                            minTopY: 67)
    let enlightenedHalfH = (enlightenedSize.height / 2) * cos(maxAngle) +
      (enlightenedSize.width / 2) * sin(maxAngle)
    XCTAssertLessThanOrEqual(tallTarget.y + enlightenedHalfH, 377 - 16 + 0.01)

    // Cramped landscape layout clamps cleanly to minTopY without moving off-screen or downward.
    let landscapeTarget = SuccessAnimation.billboardTargetCenter(originCenter: CGPoint(x: 400,
                                                                                       y: 166),
                                                                 billboardSize: enlightenedSize,
                                                                 angleRadians: maxAngle,
                                                                 defaultDistance: 100,
                                                                 clearanceY: 37,
                                                                 minTopY: 8)
    XCTAssertGreaterThanOrEqual(landscapeTarget.y - enlightenedHalfH, 8 - 0.01)
    XCTAssertLessThanOrEqual(landscapeTarget.y, 166)
  }

  func testLevelUpPopupClearsInformationBubbles() {
    Settings.groupMeaningReading = true
    Settings.meaningFirst = true
    Settings.showWaniKaniLevelIndicator = true
    Settings.srsLevelIndicatorStyle = .bubble
    Settings.animateLevelUpPopup = true

    var firstAssignment = TKMAssignment()
    firstAssignment.subjectID = 355
    firstAssignment.subjectType = .radical
    firstAssignment.level = 35
    firstAssignment.srsStageNumber = Int32(SRSStage.apprentice4.rawValue)

    var secondAssignment = TKMAssignment()
    secondAssignment.subjectID = 3864
    secondAssignment.subjectType = .vocabulary
    secondAssignment.level = 8
    secondAssignment.srsStageNumber = Int32(SRSStage.guru1.rawValue)

    let items = [ReviewItem(assignment: firstAssignment),
                 ReviewItem(assignment: secondAssignment)]
    let delegate = DummyReviewDelegate()

    let wereAnimationsEnabled = UIView.areAnimationsEnabled
    UIView.setAnimationsEnabled(true)
    defer { UIView.setAnimationsEnabled(wereAnimationsEnabled) }

    withExtendedLifetime(delegate) {
      let vc = StoryboardScene.Review.initialScene.instantiate()
      vc.setup(services: services,
               items: items,
               showMenuButton: true,
               showSubjectHistory: true,
               delegate: delegate)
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

      // Submitting the correct meaning finishes radical 355 and levels it up from Apprentice 4
      // to Guru 1, triggering the level-up popup while the next item's information bubbles appear.
      vc.submitAnswerForTesting("sake")

      guard let popup = vc.view.subviews.first(where: {
        $0.accessibilityIdentifier == "levelUpPopup"
      }) else {
        XCTFail("Expected level-up popup subview to be added to ReviewViewController.view")
        return
      }
      XCTAssertFalse(popup.isUserInteractionEnabled)

      func visiblePillLabels(in root: UIView) -> [PillLabel] {
        var result: [PillLabel] = []
        for subview in root.subviews where !subview.isHidden && subview.alpha > 0 {
          if let pill = subview as? PillLabel, pill.bounds.height > 0 {
            result.append(pill)
          }
          result.append(contentsOf: visiblePillLabels(in: subview))
        }
        return result
      }

      let pills = visiblePillLabels(in: vc.view)
      XCTAssertEqual(pills.count, 2, "Expected Level and SRS stage bubbles to be visible")

      // Use worst-case billboard rotation (0.1*pi) to bound the lowest corner of the popup.
      let maxAngle = CGFloat.pi * 0.1
      let maxRotatedHalfHeight = (popup.bounds.height / 2) * cos(maxAngle) +
        (popup.bounds.width / 2) * sin(maxAngle)
      let popupLowestCornerY = popup.center.y + maxRotatedHalfHeight

      for pill in pills {
        let pillRect = pill.convert(pill.bounds, to: vc.view)
        XCTAssertLessThan(popupLowestCornerY, pillRect.minY,
                          "Level-up popup (bottom \(popupLowestCornerY)) overlaps bubble \(pill.text ?? "") (top \(pillRect.minY))")
      }

      // If the keyboard changes height after the popup spawns, the popup stays anchored relative to
      // the answer field and moves in lockstep with the information bubbles.
      let initialPopupY = popup.center.y
      let initialPillMinY = pills.map { $0.convert($0.bounds, to: vc.view).minY }.min()!
      let keyboardFrame = CGRect(x: 0,
                                 y: window.bounds.height - 336,
                                 width: window.bounds.width,
                                 height: 336)
      NotificationCenter.default.post(name: UIResponder.keyboardWillShowNotification,
                                      object: nil,
                                      userInfo: [
                                        UIResponder
                                          .keyboardFrameEndUserInfoKey: NSValue(cgRect: keyboardFrame),
                                        UIResponder.keyboardAnimationDurationUserInfoKey: 0.0,
                                        UIResponder.keyboardAnimationCurveUserInfoKey: 7,
                                      ])
      vc.view.layoutIfNeeded()
      let shiftedPillMinY = pills.map { $0.convert($0.bounds, to: vc.view).minY }.min()!
      XCTAssertNotEqual(shiftedPillMinY, initialPillMinY)
      XCTAssertEqual(popup.center.y - initialPopupY, shiftedPillMinY - initialPillMinY,
                     accuracy: 1.0)
      let shiftedLowestCornerY = popup.center.y + maxRotatedHalfHeight
      for pill in pills {
        let pillRect = pill.convert(pill.bounds, to: vc.view)
        XCTAssertLessThan(shiftedLowestCornerY, pillRect.minY,
                          "Shifted level-up popup (bottom \(shiftedLowestCornerY)) overlaps bubble \(pill.text ?? "") (top \(pillRect.minY))")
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
