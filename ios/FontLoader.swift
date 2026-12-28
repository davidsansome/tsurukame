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

import CoreText
import Foundation
import Reachability
import UIKit

struct FontDefinition {
  enum Source {
    case bundledOrRemote
    case appleSystemFont
  }

  var fontName: String
  var fileName: String
  var displayName: String
  var sizeBytes: Int64
  var source: Source
  init(_ fontName: String,
       _ fileName: String,
       _ displayName: String,
       _ sizeBytes: Int64,
       source: Source = .bundledOrRemote) {
    self.fontName = fontName
    self.fileName = fileName
    self.displayName = displayName
    self.sizeBytes = sizeBytes
    self.source = source
  }
}

final class SystemFontDownload {
  private let lock = NSLock()
  private var cancelled = false

  var isCancelled: Bool {
    lock.lock()
    defer { lock.unlock() }
    return cancelled
  }

  func cancel() {
    lock.lock()
    cancelled = true
    lock.unlock()
  }
}

enum SystemFontDownloadError: LocalizedError, Equatable {
  case cellularNotSupported
  case offline
  case catalogOrServerFailure(underlyingDescription: String?)
  case fontUnavailableOnDevice
  case activationPending
  case couldNotStart

  var alertTitle: String {
    switch self {
    case .cellularNotSupported:
      return "Wi-Fi Required"
    case .offline:
      return "No Internet Connection"
    case .activationPending:
      return "Font Activation Pending"
    case .catalogOrServerFailure, .fontUnavailableOnDevice, .couldNotStart:
      return "Error downloading font"
    }
  }

  var errorDescription: String? {
    switch self {
    case .cellularNotSupported:
      return "Apple system fonts can only be downloaded over Wi-Fi. " +
        "Connect to Wi-Fi and try again."
    case .offline:
      return "Connect to Wi-Fi to download Apple system fonts and try again."
    case let .catalogOrServerFailure(underlyingDescription):
      let base = "Couldn't download this Apple system font from Apple's servers. " +
        "Check your Wi-Fi connection and try again."
      if let details = underlyingDescription, !details.isEmpty {
        return "\(base)\n\n(\(details))"
      }
      return base
    case .fontUnavailableOnDevice:
      return "This Apple system font isn't currently available to download. " +
        "Check your Wi-Fi connection and try again."
    case .activationPending:
      return "The font finished downloading, but iOS hasn't finished activating it yet. " +
        "Tap it again or restart Tsurukame."
    case .couldNotStart:
      return "Couldn't start the Apple system font download. Please try again."
    }
  }
}

class Font: NSObject {
  static let fontPreviewText = "色は匂へど散りぬるを我が世誰ぞ常ならん有為の奥山今日越えて浅き夢見じ酔ひもせず"
  static let fontDefinitions: [FontDefinition] = [
    FontDefinition("ArmedBanana", "armed-banana.ttf", "Armed Banana", 3_298_116),
    FontDefinition("darts font", "darts-font.woff", "Darts", 1_349_440),
    FontDefinition("Hina Mincho", "hina-mincho.ttf", "Hina Mincho", 6_428_136),
    FontDefinition("Hosofuwafont", "hoso-fuwa.ttf", "Hoso Fuwa", 5_910_760),
    FontDefinition("nagayama_kai", "nagayama-kai.otf", "Nagayama Kai calligraphy", 15_576_732),
    FontDefinition("Noto Serif JP", "noto-serif-jp.ttf", "Noto Serif", 13_512_012),
    FontDefinition("santyoume-font", "san-chou-me.ttf", "San Chou Me", 4_428_896),
    FontDefinition("Sawarabi Mincho", "sawarabi-mincho.ttf", "Sawarabi Mincho", 1_082_324),
    FontDefinition("YuKyo_Yoko-Medium", "YuKyo_Yoko-Medium", "YuKyokasho Yoko", 0,
                   source: .appleSystemFont),
  ]
  static func loadFont(path: String) -> Bool {
    guard let data = FileManager.default.contents(atPath: path) else { return false }
    let provider = CGDataProvider(data: NSData(data: data))!
    let font = CGFont(provider)!
    return CTFontManagerRegisterGraphicsFont(font, nil)
  }

  var definition: FontDefinition
  var fontName: String { definition.fontName }
  var fileName: String { definition.fileName }
  var displayName: String { definition.displayName }
  var sizeBytes: Int64 { definition.sizeBytes }
  var isSystemFont: Bool { definition.source == .appleSystemFont }
  var available: Bool = false

  init(definition: FontDefinition) {
    self.definition = definition
    super.init()
    reload()
  }

  func canRender(_ text: String) -> Bool {
    guard available else { return false }
    let fontRef = CTFontCreateWithName(NSString(string: fontName), 0.0, nil)
    let characters = Array(text.utf16)
    let count = characters.count
    let glyphs = UnsafeMutablePointer<CGGlyph>.allocate(capacity: count)
    defer { glyphs.deallocate() }
    let canRender = CTFontGetGlyphsForCharacters(fontRef, characters, glyphs, count)
    if canRender {
      // Check every glyph has a path.
      for i in 0 ..< count {
        guard CTFontCreatePathForGlyph(fontRef, glyphs[i], nil) != nil else { return false }
      }
    }
    return canRender
  }

  func reload() {
    if available { return }
    if UIFont(name: fontName, size: 12) != nil ||
      !UIFont.fontNames(forFamilyName: fontName).isEmpty {
      available = true
      return
    }

    if isSystemFont {
      return
    }

    // Try to load a built-in font first.
    if let path = Bundle.main.path(forResource: "fonts/\(fileName)", ofType: nil) {
      if Font.loadFont(path: path) {
        available = true
        return
      }
    }

    // Try to load the downloaded font.
    let path = "\(FontLoader.cacheDirectoryPath)/\(fileName)"
    NSLog("Loading font \(path)")
    if Font.loadFont(path: path) {
      available = true
      return
    }
  }

  static func classifySystemFontError(matched: Bool,
                                      underlyingError: Error?,
                                      reachabilityStatus: NetworkStatus)
    -> SystemFontDownloadError {
    if matched {
      return .activationPending
    }
    switch reachabilityStatus {
    case .NotReachable:
      return .offline
    case .ReachableViaWWAN:
      return .cellularNotSupported
    case .ReachableViaWiFi:
      fallthrough
    @unknown default:
      if let underlyingError = underlyingError {
        return .catalogOrServerFailure(underlyingDescription: underlyingError.localizedDescription)
      }
      return .fontUnavailableOnDevice
    }
  }

  @discardableResult
  func downloadSystemFont(reachability: Reachability? = nil,
                          progress: ((_ percent: Int) -> Void)? = nil,
                          completion: @escaping (_ error: SystemFontDownloadError?) -> Void)
    -> SystemFontDownload {
    let handle = SystemFontDownload()
    startSystemFontDownloadAttempt(handle: handle,
                                   reachability: reachability,
                                   remainingRetries: 1,
                                   progress: progress,
                                   completion: completion)
    return handle
  }

  private func startSystemFontDownloadAttempt(handle: SystemFontDownload,
                                              reachability: Reachability?,
                                              remainingRetries: Int,
                                              progress: ((_ percent: Int) -> Void)?,
                                              completion: @escaping (_ error: SystemFontDownloadError?)
                                                -> Void) {
    let attributes = [kCTFontNameAttribute: fontName] as CFDictionary
    let descriptor = CTFontDescriptorCreateWithAttributes(attributes)
    let descriptors = [descriptor] as CFArray

    var didMatch = false
    var lastError: Error?

    let started = CTFontDescriptorMatchFontDescriptorsWithProgressHandler(descriptors,
                                                                          nil) { [
      weak self
    ] state, progressParameter in
      if handle.isCancelled {
        return false
      }

      let params = progressParameter as NSDictionary
      switch state {
      case .didBegin, .willBeginQuerying, .stalled, .willBeginDownloading, .didFinishDownloading:
        break
      case .downloading:
        if let percent = params[kCTFontDescriptorMatchingPercentage as String] as? Double {
          let clamped = min(100, max(0, Int(percent.rounded())))
          DispatchQueue.main.async {
            guard !handle.isCancelled else { return }
            progress?(clamped)
          }
        }
      case .didMatch:
        didMatch = true
        if let matchedDescriptors =
          params[kCTFontDescriptorMatchingResult as String] as? [CTFontDescriptor] {
          for matchedDescriptor in matchedDescriptors {
            _ = CTFontCreateWithFontDescriptor(matchedDescriptor, 12.0, nil)
          }
        }
      case .didFailWithError:
        if let error = params[kCTFontDescriptorMatchingError as String] as? Error {
          lastError = error
        } else {
          lastError = NSError(domain: "Tsurukame.SystemFontDownload",
                              code: -1,
                              userInfo: [
                                NSLocalizedDescriptionKey: "Failed to download system font.",
                              ])
        }
      case .didFinish:
        let matched = didMatch
        let capturedError = lastError
        DispatchQueue.main.async {
          guard !handle.isCancelled, let self = self else { return }
          self.reload()
          if self.available {
            completion(nil)
            return
          }

          if matched {
            // On physical devices, UIKit's font cache can lag slightly behind CoreText's
            // completion callback on the very first download of an Apple system font.
            self.waitForSystemFontActivation(handle: handle,
                                             remainingPolls: 3,
                                             underlyingError: capturedError,
                                             reachability: reachability,
                                             completion: completion)
            return
          }

          let status = (reachability ?? Reachability.forInternetConnection())
            .currentReachabilityStatus()
          if status == .ReachableViaWiFi, remainingRetries > 0 {
            // MobileAsset queries run with zero daemon retries, so a first-time catalog fetch
            // (MAQueryCatalogNotDownloaded) or transient CDN hiccup can fail on the first attempt.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
              guard !handle.isCancelled, let self = self else { return }
              self.startSystemFontDownloadAttempt(handle: handle,
                                                  reachability: reachability,
                                                  remainingRetries: remainingRetries - 1,
                                                  progress: progress,
                                                  completion: completion)
            }
            return
          }

          completion(Font.classifySystemFontError(matched: false,
                                                  underlyingError: capturedError,
                                                  reachabilityStatus: status))
        }
      @unknown default:
        break
      }

      return !handle.isCancelled
    }

    if !started {
      DispatchQueue.main.async {
        guard !handle.isCancelled else { return }
        completion(.couldNotStart)
      }
    }
  }

  private func waitForSystemFontActivation(handle: SystemFontDownload,
                                           remainingPolls: Int,
                                           underlyingError: Error?,
                                           reachability: Reachability?,
                                           completion: @escaping (_ error: SystemFontDownloadError?)
                                             -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
      guard !handle.isCancelled, let self = self else { return }
      self.reload()
      if self.available {
        completion(nil)
      } else if remainingPolls > 1 {
        self.waitForSystemFontActivation(handle: handle,
                                         remainingPolls: remainingPolls - 1,
                                         underlyingError: underlyingError,
                                         reachability: reachability,
                                         completion: completion)
      } else {
        let status = (reachability ?? Reachability.forInternetConnection())
          .currentReachabilityStatus()
        completion(Font.classifySystemFontError(matched: true,
                                                underlyingError: underlyingError,
                                                reachabilityStatus: status))
      }
    }
  }

  func didDelete() {
    if isSystemFont {
      available = UIFont(name: fontName, size: 12) != nil
    } else {
      available = false
    }
  }

  func loadScreenshot() -> UIImage! { UIImage(named: fontName) }
}

class FontLoader: NSObject {
  static var cacheDirectoryPath: String {
    "\(NSSearchPathForDirectoriesInDomains(.documentDirectory, .userDomainMask, true)[0])/fonts"
  }

  let allFonts: [Font]

  override init() {
    var allFonts: [Font] = []
    for definition in Font.fontDefinitions {
      allFonts.append(Font(definition: definition))
    }
    self.allFonts = allFonts
    super.init()

    let selectedFonts = Settings.selectedFonts
    for font in allFonts where font.isSystemFont && !font.available &&
      selectedFonts.contains(font.fileName) {
      font.downloadSystemFont { _ in }
    }
  }

  func font(fileName: String) -> Font? {
    for font in allFonts {
      if font.fileName == fileName { return font }
    }
    return nil
  }
}
