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
import SwiftProtobuf
@testable import Tsurukame
import UIKit
import WaniKaniAPI
import XCTest

private final class OfflineURLProtocol: URLProtocol {
  override class func canInit(with _: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    client?.urlProtocol(self, didFailWithError: NSError(domain: "SnapshotTests.Offline",
                                                        code: NSURLErrorNotConnectedToInternet,
                                                        userInfo: [
                                                          NSLocalizedDescriptionKey: "Unexpected network request during snapshot test: \(request.url?.absoluteString ?? "unknown")",
                                                        ]))
  }

  override func stopLoading() {}
}

private struct StubImageLoader: ImageLoader {
  let image: UIImage

  func load(url _: URL, into imageView: UIImageView) {
    imageView.image = image
  }
}

// Base class for visual snapshot tests. Subclasses get a deterministic `services` container
// (fixed UTC clock, in-memory `FakeLocalCachingClient`, stubbed images, and offline network guard)
// and should assert screens via `verifySnapshot(of:named:style:)`.
class SnapshotTestCase: XCTestCase {
  // Fixed UTC timestamp (2025-06-15 14:30:00 UTC) injected into `services.dateProvider`.
  // Reference this when constructing relative fixture timestamps (e.g. vacation or review dates).
  static let fixedNow = Date(timeIntervalSince1970: 1_749_997_800)

  var services: TKMServices!
  var fakeClient: FakeLocalCachingClient!
  private var savedSettings: [String: Any?] = [:]

  // Deterministic avatar image installed on `services.imageLoader` so profile headers never hit
  // Gravatar or Haneke's disk cache.
  static let stubAvatarImage: UIImage = {
    let size = CGSize(width: 96, height: 96)
    let renderer = UIGraphicsImageRenderer(size: size)
    return renderer.image { ctx in
      UIColor(red: 0.14, green: 0.24, blue: 0.42, alpha: 1).setFill()
      ctx.fill(CGRect(origin: .zero, size: size))
      let attrs: [NSAttributedString.Key: Any] = [
        .font: UIFont.systemFont(ofSize: 44, weight: .bold),
        .foregroundColor: UIColor.white,
      ]
      let text = "F" as NSString
      let textSize = text.size(withAttributes: attrs)
      text.draw(at: CGPoint(x: (size.width - textSize.width) / 2,
                            y: (size.height - textSize.height) / 2),
                withAttributes: attrs)
    }
  }()

  // Deterministic template image for image-only radicals. Assign it into
  // `RadicalCharacterImages.stubbedImages[subjectId]` in tests that render image-based radicals.
  static let stubRadicalImage: UIImage = {
    let size = CGSize(width: 120, height: 120)
    let renderer = UIGraphicsImageRenderer(size: size)
    return renderer.image { _ in
      UIColor.black.setStroke()
      let path = UIBezierPath()
      path.lineWidth = 10
      path.lineCapStyle = .round
      path.move(to: CGPoint(x: 24, y: 36))
      path.addLine(to: CGPoint(x: 96, y: 36))
      path.move(to: CGPoint(x: 60, y: 20))
      path.addLine(to: CGPoint(x: 60, y: 100))
      path.move(to: CGPoint(x: 28, y: 92))
      path.addLine(to: CGPoint(x: 92, y: 92))
      path.stroke()
    }
  }()

  override func setUp() {
    super.setUp()
    URLProtocol.registerClass(OfflineURLProtocol.self)
    UIView.setAnimationsEnabled(false)
    resetVisualSettings()
    applyAppAppearance()

    services = TKMServices()
    fakeClient = FakeLocalCachingClient()
    services.localCachingClient = fakeClient
    services.dateProvider = FixedDateProvider(now: Self.fixedNow)
    services.imageLoader = StubImageLoader(image: Self.stubAvatarImage)
    RadicalCharacterImages.stubbedImages = [:]
  }

  override func tearDown() {
    RadicalCharacterImages.stubbedImages = nil
    restoreVisualSettings()
    UIView.setAnimationsEnabled(true)
    URLProtocol.unregisterClass(OfflineURLProtocol.self)
    super.tearDown()
  }

  private static let managedSettingsKeys = [
    #keyPath(Settings.userApiToken),
    #keyPath(Settings.userEmailAddress),
    #keyPath(Settings.gravatarCustomEmail),
    #keyPath(Settings.interfaceStyle),
    #keyPath(Settings.srsLevelIndicatorStyle),
    #keyPath(Settings.showStatsSection),
    #keyPath(Settings.showOldMnemonic),
    #keyPath(Settings.groupMeaningReading),
    #keyPath(Settings.meaningFirst),
    #keyPath(Settings.apprenticeLessonsLimit),
    #keyPath(Settings.showPreviousLevelGraph),
    #keyPath(Settings.showMinutesForNextLevelUpReview),
    #keyPath(Settings.useKatakanaForOnyomi),
    #keyPath(Settings.showAnswerImmediately),
    #keyPath(Settings.showWavesBackground),
    #keyPath(Settings.fontSize),
    #keyPath(Settings.selectedFonts),
  ]

  // Saves the current `UserDefaults` values for `managedSettingsKeys` and resets `Settings` to a
  // deterministic visual baseline. Called automatically in `setUp()` and undone in `tearDown()`.
  private func resetVisualSettings() {
    savedSettings = [:]
    for key in Self.managedSettingsKeys {
      savedSettings[key] = UserDefaults.standard.object(forKey: key)
    }

    Settings.userApiToken = "dummy"
    Settings.userEmailAddress = "fred@example.com"
    Settings.gravatarCustomEmail = ""
    Settings.interfaceStyle = .system
    Settings.srsLevelIndicatorStyle = .bubble
    Settings.showStatsSection = true
    Settings.showOldMnemonic = false
    Settings.groupMeaningReading = false
    Settings.meaningFirst = true
    Settings.apprenticeLessonsLimit = 100
    Settings.showPreviousLevelGraph = false
    Settings.showMinutesForNextLevelUpReview = false
    Settings.useKatakanaForOnyomi = false
    Settings.showAnswerImmediately = false
    Settings.showWavesBackground = true
    Settings.fontSize = 1.0
    Settings.selectedFonts = []
  }

  // Restores `UserDefaults` values saved by `resetVisualSettings()` so local developer preferences
  // (especially on Mac Catalyst) are not clobbered by running tests.
  private func restoreVisualSettings() {
    for (key, value) in savedSettings {
      if let value = value {
        UserDefaults.standard.set(value, forKey: key)
      } else {
        UserDefaults.standard.removeObject(forKey: key)
      }
    }
    savedSettings = [:]
  }

  // Mirrors the global `UIAppearance` setup normally performed by `SceneDelegate`, which is skipped
  // under `TestingAppDelegate`.
  private func applyAppAppearance() {
    UITableView.appearance().backgroundColor = TKMStyle.Color.background
    UITableView.appearance().separatorColor = TKMStyle.Color.separator
    UISwitch.appearance().onTintColor = TKMStyle.Color.accent
  }

  private func hideScrollIndicators(in view: UIView) {
    if let scrollView = view as? UIScrollView {
      scrollView.showsVerticalScrollIndicator = false
      scrollView.showsHorizontalScrollIndicator = false
    }
    for subview in view.subviews {
      hideScrollIndicators(in: subview)
    }
  }

  // True when `SNAPSHOT_RECORD=1` is passed in the environment (e.g. via `snapshot-tests.sh
  // --record`) to regenerate checked-in golden PNGs instead of asserting against them.
  var isRecording: Bool {
    ProcessInfo.processInfo.environment["SNAPSHOT_RECORD"] == "1"
  }

  // Prefix added to golden filenames (`iPhone`, `iPhoneDuo`, `iPad`, or `MacCatalyst`) so each
  // platform keeps its own golden PNGs without colliding.
  var platformTag: String {
    #if targetEnvironment(macCatalyst)
      return "MacCatalyst"
    #else
      if let override = ProcessInfo.processInfo.environment["SNAPSHOT_DEVICE_TAG"],
         !override.isEmpty {
        return override
      }
      if let simName = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"],
         simName.localizedCaseInsensitiveContains("Duo") {
        return "iPhoneDuo"
      }
      return UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    #endif
  }

  // Mirrors `SceneDelegate`'s root-shell check: true on iPad and Mac Catalyst where the app uses
  // `MainSplitViewController`, false on iPhone / iPhone Duo.
  var isSplitViewPlatform: Bool {
    #if targetEnvironment(macCatalyst)
      return true
    #else
      return UIDevice.current.userInterfaceIdiom != .phone
    #endif
  }

  // Builds a `ViewImageConfig` matching the current simulator's bounds, safe area, and traits
  // (or the default 1120x760 Mac Catalyst window).
  func defaultViewImageConfig(style: UIUserInterfaceStyle = .light) -> ViewImageConfig {
    let traits = UITraitCollection(traitsFrom: [
      UITraitCollection(userInterfaceStyle: style),
      defaultLayoutTraits(),
    ])
    #if targetEnvironment(macCatalyst)
      return ViewImageConfig(safeArea: .zero,
                             size: CGSize(width: 1120, height: 760),
                             traits: traits)
    #else
      let screenBounds = UIScreen.main.bounds.size
      let safeArea = currentDeviceSafeArea()
      return ViewImageConfig(safeArea: safeArea,
                             size: screenBounds,
                             traits: traits)
    #endif
  }

  // Builds a `ViewImageConfig` matching the unfolded iPhone Duo inner display (951x669pt with
  // the Duo's asymmetric side safe area and `.phone` idiom / `.regular` horizontal size class).
  func duoInnerViewImageConfig(style: UIUserInterfaceStyle = .light) -> ViewImageConfig {
    let traits = UITraitCollection(traitsFrom: [
      UITraitCollection(userInterfaceStyle: style),
      UITraitCollection(userInterfaceIdiom: .phone),
      UITraitCollection(horizontalSizeClass: .regular),
      UITraitCollection(verticalSizeClass: .regular),
      UITraitCollection(displayScale: UIScreen.main.scale),
    ])
    return ViewImageConfig(safeArea: currentDeviceSafeArea(),
                           size: CGSize(width: 951, height: 669),
                           traits: traits)
  }

  private func defaultLayoutTraits() -> UITraitCollection {
    #if targetEnvironment(macCatalyst)
      // Pin Mac Catalyst to 1x (`1120x760`) so `drawHierarchyInKeyWindow` matches headless CI
      // runners (whose virtual display is 1x) when recorded on local 2x Retina Macs, and pin
      // `activeAppearance: .active` so background local runs match foreground CI instead of
      // dimming sidebar icons and prominent bar buttons.
      return UITraitCollection(traitsFrom: [
        UITraitCollection(horizontalSizeClass: .regular),
        UITraitCollection(verticalSizeClass: .regular),
        UITraitCollection(displayScale: 1),
        UITraitCollection(activeAppearance: .active),
      ])
    #else
      let isPad = UIDevice.current.userInterfaceIdiom == .pad
      return UITraitCollection(traitsFrom: [
        UITraitCollection(userInterfaceIdiom: isPad ? .pad : .phone),
        UITraitCollection(horizontalSizeClass: isPad ? .regular : .compact),
        UITraitCollection(verticalSizeClass: .regular),
        UITraitCollection(displayScale: UIScreen.main.scale),
      ])
    #endif
  }

  // Reads safe-area insets from the active simulator window (capturing asymmetric insets such as
  // iPhone Duo's side rail), falling back to standard portrait insets if no window is attached yet.
  private func currentDeviceSafeArea() -> UIEdgeInsets {
    if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
       let window = windowScene.windows.first {
      let insets = window.safeAreaInsets
      if insets != .zero {
        return insets
      }
    }
    if UIDevice.current.userInterfaceIdiom == .pad {
      return UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0)
    }
    return UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
  }

  private static var didWarmUpKeyWindow = false

  // Applies the appearance overrides that make `vc` render the same way everywhere. Set
  // `useKeyWindow` when it will be rendered with `drawHierarchyInKeyWindow`, to wait for the host
  // app's window first.
  func prepareForSnapshot(_ vc: UIViewController, style: UIUserInterfaceStyle, useKeyWindow: Bool) {
    if useKeyWindow, !Self.didWarmUpKeyWindow {
      let deadline = Date().addingTimeInterval(2.0)
      while Date() < deadline {
        let ready = UIApplication.shared.connectedScenes
          .compactMap { $0 as? UIWindowScene }
          .contains { scene in
            scene.activationState == .foregroundActive &&
              scene.windows.contains(where: \.isKeyWindow)
          }
        if ready {
          break
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
      }
      RunLoop.main.run(until: Date().addingTimeInterval(0.05))
      Self.didWarmUpKeyWindow = true
    }
    vc.overrideUserInterfaceStyle = style
    vc.view.tintColor = TKMStyle.Color.accent
    vc.view.tintAdjustmentMode = .normal
    #if targetEnvironment(macCatalyst)
      // Disable macOS behind-window sidebar translucency during snapshots so windows/wallpaper
      // behind the test host cannot bleed into the sidebar and differ from headless CI's black
      // framebuffer (especially visible in dark mode).
      if let splitVC = vc as? UISplitViewController {
        splitVC.loadViewIfNeeded()
        splitVC.primaryBackgroundStyle = .none
        splitVC.viewController(for: .primary)?.view.backgroundColor = TKMStyle.Color.background
      }
      if #available(iOS 17.0, *) {
        vc.traitOverrides.activeAppearance = .active
        if useKeyWindow {
          for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
              window.traitOverrides.activeAppearance = .active
            }
          }
        }
      }
    #endif
    hideScrollIndicators(in: vc.view)
  }

  // Renders `vc` with `style` and the current platform's `ViewImageConfig`, comparing against
  // (or recording) the checked-in golden PNG. On `iPhoneDuo`, also captures the unfolded inner
  // display (`iPhoneDuo_inner_<named>`). `UISplitViewController` is rendered in the host app's key
  // window (`drawHierarchyInKeyWindow: true`) so `UIVisualEffectView`, vibrancy, Liquid Glass
  // sidebars, and split-view columns composite accurately instead of falling back to
  // `CALayer.render(in:)`. Call this at the end of every snapshot test.
  func verifySnapshot(of vc: UIViewController,
                      named: String,
                      style: UIUserInterfaceStyle = .light,
                      config: ViewImageConfig? = nil,
                      file: StaticString = #filePath,
                      testName: String = #function,
                      line: UInt = #line) {
    let resolvedConfig = config ?? defaultViewImageConfig(style: style)
    let useKeyWindow = vc is UISplitViewController
    prepareForSnapshot(vc, style: style, useKeyWindow: useKeyWindow)

    // `drawHierarchyInKeyWindow` composites translucent Liquid Glass / vibrancy sidebars through
    // Metal / AppKit, which has slight (1-3%) software-Metal blur variance between local GPUs and
    // headless CI runners. Keep stricter tolerances for all non-split-view snapshots.
    let precision: Float = useKeyWindow ? 0.96 : 0.99
    let perceptualPrecision: Float = useKeyWindow ? 0.94 : 0.98

    func assertSingle(config snapConfig: ViewImageConfig, suffix: String) {
      // Pass `traits: snapConfig.traits` explicitly so `swift-snapshot-testing` uses the
      // configured `displayScale` (1x on Mac Catalyst) instead of falling back to the host
      // display's backing scale.
      assertSnapshot(of: vc,
                     as: .image(on: snapConfig,
                                drawHierarchyInKeyWindow: useKeyWindow,
                                precision: precision,
                                perceptualPrecision: perceptualPrecision,
                                traits: snapConfig.traits),
                     named: "\(platformTag)_\(suffix)",
                     record: isRecording,
                     file: file,
                     testName: testName,
                     line: line)
    }

    assertSingle(config: resolvedConfig, suffix: named)

    if config == nil, platformTag == "iPhoneDuo" {
      assertSingle(config: duoInnerViewImageConfig(style: style), suffix: "inner_\(named)")
    }
  }

  // Wraps `vc` in the app's `NavigationController` with the accent tint applied. Use this for any
  // screen that is normally pushed onto a navigation stack.
  func wrapInNavigationController(_ vc: UIViewController) -> UINavigationController {
    let nav = NavigationController(rootViewController: vc)
    nav.view.tintColor = TKMStyle.Color.accent
    return nav
  }

  // Returns three fixture `ReviewItem`s (vocab, kanji, radical) backed by
  // `FakeLocalCachingClient`'s
  // built-in subjects. Use for review and lesson session snapshot tests.
  func makeFixtureReviewItems() -> [ReviewItem] {
    let subjectIds: [(Int64, TKMSubject.TypeEnum)] = [
      (3864, .vocabulary),
      (743, .kanji),
      (355, .radical),
    ]
    return subjectIds.map { id, type in
      var assignment = TKMAssignment()
      assignment.subjectID = id
      assignment.subjectType = type
      assignment.srsStageNumber = 0
      return ReviewItem(assignment: assignment)
    }
  }
}
