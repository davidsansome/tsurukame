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

import UIKit
import XCTest

private func allControls(in view: UIView) -> [UIControl] {
  var result = [UIControl]()
  if let control = view as? UIControl {
    result.append(control)
  }
  for subview in view.subviews {
    result.append(contentsOf: allControls(in: subview))
  }
  return result
}

class TableModelCellTest: XCTestCase {
  func testHomeHeroCellTapsWorkAndDoNotCrashWhenBaseItemIsNil() {
    var startReviewsCount = 0
    var startLessonsCount = 0
    var showLessonPickerCount = 0

    let cell = HomeHeroCell(style: .default, reuseIdentifier: nil)
    var item: HomeHeroItem? = HomeHeroItem(reviewCount: 12, lessonCount: 5,
                                           lessonsDisabledMessage: nil,
                                           upcomingReviews: [1, 0, 2], date: Date())
    item?.startReviews = { startReviewsCount += 1 }
    item?.startLessons = { startLessonsCount += 1 }
    item?.showLessonPicker = { showLessonPickerCount += 1 }

    cell.baseItem = item
    cell.update()

    let controls = allControls(in: cell.contentView)
    XCTAssertEqual(controls.count, 3)

    for control in controls {
      control.sendActions(for: .touchUpInside)
    }
    XCTAssertEqual(startReviewsCount, 1)
    XCTAssertEqual(startLessonsCount, 1)
    XCTAssertEqual(showLessonPickerCount, 1)

    // Simulate the TableModel being replaced before UITableView finishes reloading.
    item = nil
    XCTAssertNil(cell.baseItem)
    XCTAssertNil(cell.$item)

    for control in controls {
      control.sendActions(for: .touchUpInside)
    }
    XCTAssertEqual(startReviewsCount, 1)
    XCTAssertEqual(startLessonsCount, 1)
    XCTAssertEqual(showLessonPickerCount, 1)
  }

  func testRedesignFeedbackCellCloseDoesNotCrashWhenBaseItemIsNil() {
    var closeCount = 0
    let cell = RedesignFeedbackCell(style: .default, reuseIdentifier: nil)
    var item: RedesignFeedbackItem? = RedesignFeedbackItem { closeCount += 1 }
    cell.baseItem = item
    cell.update()

    let buttons = allControls(in: cell.contentView).compactMap { $0 as? UIButton }
    XCTAssertEqual(buttons.count, 1)
    buttons[0].sendActions(for: .touchUpInside)
    XCTAssertEqual(closeCount, 1)

    item = nil
    XCTAssertNil(cell.baseItem)
    buttons[0].sendActions(for: .touchUpInside)
    XCTAssertEqual(closeCount, 1)
  }

  func testPracticeCardCellStartDoesNotCrashWhenBaseItemIsNil() {
    var startCount = 0
    let cell = PracticeCardCell(style: .default, reuseIdentifier: nil)
    var item: PracticeCardItem? = PracticeCardItem(caption: "Kana", title: "Hiragana",
                                                   glyph: "あ", samples: ["あ", "い"]) {
      startCount += 1
    }
    cell.baseItem = item
    cell.update()

    let buttons = allControls(in: cell.contentView).compactMap { $0 as? UIButton }
    XCTAssertEqual(buttons.count, 1)
    buttons[0].sendActions(for: .touchUpInside)
    XCTAssertEqual(startCount, 1)

    item = nil
    XCTAssertNil(cell.baseItem)
    buttons[0].sendActions(for: .touchUpInside)
    XCTAssertEqual(startCount, 1)
  }

  func testSwitchModelCellToggleDoesNotCrashWhenBaseItemIsNil() {
    var handlerCount = 0
    let cell = SwitchModelCell(style: .default, reuseIdentifier: nil)
    var item: SwitchModelItem? = SwitchModelItem(style: .default, title: "Test", subtitle: nil,
                                                 on: false) { _ in
      handlerCount += 1
    }
    cell.baseItem = item
    cell.update()

    cell.switchView.isOn = true
    cell.switchView.sendActions(for: .valueChanged)
    XCTAssertEqual(handlerCount, 1)
    XCTAssertEqual(item?.isOn, true)

    item = nil
    XCTAssertNil(cell.baseItem)
    cell.switchView.isOn = false
    cell.switchView.sendActions(for: .valueChanged)
    XCTAssertEqual(handlerCount, 1)
  }

  func testTableModelDidSelectIgnoresCellWithNilBaseItem() {
    let tableView = UITableView(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
    let model = MutableTableModel(tableView: tableView)
    var tapCount = 0
    model.add(BasicModelItem(style: .default, title: "Row") { tapCount += 1 })
    tableView.reloadData()
    tableView.layoutIfNeeded()

    let indexPath = IndexPath(row: 0, section: 0)
    guard let cell = tableView.cellForRow(at: indexPath) as? TableModelCell else {
      XCTFail("Expected visible TableModelCell")
      return
    }
    model.tableView(tableView, didSelectRowAt: indexPath)
    XCTAssertEqual(tapCount, 1)

    cell.baseItem = nil
    model.tableView(tableView, didSelectRowAt: indexPath)
    XCTAssertEqual(tapCount, 1)
  }
}
