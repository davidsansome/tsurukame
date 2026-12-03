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

private let kMaxSummaryWidth: CGFloat = 700.0

class ReviewSummaryViewController: UITableViewController, SubjectDelegate {
  private var services: TKMServices!
  private var model: TableModel!
  private var savedTableMargins: (margins: NSDirectionalEdgeInsets, followReadableWidth: Bool)?

  func setup(services: TKMServices, items: [ReviewItem]) {
    self.services = services

    let currentLevel = services.localCachingClient.getUserInfo()!.level
    var incorrectItemsByLevel = [Int32: [ReviewItem]]()
    var correct = 0
    for item in items {
      if !item.answer.meaningWrong, !item.answer.readingWrong {
        correct += 1
        continue
      }
      incorrectItemsByLevel[item.assignment.level, default: []].append(item)
    }

    let model = MutableTableModel(tableView: tableView)

    // Summary section.
    model.addSection()
    model.add(SessionCompleteItem(correct: correct, total: items.count))

    // Add a section for each level.
    let incorrectItemLevels = incorrectItemsByLevel.keys.sorted { a, b -> Bool in
      b < a
    }
    for level in incorrectItemLevels {
      if level == currentLevel {
        model.add(section: "Missed · current level (\(level))")
      } else {
        model.add(section: "Missed · level \(level)")
      }

      for item in incorrectItemsByLevel[level]! {
        var subject = item.subject
        if subject == nil {
          subject = services.localCachingClient.getSubject(id: item.assignment.subjectID)
        }
        guard let subject = subject else {
          continue
        }

        model.add(SubjectModelItem(subject: subject, delegate: self, assignment: nil,
                                   readingWrong: item.answer.readingWrong,
                                   meaningWrong: item.answer.meaningWrong))
      }
    }
    self.model = model
  }

  private var isWideLayout: Bool {
    #if targetEnvironment(macCatalyst)
      return true
    #else
      return ProcessInfo.processInfo.isiOSAppOnMac ||
        (traitCollection.userInterfaceIdiom != .phone &&
          traitCollection.horizontalSizeClass == .regular)
    #endif
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    navigationController?.isNavigationBarHidden = false
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    becomeFirstResponder()
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    let width = tableView.bounds.width
    guard width > 0 else { return }
    if isWideLayout, width > kMaxSummaryWidth + 40 {
      if savedTableMargins == nil {
        savedTableMargins = (tableView.directionalLayoutMargins,
                             tableView.cellLayoutMarginsFollowReadableWidth)
      }
      let margin = (width - kMaxSummaryWidth) / 2
      if tableView.directionalLayoutMargins.leading != margin ||
        tableView.preservesSuperviewLayoutMargins {
        tableView.cellLayoutMarginsFollowReadableWidth = false
        tableView.preservesSuperviewLayoutMargins = false
        tableView.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0,
                                                                     leading: margin,
                                                                     bottom: 0,
                                                                     trailing: margin)
      }
    } else if let saved = savedTableMargins {
      tableView.directionalLayoutMargins = saved.margins
      tableView.cellLayoutMarginsFollowReadableWidth = saved.followReadableWidth
      tableView.preservesSuperviewLayoutMargins = true
      savedTableMargins = nil
    }
  }

  @IBAction private func doneClicked() {
    navigationController?.popToRootViewController(animated: true)
  }

  override var canBecomeFirstResponder: Bool {
    true
  }

  override var keyCommands: [UIKeyCommand]? {
    [
      UIKeyCommand(input: "\r",
                   modifierFlags: [],
                   action: #selector(doneClicked),
                   discoverabilityTitle: "Done"),
      UIKeyCommand(input: "\u{3}",
                   modifierFlags: [],
                   action: #selector(doneClicked),
                   discoverabilityTitle: "Done"),
      UIKeyCommand(input: UIKeyCommand.inputEscape,
                   modifierFlags: [],
                   action: #selector(doneClicked),
                   discoverabilityTitle: "Done"),
    ]
  }

  // MARK: - SubjectDelegate

  func didTapSubject(_ subject: TKMSubject) {
    let vc = StoryboardScene.SubjectDetails.initialScene.instantiate()
    vc.setup(services: services, subject: subject, showHints: false, hideBackButton: false,
             index: 0)
    navigationController?.pushViewController(vc, animated: true)
  }
}
