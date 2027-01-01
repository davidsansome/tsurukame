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

extension Notification.Name {
  // Posted on the main thread after settings from another device replace this device's.
  static let settingsSynced = Notification.Name("settingsSynced")
}

protocol SettingsCloudStore: AnyObject {
  func object(forKey key: String) -> Any?
  func set(_ value: Any?, forKey key: String)
  @discardableResult func synchronize() -> Bool
}

extension NSUbiquitousKeyValueStore: SettingsCloudStore {}

/** Keeps settings and the avatar the same on all the user's devices, using iCloud.
 *
 *  The first device to run this uploads all its settings, and other devices replace theirs with
 *  those. After that each setting is uploaded when it's changed, and the last change wins.
 *
 *  Only runs while the user is logged in. Must be used on the main thread. */
final class SettingsSync {
  static let settingKeyPrefix = "setting."
  static let avatarKey = "settingsAvatar"
  // Present in iCloud once a device has uploaded all its settings.
  static let uploadedKey = "settingsUploaded"
  // The local list of settings changed before there was anything in iCloud to compare them to.
  static let pendingKeysKey = "settingsSyncPendingKeys"

  // iCloud can't tell us whether it's empty or just hasn't downloaded yet, so wait this long for
  // another device's settings to arrive before uploading our own.
  static let firstUploadDelay: TimeInterval = 20

  private let store: SettingsCloudStore
  private let settings: [SyncableSetting]
  private let avatarStore: UserAvatarStore
  private let notificationCenter: NotificationCenter
  private let canUpload: () -> Bool
  private let isInSession: () -> Bool
  private let schedule: (TimeInterval, @escaping () -> Void) -> Void

  private var observers = [NSObjectProtocol]()
  private var isRunning = false
  private var isCountingDown = false
  private var countdownID = 0
  private var hasDeferredChanges = false

  /** canUpload returns whether the app is in the foreground and online, so that other devices' settings have a
   *  chance to download before this device uploads its own for the first time.
   *
   *  isInSession returns whether the user is doing reviews or lessons. Settings from other devices
   *  aren't applied until they finish. */
  init(store: SettingsCloudStore = NSUbiquitousKeyValueStore.default,
       settings: [SyncableSetting] = Settings.synced,
       avatarStore: UserAvatarStore = .shared,
       notificationCenter: NotificationCenter = .default,
       canUpload: @escaping () -> Bool,
       isInSession: @escaping () -> Bool,
       schedule: @escaping (TimeInterval, @escaping () -> Void) -> Void = { delay, block in
         DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: block)
       }) {
    self.store = store
    self.settings = settings
    self.avatarStore = avatarStore
    self.notificationCenter = notificationCenter
    self.canUpload = canUpload
    self.isInSession = isInSession
    self.schedule = schedule
  }

  func start() {
    guard !isRunning else { return }
    isRunning = true

    Settings.onChange = { [weak self] key in self?.settingChanged(key: key) }
    observers = [
      notificationCenter.addObserver(forName: .userAvatarChanged, object: avatarStore,
                                     queue: .main) { [weak self] _ in
        self?.upload(key: Self.avatarKey)
      },
      notificationCenter
        .addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                     object: store, queue: .main) { [weak self] notification in
          self?.cloudChanged(notification)
        },
    ]
    refresh()
  }

  // Call before logging out, so that resetting the avatar doesn't affect other devices.
  func stop() {
    isRunning = false
    cancelFirstUpload()
    hasDeferredChanges = false
    // The avatar is about to be reset, so there won't be anything to upload after logging back in.
    if pendingKeys.contains(Self.avatarKey) {
      pendingKeys.remove(Self.avatarKey)
    }
    Settings.onChange = nil
    observers.forEach { notificationCenter.removeObserver($0) }
    observers.removeAll()
  }

  // Call when the app comes to the foreground.
  func refresh() {
    guard isRunning else { return }
    store.synchronize()
    // Time spent in the background doesn't count towards the countdown.
    isCountingDown = false
    download()
  }

  // Call when the app goes to the background, where iCloud might not download anything. The
  // countdown starts again in refresh().
  func cancelFirstUpload() {
    isCountingDown = false
    countdownID += 1
  }

  // Call when reviews or lessons might have finished.
  func applyDeferredChanges() {
    if hasDeferredChanges {
      download()
    }
  }

  // MARK: - Uploading

  private var hasCloudSettings: Bool {
    store.object(forKey: Self.uploadedKey) != nil
  }

  private var pendingKeys: Set<String> {
    get { Set(UserDefaults.standard.stringArray(forKey: Self.pendingKeysKey) ?? []) }
    set { UserDefaults.standard.set(Array(newValue), forKey: Self.pendingKeysKey) }
  }

  private func settingChanged(key: String) {
    if settings.contains(where: { $0.key == key }) {
      upload(key: key)
    }
  }

  private func upload(key: String) {
    guard isRunning else { return }
    guard hasCloudSettings else {
      pendingKeys.insert(key)
      return
    }
    copyToCloud(key: key)
    store.synchronize()
  }

  private func copyToCloud(key: String) {
    if key == Self.avatarKey {
      if let value = avatarStore.syncedValue, value != cloudAvatar {
        store.set(value.propertyList, forKey: key)
      }
    } else if let setting = settings.first(where: { $0.key == key }) {
      let cloudKey = Self.settingKeyPrefix + key
      let value = setting.cloudValue
      if !value.isEqual(store.object(forKey: cloudKey)) {
        store.set(value, forKey: cloudKey)
      }
    }
  }

  private func startFirstUploadCountdown() {
    countdownID += 1
    let id = countdownID
    let couldUploadAtStart = canUpload()
    isCountingDown = true
    schedule(Self.firstUploadDelay) { [weak self] in
      // Ignore countdowns that were replaced, or cancelled by logging out.
      guard let self = self, self.isRunning, self.countdownID == id else { return }
      self.isCountingDown = false
      if !self.hasCloudSettings, couldUploadAtStart, self.canUpload() {
        self.uploadEverything()
      } else {
        // iCloud didn't have a chance to download for the whole time, so wait again.
        self.refresh()
      }
    }
  }

  private func uploadEverything() {
    for setting in settings {
      copyToCloud(key: setting.key)
    }
    uploadAvatarIfChosen()
    store.set(true, forKey: Self.uploadedKey)
    pendingKeys = []
    store.synchronize()
  }

  // A device that still has the default avatar doesn't upload it until the user picks one, because
  // that would delete a custom photo from a device that does have one.
  private func uploadAvatarIfChosen() {
    if !avatarStore.selection.isDefault || pendingKeys.contains(Self.avatarKey) {
      copyToCloud(key: Self.avatarKey)
    }
  }

  // MARK: - Downloading

  private func cloudChanged(_ notification: Notification) {
    switch notification.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int {
    case NSUbiquitousKeyValueStoreQuotaViolationChange:
      return
    case NSUbiquitousKeyValueStoreAccountChange:
      // These changes were meant for the old account.
      pendingKeys = []
      // Give the new account's settings the full time to download.
      refresh()
      return
    case NSUbiquitousKeyValueStoreServerChange:
      // Recent mistakes are stored in iCloud too.
      if let keys = notification.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String],
         !keys.contains(where: {
           $0 == Self.uploadedKey || $0 == Self.avatarKey || $0.hasPrefix(Self.settingKeyPrefix)
         }) {
        return
      }
    default:
      break
    }
    download()
  }

  private var cloudAvatar: SyncedAvatar? {
    SyncedAvatar(propertyList: store.object(forKey: Self.avatarKey))
  }

  private func download() {
    guard isRunning else { return }
    guard hasCloudSettings else {
      if !isCountingDown {
        startFirstUploadCountdown()
      }
      return
    }
    guard !isInSession() else {
      hasDeferredChanges = true
      return
    }
    hasDeferredChanges = false

    // Changes the user made on this device while waiting for iCloud are newer than what's there.
    let pending = pendingKeys
    if !pending.isEmpty {
      pending.forEach { copyToCloud(key: $0) }
      pendingKeys = []
      store.synchronize()
    }

    var changed = false
    for setting in settings {
      if let value = store.object(forKey: Self.settingKeyPrefix + setting.key),
         setting.apply(cloudValue: value) {
        changed = true
      }
    }
    if let avatar = cloudAvatar {
      if avatar != avatarStore.syncedValue {
        avatarStore.apply(avatar)
      }
    } else {
      uploadAvatarIfChosen()
      store.synchronize()
    }
    if changed {
      notificationCenter.post(name: .settingsSynced, object: self)
    }
  }
}
