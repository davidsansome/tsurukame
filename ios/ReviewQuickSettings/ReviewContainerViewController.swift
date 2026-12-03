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

  override func viewWillAppear(_ animated: Bool) {
    if isInSettingsVc {
      isInSettingsVc = false
      if openSide != .none {
        closeDrawer(animated: false, completion: nil)
      }
      reviewVC.quickSettingsChanged()
    }
    super.viewWillAppear(animated)
  }

  // MARK: - ReviewViewControllerDelegate

  func allowsCheats(forReviewItem _: ReviewItem) -> Bool {
    Settings.enableCheats
  }

  func tappedMenuButton(reviewViewController _: ReviewViewController, menuButton: UIButton) {
    openQuickSettingsPopover(from: menuButton)
  }

  func openQuickSettingsPopover(from anchorButton: UIButton? = nil) {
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

    let menuVC = ReviewQuickSettingsMenu(services: services, delegate: self)
    let popoverNav = UINavigationController(rootViewController: menuVC)
    popoverNav.overrideUserInterfaceStyle = .dark
    popoverNav.navigationBar.tintColor = .white
    let appearance = UINavigationBarAppearance()
    appearance.configureWithOpaqueBackground()
    appearance.backgroundColor = TKMStyle.Color.night
    appearance.titleTextAttributes = [.foregroundColor: TKMStyle.Color.onNight]
    appearance.shadowColor = UIColor.white.withAlphaComponent(0.12)
    popoverNav.navigationBar.standardAppearance = appearance
    popoverNav.navigationBar.scrollEdgeAppearance = appearance
    popoverNav.navigationBar.compactAppearance = appearance

    popoverNav.modalPresentationStyle = .popover
    popoverNav.preferredContentSize = CGSize(width: 320, height: 360)
    if let popover = popoverNav.popoverPresentationController {
      if let resolvedButton = resolvedQuickSettingsAnchor(from: anchorButton) {
        popover.sourceView = resolvedButton
        popover.sourceRect = resolvedButton.bounds
      } else {
        let safeFrame = view.safeAreaLayoutGuide.layoutFrame
        popover.sourceView = view
        popover.sourceRect = CGRect(x: safeFrame.maxX - 38, y: safeFrame.minY + 28,
                                    width: 1, height: 1)
      }
      popover.permittedArrowDirections = .up
      popover.popoverLayoutMargins = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
      popover.backgroundColor = TKMStyle.Color.night
      popover.delegate = self
    }

    reviewVC.quickSettingsMenuWillOpen()
    reviewVC.view.endEditing(true)
    present(popoverNav, animated: true)
  }

  private func resolvedQuickSettingsAnchor(from candidate: UIButton?) -> UIButton? {
    if let candidate,
       candidate.window != nil,
       !candidate.isHidden,
       candidate.alpha > 0.01,
       !candidate.bounds.isEmpty {
      return candidate
    }
    reviewVC.loadViewIfNeeded()
    view.layoutIfNeeded()
    reviewVC.view.layoutIfNeeded()
    let fallback = reviewVC.quickSettingsButton
    if fallback.window != nil, !fallback.isHidden, fallback.alpha > 0.01, !fallback.bounds.isEmpty {
      return fallback
    }
    return nil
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

  // MARK: - ReviewMenuDelegate

  // Set to true when another settings view controller is pushed. Upon returning to
  // this view controller, the ReviewViewController will reload its display.
  var isInSettingsVc = false

  func closeMenuAndPush(viewController: UIViewController) {
    isInSettingsVc = true
    if presentedViewController != nil {
      dismiss(animated: false) { [weak self] in
        self?.navigationController?.pushViewController(viewController, animated: true)
      }
    } else {
      navigationController?.pushViewController(viewController, animated: true)
    }
  }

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
