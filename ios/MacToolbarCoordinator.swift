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

#if targetEnvironment(macCatalyst)
  import AppKit

  private extension NSToolbarItem.Identifier {
    static let sidebarToggle = NSToolbarItem.Identifier("app.tsurukame.toolbar.sidebarToggle")
    static let back = NSToolbarItem.Identifier("app.tsurukame.toolbar.back")
    static let refresh = NSToolbarItem.Identifier("app.tsurukame.toolbar.refresh")
    static let search = NSToolbarItem.Identifier("app.tsurukame.toolbar.search")
    static let settings = NSToolbarItem.Identifier("app.tsurukame.toolbar.settings")
  }

  class MacToolbarCoordinator: NSObject, NSToolbarDelegate {
    private weak var splitViewController: MainSplitViewController?
    private weak var windowScene: UIWindowScene?
    private var toolbar: NSToolbar?
    private var sidebarToggleItem: NSToolbarItem?
    private var backItem: NSToolbarItem?
    private var refreshItem: NSToolbarItem?
    private var searchItem: NSToolbarItem?
    private var settingsItem: NSToolbarItem?

    init(windowScene: UIWindowScene, splitViewController: MainSplitViewController) {
      self.windowScene = windowScene
      self.splitViewController = splitViewController
      super.init()
    }

    func attach() {
      guard let titlebar = windowScene?.titlebar else { return }
      let toolbar = NSToolbar(identifier: "TsurukameMainToolbar")
      toolbar.delegate = self
      toolbar.displayMode = .iconOnly
      toolbar.allowsUserCustomization = false
      self.toolbar = toolbar

      titlebar.toolbar = toolbar
      titlebar.toolbarStyle = .unified
      titlebar.titleVisibility = .hidden
      updateToolbarState()
    }

    func detach() {
      if let viewControllers = splitViewController?.detailNavigationController.viewControllers {
        for vc in viewControllers {
          vc.navigationItem.setHidesBackButton(false, animated: false)
          if let subjectDetailsVC = vc as? SubjectDetailsViewController,
             subjectDetailsVC.isViewLoaded {
            subjectDetailsVC.backButton?.isHidden = false
          }
        }
      }

      guard let titlebar = windowScene?.titlebar else { return }
      titlebar.toolbar = nil
      titlebar.titleVisibility = .hidden
      toolbar = nil
      sidebarToggleItem = nil
      backItem = nil
      refreshItem = nil
      searchItem = nil
      settingsItem = nil
    }

    func updateToolbarState() {
      let inFocus = splitViewController?.isInFocusSession ?? false
      let hasModal = splitViewController?.presentedViewController != nil
      let viewControllers = splitViewController?.detailNavigationController.viewControllers ?? []

      // Hide the entire macOS toolbar (sidebar, back, refresh, search, settings) during Review and
      // Lesson focus sessions so inactive chrome doesn't clutter the top of the window.
      if let titlebar = windowScene?.titlebar {
        if inFocus {
          if titlebar.toolbar != nil {
            titlebar.toolbar = nil
          }
        } else if let toolbar = toolbar, titlebar.toolbar !== toolbar {
          titlebar.toolbar = toolbar
          titlebar.titleVisibility = .hidden
        }
      }

      let canGoBack = !inFocus && !hasModal && viewControllers.count > 1
      sidebarToggleItem?.isEnabled = !inFocus
      backItem?.isEnabled = canGoBack
      refreshItem?.isEnabled = (splitViewController?.canFullRefresh ?? false) && !hasModal
      searchItem?.isEnabled = !inFocus
      settingsItem?.isEnabled = !inFocus

      // Hide the redundant UIKit navigation bar (and SubjectDetails hero) Back button while the
      // NSToolbar Back item is active on Mac Catalyst.
      let hideUIKitBackButton = toolbar != nil && !inFocus
      for vc in viewControllers {
        if vc.navigationItem.hidesBackButton != hideUIKitBackButton {
          vc.navigationItem.setHidesBackButton(hideUIKitBackButton, animated: false)
        }
        if let subjectDetailsVC = vc as? SubjectDetailsViewController,
           subjectDetailsVC.isViewLoaded {
          subjectDetailsVC.backButton?.isHidden = hideUIKitBackButton
        }
      }
    }

    // MARK: - NSToolbarDelegate

    func toolbarDefaultItemIdentifiers(_: NSToolbar) -> [NSToolbarItem.Identifier] {
      [
        .sidebarToggle,
        .primarySidebarTrackingSeparatorItemIdentifier,
        .back,
        .flexibleSpace,
        .refresh,
        .search,
        .settings,
      ]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
      toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar _: Bool) -> NSToolbarItem? {
      switch itemIdentifier {
      case .sidebarToggle:
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = "Toggle Sidebar"
        item.toolTip = "Toggle Sidebar"
        item.image = UIImage(systemName: "sidebar.leading")
        item.isBordered = true
        item.target = self
        item.action = #selector(didTapToggleSidebar)
        item.isEnabled = !(splitViewController?.isInFocusSession ?? false)
        sidebarToggleItem = item
        return item

      case .back:
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = "Back"
        item.toolTip = "Back (⌘[)"
        item.image = UIImage(systemName: "chevron.left")
        item.isBordered = true
        item.target = self
        item.action = #selector(didTapBack)
        item.isEnabled = (splitViewController?.detailNavigationController.viewControllers
          .count ?? 0) > 1
        backItem = item
        return item

      case .refresh:
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = "Refresh"
        item.toolTip = "Full Refresh (⇧⌘R)"
        item.image = UIImage(systemName: "arrow.clockwise")
        item.isBordered = true
        item.target = self
        item.action = #selector(didTapRefresh)
        item.isEnabled = splitViewController?.canFullRefresh ?? false
        refreshItem = item
        return item

      case .search:
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = "Search"
        item.toolTip = "Search (⌘F)"
        item.image = UIImage(systemName: "magnifyingglass")
        item.isBordered = true
        item.target = self
        item.action = #selector(didTapSearch)
        item.isEnabled = !(splitViewController?.isInFocusSession ?? false)
        searchItem = item
        return item

      case .settings:
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = "Settings"
        item.toolTip = "Settings (⌘,)"
        item.image = UIImage(systemName: "gearshape")
        item.isBordered = true
        item.target = self
        item.action = #selector(didTapSettings)
        item.isEnabled = !(splitViewController?.isInFocusSession ?? false)
        settingsItem = item
        return item

      default:
        return nil
      }
    }

    @objc private func didTapToggleSidebar() {
      splitViewController?.toggleSidebarVisibility()
    }

    @objc private func didTapBack() {
      splitViewController?.navigateBack()
    }

    @objc private func didTapRefresh() {
      splitViewController?.refresh(quick: false)
    }

    @objc private func didTapSearch() {
      splitViewController?.presentSearch()
    }

    @objc private func didTapSettings() {
      splitViewController?.presentSettings()
    }
  }
#endif
