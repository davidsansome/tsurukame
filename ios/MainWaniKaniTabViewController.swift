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

private let kSRSStagesURL = URL(string: "https://knowledge.wanikani.com/wanikani/srs-stages/")!

private func setTableViewCellCount(_ item: BasicModelItem, count: Int,
                                   disabledMessage: String? = nil) -> Bool {
  item.subtitle = count < 0 ? "-" : "\(count)"
  item.isEnabled = count > 0 && (disabledMessage == nil)

  if let message = disabledMessage {
    item.title = "\(item.title!) (\(message))"
  }

  return item.isEnabled
}

private let kWideDashboardBreakpoint: CGFloat = 720
private let kMaxDashboardContentWidth: CGFloat = 820

class MainWaniKaniTabViewController: UITableViewController {
  protocol Delegate: AnyObject {
    func didPullToRefresh()
  }

  var services: TKMServices!
  var model: TableModel!
  weak var delegate: Delegate?

  var selectedSubjectCatalogLevel = -1
  var selectedSrsStageCategory = SRSStageCategory.apprentice

  var hasLessons = false
  var hasReviews = false
  private var isUsingWideHeroLayout = false
  private var defaultHorizontalMargins: (leading: CGFloat, trailing: CGFloat)?

  private var isWideLayout: Bool {
    view.bounds.width >= kWideDashboardBreakpoint
  }

  func setup(services: TKMServices, delegate: Delegate?) {
    self.services = services
    self.delegate = delegate
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    tableView.cellLayoutMarginsFollowReadableWidth = false

    // Add a refresh control for when the user pulls down.
    let refreshControl = UIRefreshControl()
    refreshControl.tintColor = TKMStyle.Color.label
    refreshControl.backgroundColor = nil
    refreshControl.attributedTitle = NSMutableAttributedString(string: "Pull to refresh...")
    refreshControl.addAction(for: .valueChanged) { [unowned self, unowned refreshControl] in
      refreshControl.endRefreshing()
      self.delegate?.didPullToRefresh()
    }
    tableView.refreshControl = refreshControl
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    // Rebuild before appearing so returning from Lesson Settings updates the hero immediately.
    recreateTableModel()
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    updateReadableMargins()
    if services != nil, isWideLayout != isUsingWideHeroLayout,
       services.localCachingClient.getUserInfo() != nil {
      recreateTableModel()
    }
  }

  private func updateReadableMargins() {
    if defaultHorizontalMargins == nil {
      defaultHorizontalMargins = (tableView.directionalLayoutMargins.leading,
                                  tableView.directionalLayoutMargins.trailing)
    }
    let defaults = defaultHorizontalMargins ?? (16, 16)
    let leadingMargin: CGFloat
    let trailingMargin: CGFloat
    if tableView.bounds.width > kMaxDashboardContentWidth + defaults.leading + defaults.trailing {
      let centered = floor((tableView.bounds.width - kMaxDashboardContentWidth) / 2)
      leadingMargin = max(defaults.leading, centered)
      trailingMargin = max(defaults.trailing, centered)
    } else {
      leadingMargin = defaults.leading
      trailingMargin = defaults.trailing
    }
    if abs(tableView.directionalLayoutMargins.leading - leadingMargin) > 0.5 ||
      abs(tableView.directionalLayoutMargins.trailing - trailingMargin) > 0.5 {
      var margins = tableView.directionalLayoutMargins
      margins.leading = leadingMargin
      margins.trailing = trailingMargin
      tableView.directionalLayoutMargins = margins
    }
  }

  func update() {
    recreateTableModel()
  }

  private func recreateTableModel() {
    guard let user = services.localCachingClient.getUserInfo() else { return }
    let useWideHero = isWideLayout
    isUsingWideHeroLayout = useWideHero

    // make sure that the selected subject level is reset each time table is loaded in case things
    // change
    selectedSubjectCatalogLevel = -1
    selectedSrsStageCategory = SRSStageCategory.apprentice

    let lessons = services.localCachingClient.availableLessonCount
    let reviews = services.localCachingClient.availableReviewCount
    let recentMistakes = services.localCachingClient.getRecentMistakesCount()
    let recentLessonCount = services.localCachingClient.recentLessonCount
    let leechCount = services.localCachingClient.leechCount
    let upcomingReviews = services.localCachingClient.upcomingReviews
    let reviewComposition = services.localCachingClient.availableSubjects.reviewComposition
    let currentLevelAssignments = services.localCachingClient.getAssignmentsAtUsersCurrentLevel()

    let model = MutableTableModel(tableView: tableView)

    if !user.hasVacationStartedAt {
      model.addSection()
      let apprenticeCount = services.localCachingClient.apprenticeCount
      let limit = Settings.apprenticeLessonsLimit
      let apprenticeLimitReached = apprenticeCount >= limit
        ? HomeHeroItem.ApprenticeLimitReached(count: apprenticeCount, limit: limit) : nil
      let alreadyPassedButApprenticeCount = apprenticeCount - recentLessonCount
      hasLessons = lessons > 0 && apprenticeLimitReached == nil
      hasReviews = reviews > 0

      let now = services.dateProvider.now
      if useWideHero {
        let hero = WideHomeHeroItem(reviewCount: reviews, lessonCount: lessons,
                                    apprenticeLimitReached: apprenticeLimitReached,
                                    upcomingReviews: upcomingReviews, date: now,
                                    dateProvider: services.dateProvider)
        hero.startReviews = { [unowned self] in self.startReviews() }
        hero.startLessons = { [unowned self] in self.startLessons() }
        hero.showLessonPicker = { [unowned self] in self.showLessonPicker() }
        hero.showLessonSettings = { [unowned self] in self.showLessonSettings() }
        model.add(hero)
      } else {
        let hero = HomeHeroItem(reviewCount: reviews, lessonCount: lessons,
                                apprenticeLimitReached: apprenticeLimitReached,
                                upcomingReviews: upcomingReviews, date: now,
                                dateProvider: services.dateProvider)
        hero.startReviews = { [unowned self] in self.startReviews() }
        hero.startLessons = { [unowned self] in self.startLessons() }
        hero.showLessonPicker = { [unowned self] in self.showLessonPicker() }
        hero.showLessonSettings = { [unowned self] in self.showLessonSettings() }
        model.add(hero)
      }

      model.add(section: "Upcoming reviews")
      model.add(UpcomingReviewsChartItem(reviewComposition: reviewComposition,
                                         date: now,
                                         services: services) { [unowned self] in
          self.showTableForecast()
        })
      model
        .add(createCurrentLevelReviewTimeItem(services: services,
                                              currentLevelAssignments: currentLevelAssignments))

      // Practice sessions over particular sets of items, each shown only when it has some.
      if recentLessonCount > 0 || recentMistakes > 0 || alreadyPassedButApprenticeCount > 0 ||
        leechCount > 0 {
        model.add(section: "Extra study")
      }

      if recentLessonCount > 0 {
        let recentLessonsItem = BasicModelItem(style: .value1,
                                               title: "Review recent lessons",
                                               subtitle: "",
                                               accessoryType: .disclosureIndicator) { [
          unowned self
        ] in
          self.startRecentLessonReviews()
        }
        _ = setTableViewCellCount(recentLessonsItem, count: recentLessonCount)
        model.add(recentLessonsItem)
      }

      if recentMistakes > 0 {
        let recentMistakesItem = BasicModelItem(style: .value1,
                                                title: "Review recent mistakes",
                                                subtitle: "",
                                                accessoryType: .disclosureIndicator) { [
          unowned self
        ] in
          self.startRecentMistakeReviews()
        }
        _ = setTableViewCellCount(recentMistakesItem, count: recentMistakes)
        model.add(recentMistakesItem)
      }

      if alreadyPassedButApprenticeCount > 0 {
        let alreadyPassedApprenticeItem = BasicModelItem(style: .value1,
                                                         title: "Review apprentice leeches",
                                                         subtitle: "",
                                                         accessoryType: .disclosureIndicator) { [
          unowned self
        ] in
          self.startAlreadyPassedApprenticeReviews()
        }
        _ = setTableViewCellCount(alreadyPassedApprenticeItem,
                                  count: alreadyPassedButApprenticeCount)
        model.add(alreadyPassedApprenticeItem)
      }

      if leechCount > 0 {
        let allLeechItem = BasicModelItem(style: .value1,
                                          title: "Review all leeches",
                                          subtitle: "",
                                          accessoryType: .disclosureIndicator) { [
          unowned self
        ] in
          self.startAllLeechReviews()
        }
        _ = setTableViewCellCount(allLeechItem,
                                  count: leechCount)
        model.add(allLeechItem)
      }
    }

    if Settings.showPreviousLevelGraph, user.currentLevel > 1,
       !services.localCachingClient.hasCompletedPreviousLevel() {
      let previousLevel = Int(user.currentLevel) - 1
      model
        .add(section: "Previous level (\(user.currentLevel - 1))")
      let currentGraphLevelAssignments = services.localCachingClient
        .getAssignments(level: previousLevel)
      model.add(CurrentLevelChartItem(currentLevelAssignments: currentGraphLevelAssignments))
      addShowRemainingAllItems(model: model, level: previousLevel)
      // add header for next section; graph and other items will be added after this if/else block
      model.add(section: "Current level (\(user.currentLevel))")
    } else {
      model.add(section: "Current level")
    }

    model.add(CurrentLevelChartItem(currentLevelAssignments: currentLevelAssignments))

    if !user.hasVacationStartedAt {
      model
        .add(createLevelTimeRemainingItem(services: services,
                                          currentLevelAssignments: currentLevelAssignments))
    }
    addShowRemainingAllItems(model: model, level: Int(user.currentLevel))

    model.add(section: "All levels")
    model.sections[model.sections.count - 1].headerInfoButton = TableModel
      .HeaderInfoButton(accessibilityLabel: "About SRS stages",
                        accessibilityIdentifier: "allLevelsInfoButton") {
        UIApplication.shared.open(kSRSStagesURL)
      }
    var srsCounts = [SRSStageCategory: Int]()
    for category in SRSStageCategory.apprentice ... SRSStageCategory.burned {
      srsCounts[category] = Int(services.localCachingClient.srsCategoryCounts[category.rawValue])
    }
    model.add(SRSBreakdownItem(counts: srsCounts))
    for category in SRSStageCategory.apprentice ... SRSStageCategory.burned {
      let count = services.localCachingClient.srsCategoryCounts[category.rawValue]
      let item = SRSStageCategoryItem(stageCategory: category, count: Int(count),
                                      accessoryType: count > 0 ? .disclosureIndicator : .none)
      if count > 0 {
        item.tapHandler = { [weak self] in
          if let self = self {
            self.selectedSrsStageCategory = category
            self.perform(segue: StoryboardSegue.Main.viewItemsInSrsCategory, sender: self)
          }
        }
      }
      model.add(item)
      if category == SRSStageCategory.burned, count > 0 {
        model.add(BasicModelItem(style: .value1,
                                 title: "Review burned items",
                                 subtitle: "",
                                 accessoryType: .disclosureIndicator) { [unowned self] in
            self.startBurnedItemReviews()
          })
      }
    }

    if Settings.allowExcludeItems {
      let excludedCount = services.localCachingClient.excludedCount()
      if excludedCount > 0 {
        let excludedItems = BasicModelItem(style: .value1,
                                           title: "Excluded items",
                                           accessoryType: .disclosureIndicator) { [
          unowned self
        ] in
          self
            .perform(segue: StoryboardSegue.Main.showExcluded,
                     sender: self)
        }

        _ = setTableViewCellCount(excludedItems, count: excludedCount)
        model.add(excludedItems)
      }
    }

    self.model = model
    tableView.reloadData()
  }

  private func addShowRemainingAllItems(model: MutableTableModel, level: Int) {
    model.add(BasicModelItem(style: .default,
                             title: "Show remaining",
                             subtitle: nil,
                             accessoryType: .disclosureIndicator) { [weak self] in
        if let self = self {
          self.selectedSubjectCatalogLevel = level
          self.perform(segue: StoryboardSegue.Main.showRemaining, sender: self)
        }
      })
    model.add(BasicModelItem(style: .default,
                             title: "Show all",
                             subtitle: "",
                             accessoryType: .disclosureIndicator) { [weak self] in
        if let self = self {
          if let splitVC = self.visibleSidebarSplitViewController {
            splitVC.showSubjectCatalogue(level: level)
          } else {
            self.selectedSubjectCatalogLevel = level
            self.perform(segue: StoryboardSegue.Main.showAll, sender: self)
          }
        }
      })
  }

  // MARK: - UIViewController

  override func prepare(for segue: UIStoryboardSegue, sender _: Any?) {
    switch StoryboardSegue.Main(segue) {
    case .startReviews:
      let assignments = services.localCachingClient.getNonExcludedAssignments()
      var items = ReviewItem.readyForReview(assignments: assignments,
                                            localCachingClient: services.localCachingClient)
      if items.count == 0 {
        return
      }

      items = sortReviewItems(items: items, services: services)

      if Settings.reviewItemsLimitEnabled && items.count > Settings.reviewItemsLimit {
        print("Truncating \(items.count) review items to \(Settings.reviewItemsLimit)")
        items = Array(items[0 ..< Int(Settings.reviewItemsLimit)])
      }

      let vc = segue.destination as! ReviewContainerViewController
      vc.setup(services: services, items: items)

    case .startRecentMistakeReviews:
      let assignments = services.localCachingClient.getAllRecentMistakeAssignments()
      let items = ReviewItem.readyForRecentMistakesReview(assignments: assignments,
                                                          localCachingClient: services
                                                            .localCachingClient).shuffled()
      if items.count == 0 {
        return
      }

      let vc = segue.destination as! ReviewContainerViewController
      vc.setup(services: services, items: items, isPracticeSession: true)

    case .startRecentLessonReviews:
      let assignments = services.localCachingClient.getAllRecentLessonAssignments()
      let items = ReviewItem.readyForRecentLessonReview(assignments: assignments,
                                                        localCachingClient: services
                                                          .localCachingClient).shuffled()
      if items.count == 0 {
        return
      }

      let vc = segue.destination as! ReviewContainerViewController
      vc.setup(services: services, items: items, isPracticeSession: true)

    case .startAlreadyPassedApprenticeReviews:
      // load apprentice items, then keep the ones that have been passed.
      let apprenticeItems = services.localCachingClient
        .getAssignmentsInCategory(category: SRSStageCategory.apprentice)
      let items = ReviewItem.readyForAlreadyPassedApprenticeReview(assignments: apprenticeItems,
                                                                   localCachingClient: services
                                                                     .localCachingClient).shuffled()
      if items.count == 0 {
        return
      }

      let vc = segue.destination as! ReviewContainerViewController
      vc.setup(services: services, items: items, isPracticeSession: true)

    case .startAllLeechReviews:
      let leechItems = services.localCachingClient.getAllLeeches()
      let items = ReviewItem.readyForLeechReview(assignments: leechItems,
                                                 localCachingClient: services
                                                   .localCachingClient).shuffled()
      if items.count == 0 {
        return
      }

      let vc = segue.destination as! ReviewContainerViewController
      vc.setup(services: services, items: items, isPracticeSession: true)

    case .startBurnedItemReviews:
      let vc = segue.destination as! BurnedReviewFiltersViewController
      vc.setup(services: services)

    case .startLessons:
      let assignments = services.localCachingClient.getNonExcludedAssignments()
      var items = ReviewItem.readyForLessons(assignments: assignments,
                                             localCachingClient: services.localCachingClient)
        .shuffled()
      if items.count == 0 {
        return
      }

      items = items.sorted(by: { a, b in a.compareForLessons(other: b) })
      if items.count > Settings.lessonBatchSize {
        items = Array(items[0 ..< Int(Settings.lessonBatchSize)])
      }

      let vc = segue.destination as! LessonsViewController
      vc.setup(services: services, items: items)

    case .showLessonPicker:
      let vc = segue.destination as! LessonPickerViewController
      vc.setup(services: services)

    case .showAll:
      let vc = segue.destination as! SubjectCatalogueViewController
      vc.setup(services: services, level: selectedSubjectCatalogLevel)

    case .showRemaining:
      let vc = segue.destination as! SubjectsRemainingViewController
      vc.setup(services: services, level: selectedSubjectCatalogLevel)

    case .showExcluded:
      let vc = segue.destination as! SubjectsExcludedViewController
      vc.setup(services: services, category: selectedSrsStageCategory,
               showAnswers: Settings.subjectCatalogueViewShowAnswers)

    case .tableForecast:
      let vc = segue.destination as! UpcomingReviewsViewController
      vc.setup(services: services)

    case .viewItemsInSrsCategory:
      let vc = segue.destination as! SubjectsByCategoryViewController
      vc.setup(services: services, category: selectedSrsStageCategory,
               showAnswers: Settings.subjectCatalogueViewShowAnswers)

    default:
      break
    }
  }

  // MARK: - Keyboard navigation

  override var keyCommands: [UIKeyCommand]? {
    var ret = [UIKeyCommand]()

    // Press return to keep studying, first lessons then reviews
    if hasLessons, !hasReviews {
      ret.append(UIKeyCommand(input: "\r",
                              modifierFlags: [],
                              action: #selector(startLessons),
                              discoverabilityTitle: "Continue lessons"))
    } else if hasReviews {
      ret.append(UIKeyCommand(input: "\r",
                              modifierFlags: [],
                              action: #selector(startReviews),
                              discoverabilityTitle: "Continue reviews"))
    }

    // Command L to start lessons, if any
    if hasLessons {
      ret.append(UIKeyCommand(input: "l",
                              modifierFlags: [.command],
                              action: #selector(startLessons),
                              discoverabilityTitle: "Start lessons"))
    }

    // Command R to start reviews, if any
    if hasReviews {
      ret.append(UIKeyCommand(input: "r",
                              modifierFlags: [.command],
                              action: #selector(startReviews),
                              discoverabilityTitle: "Start reviews"))
    }

    return ret
  }

  @objc func startReviews() {
    perform(segue: StoryboardSegue.Main.startReviews, sender: self)
  }

  @objc func startLessons() {
    perform(segue: StoryboardSegue.Main.startLessons, sender: self)
  }

  @objc func showLessonPicker() {
    perform(segue: StoryboardSegue.Main.showLessonPicker, sender: self)
  }

  @objc func showLessonSettings() {
    let vc = StoryboardScene.LessonSettings.initialScene.instantiate()
    navigationController?.pushViewController(vc, animated: true)
  }

  private var visibleSidebarSplitViewController: MainSplitViewController? {
    guard let splitVC = splitViewController as? MainSplitViewController,
          !splitVC.isCollapsed,
          splitVC.displayMode == .oneBesideSecondary else {
      return nil
    }
    return splitVC
  }

  @objc func showTableForecast() {
    if let splitVC = visibleSidebarSplitViewController {
      splitVC.selectDestination(.upcomingReviews)
    } else {
      perform(segue: StoryboardSegue.Main.tableForecast, sender: self)
    }
  }

  @objc func startRecentMistakeReviews() {
    perform(segue: StoryboardSegue.Main.startRecentMistakeReviews, sender: self)
  }

  @objc func startRecentLessonReviews() {
    perform(segue: StoryboardSegue.Main.startRecentLessonReviews, sender: self)
  }

  @objc func startAlreadyPassedApprenticeReviews() {
    perform(segue: StoryboardSegue.Main.startAlreadyPassedApprenticeReviews, sender: self)
  }

  @objc func startAllLeechReviews() {
    perform(segue: StoryboardSegue.Main.startAllLeechReviews, sender: self)
  }

  @objc func startBurnedItemReviews() {
    if let splitVC = visibleSidebarSplitViewController {
      splitVC.selectDestination(.burnedReview)
    } else {
      perform(segue: StoryboardSegue.Main.startBurnedItemReviews, sender: self)
    }
  }
}

// MARK: - Adaptive Wide Hero Row

private let kWideHeroCardSpacing: CGFloat = 12
private let kWideHeroCardHeight: CGFloat = 96
private let kWideHeroButtonHeight: CGFloat = 44

private func wideHeroArrowImage(pointSize: CGFloat) -> UIImage? {
  UIImage(systemName: "arrow.right",
          withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: .bold))
}

private func wideHeroCaptionText(_ text: String, color: UIColor) -> NSAttributedString {
  NSAttributedString(string: text, attributes: [
    .font: UIFont.systemFont(ofSize: 12, weight: .bold),
    .foregroundColor: color,
    .kern: 2,
  ])
}

// Side-by-side Reviews and Lessons hero cards used on wide (regular / macOS) layouts so the top
// banners aren't stretched full-width and more of the dashboard fits above the fold.
private class WideHomeHeroItem: TableModelItem {
  let reviewCount: Int
  let lessonCount: Int
  let apprenticeLimitReached: HomeHeroItem.ApprenticeLimitReached?
  let nextReviewDate: Date?
  let nextReviewCount: Int
  let dateProvider: DateProvider

  var startReviews: (() -> Void)?
  var startLessons: (() -> Void)?
  var showLessonPicker: (() -> Void)?
  var showLessonSettings: (() -> Void)?

  init(reviewCount: Int, lessonCount: Int,
       apprenticeLimitReached: HomeHeroItem.ApprenticeLimitReached?,
       upcomingReviews: [Int], date: Date,
       dateProvider: DateProvider = SystemDateProvider()) {
    self.reviewCount = reviewCount
    self.lessonCount = lessonCount
    self.apprenticeLimitReached = apprenticeLimitReached
    self.dateProvider = dateProvider

    if let index = upcomingReviews.firstIndex(where: { $0 > 0 }) {
      let startOfHour = dateProvider.calendar.dateInterval(of: .hour, for: date)?.start ?? date
      nextReviewDate = startOfHour.addingTimeInterval(Double(index + 1) * 3600)
      nextReviewCount = upcomingReviews[index]
    } else {
      nextReviewDate = nil
      nextReviewCount = 0
    }
  }

  var cellFactory: TableModelCellFactory {
    .fromDefaultConstructor(cellClass: WideHomeHeroCell.self)
  }
}

private class WideHomeHeroCell: TableModelCell {
  @TypedModelItem var item: WideHomeHeroItem

  private let reviewsCard = WideHomeReviewsCard()
  private let caughtUpCard = WideHomeCaughtUpCard()
  private let lessonsCard = WideHomeLessonsCard()

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)
    selectionStyle = .none

    reviewsCard.addAction(UIAction { [weak self] _ in self?.item.startReviews?() },
                          for: .touchUpInside)
    lessonsCard.startButton.addAction(UIAction { [weak self] _ in self?.item.startLessons?() },
                                      for: .touchUpInside)
    lessonsCard.pickButton.addAction(UIAction { [weak self] _ in self?.item.showLessonPicker?() },
                                     for: .touchUpInside)

    let stack = UIStackView(arrangedSubviews: [reviewsCard, caughtUpCard, lessonsCard])
    stack.axis = .horizontal
    stack.distribution = .fillEqually
    stack.alignment = .fill
    stack.spacing = kWideHeroCardSpacing
    stack.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(stack)

    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
      stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
      stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
      stack.heightAnchor.constraint(equalToConstant: kWideHeroCardHeight),
    ])
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func update() {
    backgroundConfiguration = UIBackgroundConfiguration.clear()

    let hasReviews = item.reviewCount > 0
    reviewsCard.isHidden = !hasReviews
    caughtUpCard.isHidden = hasReviews
    reviewsCard.count = item.reviewCount
    caughtUpCard.setNextReview(date: item.nextReviewDate,
                               count: item.nextReviewCount,
                               dateProvider: item.dateProvider)

    lessonsCard.count = item.lessonCount
    if let limit = item.apprenticeLimitReached {
      lessonsCard.detail = "paused (\(limit.count)/\(limit.limit) Apprentice)"
    } else {
      lessonsCard.detail = "ready"
    }
    lessonsCard.setEnabled(item.lessonCount > 0 && item.apprenticeLimitReached == nil)
  }
}

private class WideHomeReviewsCard: UIControl, UIPointerInteractionDelegate {
  var count = 0 {
    didSet {
      countLabel.text = "\(count)"
      accessibilityLabel = "Start \(count) reviews"
    }
  }

  private let waves = WavesView()
  private let captionLabel = UILabel()
  private let countLabel = UILabel()
  private let readyLabel = UILabel()
  private let startPill = UIView()

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = TKMStyle.Color.night
    layer.cornerRadius = 22
    layer.cornerCurve = .continuous
    clipsToBounds = true
    isAccessibilityElement = true
    accessibilityTraits = .button

    waves.isAccessibilityElement = false

    captionLabel.attributedText = wideHeroCaptionText("REVIEWS",
                                                      color: TKMStyle.Color.onNightSecondary)
    countLabel.font = UIFont.systemFont(ofSize: 40, weight: .heavy)
    countLabel.textColor = TKMStyle.Color.onNight
    countLabel.adjustsFontSizeToFitWidth = true
    countLabel.minimumScaleFactor = 0.75
    readyLabel.text = "ready now"
    readyLabel.font = UIFont.systemFont(ofSize: 15)
    readyLabel.textColor = TKMStyle.Color.onNightSecondary
    readyLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    let countRow = UIStackView(arrangedSubviews: [countLabel, readyLabel])
    countRow.alignment = .firstBaseline
    countRow.spacing = 8
    let text = UIStackView(arrangedSubviews: [captionLabel, countRow])
    text.axis = .vertical
    text.alignment = .leading

    startPill.backgroundColor = TKMStyle.Color.onNight
    startPill.layer.cornerRadius = 12
    startPill.layer.cornerCurve = .continuous
    let startLabel = UILabel()
    startLabel.text = "Start"
    startLabel.font = UIFont.systemFont(ofSize: 16, weight: .bold)
    startLabel.textColor = TKMStyle.Color.night
    let arrow = UIImageView(image: wideHeroArrowImage(pointSize: 14))
    arrow.tintColor = TKMStyle.Color.night
    let pillContent = UIStackView(arrangedSubviews: [startLabel, arrow])
    pillContent.alignment = .center
    pillContent.spacing = 6
    pillContent.translatesAutoresizingMaskIntoConstraints = false
    startPill.addSubview(pillContent)
    startPill.setContentCompressionResistancePriority(.required, for: .horizontal)
    startPill.setContentHuggingPriority(.required, for: .horizontal)

    for view in [waves, text, startPill] {
      view.translatesAutoresizingMaskIntoConstraints = false
      view.isUserInteractionEnabled = false
      addSubview(view)
    }
    NSLayoutConstraint.activate([
      waves.leadingAnchor.constraint(equalTo: leadingAnchor),
      waves.trailingAnchor.constraint(equalTo: trailingAnchor),
      waves.bottomAnchor.constraint(equalTo: bottomAnchor),
      waves.heightAnchor.constraint(equalToConstant: 52),
      text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
      text.centerYAnchor.constraint(equalTo: centerYAnchor),
      text.trailingAnchor.constraint(lessThanOrEqualTo: startPill.leadingAnchor, constant: -12),
      startPill.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      startPill.centerYAnchor.constraint(equalTo: centerYAnchor),
      startPill.heightAnchor.constraint(equalToConstant: kWideHeroButtonHeight),
      pillContent.leadingAnchor.constraint(equalTo: startPill.leadingAnchor, constant: 16),
      pillContent.trailingAnchor.constraint(equalTo: startPill.trailingAnchor, constant: -16),
      pillContent.centerYAnchor.constraint(equalTo: startPill.centerYAnchor),
    ])

    addInteraction(UIPointerInteraction(delegate: self))
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var isHighlighted: Bool {
    didSet {
      UIView.animate(withDuration: 0.15) {
        self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.98, y: 0.98) : .identity
      }
    }
  }

  func pointerInteraction(_: UIPointerInteraction,
                          styleFor _: UIPointerRegion) -> UIPointerStyle? {
    UIPointerStyle(effect: .hover(UITargetedPreview(view: self),
                                  preferredTintMode: .overlay,
                                  prefersShadow: false,
                                  prefersScaledContent: false))
  }
}

private class WideHomeCaughtUpCard: UIView {
  private let iconCircle = UIView()
  private let titleLabel = UILabel()
  private let subtitleLabel = UILabel()

  private var formatter: DateFormatter = SystemDateProvider().dateFormatter(template: "ha")

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = TKMStyle.Color.cellBackground
    layer.cornerRadius = 22
    layer.cornerCurve = .continuous
    layer.borderWidth = 1
    isAccessibilityElement = true

    iconCircle.backgroundColor = TKMStyle.Color.night
    iconCircle.layer.cornerRadius = 18
    let icon = UIImageView(image: UIImage(systemName: "checkmark",
                                          withConfiguration: UIImage
                                            .SymbolConfiguration(pointSize: 14, weight: .bold)))
    icon.tintColor = TKMStyle.Color.onNight
    icon.translatesAutoresizingMaskIntoConstraints = false
    iconCircle.addSubview(icon)

    titleLabel.text = "All caught up on reviews"
    titleLabel.font = UIFont.systemFont(ofSize: 15, weight: .bold)
    titleLabel.textColor = TKMStyle.Color.label
    subtitleLabel.font = UIFont.systemFont(ofSize: 13)
    subtitleLabel.textColor = TKMStyle.Color.grey33
    subtitleLabel.adjustsFontSizeToFitWidth = true
    subtitleLabel.minimumScaleFactor = 0.8

    let text = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
    text.axis = .vertical
    text.spacing = 2

    for view in [iconCircle, text] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    NSLayoutConstraint.activate([
      iconCircle.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
      iconCircle.centerYAnchor.constraint(equalTo: centerYAnchor),
      iconCircle.widthAnchor.constraint(equalToConstant: 36),
      iconCircle.heightAnchor.constraint(equalToConstant: 36),
      icon.centerXAnchor.constraint(equalTo: iconCircle.centerXAnchor),
      icon.centerYAnchor.constraint(equalTo: iconCircle.centerYAnchor),
      text.leadingAnchor.constraint(equalTo: iconCircle.trailingAnchor, constant: 12),
      text.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
      text.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
    updateColors()
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func setNextReview(date: Date?, count: Int, dateProvider: DateProvider) {
    if let date = date {
      formatter = dateProvider.dateFormatter(template: "ha")
      let items = count == 1 ? "1 item" : "\(count) items"
      subtitleLabel.text = "Next review at \(formatter.string(from: date)) (\(items))"
    } else {
      subtitleLabel.text = "No reviews in the next few days"
    }
    accessibilityLabel = "\(titleLabel.text!). \(subtitleLabel.text!)"
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    updateColors()
  }

  private func updateColors() {
    layer.borderColor = TKMStyle.Color.cardBorder.resolvedColor(with: traitCollection).cgColor
  }
}

private class WideHomeLessonsCard: UIView {
  let pickButton = UIButton(type: .system)
  let startButton = UIButton(type: .system)

  var count = 0 {
    didSet {
      countLabel.text = "\(count)"
      updateAccessibility()
    }
  }

  var detail = "" {
    didSet {
      detailLabel.text = detail
      updateAccessibility()
    }
  }

  private let captionLabel = UILabel()
  private let countLabel = UILabel()
  private let detailLabel = UILabel()
  private weak var textAccessibilityElement: UIView?

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = TKMStyle.Color.cellBackground
    layer.cornerRadius = 22
    layer.cornerCurve = .continuous
    layer.borderWidth = 1

    captionLabel.attributedText = wideHeroCaptionText("LESSONS", color: TKMStyle.Color.grey33)
    countLabel.font = UIFont.systemFont(ofSize: 40, weight: .heavy)
    countLabel.textColor = TKMStyle.Color.label
    countLabel.adjustsFontSizeToFitWidth = true
    countLabel.minimumScaleFactor = 0.75
    detailLabel.font = UIFont.systemFont(ofSize: 15)
    detailLabel.textColor = TKMStyle.Color.grey33
    detailLabel.adjustsFontSizeToFitWidth = true
    detailLabel.minimumScaleFactor = 0.7
    detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    let countRow = UIStackView(arrangedSubviews: [countLabel, detailLabel])
    countRow.alignment = .firstBaseline
    countRow.spacing = 8
    let text = UIStackView(arrangedSubviews: [captionLabel, countRow])
    text.axis = .vertical
    text.alignment = .leading
    text.isAccessibilityElement = true
    textAccessibilityElement = text

    var pickConfig = UIButton.Configuration.filled()
    pickConfig.baseBackgroundColor = TKMStyle.Color.background
    pickConfig.baseForegroundColor = TKMStyle.Color.label
    pickConfig.cornerStyle = .fixed
    pickConfig.background.cornerRadius = 12
    pickConfig.background.strokeWidth = 1
    pickConfig.background.strokeColor = TKMStyle.Color.grey80
    pickConfig.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 12, bottom: 0,
                                                       trailing: 12)
    pickConfig.image = UIImage(systemName: "list.bullet",
                               withConfiguration: UIImage.SymbolConfiguration(pointSize: 13,
                                                                              weight: .semibold))
    pickConfig.imagePadding = 6
    pickConfig.attributedTitle = AttributedString("Pick", attributes: AttributeContainer([
      .font: UIFont.systemFont(ofSize: 15, weight: .bold),
    ]))
    pickButton.configuration = pickConfig
    pickButton.accessibilityLabel = "Lesson picker"
    pickButton.accessibilityHint = "Choose exactly what to learn next"
    pickButton.isPointerInteractionEnabled = true

    var startConfig = UIButton.Configuration.filled()
    startConfig.baseBackgroundColor = TKMStyle.Color.night
    startConfig.baseForegroundColor = TKMStyle.Color.onNight
    startConfig.cornerStyle = .fixed
    startConfig.background.cornerRadius = 12
    startConfig.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 14, bottom: 0,
                                                        trailing: 14)
    startConfig.image = wideHeroArrowImage(pointSize: 14)
    startConfig.imagePlacement = .trailing
    startConfig.imagePadding = 6
    startConfig.attributedTitle = AttributedString("Start", attributes: AttributeContainer([
      .font: UIFont.systemFont(ofSize: 16, weight: .bold),
    ]))
    startButton.configuration = startConfig
    startButton.accessibilityLabel = "Start lessons"
    startButton.isPointerInteractionEnabled = true

    for button in [pickButton, startButton] {
      button.setContentCompressionResistancePriority(.required, for: .horizontal)
      button.setContentHuggingPriority(.required, for: .horizontal)
    }

    let buttons = UIStackView(arrangedSubviews: [pickButton, startButton])
    buttons.spacing = 8

    for view in [text, buttons] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    NSLayoutConstraint.activate([
      text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
      text.centerYAnchor.constraint(equalTo: centerYAnchor),
      text.trailingAnchor.constraint(lessThanOrEqualTo: buttons.leadingAnchor, constant: -8),
      buttons.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
      buttons.centerYAnchor.constraint(equalTo: centerYAnchor),
      pickButton.heightAnchor.constraint(equalToConstant: kWideHeroButtonHeight),
      startButton.heightAnchor.constraint(equalToConstant: kWideHeroButtonHeight),
    ])
    updateColors()
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func setEnabled(_ enabled: Bool) {
    pickButton.isEnabled = enabled
    startButton.isEnabled = enabled
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    updateColors()
  }

  private func updateColors() {
    layer.borderColor = TKMStyle.Color.cardBorder.resolvedColor(with: traitCollection).cgColor
  }

  private func updateAccessibility() {
    textAccessibilityElement?.accessibilityLabel = "Lessons: \(count), \(detail)"
  }
}
