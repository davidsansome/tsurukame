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

extension Notification.Name {
  static let userAvatarChanged = Notification.Name("userAvatarChanged")
}

enum BuiltInAvatar: String, CaseIterable {
  case orizuru
  case tancho
  case kame
  case minogame
  case origamiTurtle = "origami-turtle"
  case origamiShiba = "origami-shiba"
  case manekiNeko = "maneki-neko"
  case kitsune
  case tanuki
  case nishikigoi
  case mountFuji = "mount-fuji"
  case toriiGate = "torii-gate"
  case sakura
  case daruma
  case greatWave = "great-wave"
  case matcha
  case onigiri
  case chochin
  case bonsaiPine = "bonsai-pine"
  case nigiriSushi = "nigiri-sushi"
  case ramenBowl = "ramen-bowl"
  case waniEatsKame = "wani-eats-kame"
  case kameEatsWani = "kame-eats-wani"

  static let defaultAvatar: BuiltInAvatar = .orizuru

  var displayName: String {
    switch self {
    case .orizuru:
      return "Orizuru"
    case .tancho:
      return "Tanchō"
    case .kame:
      return "Kame"
    case .minogame:
      return "Minogame"
    case .origamiTurtle:
      return "Origami Turtle"
    case .origamiShiba:
      return "Origami Shiba"
    case .manekiNeko:
      return "Maneki-neko"
    case .kitsune:
      return "Kitsune"
    case .tanuki:
      return "Tanuki"
    case .nishikigoi:
      return "Nishikigoi"
    case .mountFuji:
      return "Mount Fuji"
    case .toriiGate:
      return "Torii Gate"
    case .sakura:
      return "Sakura"
    case .daruma:
      return "Daruma"
    case .greatWave:
      return "Great Wave"
    case .matcha:
      return "Matcha"
    case .onigiri:
      return "Onigiri"
    case .chochin:
      return "Chōchin"
    case .bonsaiPine:
      return "Bonsai Pine"
    case .nigiriSushi:
      return "Nigiri Sushi"
    case .ramenBowl:
      return "Ramen Bowl"
    case .waniEatsKame:
      return "Wani Eats Kame"
    case .kameEatsWani:
      return "Kame Eats Wani"
    }
  }

  var assetName: String {
    "avatar_\(rawValue)"
  }

  var image: UIImage {
    if let image = UIImage(named: assetName,
                           in: Bundle(for: UserAvatarStore.self),
                           compatibleWith: nil) {
      return image
    }
    assertionFailure("Missing bundled avatar asset: \(assetName)")
    if self != .defaultAvatar {
      return Self.defaultAvatar.image
    }
    return UIImage()
  }
}

enum UserAvatarSelection: Equatable {
  case builtIn(BuiltInAvatar)
  case customPhoto

  var displayName: String {
    switch self {
    case let .builtIn(avatar):
      return avatar.displayName
    case .customPhoto:
      return "Custom Photo"
    }
  }

  var isDefault: Bool {
    self == .builtIn(.defaultAvatar)
  }
}

// The avatar as it's stored in iCloud. The selection and photo are kept in one value so that they
// can't arrive on another device separately.
struct SyncedAvatar: Equatable {
  let selectionKey: String
  let photo: Data?

  init(selectionKey: String, photo: Data?) {
    self.selectionKey = selectionKey
    self.photo = photo
  }

  init?(propertyList: Any?) {
    guard let dict = propertyList as? [String: Any],
          let selectionKey = dict["selection"] as? String else {
      return nil
    }
    self.init(selectionKey: selectionKey, photo: dict["photo"] as? Data)
  }

  var propertyList: [String: Any] {
    var ret: [String: Any] = ["selection": selectionKey]
    ret["photo"] = photo
    return ret
  }
}

enum UserAvatarError: Error {
  case failedToEncodeImage
}

final class UserAvatarStore {
  static let shared = UserAvatarStore()
  static let customPhotoKey = "custom"
  static let customPhotoPixelSize: CGFloat = 320

  private let lock = NSLock()
  private let customPhotoURL: URL
  private let readSelectionKey: () -> String
  private let writeSelectionKey: (String) -> Void
  private let notificationCenter: NotificationCenter
  private var cachedCustomPhoto: UIImage?
  private var selectionVersion: UInt64 = 0

  init(customPhotoURL: URL? = nil,
       readSelectionKey: @escaping () -> String = { Settings.userAvatar },
       writeSelectionKey: @escaping (String) -> Void = { Settings.userAvatar = $0 },
       notificationCenter: NotificationCenter = .default) {
    self.customPhotoURL = customPhotoURL ?? Self.defaultCustomPhotoURL()
    self.readSelectionKey = readSelectionKey
    self.writeSelectionKey = writeSelectionKey
    self.notificationCenter = notificationCenter
  }

  static func defaultCustomPhotoURL() -> URL {
    let baseDir = FileManager.default.urls(for: .applicationSupportDirectory,
                                           in: .userDomainMask).first ??
      FileManager.default.temporaryDirectory
    return baseDir.appendingPathComponent("custom-avatar.jpg", isDirectory: false)
  }

  var selection: UserAvatarSelection {
    lock.withLock {
      unlockedSelection()
    }
  }

  var currentSelectionVersion: UInt64 {
    lock.withLock {
      selectionVersion
    }
  }

  func currentImage() -> UIImage {
    let snapshot: (selection: UserAvatarSelection, cached: UIImage?) = lock.withLock {
      (unlockedSelection(), cachedCustomPhoto)
    }
    switch snapshot.selection {
    case let .builtIn(avatar):
      return avatar.image
    case .customPhoto:
      if let cached = snapshot.cached {
        return cached
      }
      guard let data = try? Data(contentsOf: customPhotoURL),
            let image = UIImage(data: data) else {
        return BuiltInAvatar.defaultAvatar.image
      }
      lock.withLock {
        if unlockedSelection() == .customPhoto {
          cachedCustomPhoto = image
        }
      }
      return image
    }
  }

  // Selecting a built-in avatar intentionally deletes any previously stored custom photo so
  // unused personal images are not left behind on disk.
  func selectBuiltIn(_ avatar: BuiltInAvatar) {
    lock.withLock {
      selectionVersion &+= 1
      writeSelectionKey(avatar.rawValue)
      cachedCustomPhoto = nil
      removeCustomPhotoFileIfPresent()
    }
    postChangedNotification()
  }

  @discardableResult
  func setCustomPhoto(_ image: UIImage, expectedVersion: UInt64? = nil) throws -> Bool {
    guard image.size.width > 0, image.size.height > 0 else {
      throw UserAvatarError.failedToEncodeImage
    }
    let prepared = Self.prepareCustomPhoto(image)
    guard let data = prepared.jpegData(compressionQuality: 0.9) else {
      throw UserAvatarError.failedToEncodeImage
    }
    let applied = try lock.withLock { () -> Bool in
      if let expectedVersion = expectedVersion, selectionVersion != expectedVersion {
        return false
      }
      try unlockedSaveCustomPhoto(prepared, data: data)
      return true
    }
    if applied {
      postChangedNotification()
    }
    return applied
  }

  func resetToDefault() {
    selectBuiltIn(.defaultAvatar)
  }

  // MARK: - Syncing

  // Nil if the custom photo can't be read.
  var syncedValue: SyncedAvatar? {
    lock.withLock {
      switch unlockedSelection() {
      case let .builtIn(avatar):
        return SyncedAvatar(selectionKey: avatar.rawValue, photo: nil)
      case .customPhoto:
        guard let photo = try? Data(contentsOf: customPhotoURL) else { return nil }
        return SyncedAvatar(selectionKey: Self.customPhotoKey, photo: photo)
      }
    }
  }

  // Ignores avatars that this version of the app doesn't have.
  func apply(_ synced: SyncedAvatar) {
    if let builtIn = BuiltInAvatar(rawValue: synced.selectionKey) {
      selectBuiltIn(builtIn)
    } else if synced.selectionKey == Self.customPhotoKey, let data = synced.photo,
              let image = UIImage(data: data) {
      do {
        // Save the original data rather than encoding it again, so it still matches iCloud's copy.
        try lock.withLock { try unlockedSaveCustomPhoto(image, data: data) }
        postChangedNotification()
      } catch {
        NSLog("Unable to save synced avatar: \(error)")
      }
    }
  }

  private func unlockedSaveCustomPhoto(_ image: UIImage, data: Data) throws {
    let parentDir = customPhotoURL.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
    try data.write(to: customPhotoURL,
                   options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    selectionVersion &+= 1
    cachedCustomPhoto = image
    writeSelectionKey(Self.customPhotoKey)
  }

  private func unlockedSelection() -> UserAvatarSelection {
    let key = readSelectionKey()
    if key == Self.customPhotoKey {
      if cachedCustomPhoto != nil || FileManager.default.fileExists(atPath: customPhotoURL.path) {
        return .customPhoto
      }
      return .builtIn(.defaultAvatar)
    }
    if let builtIn = BuiltInAvatar(rawValue: key) {
      return .builtIn(builtIn)
    }
    return .builtIn(.defaultAvatar)
  }

  // Center-crops and scales an arbitrary photo to a square 1x bitmap while normalizing orientation.
  static func prepareCustomPhoto(_ image: UIImage,
                                 targetSize: CGFloat = customPhotoPixelSize) -> UIImage {
    let canvasSize = CGSize(width: targetSize, height: targetSize)
    if image.imageOrientation == .up, image.scale == 1.0, image.size == canvasSize {
      return image
    }
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1.0
    format.opaque = true
    let renderer = UIGraphicsImageRenderer(size: canvasSize, format: format)
    return renderer.image { _ in
      let sourceSize = image.size
      guard sourceSize.width > 0, sourceSize.height > 0 else { return }
      let scale = max(targetSize / sourceSize.width, targetSize / sourceSize.height)
      let drawSize = CGSize(width: sourceSize.width * scale, height: sourceSize.height * scale)
      let drawOrigin = CGPoint(x: (targetSize - drawSize.width) / 2,
                               y: (targetSize - drawSize.height) / 2)
      image.draw(in: CGRect(origin: drawOrigin, size: drawSize))
    }
  }

  private func removeCustomPhotoFileIfPresent() {
    if FileManager.default.fileExists(atPath: customPhotoURL.path) {
      try? FileManager.default.removeItem(at: customPhotoURL)
    }
  }

  private func postChangedNotification() {
    let center = notificationCenter
    if Thread.isMainThread {
      center.post(name: .userAvatarChanged, object: self)
    } else {
      DispatchQueue.main.async {
        center.post(name: .userAvatarChanged, object: self)
      }
    }
  }
}
