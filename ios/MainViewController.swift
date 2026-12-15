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
import PromiseKit
import WaniKaniAPI

private let kDefaultProfileImageURL =
  "https://cdn.wanikani.com/default-avatar-300x300-20121121.png"
private let kProfileImageSize: CGFloat = 80

private let kUpcomingReviewsSection = 1

// The user's Gravatar, or WaniKani's default avatar if they haven't given an email address.
func currentUserProfileImageURL() -> URL {
  let email = Settings.gravatarCustomEmail.isEmpty
    ? Settings.userEmailAddress : Settings.gravatarCustomEmail
  return email.isEmpty ? URL(string: kDefaultProfileImageURL)!
    : userProfileImageURL(emailAddress: email)
}

private func userProfileImageURL(emailAddress: String) -> URL {
  let address = emailAddress.trimmingCharacters(in: .whitespaces).lowercased()
  // Gravatar asks for an SHA-256 hash: https://docs.gravatar.com/general/hash/
  let hash = address.sha256()

  let size = kProfileImageSize * UIScreen.main.scale

  return URL(string: "https://www.gravatar.com/avatar/\(hash).jpg?s=\(size)&d=\(kDefaultProfileImageURL)")!
}

class MainViewController: UIViewController, LoginViewControllerDelegate,
  SearchResultViewControllerDelegate,
  UITableViewDelegate, MainWaniKaniTabViewController.Delegate {
  var services: TKMServices!

  @IBOutlet var titleView: MainTitleView!
  @IBOutlet var vacationView: VacationModeView!
  @IBOutlet var progressView: UIProgressView!
  @IBOutlet var headerGradient: GradientView!

  var searchResultsViewController: SearchResultViewController!
  weak var tabBarViewController: MainTabBarViewController?

  var hourlyRefreshTimer = Timer()
  var isShowingUnauthorizedAlert = false
  var isUpdating = false

  private let nd = NotificationDispatcher()
  private var compactRightBarButtonItems: [UIBarButtonItem]?
  private var titleViewBottomConstraints = [NSLayoutConstraint]()
  private var sidebarTopConstraints = [NSLayoutConstraint]()
  private var isInSidebarMode = false

  func setup(services: TKMServices) {
    self.services = services
  }

  override func viewDidLoad() {
    super.viewDidLoad()

    // Create the search results view controller.
    let searchResultsVC = StoryboardScene.SearchResult.initialScene.instantiate()
    searchResultsVC.setup(services: services, delegate: self)
    searchResultsViewController = searchResultsVC

    view.backgroundColor = TKMStyle.Color.background
    navigationItem.backButtonTitle = "Home"
    if let items = navigationItem.rightBarButtonItems, items.count == 2 {
      items[0].image = UIImage(systemName: "gearshape")
      items[1].image = UIImage(systemName: "magnifyingglass")
      for item in items {
        item.tintColor = TKMStyle.Color.label
      }
      compactRightBarButtonItems = items
    }

    // Capture storyboard constraints pinning progressView & vacationView below titleView so we can
    // cleanly collapse titleView in regular-width sidebar mode without constraint conflicts.
    titleViewBottomConstraints = view.constraints.filter { constraint in
      let firstIsTitle = constraint.firstItem as? UIView === titleView &&
        constraint.firstAttribute == .bottom
      let secondIsTitle = constraint.secondItem as? UIView === titleView &&
        constraint.secondAttribute == .bottom
      let otherView = firstIsTitle ? (constraint.secondItem as? UIView)
        : (constraint.firstItem as? UIView)
      return (firstIsTitle || secondIsTitle) &&
        (otherView === progressView || otherView === vacationView)
    }
    sidebarTopConstraints = [
      progressView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
      vacationView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
    ]

    updateGradientColors()
    updateSidebarMode()
    updateHourlyTimer()
    recreateTableModel()

    nd.add(name: .lccAvailableItemsChanged) { [weak self] _ in self?.availableItemsChanged() }
    nd.add(name: .lccRecentMistakesCountChanged) { [weak self] _ in self?.availableItemsChanged() }
    nd.add(name: .lccUserInfoChanged) { [weak self] _ in self?.userInfoChanged() }
    nd.add(name: .lccSRSCategoryCountsChanged) { [weak self] _ in self?.srsLevelCountsChanged() }
    nd.add(name: .srsColorPaletteChanged) { [weak self] _ in self?.recreateTableModel() }
    nd.add(name: .lccUnauthorized) { [weak self] _ in self?.clientIsUnauthorized() }
    nd.add(name: .lccHibernating) { [weak self] _ in self?.clientIsHibernating() }
    nd
      .add(name: UIApplication.didEnterBackgroundNotification) { [weak self] _ in
        self?.applicationDidEnterBackground()
      }
    nd
      .add(name: UIApplication.willEnterForegroundNotification) { [weak self] _ in
        self?.applicationWillEnterForeground()
      }
  }

  private func updateGradientColors() {
    // The header sits on plain paper; the gradient view is kept so the layout doesn't change.
    let paper = TKMStyle.Color.background.resolvedColor(with: traitCollection).cgColor
    headerGradient.colors = [paper, paper]
  }

  private func scheduleTableModelUpdate() {
    if isUpdating {
      return
    }
    isUpdating = true

    DispatchQueue.main.async {
      WatchHelper.sharedInstance.updatedData(client: self.services.localCachingClient)
      self.isUpdating = false
      self.recreateTableModel()
    }
  }

  private func recreateTableModel() {
    updateUserInfo()

    tabBarViewController?.update()
  }

  // MARK: - UIViewController

  override func viewWillAppear(_ animated: Bool) {
    // Assume the hour changed while the view was invisible. This will invalidate the upcoming
    // review cache which depends on the current time.
    services.localCachingClient.currentHourChanged()

    updateHourlyTimer()
    updateSidebarMode()

    #if targetEnvironment(macCatalyst)
      navigationController?.setNavigationBarHidden(isInSidebarMode, animated: false)
    #else
      navigationController?.isNavigationBarHidden = false
    #endif

    if #available(iOS 15.0, *) {} else {
      if let bar = navigationController?.navigationBar {
        bar.setBackgroundImage(UIImage(), for: .default)
        bar.shadowImage = UIImage()
        bar.isTranslucent = true
      }
    }

    super.viewWillAppear(animated)
  }

  override func viewDidAppear(_: Bool) {
    // Only start refreshing after the user has finished swiping back to this view.
    refresh(quick: true)
  }

  override func viewWillDisappear(_ animated: Bool) {
    #if targetEnvironment(macCatalyst)
      if isInSidebarMode {
        navigationController?.setNavigationBarHidden(false, animated: false)
      }
    #endif

    if #available(iOS 15.0, *) {} else {
      if let bar = navigationController?.navigationBar {
        bar.setBackgroundImage(nil, for: .default)
        bar.shadowImage = nil
        bar.isTranslucent = false
      }
    }

    super.viewWillDisappear(animated)
    cancelHourlyTimer()
  }

  override func viewDidLayoutSubviews() {
    updateTableContentInset(animated: false)
    // Scroll to the very top, including the inset.
    // TODO:
    // tableView.contentOffset = CGPoint(x: 0, y: -tableView.contentInset.top)
  }

  override var preferredStatusBarStyle: UIStatusBarStyle {
    .default
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    updateGradientColors()
    updateSidebarMode()
  }

  func selectTab(_ index: Int) {
    loadViewIfNeeded()
    tabBarViewController?.selectedIndex = index
    updateSidebarNavigationTitle()
  }

  func updateSidebarMode(pendingDisplayMode: UISplitViewController.DisplayMode? = nil) {
    guard isViewLoaded else { return }
    let sidebarActive = (splitViewController is MainSplitViewController) &&
      !(splitViewController?.isCollapsed ?? true)
    isInSidebarMode = sidebarActive

    titleView.isHidden = sidebarActive
    headerGradient.isHidden = sidebarActive

    if sidebarActive {
      NSLayoutConstraint.deactivate(titleViewBottomConstraints)
      NSLayoutConstraint.activate(sidebarTopConstraints)
      #if targetEnvironment(macCatalyst)
        navigationItem.rightBarButtonItems = nil
      #else
        let effectiveDisplayMode = pendingDisplayMode ?? splitViewController?.displayMode
        navigationItem.rightBarButtonItems = effectiveDisplayMode == .secondaryOnly
          ? compactRightBarButtonItems : nil
      #endif
    } else {
      NSLayoutConstraint.deactivate(sidebarTopConstraints)
      NSLayoutConstraint.activate(titleViewBottomConstraints)
      navigationItem.rightBarButtonItems = compactRightBarButtonItems
      navigationItem.title = nil
    }

    tabBarViewController?.setSidebarMode(sidebarActive)
    updateSidebarNavigationTitle()

    #if targetEnvironment(macCatalyst)
      if navigationController?.topViewController === self {
        navigationController?.setNavigationBarHidden(sidebarActive, animated: false)
      }
    #endif
  }

  private func updateSidebarNavigationTitle() {
    guard isInSidebarMode else { return }
    #if targetEnvironment(macCatalyst)
      navigationItem.title = nil
    #else
      navigationItem.title = tabBarViewController?.selectedIndex == 1 ? "Practice" : "Dashboard"
    #endif
  }

  override func prepare(for segue: UIStoryboardSegue, sender _: Any?) {
    switch StoryboardSegue.Main(segue) {
    case .embedTabBar:
      let vc = segue.destination as! MainTabBarViewController
      vc.setup(services: services, waniKaniTabDelegate: self)
      vc.setSidebarMode(isInSidebarMode)

      tabBarViewController = vc

    case .settings:
      let vc = segue.destination as! SettingsViewController
      vc.setup(services: services)

    default:
      break
    }
  }

  // MARK: - Navigation bar buttons

  @IBAction func searchButtonTapped() {
    if let splitVC = splitViewController as? MainSplitViewController {
      splitVC.presentSearch()
      return
    }
    // Present the search bar and results together in a modal dialog. The results view controller
    // owns the search bar and Cancel button in its navigation bar (see SearchResultViewController);
    // we just wrap it in a navigation controller and present it.
    let nav = UINavigationController(rootViewController: searchResultsViewController)
    nav.modalPresentationStyle = .formSheet
    present(nav, animated: true)
  }

  @IBAction func settingsButtonTapped() {
    if let splitVC = splitViewController as? MainSplitViewController {
      splitVC.presentSettings()
      return
    }
    perform(segue: StoryboardSegue.Main.settings, sender: self)
  }

  // MARK: - Refresh on the hour in the foreground

  func updateHourlyTimer() {
    cancelHourlyTimer()

    let calendar = Calendar.current as NSCalendar
    let date = calendar
      .nextDate(after: Date(), matching: .minute, value: 0, options: .matchNextTime)!

    hourlyRefreshTimer = Timer.scheduledTimer(withTimeInterval: date.timeIntervalSinceNow,
                                              repeats: false,
                                              block: { [weak self] _ in
                                                guard let self = self else { return }
                                                self.hourlyTimerExpired()
                                              })
  }

  func cancelHourlyTimer() {
    hourlyRefreshTimer.invalidate()
    hourlyRefreshTimer = Timer()
  }

  func hourlyTimerExpired() {
    services.localCachingClient.currentHourChanged()
    refresh(quick: true)
    updateHourlyTimer()
  }

  func applicationDidEnterBackground() {
    cancelHourlyTimer()
  }

  func applicationWillEnterForeground() {
    // Assume the hour changed while the application was in the background. This will invalidate the
    // upcoming review cache which depends on the current time.
    services.localCachingClient.currentHourChanged()

    updateHourlyTimer()
  }

  // MARK: - Refreshing contents

  func refresh(quick: Bool) {
    let progress = Progress(totalUnitCount: 0)
    let syncFuture = services.localCachingClient.sync(quick: quick, progress: progress)

    setProgress(progress)

    if quick {
      scheduleTableModelUpdate()
    } else {
      if !progress.isFinished,
         let window = view.window,
         let overlay = FullRefreshOverlayView(window: window) {
        syncFuture.finally {
          overlay.hide()
        }
      }
    }
  }

  var progressKvoToken: NSKeyValueObservation?
  func setProgress(_ progress: Progress) {
    guard progressView != nil, !progress.isFinished else { return }

    // Set the progress on the progress view and fade it in.
    progressView.observedProgress = progress
    UIView.animate(withDuration: 0.2) {
      self.progressView.alpha = 1.0
    }

    // Wait for the progress to finish.
    progressKvoToken?.invalidate()
    progressKvoToken = progress.observe(\.isFinished, options: [.new]) { _, change in
      if let isFinished = change.newValue, isFinished {
        self.progressKvoToken?.invalidate()

        UIView.animate(withDuration: 0.6) {
          self.progressView.alpha = 0.0
        }

        self.services.radicalCharacterImages.downloadAll()
        if let user = self.services.localCachingClient.getUserInfo(), user.level != 0 {
          self.services.radicalMnemonicImages.downloadByLevel(byLevel: Int(user.level))
        }
      }
    }
  }

  func availableItemsChanged() {
    if (view?.window) != nil {
      scheduleTableModelUpdate()
    }
  }

  func userInfoChanged() {
    updateUserInfo()
  }

  func updateUserInfo() {
    guard let user = services.localCachingClient.getUserInfo() else { return }
    let guruKanji = services.localCachingClient.guruKanjiCount

    titleView.update(username: user.username,
                     level: Int(user.level),
                     guruKanji: Int(guruKanji),
                     imageURL: currentUserProfileImageURL(),
                     imageLoader: services.imageLoader)

    updateTableContentInset(animated: true)
  }

  func updateTableContentInset(animated: Bool) {
    guard let user = services.localCachingClient.getUserInfo() else { return }

    var top: CGFloat = 0.0
    var vacationAlpha: CGFloat = 0.0
    if user.hasVacationStartedAt {
      top += vacationView.frame.height
      vacationAlpha = 1.0
    }

    let animations = {
      // TODO:
      // self.tableView.contentInset = UIEdgeInsets(top: top, left: 0, bottom: 0, right: 0)
      self.vacationView.alpha = vacationAlpha
    }
    if animated {
      UIView.animate(withDuration: 0.3, animations: animations)
    } else {
      animations()
    }
  }

  func srsLevelCountsChanged() {
    if (view?.window) != nil {
      updateUserInfo()
      scheduleTableModelUpdate()
    }
  }

  func clientIsUnauthorized() {
    if isShowingUnauthorizedAlert {
      return
    }
    isShowingUnauthorizedAlert = true

    let ac = UIAlertController(title: "Logged out",
                               message: "Your API token expired, is invalid, or does not have the proper permissions. Please log in again. You won't lose your review progress.\n\nAPI tokens for the Tsurukame app cannot be expired and require all of the following permissions: assignments:start, reviews:create, study_materials:create, study_materials:update.",
                               preferredStyle: .alert)

    if Settings.userApiToken != "" {
      ac.addAction(UIAlertAction(title: "Manage tokens on WaniKani", style: .default,
                                 handler: { _ in
                                   self.loginAgain()
                                   if let link =
                                     URL(string: "https://www.wanikani.com/settings/personal_access_tokens#" +
                                       Settings
                                       .userApiToken) {
                                     UIApplication.shared.open(link)
                                   }
                                 }))
    }
    ac.addAction(UIAlertAction(title: "OK", style: .default, handler: { _ in
      self.loginAgain()
    }))
    present(ac, animated: true, completion: nil)
  }

  func clientIsHibernating() {
    if isShowingUnauthorizedAlert {
      return
    }
    isShowingUnauthorizedAlert = true

    present(CommonErrors.getHibernatingAccountAlertController(), animated: true, completion: nil)
  }

  func loginAgain() {
    guard services.localCachingClient.getUserInfo() != nil else {
      return
    }

    let vc = StoryboardScene.Login.initialScene.instantiate()
    vc.delegate = self
    if !Settings.userEmailAddress.isEmpty {
      vc.forcedEmail = Settings.userEmailAddress
    } else {
      vc.forcedEmail = nil
    }
    navigationController?.pushViewController(vc, animated: true)
  }

  func loginComplete() {
    services.localCachingClient.client.updateApiToken(Settings.userApiToken)
    navigationController?.popViewController(animated: true)
    isShowingUnauthorizedAlert = false
  }

  // MARK: - MainWaniKaniTabViewController.Delegate

  func didPullToRefresh() {
    refresh(quick: false)
  }

  // MARK: - Search

  func searchResultSelected(subject: TKMSubject) {
    let vc = StoryboardScene.SubjectDetails.initialScene.instantiate()
    vc.setup(services: services, subject: subject, showHints: true)
    // Dismiss the search dialog, then push the subject details onto the main navigation stack.
    dismiss(animated: true) {
      self.navigationController?.pushViewController(vc, animated: true)
    }
  }
}
