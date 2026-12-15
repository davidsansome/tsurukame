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

// Number of hourly bars shown, including the "now" bar.
private let kHours = 24

class UpcomingReviewsChartItem: TableModelItem {
  let reviewComposition: [ReviewComposition]
  let date: Date
  let dateProvider: DateProvider
  let tapHandler: () -> Void

  init(reviewComposition: [ReviewComposition], date: Date,
       services: TKMServices,
       tapHandler: @escaping () -> Void) {
    self.reviewComposition = reviewComposition
    self.date = date
    dateProvider = services.dateProvider
    self.tapHandler = tapHandler
  }

  var cellFactory: TableModelCellFactory {
    .fromDefaultConstructor(cellClass: UpcomingReviewsChartCell.self)
  }

  var rowHeight: CGFloat? { 150 }

  // Reviews in each hour: the ones available now, then the next 23 hours, padded with empty
  // hours to kHours if reviewComposition is shorter.
  var hourlyCompositions: [ReviewComposition] {
    let slice = Array(reviewComposition.prefix(kHours))
    if slice.count < kHours {
      return slice + Array(repeating: ReviewComposition(), count: kHours - slice.count)
    }
    return slice
  }

  var currentReviewCount: Int {
    reviewComposition.first?.availableReviews ?? 0
  }

  var upcomingTotal: Int {
    reviewComposition.dropFirst().prefix(kHours - 1).reduce(0) { $0 + $1.availableReviews }
  }
}

class UpcomingReviewsChartCell: TableModelCell {
  @TypedModelItem var item: UpcomingReviewsChartItem

  private let summaryLabel = UILabel()
  private let bars = UpcomingReviewsBarsView()

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)
    selectionStyle = .none

    summaryLabel.font = UIFont.systemFont(ofSize: 13)
    summaryLabel.textColor = TKMStyle.Color.grey33
    summaryLabel.textAlignment = .right

    for view in [summaryLabel, bars] {
      view.translatesAutoresizingMaskIntoConstraints = false
      contentView.addSubview(view)
    }
    let margins = contentView.layoutMarginsGuide
    NSLayoutConstraint.activate([
      summaryLabel.topAnchor.constraint(equalTo: margins.topAnchor),
      summaryLabel.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
      summaryLabel.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
      bars.topAnchor.constraint(equalTo: summaryLabel.bottomAnchor, constant: 8),
      bars.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
      bars.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
      bars.bottomAnchor.constraint(equalTo: margins.bottomAnchor),
    ])

    isAccessibilityElement = true
    accessibilityTraits = .button
  }

  required init!(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func update() {
    let total = item.upcomingTotal
    summaryLabel.text = total == 0 ? "Nothing more in the next 24 hours" :
      "+\(total) in the next 24 hours"
    bars.compositions = item.hourlyCompositions
    bars.startDate = item.date
    bars.dateProvider = item.dateProvider
    accessibilityLabel = "Upcoming reviews: \(item.currentReviewCount) now, " +
      "\(total) more in the next 24 hours, \(item.currentReviewCount + total) in total"
    accessibilityHint = "Shows the full forecast"
  }

  override func didSelect() {
    item.tapHandler()
  }
}

// Hourly stacked SRS bars with time labels every six hours and a cumulative total line.
private class UpcomingReviewsBarsView: UIView {
  private static let categories: [SRSStageCategory] = [
    .apprentice, .guru, .master, .enlightened,
  ]

  var compositions = [ReviewComposition]() {
    didSet { setNeedsDisplay() }
  }

  var startDate = Date() {
    didSet { setNeedsDisplay() }
  }

  var dateProvider: DateProvider = SystemDateProvider() {
    didSet {
      formatter = dateProvider.dateFormatter(template: "ha")
      setNeedsDisplay()
    }
  }

  private let barColor = UIColor { tc in
    tc.userInterfaceStyle == .dark ? UIColor(red: 0.788, green: 0.757, blue: 0.694, alpha: 1)
      : TKMStyle.Color.night
  }

  private var formatter: DateFormatter = SystemDateProvider().dateFormatter(template: "ha")

  override init(frame: CGRect) {
    super.init(frame: frame)
    isOpaque = false
    backgroundColor = .clear
    contentMode = .redraw
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func draw(_: CGRect) {
    guard let context = UIGraphicsGetCurrentContext(), !compositions.isEmpty else { return }

    let counts = compositions.map(\.availableReviews)
    let labelHeight: CGFloat = 16
    let chartHeight = bounds.height - labelHeight - 6
    let gap: CGFloat = 4
    let barWidth = (bounds.width - gap * CGFloat(kHours - 1)) / CGFloat(kHours)
    let maxCount = max(counts.max() ?? 1, 1)

    // Baseline.
    context.setFillColor(TKMStyle.Color.grey80.resolvedColor(with: traitCollection).cgColor)
    context.fill(CGRect(x: 0, y: chartHeight, width: bounds.width, height: 1))

    for (i, composition) in compositions.enumerated() {
      let count = composition.availableReviews
      let height = count == 0 ? 2 : max(4, chartHeight * CGFloat(count) / CGFloat(maxCount))
      let rect = CGRect(x: CGFloat(i) * (barWidth + gap), y: chartHeight - height,
                        width: barWidth, height: height)
      drawBar(in: rect, composition: composition, context: context)
    }

    drawTotalLine(counts: counts, chartHeight: chartHeight, barWidth: barWidth, gap: gap)

    // Labels: "Now N" under the first bar, then the hour every six hours.
    let labelY = chartHeight + 6
    let font = UIFont.systemFont(ofSize: 11)
    let secondary = TKMStyle.Color.grey33.resolvedColor(with: traitCollection)
    let accent = TKMStyle.Color.accent.resolvedColor(with: traitCollection)
    ("Now \(counts[0])" as NSString).draw(at: CGPoint(x: 0, y: labelY), withAttributes: [
      .font: UIFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: accent,
    ])
    for hour in stride(from: 6, to: kHours, by: 6) {
      let text = formatter.string(from: startDate.addingTimeInterval(Double(hour) * 3600))
        as NSString
      let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: secondary]
      let width = text.size(withAttributes: attributes).width
      let centre = CGFloat(hour) * (barWidth + gap) + barWidth / 2
      text.draw(at: CGPoint(x: min(centre - width / 2, bounds.width - width), y: labelY),
                withAttributes: attributes)
    }
  }

  private func drawBar(in rect: CGRect, composition: ReviewComposition, context: CGContext) {
    let clipPath = UIBezierPath(roundedRect: rect, byRoundingCorners: [.topLeft, .topRight],
                                cornerRadii: CGSize(width: 3, height: 3))
    guard composition.availableReviews > 0 else {
      context.setFillColor(TKMStyle.Color.grey80.resolvedColor(with: traitCollection).cgColor)
      clipPath.fill()
      return
    }

    let nonZero = Self.categories.compactMap { category -> (SRSStageCategory, Int)? in
      let count = composition.countByCategory[category] ?? 0
      return count > 0 ? (category, count) : nil
    }
    let total = nonZero.reduce(0) { $0 + $1.1 }
    guard total > 0 else {
      context.setFillColor(barColor.resolvedColor(with: traitCollection).cgColor)
      clipPath.fill()
      return
    }

    context.saveGState()
    context.addPath(clipPath.cgPath)
    context.clip()

    let segmentGap: CGFloat = rect.height >= CGFloat(nonZero.count) * 4 ? 1 : 0
    let totalGap = segmentGap * CGFloat(max(nonZero.count - 1, 0))
    let usableHeight = max(rect.height - totalGap, 0)
    var bottomY = rect.maxY

    for (index, (category, count)) in nonZero.enumerated() {
      let isLast = index == nonZero.count - 1
      let segmentHeight = isLast
        ? max(bottomY - rect.minY, 0)
        : usableHeight * CGFloat(count) / CGFloat(total)
      let y = bottomY - segmentHeight
      let color = TKMStyle.fillColor(forSRSStageCategory: category)
        .resolvedColor(with: traitCollection)
      context.setFillColor(color.cgColor)
      context.fill(CGRect(x: rect.minX, y: y, width: rect.width, height: segmentHeight))
      bottomY = y - segmentGap
    }

    context.restoreGState()
  }

  // A line showing how many reviews will be waiting at each hour if none are done, with the
  // total written above each point where it goes up. It has its own scale, separate from the
  // bars, with room at the top for the labels.
  private func drawTotalLine(counts: [Int], chartHeight: CGFloat, barWidth: CGFloat, gap: CGFloat) {
    var totals = [Int]()
    for count in counts {
      totals.append((totals.last ?? 0) + count)
    }
    guard let maxTotal = totals.last, maxTotal > 0 else { return }

    let labelFont = UIFont.systemFont(ofSize: 10, weight: .semibold)
    let labelRoom = labelFont.lineHeight + 4
    let dotRadius: CGFloat = 2
    let points = totals.enumerated().map { i, total in
      CGPoint(x: CGFloat(i) * (barWidth + gap) + barWidth / 2,
              y: chartHeight - (chartHeight - labelRoom) * CGFloat(total) / CGFloat(maxTotal))
    }
    let color = TKMStyle.Color.accent.resolvedColor(with: traitCollection)
    let backgroundColor = TKMStyle.Color.cellBackground.resolvedColor(with: traitCollection)

    // Label each point where the total goes up, skipping any that would overlap the previous
    // label. The first point is already labelled "Now N" under the axis.
    let attributes: [NSAttributedString.Key: Any] = [.font: labelFont, .foregroundColor: color]
    var labels = [(text: NSString, origin: CGPoint)]()
    var lastLabelEnd = -CGFloat.greatestFiniteMagnitude
    for i in 1 ..< points.count where counts[i] > 0 {
      let text = String(totals[i]) as NSString
      let size = text.size(withAttributes: attributes)
      let x = min(max(points[i].x - size.width / 2, 0), bounds.width - size.width)
      if x < lastLabelEnd + 3 {
        continue
      }
      labels.append((text, CGPoint(x: x, y: points[i].y - dotRadius - 2 - size.height)))
      lastLabelEnd = x + size.width
    }

    // Outline the labels in the card's colour first, so they stay readable over the bars
    // without cutting gaps in the line.
    let haloAttributes: [NSAttributedString.Key: Any] = [
      .font: labelFont,
      .strokeColor: backgroundColor,
      // A percentage of the font size, so about 5pt wide.
      .strokeWidth: 50,
    ]
    for label in labels {
      label.text.draw(at: label.origin, withAttributes: haloAttributes)
    }

    let line = UIBezierPath()
    line.lineJoinStyle = .round
    line.lineCapStyle = .round
    line.move(to: points[0])
    for point in points.dropFirst() {
      line.addLine(to: point)
    }

    // Outline the line and dots in the card's colour so the line stays distinct over the
    // SRS-coloured bars.
    backgroundColor.setStroke()
    backgroundColor.setFill()
    line.lineWidth = 4
    line.stroke()
    for point in points {
      UIBezierPath(arcCenter: point, radius: dotRadius + 1, startAngle: 0, endAngle: .pi * 2,
                   clockwise: true).fill()
    }

    color.setStroke()
    color.setFill()
    line.lineWidth = 2
    line.stroke()
    for point in points {
      UIBezierPath(arcCenter: point, radius: dotRadius, startAngle: 0, endAngle: .pi * 2,
                   clockwise: true).fill()
    }

    for label in labels {
      label.text.draw(at: label.origin, withAttributes: attributes)
    }
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    setNeedsDisplay()
  }
}
