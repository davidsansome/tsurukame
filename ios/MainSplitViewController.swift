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

// MARK: - Sidebar Destinations

enum SidebarDestination: Hashable {
  case dashboard
  case practice
  case subjectCatalogue
  case upcomingReviews
  case burnedReview
  case settings
}

// MARK: - MainSplitViewController

class MainSplitViewController: UISplitViewController, UISplitViewControllerDelegate,
  SearchResultViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
  let services: TKMServices
  let detailNavigationController: NavigationController
  let mainViewController: MainViewController
  private let sidebarViewController: SidebarViewController

  private(set) var selectedDestination: SidebarDestination = .dashboard
  private var sidebarHiddenForFocusSession = false
  private var sidebarDisabledForFocusSession = false
  private var focusSessionStartedCollapsed = false
  private var savedPreferredDisplayMode: UISplitViewController.DisplayMode?

  #if !targetEnvironment(macCatalyst)
    // Use an overlay sidebar (hidden by default) on portrait iPads (e.g. iPad Mini 744pt,
    // iPad 11" 820-834pt) and a tiled side-by-side sidebar on wider layouts (landscape iPads,
    // iPad Pro 13").
    private static let kOverlaySidebarMaxWidth: CGFloat = 900
    private var lastAdaptiveLayoutWasOverlay: Bool?
  #endif

  #if targetEnvironment(macCatalyst)
    weak var toolbarCoordinator: MacToolbarCoordinator?
  #endif

  init(services: TKMServices) {
    self.services = services

    let mainVC = StoryboardScene.Main.initialScene.instantiate()
    mainVC.setup(services: services)
    mainViewController = mainVC

    let nav = NavigationController(rootViewController: mainVC)
    detailNavigationController = nav

    sidebarViewController = SidebarViewController(services: services)

    super.init(style: .doubleColumn)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func viewDidLoad() {
    super.viewDidLoad()

    delegate = self
    primaryBackgroundStyle = .sidebar
    presentsWithGesture = true
    #if targetEnvironment(macCatalyst)
      preferredSplitBehavior = .tile
      preferredDisplayMode = .oneBesideSecondary
      preferredPrimaryColumnWidth = 250
      minimumPrimaryColumnWidth = 220
      maximumPrimaryColumnWidth = 280
      displayModeButtonVisibility = .never
      showsSecondaryOnlyButton = false
    #else
      preferredSplitBehavior = .automatic
      preferredDisplayMode = .automatic
      preferredPrimaryColumnWidth = 270
      minimumPrimaryColumnWidth = 220
      maximumPrimaryColumnWidth = 300
      displayModeButtonVisibility = .automatic
      showsSecondaryOnlyButton = true
    #endif

    sidebarViewController.onSelectDestination = { [weak self] destination in
      self?.selectDestination(destination)
    }
    sidebarViewController.onTapSearch = { [weak self] in
      self?.presentSearch()
    }

    let sidebarNav = UINavigationController(rootViewController: sidebarViewController)
    #if targetEnvironment(macCatalyst)
      sidebarNav.isNavigationBarHidden = true
    #else
      // Keep the primary navigation bar visible on iPadOS (transparent, no title) so UIKit
      // renders its built-in Hide Sidebar button in the primary column.
      let barAppearance = UINavigationBarAppearance()
      barAppearance.configureWithTransparentBackground()
      sidebarNav.navigationBar.standardAppearance = barAppearance
      sidebarNav.navigationBar.scrollEdgeAppearance = barAppearance
      sidebarNav.navigationBar.compactAppearance = barAppearance
    #endif

    setViewController(sidebarNav, for: .primary)
    setViewController(detailNavigationController, for: .secondary)

    NavigationController.shared = detailNavigationController
    detailNavigationController.onNavigationStackChanged = { [weak self] in
      self?.handleDetailNavigationStackChanged()
    }

    sidebarViewController.selectDestination(.dashboard, animated: false)
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    #if !targetEnvironment(macCatalyst)
      updateAdaptiveSplitBehavior(forWidth: view.bounds.width)
    #endif
  }

  override func viewWillLayoutSubviews() {
    super.viewWillLayoutSubviews()
    #if !targetEnvironment(macCatalyst)
      updateAdaptiveSplitBehavior(forWidth: view.bounds.width)
    #endif
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    NavigationController.shared = detailNavigationController
    mainViewController.updateSidebarMode()
  }

  #if !targetEnvironment(macCatalyst)
    private func updateAdaptiveSplitBehavior(forWidth width: CGFloat) {
      guard width > 0, !isInFocusSession else { return }
      let prefersOverlay = width < Self.kOverlaySidebarMaxWidth
      guard prefersOverlay != lastAdaptiveLayoutWasOverlay else { return }
      lastAdaptiveLayoutWasOverlay = prefersOverlay

      if prefersOverlay {
        preferredSplitBehavior = .overlay
        preferredDisplayMode = .secondaryOnly
        mainViewController.updateSidebarMode(pendingDisplayMode: .secondaryOnly)
      } else {
        preferredSplitBehavior = .tile
        preferredDisplayMode = .oneBesideSecondary
        mainViewController.updateSidebarMode(pendingDisplayMode: .oneBesideSecondary)
      }
    }
  #endif

  // MARK: - UISplitViewControllerDelegate

  func splitViewController(_: UISplitViewController,
                           topColumnForCollapsingToProposedTopColumn _: UISplitViewController
                             .Column)
    -> UISplitViewController.Column {
    // On compact widths (iPhone / narrow Split View), go straight to the detail navigation stack
    // so mobile preserves the existing tab-bar flow without an extra sidebar level.
    .secondary
  }

  func splitViewControllerDidCollapse(_: UISplitViewController) {
    let current = detailNavigationController.viewControllers
    if current.first !== mainViewController {
      detailNavigationController.setViewControllers([mainViewController] + current, animated: false)
      selectedDestination = .dashboard
    }
    mainViewController.updateSidebarMode()
  }

  func splitViewControllerDidExpand(_: UISplitViewController) {
    mainViewController.updateSidebarMode()
    sidebarViewController.selectDestination(selectedDestination, animated: false)
    handleDetailNavigationStackChanged()
  }

  func splitViewController(_: UISplitViewController,
                           willChangeTo displayMode: UISplitViewController.DisplayMode) {
    mainViewController.updateSidebarMode(pendingDisplayMode: displayMode)
  }

  // MARK: - Navigation & Focus Mode

  var isInFocusSession: Bool {
    detailNavigationController.viewControllers.contains { vc in
      vc is ReviewContainerViewController || vc is LessonsViewController
    }
  }

  var canFullRefresh: Bool {
    !isInFocusSession && detailNavigationController.topViewController === mainViewController
  }

  override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
    if isInFocusSession,
       action == displayModeButtonItem.action || action == Selector(("toggleSidebar:")) {
      return false
    }
    return super.canPerformAction(action, withSender: sender)
  }

  override func show(_ column: UISplitViewController.Column) {
    if column == .primary, isInFocusSession {
      return
    }
    super.show(column)
  }

  private func handleDetailNavigationStackChanged() {
    let focusSessionActive = isInFocusSession

    if focusSessionActive {
      if !sidebarDisabledForFocusSession {
        sidebarDisabledForFocusSession = true
        focusSessionStartedCollapsed = isCollapsed
        savedPreferredDisplayMode = preferredDisplayMode
        presentsWithGesture = false
        preferredDisplayMode = .secondaryOnly
        #if !targetEnvironment(macCatalyst)
          displayModeButtonVisibility = .never
          showsSecondaryOnlyButton = false
        #endif
      }
      if !isCollapsed, displayMode != .secondaryOnly {
        sidebarHiddenForFocusSession = true
        hide(.primary)
      }
    } else {
      let shouldRestoreSidebar = sidebarHiddenForFocusSession || focusSessionStartedCollapsed
      sidebarHiddenForFocusSession = false
      focusSessionStartedCollapsed = false

      if sidebarDisabledForFocusSession {
        sidebarDisabledForFocusSession = false
        presentsWithGesture = true
        var updatedForNewWidthClass = false
        #if !targetEnvironment(macCatalyst)
          displayModeButtonVisibility = .automatic
          showsSecondaryOnlyButton = true
          let width = view.bounds.width
          if width > 0, (width < Self.kOverlaySidebarMaxWidth) != lastAdaptiveLayoutWasOverlay {
            savedPreferredDisplayMode = nil
            updateAdaptiveSplitBehavior(forWidth: width)
            updatedForNewWidthClass = true
          }
        #endif
        if !updatedForNewWidthClass {
          if shouldRestoreSidebar, let savedMode = savedPreferredDisplayMode {
            preferredDisplayMode = savedMode
          }
          savedPreferredDisplayMode = nil
        }
      }
      // Only re-open the sidebar if it was hidden by the focus session (or started collapsed and
      // expanded into a tiled layout); don't pop an overlay sidebar over Dashboard on portrait.
      if shouldRestoreSidebar, !isCollapsed, splitBehavior == .tile, displayMode == .secondaryOnly {
        show(.primary)
      }
    }

    #if targetEnvironment(macCatalyst)
      toolbarCoordinator?.updateToolbarState()
    #endif
  }

  var mainWaniKaniTabViewController: MainWaniKaniTabViewController? {
    mainViewController.loadViewIfNeeded()
    return mainViewController.tabBarViewController?.waniKaniViewController
  }

  func selectDestination(_ destination: SidebarDestination) {
    if destination == .settings {
      if !isCollapsed, displayMode == .oneOverSecondary {
        hide(.primary)
      }
      presentSettings()
      // Keep the previously active content destination highlighted in the sidebar.
      sidebarViewController.selectDestination(selectedDestination, animated: false)
      return
    }

    // Never silently tear down an active review or lesson session from sidebar or shortcuts.
    guard !isInFocusSession else {
      sidebarViewController.selectDestination(selectedDestination, animated: false)
      return
    }

    switch destination {
    case .settings:
      return

    case .dashboard:
      selectedDestination = .dashboard
      mainViewController.selectTab(0)
      detailNavigationController.setViewControllers([mainViewController], animated: false)

    case .practice:
      guard FeatureFlags.showOtherPracticeModes else { return }
      selectedDestination = .practice
      mainViewController.selectTab(1)
      detailNavigationController.setViewControllers([mainViewController], animated: false)

    case .subjectCatalogue:
      let level = Int(services.localCachingClient.getUserInfo()?.currentLevel ?? 1)
      showSubjectCatalogue(level: level)
      return

    case .upcomingReviews:
      selectedDestination = .upcomingReviews
      let vc = StoryboardScene.UpcomingReviews.initialScene.instantiate()
      vc.setup(services: services)
      detailNavigationController.setViewControllers([vc], animated: false)

    case .burnedReview:
      selectedDestination = .burnedReview
      let vc = StoryboardScene.BurnedReviewFilters.initialScene.instantiate()
      vc.setup(services: services)
      detailNavigationController.setViewControllers([vc], animated: false)
    }

    sidebarViewController.selectDestination(selectedDestination, animated: false)
    if !isCollapsed, displayMode == .oneOverSecondary {
      hide(.primary)
    }
    handleDetailNavigationStackChanged()
  }

  func showSubjectCatalogue(level: Int) {
    guard !isInFocusSession else {
      sidebarViewController.selectDestination(selectedDestination, animated: false)
      return
    }
    selectedDestination = .subjectCatalogue
    let vc = StoryboardScene.SubjectCatalogue.initialScene.instantiate()
    vc.setup(services: services, level: level)
    detailNavigationController.setViewControllers([vc], animated: false)
    sidebarViewController.selectDestination(selectedDestination, animated: false)
    if !isCollapsed, displayMode == .oneOverSecondary {
      hide(.primary)
    }
    handleDetailNavigationStackChanged()
  }

  // MARK: - Actions & Commands

  func showDashboard() {
    selectDestination(.dashboard)
  }

  func showPractice() {
    guard FeatureFlags.showOtherPracticeModes else { return }
    selectDestination(.practice)
  }

  func startReviews() {
    guard !isInFocusSession else { return }
    guard services.localCachingClient?.availableReviewCount ?? 0 > 0 else { return }
    if detailNavigationController.viewControllers.first !== mainViewController {
      selectDestination(.dashboard)
    } else {
      mainViewController.selectTab(0)
      detailNavigationController.popToRootViewController(animated: false)
    }
    mainWaniKaniTabViewController?.startReviews()
  }

  func startLessons() {
    guard !isInFocusSession else { return }
    guard services.localCachingClient?.availableLessonCount ?? 0 > 0 else { return }
    if detailNavigationController.viewControllers.first !== mainViewController {
      selectDestination(.dashboard)
    } else {
      mainViewController.selectTab(0)
      detailNavigationController.popToRootViewController(animated: false)
    }
    mainWaniKaniTabViewController?.startLessons()
  }

  func refresh(quick: Bool) {
    if !quick {
      guard canFullRefresh else { return }
    }
    mainViewController.loadViewIfNeeded()
    mainViewController.refresh(quick: quick)
  }

  func navigateBack() {
    guard !isInFocusSession, presentedViewController == nil else { return }
    if detailNavigationController.viewControllers.count > 1 {
      detailNavigationController.popViewController(animated: true)
    }
  }

  func toggleSidebarVisibility() {
    guard !isInFocusSession else { return }
    if displayMode == .secondaryOnly {
      show(.primary)
    } else {
      hide(.primary)
    }
  }

  func openSubjectDetails(subject: TKMSubject) {
    let vc = StoryboardScene.SubjectDetails.initialScene.instantiate()
    vc.setup(services: services, subject: subject, showHints: true)
    detailNavigationController.pushViewController(vc, animated: true)
  }

  override func present(_ viewControllerToPresent: UIViewController, animated flag: Bool,
                        completion: (() -> Void)? = nil) {
    if viewControllerToPresent.presentationController?.delegate == nil {
      viewControllerToPresent.presentationController?.delegate = self
    }
    super.present(viewControllerToPresent, animated: flag) { [weak self] in
      #if targetEnvironment(macCatalyst)
        self?.toolbarCoordinator?.updateToolbarState()
      #endif
      completion?()
    }
  }

  override func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) {
    super.dismiss(animated: flag) { [weak self] in
      #if targetEnvironment(macCatalyst)
        self?.toolbarCoordinator?.updateToolbarState()
      #endif
      completion?()
    }
  }

  func presentationControllerDidDismiss(_: UIPresentationController) {
    #if targetEnvironment(macCatalyst)
      toolbarCoordinator?.updateToolbarState()
    #endif
  }

  // MARK: - SearchResultViewControllerDelegate

  func searchResultSelected(subject: TKMSubject) {
    dismiss(animated: true) { [weak self] in
      self?.openSubjectDetails(subject: subject)
    }
  }

  func presentSearch() {
    guard !isInFocusSession else { return }
    if !isCollapsed, displayMode == .oneOverSecondary {
      hide(.primary)
    }
    // Avoid stacking multiple search sheets.
    if let presented = presentedViewController as? UINavigationController,
       presented.viewControllers.first is SearchResultViewController {
      return
    }
    if presentedViewController != nil {
      dismiss(animated: false) { [weak self] in
        self?.presentSearch()
      }
      return
    }

    let searchVC = StoryboardScene.SearchResult.initialScene.instantiate()
    searchVC.setup(services: services, delegate: self)
    let nav = UINavigationController(rootViewController: searchVC)
    nav.modalPresentationStyle = .formSheet
    if !isCollapsed || traitCollection.horizontalSizeClass == .regular {
      nav.preferredContentSize = CGSize(width: 640, height: 560)
    }
    present(nav, animated: true)
  }

  func presentSettings() {
    guard !isInFocusSession else { return }
    if isCollapsed {
      let vc = StoryboardScene.Settings.initialScene.instantiate()
      vc.setup(services: services)
      detailNavigationController.pushViewController(vc, animated: true)
      return
    }

    if presentedViewController is SettingsSplitViewController {
      return
    }
    if presentedViewController != nil {
      dismiss(animated: false) { [weak self] in
        self?.presentSettings()
      }
      return
    }

    let settingsSplit = SettingsSplitViewController(services: services)
    settingsSplit.modalPresentationStyle = .formSheet
    settingsSplit.preferredContentSize = CGSize(width: 900, height: 640)
    present(settingsSplit, animated: true)
  }
}

// MARK: - SettingsSplitViewController

class SettingsSplitViewController: UISplitViewController, UISplitViewControllerDelegate,
  UINavigationControllerDelegate {
  private let services: TKMServices
  private let categoriesVC: SettingsViewController
  private let detailNavController: UINavigationController

  init(services: TKMServices) {
    self.services = services

    categoriesVC = StoryboardScene.Settings.initialScene.instantiate()
    categoriesVC.setup(services: services)

    let initialDetail = StoryboardScene.AppSettings.initialScene.instantiate()
    detailNavController = UINavigationController(rootViewController: initialDetail)

    super.init(style: .doubleColumn)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func viewDidLoad() {
    super.viewDidLoad()

    delegate = self
    primaryBackgroundStyle = .sidebar
    #if targetEnvironment(macCatalyst)
      preferredSplitBehavior = .tile
      preferredDisplayMode = .oneBesideSecondary
      preferredPrimaryColumnWidth = 300
      minimumPrimaryColumnWidth = 260
      maximumPrimaryColumnWidth = 340
      displayModeButtonVisibility = .never
      showsSecondaryOnlyButton = false
    #else
      // Keep Settings categories tiled side-by-side in the form sheet so categories are
      // immediately discoverable, using a narrower primary column than Catalyst so long section
      // titles don't truncate on portrait iPad Mini.
      preferredSplitBehavior = .tile
      preferredDisplayMode = .oneBesideSecondary
      preferredPrimaryColumnWidth = 260
      minimumPrimaryColumnWidth = 220
      maximumPrimaryColumnWidth = 300
      showsSecondaryOnlyButton = true
    #endif
    view.backgroundColor = TKMStyle.Color.background

    categoriesVC.onSelectDetail = { [weak self] detailVC in
      self?.showDetailPane(detailVC)
    }

    let primaryNav = UINavigationController(rootViewController: categoriesVC)
    primaryNav.navigationBar.prefersLargeTitles = false

    let doneButton = makeDoneButton()
    detailNavController.delegate = self
    detailNavController.topViewController?.navigationItem.rightBarButtonItem = doneButton
    detailNavController.navigationBar.prefersLargeTitles = true

    setViewController(primaryNav, for: .primary)
    setViewController(detailNavController, for: .secondary)
    updateCompactDoneButton()
  }

  private func updateCompactDoneButton() {
    categoriesVC.navigationItem.rightBarButtonItem = isCollapsed
      ? UIBarButtonItem(barButtonSystemItem: .done, target: self,
                        action: #selector(dismissSettings))
      : nil
  }

  func splitViewControllerDidCollapse(_: UISplitViewController) {
    updateCompactDoneButton()
    categoriesVC.refreshSidebarSelection()
  }

  func splitViewControllerDidExpand(_: UISplitViewController) {
    updateCompactDoneButton()
    categoriesVC.refreshSidebarSelection()
  }

  private func makeDoneButton() -> UIBarButtonItem {
    UIBarButtonItem(barButtonSystemItem: .done, target: self,
                    action: #selector(dismissSettings))
  }

  func navigationController(_: UINavigationController, willShow viewController: UIViewController,
                            animated _: Bool) {
    if viewController.navigationItem.rightBarButtonItem == nil {
      viewController.navigationItem.rightBarButtonItem = makeDoneButton()
    }
  }

  private func showDetailPane(_ vc: UIViewController) {
    if vc.navigationItem.rightBarButtonItem == nil {
      vc.navigationItem.rightBarButtonItem = makeDoneButton()
    }
    detailNavController.setViewControllers([vc], animated: false)
    if isCollapsed {
      show(.secondary)
    } else if displayMode == .oneOverSecondary {
      hide(.primary)
    }
  }

  @objc private func dismissSettings() {
    dismiss(animated: true)
  }

  override var keyCommands: [UIKeyCommand]? {
    [
      UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [],
                   action: #selector(dismissSettings), discoverabilityTitle: "Close Settings"),
    ]
  }

  func splitViewController(_: UISplitViewController,
                           topColumnForCollapsingToProposedTopColumn _: UISplitViewController
                             .Column)
    -> UISplitViewController.Column {
    .primary
  }
}

// MARK: - SidebarViewController

private class SidebarViewController: UIViewController, UICollectionViewDelegate {
  private enum Section: Int, CaseIterable {
    case main
    case utility
  }

  private struct Item: Hashable {
    let destination: SidebarDestination
    let title: String
    let badge: String?
    let accessibilityLabel: String?
    let systemImage: String
    let accessibilityId: String
  }

  private let services: TKMServices
  private let nd = NotificationDispatcher()

  var onSelectDestination: ((SidebarDestination) -> Void)?
  var onTapSearch: (() -> Void)?

  private let headerContainer = UIView()
  private let avatarView = UIImageView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
  private let usernameLabel = UILabel()
  private let levelLabel = UILabel()
  private let searchButton = UIButton(type: .system)
  private var collectionView: UICollectionView!
  private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
  private var currentItemsByDestination = [SidebarDestination: Item]()
  private var currentDestination: SidebarDestination = .dashboard

  init(services: TKMServices) {
    self.services = services
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func viewDidLoad() {
    super.viewDidLoad()

    #if targetEnvironment(macCatalyst)
      view.backgroundColor = .clear
    #else
      if #available(iOS 26.0, *) {
        view.backgroundColor = .clear
      } else {
        // Pre-iOS 26 overlay sidebars do not supply an opaque backdrop when the primary view is
        // clear, allowing detail content to bleed through.
        view.backgroundColor = TKMStyle.Color.background
      }
    #endif
    setupHeader()
    setupSearchButton()
    setupCollectionView()
    setupLayout()
    updateUserInfo()
    reloadItems(selectCurrent: true)

    nd.add(name: .lccUserInfoChanged) { [weak self] _ in
      self?.updateUserInfo()
      self?.reloadItems(selectCurrent: true)
    }
    nd.add(name: .lccAvailableItemsChanged) { [weak self] _ in
      self?.reloadItems(selectCurrent: true)
    }
    nd.add(name: .lccSRSCategoryCountsChanged) { [weak self] _ in
      self?.updateUserInfo()
      self?.reloadItems(selectCurrent: true)
    }
  }

  private func setupHeader() {
    headerContainer.translatesAutoresizingMaskIntoConstraints = false

    avatarView.translatesAutoresizingMaskIntoConstraints = false
    avatarView.contentMode = .scaleAspectFill
    avatarView.backgroundColor = TKMStyle.Color.grey80
    avatarView.layer.cornerRadius = 22
    avatarView.clipsToBounds = true

    usernameLabel.font = UIFont.systemFont(ofSize: 16, weight: .bold)
    usernameLabel.textColor = TKMStyle.Color.label
    usernameLabel.lineBreakMode = .byTruncatingTail

    levelLabel.font = UIFont.systemFont(ofSize: 12, weight: .regular)
    levelLabel.textColor = TKMStyle.Color.grey33
    levelLabel.lineBreakMode = .byTruncatingTail

    let textStack = UIStackView(arrangedSubviews: [usernameLabel, levelLabel])
    textStack.axis = .vertical
    textStack.spacing = 2

    let rowStack = UIStackView(arrangedSubviews: [avatarView, textStack])
    rowStack.axis = .horizontal
    rowStack.alignment = .center
    rowStack.spacing = 12
    rowStack.translatesAutoresizingMaskIntoConstraints = false

    headerContainer.addSubview(rowStack)
    NSLayoutConstraint.activate([
      avatarView.widthAnchor.constraint(equalToConstant: 44),
      avatarView.heightAnchor.constraint(equalToConstant: 44),
      rowStack.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor, constant: 16),
      rowStack.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor, constant: -16),
      rowStack.topAnchor.constraint(equalTo: headerContainer.topAnchor, constant: 12),
      rowStack.bottomAnchor.constraint(equalTo: headerContainer.bottomAnchor, constant: -8),
    ])
  }

  private func setupSearchButton() {
    searchButton.translatesAutoresizingMaskIntoConstraints = false
    searchButton.accessibilityIdentifier = "sidebar_search"

    var config = UIButton.Configuration.filled()
    config.baseBackgroundColor = TKMStyle.Color.cellBackground.withAlphaComponent(0.75)
    config.baseForegroundColor = TKMStyle.Color.grey33
    config.image = UIImage(systemName: "magnifyingglass")
    config.imagePadding = 8
    config.title = "Search"
    config.cornerStyle = .medium
    config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)
    searchButton.configuration = config
    searchButton.contentHorizontalAlignment = .leading
    searchButton.addTarget(self, action: #selector(didTapSearch), for: .touchUpInside)

    let shortcutBadge = UILabel()
    shortcutBadge.translatesAutoresizingMaskIntoConstraints = false
    shortcutBadge.text = "⌘F"
    shortcutBadge.font = UIFont.monospacedSystemFont(ofSize: 11, weight: .medium)
    shortcutBadge.textColor = TKMStyle.Color.grey66
    searchButton.addSubview(shortcutBadge)
    NSLayoutConstraint.activate([
      shortcutBadge.trailingAnchor.constraint(equalTo: searchButton.trailingAnchor, constant: -10),
      shortcutBadge.centerYAnchor.constraint(equalTo: searchButton.centerYAnchor),
    ])
  }

  private func setupCollectionView() {
    var listConfig = UICollectionLayoutListConfiguration(appearance: .sidebar)
    listConfig.backgroundColor = .clear
    listConfig.showsSeparators = false

    let layout = UICollectionViewCompositionalLayout.list(using: listConfig)
    collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
    collectionView.translatesAutoresizingMaskIntoConstraints = false
    collectionView.backgroundColor = .clear
    collectionView.delegate = self

    let symbolConfig = UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)
    let titleFont = UIFontMetrics(forTextStyle: .subheadline)
      .scaledFont(for: UIFont.systemFont(ofSize: 14, weight: .medium))
    let badgeFont = UIFontMetrics(forTextStyle: .caption1)
      .scaledFont(for: UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium))

    let cellRegistration = UICollectionView
      .CellRegistration<UICollectionViewListCell, Item> { cell, _, item in
        cell.accessibilityIdentifier = item.accessibilityId
        cell.accessibilityLabel = item.accessibilityLabel ?? item.title
        cell.configurationUpdateHandler = { cell, state in
          guard let listCell = cell as? UICollectionViewListCell else { return }
          var content = UIListContentConfiguration.sidebarCell().updated(for: state)
          content.text = item.title
          content.secondaryText = nil
          content.textProperties.font = titleFont
          content.textProperties.adjustsFontForContentSizeCategory = true
          content.textProperties.numberOfLines = 1
          content.textProperties.lineBreakMode = .byTruncatingTail
          content.image = UIImage(systemName: item.systemImage, withConfiguration: symbolConfig)
          content.imageProperties.reservedLayoutSize = CGSize(width: 22, height: 22)
          content.imageProperties.maximumSize = CGSize(width: 22, height: 22)
          content.imageToTextPadding = 10
          content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 10,
                                                                     bottom: 8, trailing: 10)
          if !state.isSelected && !state.isHighlighted {
            content.imageProperties.tintColor = TKMStyle.Color.accent
          }
          listCell.contentConfiguration = content
        }

        if let badge = item.badge {
          var options = UICellAccessory.LabelOptions()
          options.font = badgeFont
          options.adjustsFontForContentSizeCategory = true
          cell.accessories = [.label(text: badge, options: options)]
        } else {
          cell.accessories = []
        }
      }

    dataSource = UICollectionViewDiffableDataSource<Section, Item>(collectionView: collectionView) {
      collectionView, indexPath, item in
      collectionView.dequeueConfiguredReusableCell(using: cellRegistration, for: indexPath,
                                                   item: item)
    }
  }

  private func setupLayout() {
    view.addSubview(headerContainer)
    view.addSubview(searchButton)
    view.addSubview(collectionView)

    NSLayoutConstraint.activate([
      headerContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor,
                                           constant: 4),
      headerContainer.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
      headerContainer.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),

      searchButton.topAnchor.constraint(equalTo: headerContainer.bottomAnchor, constant: 6),
      searchButton.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor,
                                            constant: 16),
      searchButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor,
                                             constant: -16),

      collectionView.topAnchor.constraint(equalTo: searchButton.bottomAnchor, constant: 8),
      collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
    ])
  }

  private func updateUserInfo() {
    guard let user = services.localCachingClient?.getUserInfo() else { return }
    let guruKanji = services.localCachingClient?.guruKanjiCount ?? 0
    usernameLabel.text = user.username
    levelLabel.text = "Level \(user.level) · \(guruKanji) kanji learned"
    services.imageLoader.load(url: currentUserProfileImageURL(), into: avatarView)
  }

  private func reloadItems(selectCurrent: Bool) {
    let reviewCount = services.localCachingClient?.availableReviewCount ?? 0
    let lessonCount = services.localCachingClient?.availableLessonCount ?? 0
    let currentLevel = Int(services.localCachingClient?.getUserInfo()?.currentLevel ?? 1)

    let dashboardBadge: String?
    let dashboardAccessibilityLabel: String?
    if reviewCount > 0 || lessonCount > 0 {
      dashboardBadge = "\(reviewCount) · \(lessonCount)"
      dashboardAccessibilityLabel = "Dashboard, \(reviewCount) reviews, \(lessonCount) lessons"
    } else {
      dashboardBadge = nil
      dashboardAccessibilityLabel = nil
    }

    var mainItems: [Item] = [
      Item(destination: .dashboard, title: "Dashboard", badge: dashboardBadge,
           accessibilityLabel: dashboardAccessibilityLabel,
           systemImage: "house.fill", accessibilityId: "sidebar_dashboard"),
    ]
    if FeatureFlags.showOtherPracticeModes {
      mainItems.append(Item(destination: .practice, title: "Practice", badge: nil,
                            accessibilityLabel: nil,
                            systemImage: "character.ja", accessibilityId: "sidebar_practice"))
    }
    mainItems.append(contentsOf: [
      Item(destination: .subjectCatalogue, title: "Subject Catalogue",
           badge: "Lv \(currentLevel)",
           accessibilityLabel: "Subject Catalogue, Level \(currentLevel)",
           systemImage: "books.vertical.fill", accessibilityId: "sidebar_catalogue"),
      Item(destination: .upcomingReviews, title: "Upcoming Reviews", badge: nil,
           accessibilityLabel: nil,
           systemImage: "clock.fill", accessibilityId: "sidebar_upcoming"),
      Item(destination: .burnedReview, title: "Burned Review", badge: nil,
           accessibilityLabel: nil,
           systemImage: "flame.fill", accessibilityId: "sidebar_burned"),
    ])

    let utilityItems: [Item] = [
      Item(destination: .settings, title: "Settings", badge: nil,
           accessibilityLabel: nil,
           systemImage: "gearshape.fill", accessibilityId: "sidebar_settings"),
    ]

    currentItemsByDestination.removeAll()
    for item in mainItems + utilityItems {
      currentItemsByDestination[item.destination] = item
    }

    var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
    snapshot.appendSections([.main, .utility])
    snapshot.appendItems(mainItems, toSection: .main)
    snapshot.appendItems(utilityItems, toSection: .utility)
    dataSource.apply(snapshot, animatingDifferences: false)

    if selectCurrent {
      selectDestination(currentDestination, animated: false)
    }
  }

  func selectDestination(_ destination: SidebarDestination, animated: Bool) {
    currentDestination = destination
    guard let item = currentItemsByDestination[destination],
          let indexPath = dataSource.indexPath(for: item) else {
      return
    }
    collectionView.selectItem(at: indexPath, animated: animated, scrollPosition: [])
  }

  @objc private func didTapSearch() {
    onTapSearch?()
  }

  // MARK: - UICollectionViewDelegate

  func collectionView(_: UICollectionView, didSelectItemAt indexPath: IndexPath) {
    guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
    onSelectDestination?(item.destination)
  }
}
