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

import UIKit
import XCTest

final class UserAvatarTest: XCTestCase {
  private var tempDir: URL!
  private var customPhotoURL: URL!
  private var storedKey = ""
  private var notificationCenter: NotificationCenter!
  private var store: UserAvatarStore!

  override func setUpWithError() throws {
    try super.setUpWithError()
    tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("UserAvatarTest-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    customPhotoURL = tempDir.appendingPathComponent("custom-avatar.jpg")
    storedKey = ""
    notificationCenter = NotificationCenter()
    store = UserAvatarStore(customPhotoURL: customPhotoURL,
                            readSelectionKey: { [unowned self] in self.storedKey },
                            writeSelectionKey: { [unowned self] in self.storedKey = $0 },
                            notificationCenter: notificationCenter)
  }

  override func tearDownWithError() throws {
    if let tempDir = tempDir {
      try? FileManager.default.removeItem(at: tempDir)
    }
    try super.tearDownWithError()
  }

  func testBuiltInAvatarCatalog() {
    XCTAssertEqual(BuiltInAvatar.allCases.count, 23)
    XCTAssertEqual(BuiltInAvatar.defaultAvatar, .orizuru)
    XCTAssertEqual(BuiltInAvatar.allCases.first, .orizuru)

    let uniqueDisplayNames = Set(BuiltInAvatar.allCases.map(\.displayName))
    XCTAssertEqual(uniqueDisplayNames.count, BuiltInAvatar.allCases.count)

    let uniqueAssetNames = Set(BuiltInAvatar.allCases.map(\.assetName))
    XCTAssertEqual(uniqueAssetNames.count, BuiltInAvatar.allCases.count)
  }

  func testDefaultsToOrizuruWhenUnsetOrUnknown() {
    XCTAssertEqual(store.selection, .builtIn(.orizuru))
    XCTAssertTrue(store.selection.isDefault)

    storedKey = "nonexistent-avatar-id"
    XCTAssertEqual(store.selection, .builtIn(.orizuru))
  }

  func testSelectBuiltInPersistsAndNotifies() {
    var notifiedCount = 0
    let token = notificationCenter.addObserver(forName: .userAvatarChanged,
                                               object: store,
                                               queue: nil) { _ in
      notifiedCount += 1
    }
    defer { notificationCenter.removeObserver(token) }

    store.selectBuiltIn(.origamiShiba)
    XCTAssertEqual(storedKey, BuiltInAvatar.origamiShiba.rawValue)
    XCTAssertEqual(store.selection, .builtIn(.origamiShiba))
    XCTAssertFalse(store.selection.isDefault)
    XCTAssertEqual(notifiedCount, 1)
  }

  func testSetCustomPhotoSavesSquareImageAndResetRemovesFile() throws {
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 400))
    let rectangularPhoto = renderer.image { ctx in
      UIColor.systemTeal.setFill()
      ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
    }

    try store.setCustomPhoto(rectangularPhoto)
    XCTAssertEqual(storedKey, UserAvatarStore.customPhotoKey)
    XCTAssertEqual(store.selection, .customPhoto)
    XCTAssertFalse(store.selection.isDefault)
    XCTAssertTrue(FileManager.default.fileExists(atPath: customPhotoURL.path))

    // Reload from disk via a fresh store with cold cache and verify square target dimensions.
    let reloadedStore = UserAvatarStore(customPhotoURL: customPhotoURL,
                                        readSelectionKey: { [unowned self] in self.storedKey },
                                        writeSelectionKey: { [unowned self] in
                                          self.storedKey = $0
                                        },
                                        notificationCenter: notificationCenter)
    let reloaded = reloadedStore.currentImage()
    XCTAssertEqual(reloaded.size.width * reloaded.scale, UserAvatarStore.customPhotoPixelSize)
    XCTAssertEqual(reloaded.size.height * reloaded.scale, UserAvatarStore.customPhotoPixelSize)

    // Resetting clears the file and returns to Orizuru.
    store.resetToDefault()
    XCTAssertEqual(store.selection, .builtIn(.orizuru))
    XCTAssertTrue(store.selection.isDefault)
    XCTAssertFalse(FileManager.default.fileExists(atPath: customPhotoURL.path))
  }

  func testMissingCustomPhotoFileFallsBackToDefault() {
    storedKey = UserAvatarStore.customPhotoKey
    XCTAssertEqual(store.selection, .builtIn(.orizuru))
  }

  func testSelectBuiltInRemovesExistingCustomPhotoFile() throws {
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 100))
    let photo = renderer.image { ctx in
      UIColor.systemOrange.setFill()
      ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
    }

    try store.setCustomPhoto(photo)
    XCTAssertTrue(FileManager.default.fileExists(atPath: customPhotoURL.path))

    store.selectBuiltIn(.ramenBowl)
    XCTAssertEqual(store.selection, .builtIn(.ramenBowl))
    XCTAssertFalse(FileManager.default.fileExists(atPath: customPhotoURL.path))
  }

  func testSetCustomPhotoRejectsEmptyImageWithoutChangingSelection() {
    store.selectBuiltIn(.kitsune)
    XCTAssertThrowsError(try store.setCustomPhoto(UIImage()))
    XCTAssertEqual(store.selection, .builtIn(.kitsune))
    XCTAssertFalse(FileManager.default.fileExists(atPath: customPhotoURL.path))
  }

  func testBackgroundSetCustomPhotoPostsNotificationOnMainThread() {
    let expectation = expectation(description: "userAvatarChanged posted on main thread")
    let token = notificationCenter.addObserver(forName: .userAvatarChanged,
                                               object: store,
                                               queue: nil) { _ in
      XCTAssertTrue(Thread.isMainThread)
      expectation.fulfill()
    }
    defer { notificationCenter.removeObserver(token) }

    let renderer = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 80))
    let photo = renderer.image { ctx in
      UIColor.systemIndigo.setFill()
      ctx.fill(CGRect(x: 0, y: 0, width: 80, height: 80))
    }

    DispatchQueue.global(qos: .userInitiated).async {
      do {
        try self.store.setCustomPhoto(photo)
      } catch {
        XCTFail("Unexpected error saving custom photo: \(error)")
      }
    }

    wait(for: [expectation], timeout: 2.0)
    XCTAssertEqual(store.selection, .customPhoto)
  }

  func testStaleCustomPhotoWriteDoesNotOverwriteNewerSelection() throws {
    let versionBeforePick = store.currentSelectionVersion

    // Simulate user picking a built-in icon while a photo from PHPicker is still loading.
    store.selectBuiltIn(.sakura)

    let renderer = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 80))
    let stalePhoto = renderer.image { ctx in
      UIColor.systemPink.setFill()
      ctx.fill(CGRect(x: 0, y: 0, width: 80, height: 80))
    }

    let applied = try store.setCustomPhoto(stalePhoto, expectedVersion: versionBeforePick)
    XCTAssertFalse(applied)
    XCTAssertEqual(store.selection, .builtIn(.sakura))
    XCTAssertFalse(FileManager.default.fileExists(atPath: customPhotoURL.path))
  }
}
