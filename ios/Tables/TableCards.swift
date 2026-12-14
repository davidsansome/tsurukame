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
import UIKit

private let kCardCornerRadius: CGFloat = 20

// Draws each section's rows on a paper card with a thin border. The system's own grouped
// backgrounds can't be given a border, so the rows are drawn clear over cards laid out here.
// Call prepare() on the table's model, and layout() from viewDidLayoutSubviews.
class TableCards {
  private unowned let tableView: UITableView
  private var cardViews = [CardView]()
  private var sectionCards = [Int: CardView]()
  private var highlightedRow: (indexPath: IndexPath, color: UIColor)?
  var shouldDrawCardForSection: ((Int) -> Bool)?

  init(tableView: UITableView) {
    self.tableView = tableView
    TKMStyle.Metrics.configureReadableWidth(for: tableView)
  }

  func prepare(_ model: TableModel) {
    model.cellBackgroundColor = .clear
  }

  func setHighlightedRow(_ indexPath: IndexPath?,
                         color: UIColor = TKMStyle.Color.accent.withAlphaComponent(0.12)) {
    if let indexPath {
      highlightedRow = (indexPath, color)
    } else {
      highlightedRow = nil
    }
    updateHighlight()
  }

  func layout() {
    TKMStyle.Metrics.updateReadableMargins(for: tableView)

    var frames = [(section: Int, frame: CGRect)]()
    for section in 0 ..< tableView.numberOfSections {
      if let filter = shouldDrawCardForSection, !filter(section) {
        continue
      }
      let rows = tableView.numberOfRows(inSection: section)
      if rows == 0 {
        continue
      }
      let first = tableView.rectForRow(at: IndexPath(row: 0, section: section))
      let last = tableView.rectForRow(at: IndexPath(row: rows - 1, section: section))
      var rect = first.union(last)

      if tableView.style != .insetGrouped || rect.width > TKMStyle.Metrics.maxReadableWidth {
        let readableFrame = tableView.readableContentGuide.layoutFrame
        if readableFrame.width > 0, readableFrame.width < rect.width {
          rect.origin.x = readableFrame.origin.x
          rect.size.width = readableFrame.size.width
        }
      }

      frames.append((section, rect))
    }

    while cardViews.count < frames.count {
      let card = CardView()
      tableView.insertSubview(card, at: 0)
      cardViews.append(card)
    }
    sectionCards.removeAll(keepingCapacity: true)
    for (i, card) in cardViews.enumerated() {
      card.isHidden = i >= frames.count
      if i < frames.count {
        card.frame = frames[i].frame
        sectionCards[frames[i].section] = card
      }
    }
    updateHighlight()
  }

  private func updateHighlight() {
    for card in cardViews {
      card.setHighlight(frame: nil, color: nil)
    }
    guard let (indexPath, color) = highlightedRow,
          indexPath.section < tableView.numberOfSections,
          indexPath.row < tableView.numberOfRows(inSection: indexPath.section),
          let card = sectionCards[indexPath.section] else {
      return
    }
    let rowRect = tableView.rectForRow(at: indexPath)
    let localRect = rowRect.offsetBy(dx: -card.frame.minX, dy: -card.frame.minY)
    card.setHighlight(frame: localRect, color: color)
  }
}

private class CardView: UIView {
  private let highlightView = UIView()

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    backgroundColor = TKMStyle.Color.cellBackground
    layer.cornerRadius = kCardCornerRadius
    layer.cornerCurve = .continuous
    layer.borderWidth = 1
    clipsToBounds = true

    highlightView.isHidden = true
    highlightView.isUserInteractionEnabled = false
    addSubview(highlightView)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func setHighlight(frame: CGRect?, color: UIColor?) {
    if let frame, let color {
      highlightView.frame = frame
      highlightView.backgroundColor = color
      highlightView.isHidden = false
    } else {
      highlightView.isHidden = true
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    // Resolved here so it follows light and dark mode.
    layer.borderColor = TKMStyle.Color.cardBorder.resolvedColor(with: traitCollection).cgColor
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    setNeedsLayout()
  }
}
