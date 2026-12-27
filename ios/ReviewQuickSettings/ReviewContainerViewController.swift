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
import MMDrawerController

class ReviewContainerViewController: MMDrawerController, ReviewViewControllerDelegate,
  ReviewQuickSettingsMenuDelegate, UIPopoverPresentationControllerDelegate {
  var services: TKMServices!
  var reviewVC: ReviewViewController!

  private var usesPopoverQuickSettings: Bool {
    #if targetEnvironment(macCatalyst)
      return true
    #else
      return ProcessInfo.processInfo.isiOSAppOnMac ||
        (traitCollection.userInterfaceIdiom != .phone &&
          traitCollection.horizontalSizeClass == .regular)
    #endif
  }

  private func updateDrawerGestureMode() {
    openDrawerGestureModeMask = usesPopoverQuickSettings ? [] : .bezelPanningCenterView
  }

  func setup(services: TKMServices, items: [ReviewItem], isPracticeSession: Bool = false) {
    self.services = services

    reviewVC = StoryboardScene.Review.initialScene.instantiate()
    reviewVC.setup(services: services, items: items, showMenuButton: true, showSubjectHistory: true,
                   delegate: self, isPracticeSession: isPracticeSession)

    let menuVC = ReviewQuickSettingsMenu(services: services, delegate: self)
    let menuNavigationVC = UINavigationController(rootViewController: menuVC)
    menuNavigationVC.overrideUserInterfaceStyle = .dark
    menuNavigationVC.view.backgroundColor = TKMStyle.Color.night
    menuNavigationVC.navigationBar.tintColor = .white

    centerViewController = reviewVC
    rightDrawerViewController = menuNavigationVC
    shouldStretchDrawer = false
    closeDrawerGestureModeMask = .all
    openDrawerGestureModeMask = .bezelPanningCenterView
    centerHiddenInteractionMode = .none
    setDrawerVisualStateBlock(MMDrawerVisualState.parallaxVisualStateBlock(withParallaxFactor: 1.0))
  }

  override func setAnimatingDrawer(_ animatingDrawer: Bool) {
    // The drawer disables interaction while it animates, which makes the answer field resign and
    // hides the keyboard, so the review screen has to know the menu is opening before then.
    if animatingDrawer, openSide == .none {
      alignDrawerNavigationBar()
      reviewVC.quickSettingsMenuWillOpen()
    }
    super.setAnimatingDrawer(animatingDrawer)

    // Hide the keyboard if we're opening the drawer, show it if we're closing it.
    if (animatingDrawer && openSide == .none) ||
      (!animatingDrawer && openSide != .none) {
      view.endEditing(true)
    } else if animatingDrawer, openSide != .none {
      reviewVC.focusAnswerField()
    } else if !animatingDrawer, openSide == .none {
      reviewVC.quickSettingsMenuDidClose()
    }
  }

  // MARK: - UIViewController

  override func viewDidLoad() {
    super.viewDidLoad()
    updateDrawerGestureMode()
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    if previousTraitCollection?.horizontalSizeClass != traitCollection.horizontalSizeClass {
      updateDrawerGestureMode()
    }
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    alignDrawerNavigationBar()
  }

  override func viewSafeAreaInsetsDidChange() {
    super.viewSafeAreaInsetsDidChange()
    alignDrawerNavigationBar()
  }

  override func open(_ drawerSide: MMDrawerSide, animated: Bool,
                     completion: ((Bool) -> Void)? = nil) {
    alignDrawerNavigationBar()
    super.open(drawerSide, animated: animated, completion: completion)
  }

  private func alignDrawerNavigationBar() {
    guard !usesPopoverQuickSettings,
          let menuNav = rightDrawerViewController as? UINavigationController,
          let reviewVC,
          reviewVC.isViewLoaded,
          reviewVC.view.window != nil else {
      return
    }
    reviewVC.view.layoutIfNeeded()
    let targetCenterY = reviewVC.settingsButtonCenterY(in: view)
    guard targetCenterY > 0 else { return }

    // On iOS 15-18 the 44pt bar (32pt in compact landscape) centers its back button vertically.
    // On iOS 26+ the 54pt bar anchors its 44pt Liquid Glass back pill at the top (midY 22pt below
    // the bar's top edge).
    let navBarHeight = menuNav.isViewLoaded ? menuNav.navigationBar.bounds.height : 0
    let backButtonOffset: CGFloat = navBarHeight > 0 ? min(navBarHeight / 2, 22) : 22
    let desiredAdditionalTop = max(0, targetCenterY - view.safeAreaInsets.top - backButtonOffset)
    if abs(desiredAdditionalTop - menuNav.additionalSafeAreaInsets.top) > 0.5 {
      menuNav.additionalSafeAreaInsets.top = desiredAdditionalTop
    }
  }

  // MARK: - ReviewViewControllerDelegate

  func allowsCheats(forReviewItem _: ReviewItem) -> Bool {
    Settings.enableCheats
  }

  func tappedMenuButton(reviewViewController _: ReviewViewController, menuButton: UIButton) {
    guard usesPopoverQuickSettings else {
      (rightDrawerViewController as! UINavigationController)
        .popToRootViewController(animated: false)
      open(.right, animated: true, completion: nil)
      return
    }

    if presentedViewController != nil {
      dismiss(animated: true) { [weak self] in
        self?.reviewVC.quickSettingsMenuDidClose()
        self?.reviewVC.focusAnswerField()
      }
      return
    }

    let popoverNav = makeQuickSettingsPopoverController(anchoredTo: menuButton)
    reviewVC.quickSettingsMenuWillOpen()
    reviewVC.view.endEditing(true)
    present(popoverNav, animated: true)
  }

  private func makeQuickSettingsPopoverController(anchoredTo anchor: UIView)
    -> UINavigationController {
    let menuVC = ReviewQuickSettingsMenu(services: services, delegate: self)
    let nav = UINavigationController(rootViewController: menuVC)
    nav.overrideUserInterfaceStyle = .dark
    nav.navigationBar.tintColor = .white

    let appearance = UINavigationBarAppearance()
    appearance.configureWithOpaqueBackground()
    appearance.backgroundColor = TKMStyle.Color.night
    appearance.titleTextAttributes = [.foregroundColor: TKMStyle.Color.onNight]
    appearance.shadowColor = UIColor.white.withAlphaComponent(0.12)
    nav.navigationBar.standardAppearance = appearance
    nav.navigationBar.scrollEdgeAppearance = appearance
    nav.navigationBar.compactAppearance = appearance

    nav.modalPresentationStyle = .popover
    nav.preferredContentSize = CGSize(width: 320, height: 360)
    if let popover = nav.popoverPresentationController {
      popover.sourceView = anchor
      popover.sourceRect = anchor.bounds
      popover.permittedArrowDirections = .up
      popover.popoverLayoutMargins = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
      popover.backgroundColor = TKMStyle.Color.night
      popover.delegate = self
    }
    return nav
  }

  // MARK: - UIPopoverPresentationControllerDelegate

  func adaptivePresentationStyle(for _: UIPresentationController,
                                 traitCollection _: UITraitCollection)
    -> UIModalPresentationStyle {
    .none
  }

  func presentationControllerDidDismiss(_: UIPresentationController) {
    reviewVC.quickSettingsMenuDidClose()
    reviewVC.focusAnswerField()
  }

  func tappedCloseButton(reviewViewController _: ReviewViewController, closeButton: UIButton) {
    endReviewSession(button: closeButton)
  }

  func finishedAllReviewItems(_ reviewViewController: ReviewViewController) {
    reviewViewController.perform(segue: StoryboardSegue.Review.reviewSummary,
                                 sender: reviewViewController)
  }

  func allowsCustomFonts() -> Bool {
    true
  }

  func showsSuccessRate() -> Bool {
    Settings.showReviewAccuracy
  }

  func showsLiveActivity() -> Bool {
    true
  }

  // MARK: - ReviewQuickSettingsMenuDelegate

  func quickSettingsChanged() {
    reviewVC.quickSettingsChanged()
  }

  // MARK: - Ending the session

  private func endReviewSession(button: UIView) {
    // Only confirm if there are half-answered reviews whose progress would be lost. These can be
    // wrapped up instead: finished off without starting any new ones.
    if !reviewVC.canWrapUp {
      reviewVC.endReviewSession()
      return
    }

    let ac = UIAlertController(title: "End review session?",
                               message: "You'll lose progress on any half-answered reviews",
                               preferredStyle: .actionSheet)
    ac.popoverPresentationController?.sourceView = button
    ac.popoverPresentationController?.sourceRect = button.bounds

    if reviewVC.wrappingUp {
      ac.addAction(UIAlertAction(title: "Stop wrapping up", style: .default) { _ in
        self.reviewVC.wrappingUp = false
      })
    } else {
      let count = reviewVC.activeQueueLength
      let title = "Wrap up (\(count) to go)"
      ac.addAction(UIAlertAction(title: title, style: .default) { _ in
        self.reviewVC.wrappingUp = true
      })
    }
    ac.addAction(UIAlertAction(title: "End review session", style: .destructive) { _ in
      self.reviewVC.endReviewSession()
    })
    ac.addAction(UIAlertAction(title: "Cancel", style: .cancel, handler: nil))
    present(ac, animated: true)
  }
}
