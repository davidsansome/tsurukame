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

import SnapshotTesting
@testable import Tsurukame
import UIKit
import WaniKaniAPI
import XCTest

final class DashboardSnapshotTests: SnapshotTestCase {
  private func makeDashboardRoot() -> UIViewController {
    if isSplitViewPlatform {
      return MainSplitViewController(services: services)
    }
    let mainVC = StoryboardScene.Main.initialScene.instantiate()
    mainVC.setup(services: services)
    return wrapInNavigationController(mainVC)
  }

  func testDashboardNormalLight() {
    let vc = makeDashboardRoot()
    verifySnapshot(of: vc, named: "light", style: .light)
  }

  func testDashboardNormalDark() {
    let vc = makeDashboardRoot()
    verifySnapshot(of: vc, named: "dark", style: .dark)
  }

  func testDashboardCaughtUp() {
    fakeClient.reviewComposition = FakeLocalCachingClient.createComposition([
      0, 0, 5, 12, 0, 8, 0, 0, 3, 0, 0, 0, 14, 0, 0, 0, 6, 0, 0, 0, 0, 0, 0, 0,
    ])
    let vc = makeDashboardRoot()
    verifySnapshot(of: vc, named: "light", style: .light)
  }

  func testDashboardApprenticeLimitReached() {
    fakeClient.apprentice = 120
    Settings.apprenticeLessonsLimit = 100
    let vc = makeDashboardRoot()
    verifySnapshot(of: vc, named: "light", style: .light)
  }

  func testDashboardVacationMode() {
    fakeClient.user.vacationStartedAt = Int32(Self.fixedNow.timeIntervalSince1970 - 86400)
    let vc = makeDashboardRoot()
    verifySnapshot(of: vc, named: "light", style: .light)
  }

  func testUpcomingReviewsLight() {
    let vc = StoryboardScene.UpcomingReviews.initialScene.instantiate()
    vc.setup(services: services)
    verifySnapshot(of: wrapInNavigationController(vc), named: "light", style: .light)
  }

  func testUpcomingReviewsDark() {
    let vc = StoryboardScene.UpcomingReviews.initialScene.instantiate()
    vc.setup(services: services)
    verifySnapshot(of: wrapInNavigationController(vc), named: "dark", style: .dark)
  }
}
