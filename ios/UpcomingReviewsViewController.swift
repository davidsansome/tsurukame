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
import WaniKaniAPI

private struct UpcomingReviewHourEntry {
  let dayLabel: String
  let hourLabel: String
  let isNow: Bool
  let delta: Int
  let cumulativeTotal: Int
  let composition: ReviewComposition
  let positionInDay: TimelinePosition
  let maxDelta: Int
  let accessibilityId: String
}

private enum TimelinePosition {
  case single
  case first
  case middle
  case last
}

class UpcomingReviewsViewController: UITableViewController, TKMViewController,
  UIPopoverPresentationControllerDelegate {
  private var services: TKMServices!
  private var model: TableModel?
  private lazy var cards = TableCards(tableView: tableView)
  private weak var highlightedCell: UpcomingReviewTimelineCell?
  private var nowHeaderCard: NowReviewsHeaderCard?

  private var hourFormatter: DateFormatter!
  private var dayFormatter: DateFormatter!

  func setup(services: TKMServices) {
    self.services = services
    hourFormatter = services.dateProvider.dateFormatter(template: "ha")
    dayFormatter = services.dateProvider.dateFormatter(template: "EEEdMMM")
  }

  // MARK: - TKMViewController

  var canSwipeToGoBack: Bool { true }

  // MARK: - UIViewController

  override func viewDidLoad() {
    super.viewDidLoad()
    navigationItem.title = "Upcoming Reviews"
    navigationItem.largeTitleDisplayMode = .always
    tableView.backgroundColor = TKMStyle.Color.background
    tableView.separatorStyle = .none
    TKMStyle.Metrics.configureAdaptiveTable(tableView)
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    navigationController?.isNavigationBarHidden = false
    rerender()
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    TKMStyle.Metrics.updateReadableMargins(for: tableView)
    cards.layout()
  }

  // MARK: - Rendering

  private func rerender() {
    let subjects = services.localCachingClient.availableSubjects
    let compositions = subjects.reviewComposition
    let now = services.dateProvider.now
    let calendar = services.dateProvider.calendar

    struct RawHour {
      let hour: Int
      let date: Date
      let dayStart: Date
      let composition: ReviewComposition
      let cumulativeTotal: Int
    }

    var rawHours = [RawHour]()
    var runningTotal = 0
    for (hour, comp) in compositions.enumerated() {
      runningTotal += comp.availableReviews
      guard comp.availableReviews > 0 else { continue }
      let date = calendar.date(byAdding: .hour, value: hour, to: now) ??
        now.addingTimeInterval(TimeInterval(hour * 3600))
      let dayStart = calendar.startOfDay(for: date)
      rawHours.append(RawHour(hour: hour,
                              date: date,
                              dayStart: dayStart,
                              composition: comp,
                              cumulativeTotal: runningTotal))
    }

    let model = MutableTableModel(tableView: tableView)
    clearPopoverHighlight()

    if rawHours.isEmpty {
      model.addSection()
      let emptyItem = BasicModelItem(style: .default, title: "No upcoming reviews")
      emptyItem.textColor = TKMStyle.Color.grey33
      model.add(emptyItem)
      cards.prepare(model)
      self.model = model
      model.reloadTable()
      nowHeaderCard = nil
      tableView.tableHeaderView = nil
      return
    }

    let nowHour = rawHours.first(where: { $0.hour == 0 })
    let futureHours = rawHours.filter { $0.hour > 0 }
    let maxDelta = max(futureHours.map(\.composition.availableReviews).max() ?? 1, 1)

    // Group future hours by calendar day while preserving chronological order.
    var dayOrder = [Date]()
    var hoursByDay = [Date: [RawHour]]()
    for raw in futureHours {
      if hoursByDay[raw.dayStart] == nil {
        dayOrder.append(raw.dayStart)
      }
      hoursByDay[raw.dayStart, default: []].append(raw)
    }

    for (dayIndex, dayStart) in dayOrder.enumerated() {
      guard let dayHours = hoursByDay[dayStart], !dayHours.isEmpty else { continue }
      let dayTitle = formatDayTitle(dayStart, calendar: calendar)
      let dayTotal = dayHours.reduce(0) { $0 + $1.composition.availableReviews }

      model.add(section: dayTitle)
      model.sections[model.sections.count - 1].headerDetail =
        "+\(dayTotal) \(dayTotal == 1 ? "review" : "reviews")"

      for (rowIndex, raw) in dayHours.enumerated() {
        let position: TimelinePosition
        if dayHours.count == 1 {
          position = .single
        } else if rowIndex == 0 {
          position = .first
        } else if rowIndex == dayHours.count - 1 {
          position = .last
        } else {
          position = .middle
        }

        let hourLabel = hourFormatter.string(from: raw.date)
        let entry = UpcomingReviewHourEntry(dayLabel: dayTitle,
                                            hourLabel: hourLabel,
                                            isNow: false,
                                            delta: raw.composition.availableReviews,
                                            cumulativeTotal: raw.cumulativeTotal,
                                            composition: raw.composition,
                                            positionInDay: position,
                                            maxDelta: maxDelta,
                                            accessibilityId: "upcomingReviewRow_\(dayIndex)_\(rowIndex)")
        let item = UpcomingReviewTimelineItem(entry: entry) { [weak self] cell in
          self?.presentBreakdownPopover(for: entry, from: cell)
        }
        model.add(item)
      }
    }

    cards.prepare(model)
    self.model = model
    model.reloadTable()

    if let nowHour {
      let nowEntry = UpcomingReviewHourEntry(dayLabel: "Available Now",
                                             hourLabel: "Now",
                                             isNow: true,
                                             delta: nowHour.composition.availableReviews,
                                             cumulativeTotal: nowHour.cumulativeTotal,
                                             composition: nowHour.composition,
                                             positionInDay: .single,
                                             maxDelta: max(nowHour.composition.availableReviews, 1),
                                             accessibilityId: "upcomingReviewNowHeader")
      let card = NowReviewsHeaderCard(entry: nowEntry)
      card.addAction(UIAction { [weak self, weak card] _ in
        guard let self, let card else { return }
        self.presentBreakdownPopover(for: nowEntry, from: card)
      }, for: .touchUpInside)
      nowHeaderCard = card
      tableView.tableHeaderView = makeNowHeaderContainer(with: card)
    } else {
      nowHeaderCard = nil
      tableView.tableHeaderView = nil
    }
  }

  private func makeNowHeaderContainer(with card: NowReviewsHeaderCard) -> UIView {
    let header = UIView(frame: CGRect(x: 0, y: 0, width: tableView.bounds.width, height: 92))
    header.preservesSuperviewLayoutMargins = true
    card.translatesAutoresizingMaskIntoConstraints = false
    header.addSubview(card)
    NSLayoutConstraint.activate([
      card.topAnchor.constraint(equalTo: header.topAnchor, constant: 8),
      card.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -4),
      card.leadingAnchor.constraint(equalTo: header.layoutMarginsGuide.leadingAnchor),
      card.trailingAnchor.constraint(equalTo: header.layoutMarginsGuide.trailingAnchor),
    ])
    return header
  }

  private func formatDayTitle(_ dayStart: Date, calendar: Calendar) -> String {
    if calendar.isDateInToday(dayStart) {
      return "Today"
    }
    if calendar.isDateInTomorrow(dayStart) {
      return "Tomorrow"
    }
    return dayFormatter.string(from: dayStart)
  }

  // MARK: - Breakdown Popover

  private func clearPopoverHighlight() {
    highlightedCell?.setPopoverHighlighted(false)
    highlightedCell = nil
    cards.setHighlightedRow(nil)
    nowHeaderCard?.setPopoverHighlighted(false)
  }

  private func presentBreakdownPopover(for entry: UpcomingReviewHourEntry,
                                       from cell: UpcomingReviewTimelineCell) {
    let indexPath = tableView.indexPath(for: cell)
    if let indexPath {
      tableView.deselectRow(at: indexPath, animated: false)
    }
    if presentedViewController != nil {
      dismiss(animated: false)
    }

    clearPopoverHighlight()
    highlightedCell = cell
    cell.setPopoverHighlighted(true)
    cards.setHighlightedRow(indexPath)

    presentBreakdownPopoverView(for: entry, sourceView: cell)
  }

  private func presentBreakdownPopover(for entry: UpcomingReviewHourEntry,
                                       from headerCard: NowReviewsHeaderCard) {
    if presentedViewController != nil {
      dismiss(animated: false)
    }

    clearPopoverHighlight()
    headerCard.setPopoverHighlighted(true)

    presentBreakdownPopoverView(for: entry, sourceView: headerCard)
  }

  private func presentBreakdownPopoverView(for entry: UpcomingReviewHourEntry,
                                           sourceView: UIView) {
    let popoverVC = UpcomingReviewBreakdownPopoverController(entry: entry)
    popoverVC.modalPresentationStyle = .popover
    if let popover = popoverVC.popoverPresentationController {
      popover.delegate = self
      popover.sourceView = sourceView
      popover.sourceRect = sourceView.bounds.insetBy(dx: 0, dy: 4)
      popover.permittedArrowDirections = [.up, .down]
    }
    present(popoverVC, animated: true)
  }

  // MARK: - UIPopoverPresentationControllerDelegate

  func adaptivePresentationStyle(for _: UIPresentationController,
                                 traitCollection _: UITraitCollection) -> UIModalPresentationStyle {
    // Always show as a floating popover above/below the tapped row, even on compact iPhones.
    .none
  }

  func presentationControllerDidDismiss(_: UIPresentationController) {
    clearPopoverHighlight()
  }
}

// MARK: - Prominent "Now" Header Card

private class NowReviewsHeaderCard: UIControl {
  private let highlightView = UIView()
  private let countLabel = UILabel()
  private let stackedBar = SRSStackedBarView()

  init(entry: UpcomingReviewHourEntry) {
    super.init(frame: .zero)

    backgroundColor = TKMStyle.Color.cellBackground
    layer.cornerRadius = 20
    layer.cornerCurve = .continuous
    layer.borderWidth = 1
    clipsToBounds = true

    highlightView.isHidden = true
    highlightView.isUserInteractionEnabled = false
    highlightView.backgroundColor = TKMStyle.Color.accent.withAlphaComponent(0.12)
    highlightView.translatesAutoresizingMaskIntoConstraints = false
    addSubview(highlightView)

    let dot = UIView()
    dot.backgroundColor = TKMStyle.Color.accent
    dot.layer.cornerRadius = 5
    dot.isUserInteractionEnabled = false
    dot.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      dot.widthAnchor.constraint(equalToConstant: 10),
      dot.heightAnchor.constraint(equalToConstant: 10),
    ])

    let titleLabel = UILabel()
    titleLabel.attributedText = NSAttributedString(string: "AVAILABLE NOW",
                                                   attributes: [
                                                     .font: UIFont.systemFont(ofSize: 12,
                                                                              weight: .bold),
                                                     .foregroundColor: TKMStyle.Color.accent,
                                                     .kern: 1.2,
                                                   ])

    let leftStack = UIStackView(arrangedSubviews: [dot, titleLabel])
    leftStack.axis = .horizontal
    leftStack.alignment = .center
    leftStack.spacing = 8

    countLabel.text = "\(entry.delta)"
    countLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 24, weight: .bold)
    countLabel.textColor = TKMStyle.Color.label
    countLabel.textAlignment = .right
    countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

    let spacer = UIView()
    spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

    let topRow = UIStackView(arrangedSubviews: [leftStack, spacer, countLabel])
    topRow.axis = .horizontal
    topRow.alignment = .center
    topRow.spacing = 8

    stackedBar.counts = [
      entry.composition.countByCategory[.apprentice] ?? 0,
      entry.composition.countByCategory[.guru] ?? 0,
      entry.composition.countByCategory[.master] ?? 0,
      entry.composition.countByCategory[.enlightened] ?? 0,
    ]
    stackedBar.translatesAutoresizingMaskIntoConstraints = false
    stackedBar.heightAnchor.constraint(equalToConstant: 10).isActive = true

    let contentStack = UIStackView(arrangedSubviews: [topRow, stackedBar])
    contentStack.axis = .vertical
    contentStack.spacing = 7
    contentStack.isUserInteractionEnabled = false
    contentStack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(contentStack)

    // `topRow` is sized by `countLabel`'s line height (which has empty ascender headroom above its
    // cap height, and even more above the shorter left dot/title), while `stackedBar` is a solid
    // edge-to-edge bar. Offset upward by half the count headroom plus 0.5pt for the left side so
    // the visible content is optically centered inside the pill.
    let countHeadroom = countLabel.font.ascender - countLabel.font.capHeight
    let opticalCenterOffset = -((countHeadroom / 2) + 0.5)

    NSLayoutConstraint.activate([
      highlightView.topAnchor.constraint(equalTo: topAnchor),
      highlightView.bottomAnchor.constraint(equalTo: bottomAnchor),
      highlightView.leadingAnchor.constraint(equalTo: leadingAnchor),
      highlightView.trailingAnchor.constraint(equalTo: trailingAnchor),

      contentStack.centerYAnchor.constraint(equalTo: centerYAnchor, constant: opticalCenterOffset),
      contentStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      contentStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
    ])

    isAccessibilityElement = true
    accessibilityTraits = .button
    accessibilityIdentifier = entry.accessibilityId
    accessibilityLabel = "Available now, \(entry.delta) \(entry.delta == 1 ? "review" : "reviews")"
    accessibilityHint = "Shows breakdown by SRS level and subject type"
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func setPopoverHighlighted(_ highlighted: Bool) {
    highlightView.isHidden = !highlighted
    countLabel.textColor = highlighted ? TKMStyle.Color.accent : TKMStyle.Color.label
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    layer.borderColor = TKMStyle.Color.cardBorder.resolvedColor(with: traitCollection).cgColor
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    setNeedsLayout()
  }
}

// MARK: - Timeline Table Item & Cell

private class UpcomingReviewTimelineItem: TableModelItem {
  let entry: UpcomingReviewHourEntry
  let tapHandler: (UpcomingReviewTimelineCell) -> Void

  init(entry: UpcomingReviewHourEntry, tapHandler: @escaping (UpcomingReviewTimelineCell) -> Void) {
    self.entry = entry
    self.tapHandler = tapHandler
  }

  var cellFactory: TableModelCellFactory {
    .fromDefaultConstructor(cellClass: UpcomingReviewTimelineCell.self)
  }

  var rowHeight: CGFloat? { 52 }
}

private class UpcomingReviewTimelineCell: TableModelCell {
  @TypedModelItem var item: UpcomingReviewTimelineItem

  private let timeLabel = UILabel()
  private let spineTopLine = UIView()
  private let spineBottomLine = UIView()
  private let spineDot = UIView()
  private let barContainer = UIView()
  private let stackedBar = SRSStackedBarView()
  private let deltaLabel = UILabel()
  private let totalLabel = UILabel()

  private var barWidthConstraint: NSLayoutConstraint?

  private static let dotColor = UIColor { tc in
    tc.userInterfaceStyle == .dark
      ? UIColor(red: 0.788, green: 0.757, blue: 0.694, alpha: 1)
      : TKMStyle.Color.night
  }

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)
    selectionStyle = .none

    timeLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
    timeLabel.adjustsFontSizeToFitWidth = true
    timeLabel.minimumScaleFactor = 0.75

    spineTopLine.backgroundColor = TKMStyle.Color.grey80
    spineBottomLine.backgroundColor = TKMStyle.Color.grey80
    spineDot.layer.cornerRadius = 5

    deltaLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 14, weight: .bold)
    deltaLabel.textAlignment = .right
    deltaLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

    totalLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    totalLabel.textColor = TKMStyle.Color.grey66
    totalLabel.textAlignment = .right
    totalLabel.adjustsFontSizeToFitWidth = true
    totalLabel.minimumScaleFactor = 0.8

    let countsStack = UIStackView(arrangedSubviews: [deltaLabel, totalLabel])
    countsStack.axis = .vertical
    countsStack.alignment = .trailing
    countsStack.spacing = 1

    let spineContainer = UIView()
    for view in [spineTopLine, spineBottomLine, spineDot] {
      view.translatesAutoresizingMaskIntoConstraints = false
      spineContainer.addSubview(view)
    }

    stackedBar.translatesAutoresizingMaskIntoConstraints = false
    barContainer.addSubview(stackedBar)

    for view in [timeLabel, spineContainer, barContainer, countsStack] {
      view.translatesAutoresizingMaskIntoConstraints = false
      contentView.addSubview(view)
    }

    let barWidth = stackedBar.widthAnchor.constraint(equalTo: barContainer.widthAnchor,
                                                     multiplier: 1.0)
    barWidthConstraint = barWidth

    NSLayoutConstraint.activate([
      timeLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
      timeLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
      timeLabel.widthAnchor.constraint(equalToConstant: 54),

      spineContainer.leadingAnchor.constraint(equalTo: timeLabel.trailingAnchor, constant: 6),
      spineContainer.topAnchor.constraint(equalTo: contentView.topAnchor),
      spineContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
      spineContainer.widthAnchor.constraint(equalToConstant: 14),

      spineDot.centerXAnchor.constraint(equalTo: spineContainer.centerXAnchor),
      spineDot.centerYAnchor.constraint(equalTo: spineContainer.centerYAnchor),
      spineDot.widthAnchor.constraint(equalToConstant: 10),
      spineDot.heightAnchor.constraint(equalToConstant: 10),

      spineTopLine.centerXAnchor.constraint(equalTo: spineContainer.centerXAnchor),
      spineTopLine.topAnchor.constraint(equalTo: spineContainer.topAnchor),
      spineTopLine.bottomAnchor.constraint(equalTo: spineDot.centerYAnchor),
      spineTopLine.widthAnchor.constraint(equalToConstant: 2),

      spineBottomLine.centerXAnchor.constraint(equalTo: spineContainer.centerXAnchor),
      spineBottomLine.topAnchor.constraint(equalTo: spineDot.centerYAnchor),
      spineBottomLine.bottomAnchor.constraint(equalTo: spineContainer.bottomAnchor),
      spineBottomLine.widthAnchor.constraint(equalToConstant: 2),

      barContainer.leadingAnchor.constraint(equalTo: spineContainer.trailingAnchor, constant: 12),
      barContainer.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
      barContainer.heightAnchor.constraint(equalToConstant: 9),

      stackedBar.leadingAnchor.constraint(equalTo: barContainer.leadingAnchor),
      stackedBar.topAnchor.constraint(equalTo: barContainer.topAnchor),
      stackedBar.bottomAnchor.constraint(equalTo: barContainer.bottomAnchor),
      barWidth,

      countsStack.leadingAnchor.constraint(equalTo: barContainer.trailingAnchor, constant: 12),
      countsStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
      countsStack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
      countsStack.widthAnchor.constraint(equalToConstant: 64),
    ])

    isAccessibilityElement = true
    accessibilityTraits = .button
  }

  @available(*, unavailable)
  required init!(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func prepareForReuse() {
    super.prepareForReuse()
    // Do not access `item` here: baseItem is weak and may already be nil when the table model is
    // replaced during rerender().
    timeLabel.textColor = TKMStyle.Color.label
    spineDot.backgroundColor = Self.dotColor
    deltaLabel.textColor = TKMStyle.Color.label
  }

  override func update() {
    let entry = item.entry
    timeLabel.text = entry.hourLabel
    deltaLabel.text = "+\(entry.delta)"
    totalLabel.text = "\(entry.cumulativeTotal) total"

    switch entry.positionInDay {
    case .single:
      spineTopLine.isHidden = true
      spineBottomLine.isHidden = true
    case .first:
      spineTopLine.isHidden = true
      spineBottomLine.isHidden = false
    case .middle:
      spineTopLine.isHidden = false
      spineBottomLine.isHidden = false
    case .last:
      spineTopLine.isHidden = false
      spineBottomLine.isHidden = true
    }

    let fraction = min(1.0, max(0.12, CGFloat(entry.delta) / CGFloat(max(entry.maxDelta, 1))))
    barWidthConstraint?.isActive = false
    let newConstraint = stackedBar.widthAnchor.constraint(equalTo: barContainer.widthAnchor,
                                                          multiplier: fraction)
    newConstraint.isActive = true
    barWidthConstraint = newConstraint

    stackedBar.counts = [
      entry.composition.countByCategory[.apprentice] ?? 0,
      entry.composition.countByCategory[.guru] ?? 0,
      entry.composition.countByCategory[.master] ?? 0,
      entry.composition.countByCategory[.enlightened] ?? 0,
    ]

    setPopoverHighlighted(false)

    accessibilityIdentifier = entry.accessibilityId
    accessibilityLabel = "\(entry.dayLabel) \(entry.hourLabel), " +
      "\(entry.delta) new \(entry.delta == 1 ? "review" : "reviews"), " +
      "\(entry.cumulativeTotal) total"
    accessibilityHint = "Shows breakdown by SRS level and subject type"
  }

  func setPopoverHighlighted(_ highlighted: Bool) {
    timeLabel.textColor = highlighted ? TKMStyle.Color.accent : TKMStyle.Color.label
    spineDot.backgroundColor = highlighted ? TKMStyle.Color.accent : Self.dotColor
    deltaLabel.textColor = highlighted ? TKMStyle.Color.accent : TKMStyle.Color.label
  }

  override func didSelect() {
    item.tapHandler(self)
  }
}

// MARK: - Proportional Stacked SRS Bar

private class SRSStackedBarView: UIView {
  private static let categories: [SRSStageCategory] = [.apprentice, .guru, .master, .enlightened]

  var counts: [Int] = [] {
    didSet { setNeedsDisplay() }
  }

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
    guard let context = UIGraphicsGetCurrentContext(), bounds.width > 0, bounds.height > 0 else {
      return
    }

    let clipPath = UIBezierPath(roundedRect: bounds, cornerRadius: bounds.height / 2)
    context.addPath(clipPath.cgPath)
    context.clip()

    let nonZero = zip(Self.categories, counts).filter { $0.1 > 0 }
    let total = nonZero.reduce(0) { $0 + $1.1 }
    guard total > 0 else {
      context.setFillColor(TKMStyle.Color.grey80.resolvedColor(with: traitCollection).cgColor)
      context.fill(bounds)
      return
    }

    let gap: CGFloat = 1
    let totalGap = gap * CGFloat(max(nonZero.count - 1, 0))
    let usableWidth = max(bounds.width - totalGap, 0)
    var x: CGFloat = 0

    for (index, (category, count)) in nonZero.enumerated() {
      let isLast = index == nonZero.count - 1
      let width = isLast
        ? max(bounds.width - x, 0)
        : usableWidth * CGFloat(count) / CGFloat(total)
      let color = TKMStyle.fillColor(forSRSStageCategory: category)
        .resolvedColor(with: traitCollection)
      context.setFillColor(color.cgColor)
      context.fill(CGRect(x: x, y: 0, width: width, height: bounds.height))
      x += width + gap
    }
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    setNeedsDisplay()
  }
}

// MARK: - Breakdown Popover Controller

private class UpcomingReviewBreakdownPopoverController: UIViewController {
  private let entry: UpcomingReviewHourEntry

  init(entry: UpcomingReviewHourEntry) {
    self.entry = entry
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .clear

    let headerTitle = UILabel()
    let headerText = entry.isNow
      ? "AVAILABLE NOW"
      : "\(entry.dayLabel) · \(entry.hourLabel)".uppercased()
    headerTitle
      .attributedText = NSAttributedString(string: headerText,
                                           attributes: [
                                             .font: UIFont.systemFont(ofSize: 11,
                                                                      weight: .bold),
                                             .foregroundColor: TKMStyle.Color.grey33,
                                             .kern: 1.0,
                                           ])

    let countSummary: NSMutableAttributedString
    if entry.isNow {
      countSummary = NSMutableAttributedString(string: "\(entry.delta)",
                                               attributes: [
                                                 .font: UIFont
                                                   .monospacedDigitSystemFont(ofSize: 17,
                                                                              weight: .bold),
                                                 .foregroundColor: TKMStyle.Color.label,
                                               ])
      countSummary
        .append(NSAttributedString(string: " \(entry.delta == 1 ? "review" : "reviews") available",
                                   attributes: [
                                     .font: UIFont.monospacedDigitSystemFont(ofSize: 13,
                                                                             weight: .medium),
                                     .foregroundColor: TKMStyle.Color.grey33,
                                   ]))
    } else {
      countSummary = NSMutableAttributedString(string: "+\(entry.delta)",
                                               attributes: [
                                                 .font: UIFont
                                                   .monospacedDigitSystemFont(ofSize: 17,
                                                                              weight: .bold),
                                                 .foregroundColor: TKMStyle.Color.label,
                                               ])
      countSummary.append(NSAttributedString(string: " new  ·  \(entry.cumulativeTotal) total",
                                             attributes: [
                                               .font: UIFont.monospacedDigitSystemFont(ofSize: 13,
                                                                                       weight: .medium),
                                               .foregroundColor: TKMStyle.Color.grey33,
                                             ]))
    }
    let summaryLabel = UILabel()
    summaryLabel.attributedText = countSummary

    let headerStack = UIStackView(arrangedSubviews: [headerTitle, summaryLabel])
    headerStack.axis = .vertical
    headerStack.spacing = 2

    let divider = UIView()
    divider.backgroundColor = TKMStyle.Color.separator
    divider.translatesAutoresizingMaskIntoConstraints = false
    divider.heightAnchor.constraint(equalToConstant: 1).isActive = true

    // Left column: By SRS Level
    let srsColumn = UIStackView()
    srsColumn.axis = .vertical
    srsColumn.spacing = 6
    srsColumn.addArrangedSubview(makeColumnHeading("By SRS Level"))
    let srsCategories: [(SRSStageCategory, String)] = [
      (.apprentice, "Apprentice"),
      (.guru, "Guru"),
      (.master, "Master"),
      (.enlightened, "Enlightened"),
    ]
    for (category, name) in srsCategories {
      let count = entry.composition.countByCategory[category] ?? 0
      srsColumn.addArrangedSubview(makeBreakdownRow(title: name,
                                                    count: count,
                                                    color: TKMStyle
                                                      .fillColor(forSRSStageCategory: category),
                                                    isCircle: true))
    }

    // Vertical separator
    let vDivider = UIView()
    vDivider.backgroundColor = TKMStyle.Color.separator
    vDivider.translatesAutoresizingMaskIntoConstraints = false
    vDivider.widthAnchor.constraint(equalToConstant: 1).isActive = true

    // Right column: By Type
    let typeColumn = UIStackView()
    typeColumn.axis = .vertical
    typeColumn.spacing = 6
    typeColumn.addArrangedSubview(makeColumnHeading("By Type"))
    let subjectTypes: [(TKMSubject.TypeEnum, String)] = [
      (.radical, "Radical"),
      (.kanji, "Kanji"),
      (.vocabulary, "Vocab"),
    ]
    for (subjectType, name) in subjectTypes {
      let count = entry.composition.countByType[subjectType] ?? 0
      typeColumn.addArrangedSubview(makeBreakdownRow(title: name,
                                                     count: count,
                                                     color: TKMStyle
                                                       .color2(forSubjectType: subjectType),
                                                     isCircle: false))
    }
    // Spacer to top-align with the 4-row SRS column.
    let spacer = UIView()
    spacer.setContentHuggingPriority(.defaultLow, for: .vertical)
    typeColumn.addArrangedSubview(spacer)

    let columnsStack = UIStackView(arrangedSubviews: [srsColumn, vDivider, typeColumn])
    columnsStack.axis = .horizontal
    columnsStack.alignment = .fill
    columnsStack.spacing = 12
    srsColumn.widthAnchor.constraint(equalTo: typeColumn.widthAnchor, multiplier: 1.15)
      .isActive = true

    let rootStack = UIStackView(arrangedSubviews: [headerStack, divider, columnsStack])
    rootStack.axis = .vertical
    rootStack.spacing = 10
    rootStack.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(rootStack)

    let guide = view.safeAreaLayoutGuide
    NSLayoutConstraint.activate([
      rootStack.topAnchor.constraint(equalTo: guide.topAnchor, constant: 14),
      rootStack.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -14),
      rootStack.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 16),
      rootStack.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
    ])

    let targetWidth: CGFloat = 304
    let fittingSize = view.systemLayoutSizeFitting(CGSize(width: targetWidth,
                                                          height: UIView.layoutFittingCompressedSize
                                                            .height),
                                                   withHorizontalFittingPriority: .required,
                                                   verticalFittingPriority: .fittingSizeLevel)
    preferredContentSize = CGSize(width: targetWidth, height: ceil(fittingSize.height))
  }

  private func makeColumnHeading(_ text: String) -> UILabel {
    let label = UILabel()
    label.attributedText = NSAttributedString(string: text.uppercased(),
                                              attributes: [
                                                .font: UIFont.systemFont(ofSize: 10, weight: .bold),
                                                .foregroundColor: TKMStyle.Color.grey66,
                                                .kern: 0.8,
                                              ])
    return label
  }

  private func makeBreakdownRow(title: String, count: Int, color: UIColor,
                                isCircle: Bool) -> UIView {
    let swatch = UIView()
    swatch.backgroundColor = color
    swatch.translatesAutoresizingMaskIntoConstraints = false
    let size: CGFloat = isCircle ? 7 : 9
    swatch.layer.cornerRadius = isCircle ? size / 2 : 2.5
    NSLayoutConstraint.activate([
      swatch.widthAnchor.constraint(equalToConstant: size),
      swatch.heightAnchor.constraint(equalToConstant: size),
    ])

    let nameLabel = UILabel()
    nameLabel.text = title
    nameLabel.font = UIFont.systemFont(ofSize: 12, weight: .regular)
    nameLabel.textColor = TKMStyle.Color.grey33

    let countLabel = UILabel()
    countLabel.text = "\(count)"
    countLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
    countLabel.textColor = count > 0 ? TKMStyle.Color.label : TKMStyle.Color.grey66
    countLabel.textAlignment = .right
    countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

    let leftStack = UIStackView(arrangedSubviews: [swatch, nameLabel])
    leftStack.axis = .horizontal
    leftStack.alignment = .center
    leftStack.spacing = 6

    let rowStack = UIStackView(arrangedSubviews: [leftStack, countLabel])
    rowStack.axis = .horizontal
    rowStack.alignment = .center
    rowStack.spacing = 8
    return rowStack
  }
}
