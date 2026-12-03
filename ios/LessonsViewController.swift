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

private let kMaxLessonContentWidth: CGFloat = 720.0
private let kBottomBarVerticalPadding: CGFloat = 8.0
private let kNavButtonMinHeight: CGFloat = 36.0
private let kNavButtonMinWidth: CGFloat = 104.0
private let kNavButtonSpacing: CGFloat = 12.0

class LessonsViewController: UIViewController, UIPageViewControllerDataSource,
  UIPageViewControllerDelegate, ReviewViewControllerDelegate {
  private var services: TKMServices!
  private var items: [ReviewItem]!

  private var pageController: UIPageViewController!
  private var currentPageIndex = 0
  private var reviewViewController: ReviewViewController?

  private let bottomBarSeparator = UIView()
  private let previousButton = UIButton(type: .system)
  private let nextButton = UIButton(type: .system)
  private var savedTableMargins: [ObjectIdentifier: (margins: NSDirectionalEdgeInsets,
                                                     followReadableWidth: Bool)] = [:]

  @IBOutlet private var pageControl: LessonsPageControl!
  @IBOutlet private var backButton: UIButton!

  private var isWideLayout: Bool {
    #if targetEnvironment(macCatalyst)
      return true
    #else
      return ProcessInfo.processInfo.isiOSAppOnMac ||
        (traitCollection.userInterfaceIdiom != .phone &&
          traitCollection.horizontalSizeClass == .regular)
    #endif
  }

  func setup(services: TKMServices, items: [ReviewItem]) {
    self.services = services
    self.items = items
  }

  override func viewDidLoad() {
    super.viewDidLoad()

    view.backgroundColor = TKMStyle.Color.background

    // Create the page controller.
    pageController = UIPageViewController(transitionStyle: .scroll,
                                          navigationOrientation: .horizontal, options: nil)
    pageController.delegate = self
    pageController.dataSource = self

    // Set the subjects on the page control.
    var subjects = [TKMSubject]()
    for item in items {
      if let subject = services.localCachingClient.getSubject(id: item.assignment.subjectID) {
        subjects.append(subject)
      }
    }
    pageControl.setSubjects(subjects)

    styleRoundBackButton(backButton, in: view)

    // Add it as a child view controller, below the back button.
    addChild(pageController)
    view.insertSubview(pageController.view, belowSubview: backButton)
    pageController.didMove(toParent: self)

    // Hook up the page control.
    pageControl.addAction(for: .valueChanged) { [weak self] in self?.pageChanged() }

    setUpNavigationControls()

    // Load the first page.
    if let vc = createViewController(index: 0) {
      pageController.setViewControllers([vc], direction: .forward,
                                        animated: false, completion: nil)
    }
    updateNavigationButtons()
  }

  private func setUpNavigationControls() {
    bottomBarSeparator.backgroundColor = TKMStyle.Color.separator
    view.addSubview(bottomBarSeparator)

    configureNavButton(previousButton, title: "Previous", symbol: "arrow.left",
                       imagePlacement: .leading)
    previousButton.accessibilityLabel = "Previous lesson"
    previousButton.addAction(UIAction { [weak self] _ in
      self?.prevPage()
    }, for: .touchUpInside)
    view.addSubview(previousButton)

    configureNavButton(nextButton, title: "Next", symbol: "arrow.right",
                       imagePlacement: .trailing)
    nextButton.accessibilityLabel = "Next lesson"
    nextButton.addAction(UIAction { [weak self] _ in
      self?.nextPage()
    }, for: .touchUpInside)
    view.addSubview(nextButton)
  }

  private func configureNavButton(_ button: UIButton, title: String, symbol: String,
                                  imagePlacement: NSDirectionalRectEdge) {
    var config = UIButton.Configuration.filled()
    config.title = title
    let symConfig = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
    config.image = UIImage(systemName: symbol, withConfiguration: symConfig)
    config.imagePlacement = imagePlacement
    config.imagePadding = 6
    config.baseBackgroundColor = TKMStyle.Color.cellBackground
    config.baseForegroundColor = TKMStyle.Color.label
    config.background.strokeColor = TKMStyle.Color.cardBorder
    config.background.strokeWidth = 1
    config.cornerStyle = .capsule
    config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14)
    config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
      var outgoing = incoming
      outgoing.font = UIFont.systemFont(ofSize: 14, weight: .semibold)
      return outgoing
    }
    button.configuration = config
  }

  private func updateNavigationButtons() {
    previousButton.isEnabled = currentPageIndex > 0
    nextButton.isEnabled = currentPageIndex < items.count

    let isBeforeQuiz = currentPageIndex == items.count - 1
    let nextTitle = isBeforeQuiz ? "Quiz" : "Next"
    if var config = nextButton.configuration, config.title != nextTitle {
      config.title = nextTitle
      nextButton.configuration = config
    }
    nextButton.accessibilityLabel = isBeforeQuiz ? "Start quiz" : "Next lesson"
  }

  private func applyReadableWidth(to viewController: UIViewController) {
    guard let detailsVC = viewController as? SubjectDetailsViewController,
          detailsVC.isViewLoaded,
          let tableView = detailsVC.subjectDetailsView else {
      return
    }
    let width = view.bounds.width
    guard width > 0 else { return }
    let key = ObjectIdentifier(tableView)
    if isWideLayout, width > kMaxLessonContentWidth + 40 {
      if savedTableMargins[key] == nil {
        savedTableMargins[key] = (tableView.directionalLayoutMargins,
                                  tableView.cellLayoutMarginsFollowReadableWidth)
      }
      let margin = (width - kMaxLessonContentWidth) / 2
      if tableView.directionalLayoutMargins.leading != margin ||
        tableView.preservesSuperviewLayoutMargins {
        tableView.cellLayoutMarginsFollowReadableWidth = false
        tableView.preservesSuperviewLayoutMargins = false
        tableView.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0,
                                                                     leading: margin,
                                                                     bottom: 0,
                                                                     trailing: margin)
      }
    } else if let saved = savedTableMargins.removeValue(forKey: key) {
      tableView.directionalLayoutMargins = saved.margins
      tableView.cellLayoutMarginsFollowReadableWidth = saved.followReadableWidth
      tableView.preservesSuperviewLayoutMargins = true
    }
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    SiriShortcutHelper.shared.attachShortcutActivity(self, type: .lessons)
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    if currentPageIndex < items.count {
      becomeFirstResponder()
    }
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()

    let safeArea = view.bounds.inset(by: view.safeAreaInsets)
    if isWideLayout {
      bottomBarSeparator.isHidden = false
      previousButton.isHidden = false
      nextButton.isHidden = false

      let barWidth = min(safeArea.width - 32, kMaxLessonContentWidth)
      let barX = safeArea.minX + (safeArea.width - barWidth) / 2

      let prevSize = previousButton.sizeThatFits(CGSize(width: 160, height: kNavButtonMinHeight))
      let nextSize = nextButton.sizeThatFits(CGSize(width: 160, height: kNavButtonMinHeight))
      let prevWidth = max(kNavButtonMinWidth, ceil(prevSize.width))
      let nextWidth = max(kNavButtonMinWidth, ceil(nextSize.width))
      let buttonHeight = max(kNavButtonMinHeight, ceil(max(prevSize.height, nextSize.height)))

      let chipsX = barX + prevWidth + kNavButtonSpacing
      let chipsWidth = max(120, barWidth - prevWidth - nextWidth - kNavButtonSpacing * 2)
      pageControl.frame = CGRect(x: chipsX, y: 0, width: chipsWidth, height: 0)
      let pageControlSize = pageControl.sizeThatFits(CGSize(width: chipsWidth, height: 0))

      let contentHeight = max(pageControlSize.height, buttonHeight)
      let barHeight = contentHeight + kBottomBarVerticalPadding * 2
      let barTop = safeArea.maxY - barHeight

      let displayScale = traitCollection.displayScale > 0 ? traitCollection.displayScale : 1.0
      let separatorHeight = 1.0 / displayScale
      bottomBarSeparator.frame = CGRect(x: 0, y: barTop, width: view.bounds.width,
                                        height: separatorHeight)

      let centerY = barTop + barHeight / 2
      previousButton.frame = CGRect(x: barX, y: centerY - buttonHeight / 2,
                                    width: prevWidth, height: buttonHeight)
      nextButton.frame = CGRect(x: barX + barWidth - nextWidth, y: centerY - buttonHeight / 2,
                                width: nextWidth, height: buttonHeight)
      pageControl.frame = CGRect(x: chipsX, y: centerY - pageControlSize.height / 2,
                                 width: chipsWidth, height: pageControlSize.height)
      pageControl.setNeedsLayout()

      pageController.view.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: barTop)
    } else {
      bottomBarSeparator.isHidden = true
      previousButton.isHidden = true
      nextButton.isHidden = true

      pageControl.frame = CGRect(x: safeArea.minX, y: 0, width: safeArea.size.width, height: 0)
      let pageControlSize = pageControl.sizeThatFits(CGSize(width: safeArea.size.width, height: 0))
      let pageControlFrame = CGRect(x: safeArea.minX, y: safeArea.maxY - pageControlSize.height,
                                    width: safeArea.size.width,
                                    height: pageControlSize.height)

      pageControl.frame = pageControlFrame
      pageControl.setNeedsLayout()

      var pageControllerFrame = view.bounds
      pageControllerFrame.size.height = pageControlFrame.origin.y
      pageController.view.frame = pageControllerFrame
    }

    for vc in pageController.viewControllers ?? [] {
      applyReadableWidth(to: vc)
    }
  }

  override var preferredStatusBarStyle: UIStatusBarStyle {
    .lightContent
  }

  @IBAction private func didTapBackButton(sender _: Any) {
    navigationController?.popViewController(animated: true)
  }

  // MARK: - UIPageControl

  func pageChanged() {
    let newPageIndex = pageControl.currentPageIndex
    if newPageIndex == currentPageIndex {
      return
    }

    if let vc = createViewController(index: newPageIndex) {
      let direction: UIPageViewController
        .NavigationDirection = (newPageIndex > currentPageIndex) ? .forward : .reverse
      pageController.setViewControllers([vc], direction: direction, animated: true, completion: nil)
      currentPageIndex = newPageIndex
      updateNavigationButtons()
      applyReadableWidth(to: vc)
      if currentPageIndex < items.count {
        becomeFirstResponder()
      }
    }
  }

  // MARK: - UIPageViewControllerDelegate

  func pageViewController(_: UIPageViewController,
                          willTransitionTo pendingViewControllers: [UIViewController]) {
    for vc in pendingViewControllers {
      applyReadableWidth(to: vc)
    }
  }

  func pageViewController(_: UIPageViewController, didFinishAnimating _: Bool,
                          previousViewControllers _: [UIViewController],
                          transitionCompleted _: Bool) {
    let index = indexOf(viewController: pageController.viewControllers![0])
    pageControl.currentPageIndex = index
    currentPageIndex = index
    updateNavigationButtons()
    if let currentVC = pageController.viewControllers?.first {
      applyReadableWidth(to: currentVC)
    }
    if currentPageIndex < items.count {
      becomeFirstResponder()
    }
  }

  // MARK: - UIPageViewControllerDataSource

  private func createViewController(index: Int) -> UIViewController? {
    if index == items.count {
      if reviewViewController == nil {
        reviewViewController = StoryboardScene.Review.initialScene.instantiate()
        reviewViewController?.setup(services: services, items: items, showMenuButton: false,
                                    showSubjectHistory: false, delegate: self)
      }
      return reviewViewController
    } else if index < 0 || index > items.count {
      return nil
    }

    let item = items[index]
    if let subject = services.localCachingClient.getSubject(id: item.assignment.subjectID) {
      let vc = StoryboardScene.SubjectDetails.initialScene.instantiate()
      vc.setup(services: services, subject: subject, showHints: true, hideBackButton: true,
               index: index)
      return vc
    }
    return nil
  }

  private func indexOf(viewController: UIViewController) -> Int {
    if let viewController = viewController as? SubjectDetailsViewController {
      return viewController.index
    } else if viewController is ReviewViewController {
      return items.count
    }
    return 0
  }

  func pageViewController(_: UIPageViewController,
                          viewControllerAfter viewController: UIViewController)
    -> UIViewController? {
    createViewController(index: indexOf(viewController: viewController) + 1)
  }

  func pageViewController(_: UIPageViewController,
                          viewControllerBefore viewController: UIViewController)
    -> UIViewController? {
    createViewController(index: indexOf(viewController: viewController) - 1)
  }

  // MARK: - ReviewViewControllerDelegate

  func allowsCheats(forReviewItem _: ReviewItem) -> Bool {
    false
  }

  func allowsAddingSynonyms(forReviewItem _: ReviewItem) -> Bool {
    Settings.enableCheats
  }

  func finishedAllReviewItems(_ reviewViewController: ReviewViewController) {
    reviewViewController.navigationController?.popToRootViewController(animated: true)
  }

  func allowsCustomFonts() -> Bool {
    false
  }

  func showsSuccessRate() -> Bool {
    false
  }

  // MARK: - Keyboard navigation

  override var canBecomeFirstResponder: Bool {
    true
  }

  override var keyCommands: [UIKeyCommand]? {
    // No keyboard nav on the quiz page, answer the quiz.
    if pageControl.currentPageIndex == items.count {
      return []
    }

    return [
      UIKeyCommand(input: UIKeyCommand.inputLeftArrow, modifierFlags: [],
                   action: #selector(prevPage),
                   discoverabilityTitle: "Previous"),
      UIKeyCommand(input: "a", modifierFlags: [], action: #selector(prevPage)),
      UIKeyCommand(input: UIKeyCommand.inputRightArrow, modifierFlags: [],
                   action: #selector(nextPage),
                   discoverabilityTitle: "Next"),
      UIKeyCommand(input: "d", modifierFlags: [], action: #selector(nextPage)),
      UIKeyCommand(input: "\r", modifierFlags: [], action: #selector(nextPage)),
      UIKeyCommand(input: " ", modifierFlags: [], action: #selector(playAudio),
                   discoverabilityTitle: "Play reading"),
      UIKeyCommand(input: "j", modifierFlags: [], action: #selector(playAudio)),
      UIKeyCommand(input: "q", modifierFlags: [], action: #selector(jumpToQuiz),
                   discoverabilityTitle: "Jump to quiz"),
    ]
  }

  @objc func prevPage() {
    if pageControl.currentPageIndex > 0 {
      pageControl.currentPageIndex -= 1
      pageChanged()
    }
  }

  @objc func nextPage() {
    if pageControl.currentPageIndex < items.count {
      pageControl.currentPageIndex += 1
      pageChanged()
    }
  }

  @objc func jumpToQuiz() {
    pageControl.currentPageIndex = items.count
    pageChanged()
  }

  @objc func playAudio() {
    if let vc = pageController.viewControllers?.first as? SubjectDetailsViewController {
      vc.playAudio()
    }
  }
}
