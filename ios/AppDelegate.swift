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

// The maximum number of local notifications you can add to a NotificationCenter before it starts
// removing old ones.
private let kMaxLocalNotifications = 64

class AppDelegate: UIResponder, UIApplicationDelegate {
  // Owned here rather than by the scene delegate: these outlive any individual scene, and are used
  // for background fetches that happen while no scene is connected.
  private(set) var services: TKMServices!
  private(set) var settingsSync: SettingsSync!

  func application(_ application: UIApplication,
                   didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]? = nil)
    -> Bool {
    Settings.migrate()

    if #available(iOS 16.2, *) {
      ReviewLiveActivityManager.shared.end()
    }

    application.setMinimumBackgroundFetchInterval(UIApplication.backgroundFetchIntervalMinimum)
    services = TKMServices()

    settingsSync = SettingsSync(canUpload: { [services] in
                                  UIApplication.shared.applicationState != .background &&
                                    services!.reachability.isReachable()
                                },
                                isInSession: { [weak self] in self?.isInFocusSession ?? false })
    if !Settings.userApiToken.isEmpty {
      settingsSync.start()
    }

    return true
  }

  func applicationWillTerminate(_: UIApplication) {
    if #available(iOS 16.2, *) {
      ReviewLiveActivityManager.shared.endAllSynchronously()
    }
  }

  func application(_: UIApplication,
                   performFetchWithCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult)
                     -> Void) {
    guard let lcc = services.localCachingClient else {
      completionHandler(.noData)
      return
    }

    lcc.sync(quick: true, progress: Progress(totalUnitCount: -1)).finally {
      self.updateAppBadgeCount()
      completionHandler(.newData)
    }
  }

  func updateAppBadgeCount() {
    if !Settings.notificationsAllReviews, !Settings.notificationsBadging {
      return
    }
    if services.localCachingClient == nil {
      return
    }

    let user = services.localCachingClient.getUserInfo()
    let reviewCount = services.localCachingClient.availableReviewCount
    let upcomingReviews = services.localCachingClient.upcomingReviews

    if user?.hasVacationStartedAt ?? false {
      UIApplication.shared.applicationIconBadgeNumber = 0
      return
    }

    WatchHelper.sharedInstance.updatedData(client: services.localCachingClient)

    let nc = UNUserNotificationCenter.current()
    nc.getNotificationSettings { settings in
      // Don't do anything unless the user has granted some notification permission.
      switch settings.authorizationStatus {
      case .authorized, .ephemeral, .provisional:
        break
      default:
        return
      }

      DispatchQueue.main.async {
        UIApplication.shared.applicationIconBadgeNumber = reviewCount
        nc.removeAllPendingNotificationRequests()

        let startDate = NSCalendar.current.nextDate(after: Date(),
                                                    matching: DateComponents(minute: 0, second: 0),
                                                    matchingPolicy: .nextTime)!
        let startInterval = startDate.timeIntervalSinceNow
        var cumulativeReviews = reviewCount
        var notificationsAdded = 0
        for hour in 0 ..< upcomingReviews.count {
          let reviews = upcomingReviews[hour]
          if reviews == 0 {
            continue
          }
          cumulativeReviews += reviews

          let triggerTimeInterval = startInterval + (Double(hour) * 60 * 60)
          if triggerTimeInterval <= 0 {
            // UNTimeIntervalNotificationTrigger sometimes crashes with a negative
            // triggerTimeInterval.
            continue
          }
          let identifier = "badge-\(hour)"
          let content = UNMutableNotificationContent()
          if settings.alertSetting == .enabled, Settings.notificationsAllReviews {
            content.body = "\(cumulativeReviews) review\(cumulativeReviews == 1 ? "" : "s") " +
              "available (\(upcomingReviews[hour]) new)"
          }
          if settings.badgeSetting == .enabled, Settings.notificationsBadging {
            content.badge = NSNumber(value: cumulativeReviews)
          }
          if settings.soundSetting == .enabled, Settings.notificationSounds {
            content.sound = UNNotificationSound.default
          }

          let trigger = UNTimeIntervalNotificationTrigger(timeInterval: triggerTimeInterval,
                                                          repeats: false)
          let request = UNNotificationRequest(identifier: identifier, content: content,
                                              trigger: trigger)

          nc.add(request, withCompletionHandler: nil)
          notificationsAdded += 1
          if notificationsAdded >= kMaxLocalNotifications {
            break
          }
        }
      }
    }
  }

  // Whether the user is in the middle of reviews or lessons.
  private var isInFocusSession: Bool {
    SceneDelegate.activeSplitViewController?.isInFocusSession ??
      (NavigationController.shared?.viewControllers.contains {
        $0 is ReviewContainerViewController || $0 is LessonsViewController
      } ?? false)
  }

  override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
    if action == #selector(zoomIn) ||
      action == #selector(zoomOut) ||
      action == #selector(zoomReset) {
      return true
    }

    let splitVC = SceneDelegate.activeSplitViewController
    let hasSplitShell = splitVC != nil && services?.localCachingClient != nil
    let hasModal = splitVC?.presentedViewController != nil
    let inFocusSession = isInFocusSession

    if action == #selector(handleRefreshAction(_:)) {
      if let splitVC = splitVC {
        return splitVC.canFullRefresh && !hasModal
      }
      return NavigationController.shared?.topViewController is MainViewController
    }
    if action == #selector(openSettingsCommand(_:)) ||
      action == #selector(openSearchCommand(_:)) {
      return hasSplitShell && !inFocusSession
    }
    if action == #selector(showDashboardCommand(_:)) {
      return hasSplitShell && !inFocusSession && !hasModal
    }
    if action == #selector(showPracticeCommand(_:)) {
      return hasSplitShell && !inFocusSession && !hasModal && FeatureFlags.showOtherPracticeModes
    }
    if action == #selector(startReviewsCommand(_:)) {
      return hasSplitShell && !inFocusSession && !hasModal &&
        (services.localCachingClient.availableReviewCount > 0)
    }
    if action == #selector(startLessonsCommand(_:)) {
      return hasSplitShell && !inFocusSession && !hasModal &&
        (services.localCachingClient.availableLessonCount > 0)
    }
    if action == #selector(navigateBackCommand(_:)) {
      return !inFocusSession && !hasModal &&
        (NavigationController.shared?.viewControllers.count ?? 0) > 1
    }
    #if !targetEnvironment(macCatalyst)
      if action == #selector(toggleSidebarCommand(_:)) {
        return hasSplitShell && !(splitVC?.isCollapsed ?? true) && !inFocusSession && !hasModal
      }
    #endif
    return super.canPerformAction(action, withSender: sender)
  }

  @objc func zoomIn() {
    NavigationController.shared?.zoomIn()
  }

  @objc func zoomOut() {
    NavigationController.shared?.zoomOut()
  }

  @objc func zoomReset() {
    NavigationController.shared?.zoomReset()
  }

  @objc func handleRefreshAction(_: Any) {
    if let splitVC = SceneDelegate.activeSplitViewController {
      splitVC.refresh(quick: false)
    } else if let vc = NavigationController.shared?.topViewController as? MainViewController {
      vc.refresh(quick: false)
    }
  }

  @objc func openSettingsCommand(_: Any) {
    SceneDelegate.activeSplitViewController?.presentSettings()
  }

  @objc func openSearchCommand(_: Any) {
    SceneDelegate.activeSplitViewController?.presentSearch()
  }

  @objc func showDashboardCommand(_: Any) {
    SceneDelegate.activeSplitViewController?.showDashboard()
  }

  @objc func showPracticeCommand(_: Any) {
    guard FeatureFlags.showOtherPracticeModes else { return }
    SceneDelegate.activeSplitViewController?.showPractice()
  }

  @objc func startReviewsCommand(_: Any) {
    SceneDelegate.activeSplitViewController?.startReviews()
  }

  @objc func startLessonsCommand(_: Any) {
    SceneDelegate.activeSplitViewController?.startLessons()
  }

  @objc func navigateBackCommand(_: Any) {
    if let splitVC = SceneDelegate.activeSplitViewController {
      splitVC.navigateBack()
    } else if let nav = NavigationController.shared, nav.viewControllers.count > 1 {
      nav.popViewController(animated: true)
    }
  }

  #if !targetEnvironment(macCatalyst)
    @objc func toggleSidebarCommand(_: Any) {
      SceneDelegate.activeSplitViewController?.toggleSidebarVisibility()
    }
  #endif

  override func buildMenu(with builder: UIMenuBuilder) {
    super.buildMenu(with: builder)
    guard builder.system == .main else { return }

    // Application menu: Settings… (⌘,)
    let settingsCommand = UIKeyCommand(title: "Settings…",
                                       action: #selector(openSettingsCommand(_:)),
                                       input: ",",
                                       modifierFlags: .command)
    let settingsMenu = UIMenu(title: "",
                              image: nil,
                              identifier: UIMenu.Identifier("app.tsurukame.menu.settings"),
                              options: .displayInline,
                              children: [settingsCommand])
    builder.insertSibling(settingsMenu, afterMenu: .about)

    // Edit menu: Search (⌘F) — remove system Find menu first to avoid duplicate ⌘F bindings.
    builder.remove(menu: .find)
    let searchCommand = UIKeyCommand(title: "Search",
                                     action: #selector(openSearchCommand(_:)),
                                     input: "f",
                                     modifierFlags: .command)
    let searchMenu = UIMenu(title: "",
                            image: nil,
                            identifier: UIMenu.Identifier("app.tsurukame.menu.search"),
                            options: .displayInline,
                            children: [searchCommand])
    builder.insertChild(searchMenu, atEndOfMenu: .edit)

    // Study commands: Start Reviews (⌘R), Start Lessons (⌘L)
    let startReviewsCommand = UIKeyCommand(title: "Start Reviews",
                                           action: #selector(startReviewsCommand(_:)),
                                           input: "r",
                                           modifierFlags: .command)
    let startLessonsCommand = UIKeyCommand(title: "Start Lessons",
                                           action: #selector(startLessonsCommand(_:)),
                                           input: "l",
                                           modifierFlags: .command)
    let studyMenu = UIMenu(title: "Study",
                           image: nil,
                           identifier: UIMenu.Identifier("app.tsurukame.menu.study"),
                           children: [startReviewsCommand, startLessonsCommand])
    builder.insertSibling(studyMenu, afterMenu: .view)

    // View menu: Navigation shortcuts (Dashboard ⌘1, optional Practice ⌘2, Back ⌘[)
    let dashboardCommand = UIKeyCommand(title: "Dashboard",
                                        action: #selector(showDashboardCommand(_:)),
                                        input: "1",
                                        modifierFlags: .command)
    let backCommand = UIKeyCommand(title: "Back",
                                   action: #selector(navigateBackCommand(_:)),
                                   input: "[",
                                   modifierFlags: .command)
    var navigationChildren: [UIMenuElement] = [dashboardCommand]
    if FeatureFlags.showOtherPracticeModes {
      let practiceCommand = UIKeyCommand(title: "Practice",
                                         action: #selector(showPracticeCommand(_:)),
                                         input: "2",
                                         modifierFlags: .command)
      navigationChildren.append(practiceCommand)
    }
    navigationChildren.append(backCommand)
    #if !targetEnvironment(macCatalyst)
      // Remove the system Sidebar menu first so iPadOS 26 doesn't register a duplicate ⌃⌘S
      // binding that bypasses our focus-session lockout.
      builder.remove(menu: .sidebar)
      let toggleSidebarCommand = UIKeyCommand(title: "Toggle Sidebar",
                                              action: #selector(toggleSidebarCommand(_:)),
                                              input: "s",
                                              modifierFlags: [.command, .control])
      navigationChildren.append(toggleSidebarCommand)
    #endif
    let navigationMenu = UIMenu(title: "",
                                image: nil,
                                identifier: UIMenu.Identifier("app.tsurukame.menu.navigation"),
                                options: .displayInline,
                                children: navigationChildren)
    builder.insertChild(navigationMenu, atStartOfMenu: .view)

    // Zoom commands on Mac Catalyst and Mac Designed for iPad
    #if targetEnvironment(macCatalyst)
      let supportsZoom = true
    #else
      let supportsZoom = ProcessInfo.processInfo.isiOSAppOnMac
    #endif

    if supportsZoom {
      // Remove unused system Format menu to avoid conflicts with Zoom menu.
      builder.remove(menu: .format)

      let zoomIn = UIKeyCommand(title: "Zoom In",
                                action: #selector(self.zoomIn),
                                input: "+",
                                modifierFlags: .command)
      let zoomOut = UIKeyCommand(title: "Zoom Out",
                                 action: #selector(self.zoomOut),
                                 input: "-",
                                 modifierFlags: .command)
      let zoomReset = UIKeyCommand(title: "Actual Size",
                                   action: #selector(self.zoomReset),
                                   input: "0",
                                   modifierFlags: .command)

      let zoomMenu = UIMenu(title: "Zoom",
                            image: nil,
                            identifier: UIMenu.Identifier("app.tsurukame.menu.zoom"),
                            children: [zoomIn, zoomOut, zoomReset])

      builder.insertChild(zoomMenu, atEndOfMenu: .view)
    }

    let refreshCommand = UIKeyCommand(title: "Full Refresh",
                                      action: #selector(handleRefreshAction(_:)),
                                      input: "r",
                                      modifierFlags: [.command, .shift]) // ⇧⌘R

    let refreshMenu = UIMenu(title: "",
                             options: .displayInline,
                             children: [refreshCommand])

    builder.insertChild(refreshMenu, atEndOfMenu: .view)
  }
}
