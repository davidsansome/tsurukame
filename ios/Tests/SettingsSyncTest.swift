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

private class FakeCloudStore: SettingsCloudStore {
  var values = [String: Any]()
  var setCount = 0

  func object(forKey key: String) -> Any? { values[key] }

  func set(_ value: Any?, forKey key: String) {
    values[key] = value
    setCount += 1
  }

  func synchronize() -> Bool { true }
}

final class SettingsSyncTest: XCTestCase {
  private var savedDefaults = [String: Any]()
  private var tempDir: URL!
  private var avatarKey = ""
  private var avatarStore: UserAvatarStore!
  private var notificationCenter: NotificationCenter!
  private var cloud: FakeCloudStore!
  private var sync: SettingsSync!
  private var isOnline = true
  private var isInSession = false
  private var scheduled = [() -> Void]()

  private var localKeys: [String] {
    Settings.synced.map(\.key) + [SettingsSync.pendingKeysKey, "fontSize"]
  }

  override func setUpWithError() throws {
    try super.setUpWithError()
    for key in localKeys {
      savedDefaults[key] = UserDefaults.standard.object(forKey: key)
      UserDefaults.standard.removeObject(forKey: key)
    }
    tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("SettingsSyncTest-\(UUID().uuidString)", isDirectory: true)
    notificationCenter = NotificationCenter()
    cloud = FakeCloudStore()
    avatarStore = UserAvatarStore(customPhotoURL: tempDir.appendingPathComponent("avatar.jpg"),
                                  readSelectionKey: { [unowned self] in self.avatarKey },
                                  writeSelectionKey: { [unowned self] in self.avatarKey = $0 },
                                  notificationCenter: notificationCenter)
    sync = SettingsSync(store: cloud, avatarStore: avatarStore,
                        notificationCenter: notificationCenter,
                        canUpload: { [unowned self] in self.isOnline },
                        isInSession: { [unowned self] in self.isInSession },
                        schedule: { [unowned self] _, block in self.scheduled.append(block) })
  }

  override func tearDownWithError() throws {
    sync.stop()
    for key in localKeys {
      UserDefaults.standard.set(savedDefaults[key], forKey: key)
    }
    try? FileManager.default.removeItem(at: tempDir)
    try super.tearDownWithError()
  }

  // MARK: - Helpers

  private func setCloud(_ key: String, _ value: Any) {
    cloud.values[SettingsSync.settingKeyPrefix + key] = value
  }

  private func cloudValue(_ key: String) -> Any? {
    cloud.values[SettingsSync.settingKeyPrefix + key]
  }

  private func markCloudUploaded() {
    cloud.values[SettingsSync.uploadedKey] = true
  }

  private func receiveCloudChange(userInfo: [String: Any]? = nil) {
    notificationCenter.post(name: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                            object: cloud, userInfo: userInfo)
  }

  private func finishWaiting() {
    let blocks = scheduled
    scheduled = []
    blocks.forEach { $0() }
  }

  private func makePhoto() -> UIImage {
    UIGraphicsImageRenderer(size: CGSize(width: 600, height: 400)).image { ctx in
      UIColor.systemTeal.setFill()
      ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
    }
  }

  // MARK: - First upload and download

  func testFirstDeviceUploadsEverythingAfterWaiting() {
    Settings.reviewBatchSize = 8
    sync.start()
    XCTAssertTrue(cloud.values.isEmpty)

    finishWaiting()
    XCTAssertEqual(cloudValue("reviewBatchSize") as? Int, 8)
    for setting in Settings.synced {
      XCTAssertNotNil(cloudValue(setting.key), setting.key)
    }
    XCTAssertNotNil(cloud.values[SettingsSync.uploadedKey])
  }

  func testSecondDeviceDownloads() {
    Settings.reviewBatchSize = 8
    Settings.lessonOrder = [.radical, .kanji, .vocabulary]
    setCloud("reviewBatchSize", 3)
    setCloud("interfaceStyle", InterfaceStyle.dark.rawValue)
    setCloud("lessonOrder", [3, 1, 2])
    markCloudUploaded()
    var notified = 0
    let token = notificationCenter.addObserver(forName: .settingsSynced, object: nil,
                                               queue: nil) { _ in notified += 1 }
    defer { notificationCenter.removeObserver(token) }

    sync.start()
    XCTAssertEqual(Settings.reviewBatchSize, 3)
    XCTAssertEqual(Settings.interfaceStyle, .dark)
    XCTAssertEqual(Settings.lessonOrder.map(\.rawValue), [3, 1, 2])
    XCTAssertEqual(notified, 1)
    XCTAssertEqual(cloud.setCount, 0)

    receiveCloudChange()
    XCTAssertEqual(notified, 1)
  }

  func testSettingsArrivingWhileWaitingAreNotOverwritten() {
    Settings.reviewBatchSize = 8
    sync.start()
    setCloud("reviewBatchSize", 3)
    markCloudUploaded()
    receiveCloudChange()
    XCTAssertEqual(Settings.reviewBatchSize, 3)

    finishWaiting()
    XCTAssertEqual(cloudValue("reviewBatchSize") as? Int, 3)
  }

  func testChangeMadeWhileWaitingWins() {
    sync.start()
    Settings.reviewBatchSize = 8
    setCloud("reviewBatchSize", 3)
    setCloud("lessonBatchSize", 4)
    markCloudUploaded()
    receiveCloudChange()
    XCTAssertEqual(Settings.reviewBatchSize, 8)
    XCTAssertEqual(cloudValue("reviewBatchSize") as? Int, 8)
    XCTAssertEqual(Settings.lessonBatchSize, 4)
  }

  func testDoesNotUploadWhileOffline() {
    isOnline = false
    sync.start()
    finishWaiting()
    XCTAssertTrue(cloud.values.isEmpty)

    // Coming online part way through waiting isn't long enough.
    isOnline = true
    finishWaiting()
    XCTAssertTrue(cloud.values.isEmpty)

    finishWaiting()
    XCTAssertNotNil(cloud.values[SettingsSync.uploadedKey])
  }

  func testReopeningAppOrLoggingInRestartsWait() {
    sync.start()
    let first = scheduled.removeFirst()
    sync.refresh()
    let second = scheduled.removeFirst()
    first()
    XCTAssertTrue(cloud.values.isEmpty)

    sync.cancelFirstUpload()
    second()
    XCTAssertTrue(cloud.values.isEmpty)

    sync.refresh()
    let third = scheduled.removeFirst()
    sync.stop()
    sync.start()
    third()
    XCTAssertTrue(cloud.values.isEmpty)

    finishWaiting()
    XCTAssertNotNil(cloud.values[SettingsSync.uploadedKey])
  }

  func testChangingICloudAccountRestartsWait() {
    sync.start()
    Settings.reviewBatchSize = 8
    let first = scheduled.removeFirst()
    receiveCloudChange(userInfo: [
      NSUbiquitousKeyValueStoreChangeReasonKey: NSUbiquitousKeyValueStoreAccountChange,
    ])
    first()
    XCTAssertTrue(cloud.values.isEmpty)

    // The change was meant for the old account.
    setCloud("reviewBatchSize", 3)
    markCloudUploaded()
    finishWaiting()
    XCTAssertEqual(Settings.reviewBatchSize, 3)
  }

  func testLoggingOutWhileWaitingDoesNotUploadResetAvatar() {
    sync.start()
    avatarStore.selectBuiltIn(.matcha)
    sync.stop()
    avatarStore.resetToDefault()
    cloud.values[SettingsSync.avatarKey] = ["selection": "kitsune"]
    markCloudUploaded()
    sync.start()
    XCTAssertEqual(avatarStore.selection, .builtIn(.kitsune))
  }

  func testIgnoresUnrelatedCloudChanges() {
    markCloudUploaded()
    sync.start()
    setCloud("reviewBatchSize", 3)
    let reasonKey = NSUbiquitousKeyValueStoreChangeReasonKey
    let keysKey = NSUbiquitousKeyValueStoreChangedKeysKey
    receiveCloudChange(userInfo: [reasonKey: NSUbiquitousKeyValueStoreQuotaViolationChange])
    receiveCloudChange(userInfo: [reasonKey: NSUbiquitousKeyValueStoreServerChange,
                                  keysKey: ["tsurukame-mistakes"]])
    XCTAssertEqual(Settings.reviewBatchSize, 5)

    receiveCloudChange(userInfo: [reasonKey: NSUbiquitousKeyValueStoreServerChange,
                                  keysKey: [SettingsSync.settingKeyPrefix + "reviewBatchSize"]])
    XCTAssertEqual(Settings.reviewBatchSize, 3)
  }

  // iCloud only accepts property lists.
  func testUploadsPropertyLists() throws {
    try avatarStore.setCustomPhoto(makePhoto())
    Settings.leechThreshold = 1.1
    sync.start()
    finishWaiting()
    let data = try PropertyListSerialization.data(fromPropertyList: cloud.values,
                                                  format: .binary, options: 0)
    cloud.values = try XCTUnwrap(PropertyListSerialization
      .propertyList(from: data, format: nil) as? [String: Any])

    // Nothing looks different after a round trip.
    let setCount = cloud.setCount
    receiveCloudChange()
    Settings.leechThreshold = 1.2
    XCTAssertEqual(cloud.setCount, setCount + 1)
  }

  func testUnreadablePhotoIsNotUploaded() throws {
    markCloudUploaded()
    sync.start()
    try avatarStore.setCustomPhoto(makePhoto())
    let uploaded = SyncedAvatar(propertyList: cloud.values[SettingsSync.avatarKey])
    try FileManager.default.removeItem(at: tempDir)
    notificationCenter.post(name: .userAvatarChanged, object: avatarStore)
    XCTAssertEqual(SyncedAvatar(propertyList: cloud.values[SettingsSync.avatarKey]), uploaded)

    // The iCloud copy replaces it.
    receiveCloudChange()
    XCTAssertEqual(avatarStore.syncedValue, uploaded)
  }

  // MARK: - Later changes

  func testUploadsOnlyChangedSettings() {
    markCloudUploaded()
    sync.start()
    _ = Settings.reviewBatchSize
    Settings.reviewBatchSize = Settings.reviewBatchSize
    XCTAssertEqual(cloud.setCount, 0)

    Settings.reviewBatchSize = 9
    XCTAssertEqual(cloudValue("reviewBatchSize") as? Int, 9)
    XCTAssertEqual(cloud.setCount, 1)
  }

  func testDoesNotUploadDeviceSettings() {
    markCloudUploaded()
    sync.start()
    Settings.fontSize = 1.5
    XCTAssertEqual(cloud.setCount, 0)

    let keys = Set(Settings.synced.map(\.key))
    XCTAssertEqual(keys.count, Settings.synced.count)
    for key in ["userCookie", "userApiToken", "userEmailAddress", "apiBaseUrl", "offlineAudio",
                "selectedFonts", "notificationsAllReviews", "userAvatar"] {
      XCTAssertFalse(keys.contains(key), key)
    }
  }

  func testIgnoresInvalidValues() {
    setCloud("interfaceStyle", 99)
    setCloud("lessonOrder", [1, 99])
    setCloud("reviewBatchSize", "three")
    setCloud("ankiMode", Data([1, 2, 3]))
    markCloudUploaded()
    sync.start()
    XCTAssertEqual(Settings.interfaceStyle, .system)
    XCTAssertEqual(Settings.lessonOrder, [.radical, .kanji, .vocabulary])
    XCTAssertEqual(Settings.reviewBatchSize, 5)
    XCTAssertFalse(Settings.ankiMode)
  }

  func testWaitsForSessionToFinish() {
    markCloudUploaded()
    sync.start()
    isInSession = true
    setCloud("ankiMode", true)
    receiveCloudChange()
    sync.applyDeferredChanges()
    XCTAssertFalse(Settings.ankiMode)

    isInSession = false
    sync.applyDeferredChanges()
    XCTAssertTrue(Settings.ankiMode)
  }

  // MARK: - Avatar

  func testSyncsCustomPhoto() throws {
    markCloudUploaded()
    sync.start()
    try avatarStore.setCustomPhoto(makePhoto())
    let uploaded = try XCTUnwrap(SyncedAvatar(propertyList: cloud.values[SettingsSync.avatarKey]))
    XCTAssertEqual(uploaded.selectionKey, UserAvatarStore.customPhotoKey)
    XCTAssertNotNil(uploaded.photo)

    // Another change replaces it, then the photo comes back from the other device.
    avatarStore.selectBuiltIn(.matcha)
    XCTAssertEqual(SyncedAvatar(propertyList: cloud.values[SettingsSync.avatarKey]),
                   SyncedAvatar(selectionKey: "matcha", photo: nil))
    cloud.values[SettingsSync.avatarKey] = uploaded.propertyList
    let setCount = cloud.setCount
    receiveCloudChange()
    XCTAssertEqual(avatarStore.selection, .customPhoto)
    XCTAssertEqual(avatarStore.syncedValue, uploaded)
    XCTAssertEqual(cloud.setCount, setCount)
  }

  func testDefaultAvatarDoesNotReplaceAnotherDevicesPhoto() throws {
    sync.start()
    finishWaiting()
    XCTAssertNil(cloud.values[SettingsSync.avatarKey])
    sync.stop()

    try avatarStore.setCustomPhoto(makePhoto())
    sync.start()
    XCTAssertEqual(avatarStore.selection, .customPhoto)
    XCTAssertNotNil(cloud.values[SettingsSync.avatarKey])

    // Choosing the default avatar does sync.
    avatarStore.resetToDefault()
    XCTAssertEqual(SyncedAvatar(propertyList: cloud.values[SettingsSync.avatarKey])?.selectionKey,
                   BuiltInAvatar.defaultAvatar.rawValue)
  }

  func testIgnoresUnknownAvatar() {
    avatarStore.selectBuiltIn(.matcha)
    cloud.values[SettingsSync.avatarKey] = ["selection": "from-the-future"]
    markCloudUploaded()
    sync.start()
    XCTAssertEqual(avatarStore.selection, .builtIn(.matcha))
  }

  func testLogoutDoesNotResetOtherDevicesAvatar() {
    markCloudUploaded()
    sync.start()
    avatarStore.selectBuiltIn(.matcha)
    sync.stop()
    avatarStore.resetToDefault()
    XCTAssertEqual(SyncedAvatar(propertyList: cloud.values[SettingsSync.avatarKey])?.selectionKey,
                   "matcha")

    sync.start()
    XCTAssertEqual(avatarStore.selection, .builtIn(.matcha))
  }
}
