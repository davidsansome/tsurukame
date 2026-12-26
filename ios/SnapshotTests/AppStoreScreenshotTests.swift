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

private final class ScreenshotReviewDelegate: NSObject, ReviewViewControllerDelegate {
  func allowsCheats(forReviewItem _: ReviewItem) -> Bool { true }
  func allowsCustomFonts() -> Bool { false }
  func showsSuccessRate() -> Bool { true }
  func finishedAllReviewItems(_: ReviewViewController) {}
}

// Renders the screenshots that `fastlane release` uploads to the App Store. These aren't tests:
// they
// have no goldens, and are skipped unless run by `snapshot-tests.sh --app-store`.
final class AppStoreScreenshotTests: SnapshotTestCase {
  // Pixel sizes that App Store Connect accepts for each `platformTag`.
  private static let expectedPixelSizes = [
    "iPhone": CGSize(width: 1320, height: 2868),
    "iPad": CGSize(width: 2064, height: 2752),
    "MacCatalyst": CGSize(width: 2880, height: 1800),
  ]

  private var outputDirectory: URL!

  override func setUpWithError() throws {
    try super.setUpWithError()
    guard let path = ProcessInfo.processInfo.environment["APP_STORE_SCREENSHOT_DIR"],
          !path.isEmpty else {
      throw XCTSkip("Only run by snapshot-tests.sh --app-store")
    }
    outputDirectory = URL(fileURLWithPath: path, isDirectory: true)

    let showDeveloperOptions = FeatureFlags.showSubjectDeveloperOptions
    FeatureFlags.showSubjectDeveloperOptions = false
    addTeardownBlock { FeatureFlags.showSubjectDeveloperOptions = showDeveloperOptions }
  }

  func testHome() throws {
    try saveScreenshot(of: makeRoot(.dashboard), named: "01_home")
  }

  func testReview() throws {
    // The session picks its first question at random, so only give it one item and always ask for
    // the
    // meaning first.
    Settings.groupMeaningReading = true
    Settings.meaningFirst = true
    var assignment = makeFixtureReviewItems()[0].assignment
    assignment.srsStageNumber = 3
    let delegate = ScreenshotReviewDelegate()
    try withExtendedLifetime(delegate) {
      let vc = StoryboardScene.Review.initialScene.instantiate()
      vc.setup(services: services,
               items: [ReviewItem(assignment: assignment)],
               showMenuButton: true,
               showSubjectHistory: false,
               delegate: delegate)
      try saveScreenshot(of: wrapInNavigationController(vc), named: "02_review")
    }
  }

  func testLesson() throws {
    let vc = StoryboardScene.Lessons.initialScene.instantiate()
    vc.setup(services: services, items: makeFixtureReviewItems())
    try saveScreenshot(of: wrapInNavigationController(vc), named: "03_lesson")
  }

  func testUpcomingReviews() throws {
    try saveScreenshot(of: makeRoot(.upcomingReviews), named: "04_upcoming_reviews")
  }

  func testCatalogue() throws {
    // Leave out radicals that need a downloaded image, which would be shown as blank tiles.
    fakeClient.subjectsById = fakeClient.subjectsById
      .filter { !($0.value.subjectType == .radical && $0.value.japanese.isEmpty) }
    try saveScreenshot(of: makeRoot(.subjectCatalogue), named: "05_catalogue")
  }

  // Shows `destination` the way the app does: beside the sidebar on iPad and Mac, and on its own on
  // iPhone.
  private func makeRoot(_ destination: SidebarDestination) -> UIViewController {
    if isSplitViewPlatform {
      let vc = MainSplitViewController(services: services)
      vc.loadViewIfNeeded()
      vc.selectDestination(destination)
      return vc
    }
    switch destination {
    case .upcomingReviews:
      let vc = StoryboardScene.UpcomingReviews.initialScene.instantiate()
      vc.setup(services: services)
      return wrapInNavigationController(vc)
    case .subjectCatalogue:
      let vc = StoryboardScene.SubjectsByLevel.initialScene.instantiate()
      vc.setup(services: services, level: 24, showAnswers: true)
      return wrapInNavigationController(vc)
    default:
      let vc = StoryboardScene.Main.initialScene.instantiate()
      vc.setup(services: services)
      return wrapInNavigationController(vc)
    }
  }

  private func screenshotConfig() -> ViewImageConfig {
    var config = defaultViewImageConfig()
    #if targetEnvironment(macCatalyst)
      config.size = CGSize(width: 1440, height: 900)
      config.traits = UITraitCollection(traitsFrom: [
        config.traits,
        UITraitCollection(displayScale: 2),
      ])
    #endif
    return config
  }

  private func saveScreenshot(of vc: UIViewController, named name: String) throws {
    prepareForSnapshot(vc, style: .light, useKeyWindow: true)

    let config = screenshotConfig()
    let strategy = Snapshotting<UIViewController, UIImage>.image(on: config,
                                                                 drawHierarchyInKeyWindow: true,
                                                                 traits: config.traits)
    let rendered = expectation(description: "Rendered \(name)")
    var image: UIImage?
    strategy.snapshot(vc).run {
      image = $0
      rendered.fulfill()
    }
    wait(for: [rendered], timeout: 30)

    let unwrapped = try XCTUnwrap(image)
    let pixelSize = CGSize(width: unwrapped.size.width * unwrapped.scale,
                           height: unwrapped.size.height * unwrapped.scale)
    guard pixelSize == Self.expectedPixelSizes[platformTag] else {
      XCTFail("App Store Connect won't accept \(pixelSize) for \(platformTag)")
      return
    }

    // App Store Connect rejects images with an alpha channel.
    let format = UIGraphicsImageRendererFormat()
    format.opaque = true
    format.scale = 1
    format.preferredRange = .standard
    let data = UIGraphicsImageRenderer(size: pixelSize, format: format).pngData { context in
      TKMStyle.Color.background
        .resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).setFill()
      context.fill(CGRect(origin: .zero, size: pixelSize))
      unwrapped.draw(in: CGRect(origin: .zero, size: pixelSize))
    }
    try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
    try data.write(to: outputDirectory.appendingPathComponent("\(platformTag)-\(name).png"))
  }
}
