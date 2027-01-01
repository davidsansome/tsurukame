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
import WaniKaniAPI

typealias SettingEnum = CaseIterable & Codable & CustomStringConvertible & RawRepresentable

@objc enum ReviewOrder: UInt, SettingEnum {
  case random = 1
  case ascendingSRSStage = 2
  case descendingSRSStage = 7
  case alternatingSRSStage = 9
  case currentLevelFirst = 3
  case lowestLevelFirst = 4
  case newestAvailableFirst = 5
  case oldestAvailableFirst = 6
  case longestRelativeWait = 8

  var description: String {
    switch self {
    case .random: return "Random"
    case .ascendingSRSStage: return "Ascending SRS stage"
    case .descendingSRSStage: return "Descending SRS stage"
    case .currentLevelFirst: return "Current level first"
    case .lowestLevelFirst: return "Lowest level first"
    case .newestAvailableFirst: return "Newest available first"
    case .oldestAvailableFirst: return "Oldest available first"
    case .longestRelativeWait: return "Longest relative wait"
    case .alternatingSRSStage: return "Alternating SRS stage"
    }
  }
}

@objc enum InterfaceStyle: UInt, SettingEnum {
  case system = 1
  case light = 2
  case dark = 3

  var description: String {
    switch self {
    case .system: return "System"
    case .light: return "Light"
    case .dark: return "Dark"
    }
  }
}

@objc enum AnkiModeTaskType: UInt, SettingEnum {
  case both = 1
  case readingOnly = 2
  case meaningOnly = 3

  var description: String {
    switch self {
    case .both: return "Both"
    case .readingOnly: return "Reading only"
    case .meaningOnly: return "Meaning only"
    }
  }
}

@objc enum SRSLevelIndicatorStyle: UInt, SettingEnum {
  case none = 1
  case bubble = 2
  case dots = 3

  var description: String {
    switch self {
    case .none: return "None"
    case .bubble: return "Bubble"
    case .dots: return "Dots"
    }
  }
}

@objc enum SRSColorPalette: UInt, SettingEnum {
  case waniKani = 1
  case progression = 2
  case colorblindSafe = 3
  case ocean = 4
  case monochrome = 5

  var description: String {
    switch self {
    case .waniKani: return "WaniKani"
    case .progression: return "Progression"
    case .colorblindSafe: return "Colorblind-Safe"
    case .ocean: return "Ocean"
    case .monochrome: return "Monochrome"
    }
  }
}

extension Notification.Name {
  static let srsColorPaletteChanged = Notification.Name("srsColorPaletteChanged")
}

private func setArchiveData<T: Codable>(_ object: T, key: String) {
  var data: Data!
  if #available(iOS 11.0, *) {
    data = try! NSKeyedArchiver.archivedData(withRootObject: object, requiringSecureCoding: true)
  } else {
    data = NSKeyedArchiver.archivedData(withRootObject: object)
  }

  UserDefaults.standard.setValue(data, forKey: key)
}

private func getArchiveData<T: Codable>(_ defaultValue: T, key: String) -> T {
  // Encode anything not encoded
  if let notEncodedObject = UserDefaults.standard.object(forKey: key) as? T {
    setArchiveData(notEncodedObject, key: key)
  }
  // Decode value if obtainable and return it
  guard let data = UserDefaults.standard.object(forKey: key) as? Data else {
    setArchiveData(defaultValue, key: key)
    return defaultValue
  }
  return (try? NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(data) as? T) ?? defaultValue
}

// Saves a value set by the app's code (as opposed to one received from iCloud), and reports it to
// Settings.onChange if it's different to the old one.
private func changeArchiveData<T: Codable & Equatable>(_ newValue: T, defaultValue: T,
                                                       key: String) {
  let oldValue = getArchiveData(defaultValue, key: key)
  setArchiveData(newValue, key: key)
  guard newValue != oldValue else { return }
  // The avatar is saved on a background thread.
  if Thread.isMainThread {
    Settings.onChange?(key)
  } else {
    DispatchQueue.main.async { Settings.onChange?(key) }
  }
}

// A setting whose value can be copied to and from the user's other devices.
protocol SyncableSetting {
  var key: String { get }
  // The setting's current value, as a property list type that can be stored in iCloud.
  var cloudValue: NSObject { get }
  // Saves a value from iCloud without reporting it to Settings.onChange. Does nothing if it can't
  // be used by this version of the app, for example because it's an enum value that was added in a
  // newer version. Returns true if the setting changed.
  func apply(cloudValue: Any) -> Bool
}

protocol SettingProtocol {
  associatedtype ValueType

  var defaultValue: ValueType { get }
  var wrappedValue: ValueType { get set }
}

@propertyWrapper struct Setting<T: Codable & Equatable>: SettingProtocol {
  let defaultValue: T
  let key: String

  init(_ defaultValue: T, _ key: String) {
    self.defaultValue = defaultValue
    self.key = key
  }

  var wrappedValue: T {
    get { getArchiveData(defaultValue, key: key) }
    set(newValue) { changeArchiveData(newValue, defaultValue: defaultValue, key: key) }
  }

  var projectedValue: Setting<T> { self }
}

extension Setting: SyncableSetting {
  var cloudValue: NSObject { wrappedValue as! NSObject }

  func apply(cloudValue: Any) -> Bool {
    guard let value = cloudValue as? T, value != wrappedValue else { return false }
    setArchiveData(value, key: key)
    return true
  }
}

@propertyWrapper struct EnumSetting<T: RawRepresentable>: SettingProtocol
  where T.RawValue: Codable & Equatable {
  typealias ValueType = T

  let defaultValue: T
  let key: String

  init(_ defaultValue: T, _ key: String) {
    self.defaultValue = defaultValue
    self.key = key
  }

  var wrappedValue: T {
    get { T(rawValue: getArchiveData(defaultValue.rawValue, key: key))! }
    set(newValue) {
      changeArchiveData(newValue.rawValue, defaultValue: defaultValue.rawValue, key: key)
    }
  }

  var projectedValue: EnumSetting<T> { self }
}

extension EnumSetting: SyncableSetting {
  var cloudValue: NSObject { wrappedValue.rawValue as! NSObject }

  func apply(cloudValue: Any) -> Bool {
    guard let value = cloudValue as? T.RawValue, T(rawValue: value) != nil,
          value != wrappedValue.rawValue else { return false }
    setArchiveData(value, key: key)
    return true
  }
}

@propertyWrapper struct EnumArraySetting<A: Sequence, T: RawRepresentable> where A.Element == T,
  T.RawValue: Codable & Hashable {
  private let defaultValue: [T.RawValue]
  let key: String

  init(_ defaultValues: A, _ key: String) {
    defaultValue = EnumArraySetting<A, T>.toRawArray(defaultValues)
    self.key = key
  }

  private static func toRawArray(_ values: A) -> [T.RawValue] {
    var ret = [T.RawValue]()
    for value in values {
      ret.append(value.rawValue)
    }
    return ret
  }

  private static func fromRawArray(_ values: [T.RawValue]) -> A {
    var ret = [T]()
    for value in values {
      ret.append(T(rawValue: value)!)
    }
    return ret as! A
  }

  var wrappedValue: A {
    get { EnumArraySetting<A, T>.fromRawArray(getArchiveData(defaultValue, key: key)) }
    set(newValue) {
      changeArchiveData(EnumArraySetting<A, T>.toRawArray(newValue), defaultValue: defaultValue,
                        key: key)
    }
  }

  var projectedValue: EnumArraySetting<A, T> { self }
}

extension EnumArraySetting: SyncableSetting {
  var cloudValue: NSObject { getArchiveData(defaultValue, key: key) as NSArray }

  func apply(cloudValue: Any) -> Bool {
    // The user can only reorder the values, so it must contain the same ones as the default.
    guard let values = cloudValue as? [T.RawValue], values.count == defaultValue.count,
          Set(values) == Set(defaultValue),
          values != getArchiveData(defaultValue, key: key) else { return false }
    setArchiveData(values, key: key)
    return true
  }
}

@objcMembers class Settings: NSObject {
  @Setting("", #keyPath(userCookie)) static var userCookie: String
  @Setting("", #keyPath(userEmailAddress)) static var userEmailAddress: String
  @Setting("", #keyPath(userApiToken)) static var userApiToken: String
  @Setting(WaniKaniAPIClient.defaultBaseUrl,
           #keyPath(apiBaseUrl)) static var apiBaseUrl: String

  @EnumSetting(InterfaceStyle.system,
               #keyPath(interfaceStyle)) static var interfaceStyle: InterfaceStyle
  @EnumSetting(SRSColorPalette.waniKani,
               #keyPath(srsColorPalette)) static var srsColorPalette: SRSColorPalette

  @Setting(false, #keyPath(notificationsAllReviews)) static var notificationsAllReviews: Bool
  @Setting(true, #keyPath(notificationsBadging)) static var notificationsBadging: Bool
  @Setting(false, #keyPath(notificationSounds)) static var notificationSounds: Bool

  @Setting(false, #keyPath(prioritizeCurrentLevel)) static var prioritizeCurrentLevel: Bool
  @EnumArraySetting([
    .radical,
    .kanji,
    .vocabulary,
  ], "lessonOrder") static var lessonOrder: [TKMSubject.TypeEnum]
  @Setting(5, #keyPath(lessonBatchSize)) static var lessonBatchSize: Int
  @Setting(true, #keyPath(showStatsSection)) static var showStatsSection: Bool
  @Setting(false, #keyPath(showArtwork)) static var showArtwork: Bool
  @Setting(false, #keyPath(showRadicalMnemonic)) static var showRadicalMnemonic: Bool

  @EnumSetting(ReviewOrder.random, #keyPath(reviewOrder)) static var reviewOrder: ReviewOrder
  @Setting(5, #keyPath(reviewBatchSize)) static var reviewBatchSize: Int
  @Setting(5, #keyPath(incorrectAnswerReturnDelay)) static var incorrectAnswerReturnDelay: Int
  @Setting(15, #keyPath(reviewItemsLimit)) static var reviewItemsLimit: Int
  @Setting(Int.max, #keyPath(apprenticeLessonsLimit)) static var apprenticeLessonsLimit: Int
  @Setting(false, #keyPath(groupMeaningReading)) static var groupMeaningReading: Bool
  @Setting(false, #keyPath(reviewItemsLimitEnabled)) static var reviewItemsLimitEnabled: Bool
  @Setting(true, #keyPath(meaningFirst)) static var meaningFirst: Bool
  @Setting(true, #keyPath(showAnswerImmediately)) static var showAnswerImmediately: Bool
  @Setting(false, #keyPath(showFullAnswer)) static var showFullAnswer: Bool
  @Setting([], #keyPath(selectedFonts)) static var selectedFonts: Set<String>
  @Setting(1.0, #keyPath(fontSize)) static var fontSize: Float
  @Setting(false, #keyPath(exactMatch)) static var exactMatch: Bool
  @Setting(true, #keyPath(enableCheats)) static var enableCheats: Bool
  @Setting(false, #keyPath(skipKanjiReadings)) static var skipKanjiReadings: Bool
  @Setting(true, #keyPath(showOldMnemonic)) static var showOldMnemonic: Bool
  @Setting(true, #keyPath(blurContextSentences)) static var blurContextSentences: Bool
  @Setting(false, #keyPath(useKatakanaForOnyomi)) static var useKatakanaForOnyomi: Bool
  @EnumSetting(SRSLevelIndicatorStyle.none,
               #keyPath(srsLevelIndicatorStyle)) static var srsLevelIndicatorStyle: SRSLevelIndicatorStyle
  @Setting(true,
           #keyPath(showWaniKaniLevelIndicator)) static var showWaniKaniLevelIndicator: Bool
  @Setting(false,
           #keyPath(showMinutesForNextLevelUpReview)) static var showMinutesForNextLevelUpReview: Bool
  @Setting(false, #keyPath(showAllReadings)) static var showAllReadings: Bool
  @Setting(true, #keyPath(showReviewAccuracy)) static var showReviewAccuracy: Bool
  @Setting(false, #keyPath(reviewLiveActivity)) static var reviewLiveActivity: Bool
  @Setting(false, #keyPath(autoSwitchKeyboard)) static var autoSwitchKeyboard: Bool
  @Setting(false, #keyPath(allowSkippingReviews)) static var allowSkippingReviews: Bool
  @Setting(true, #keyPath(minimizeReviewPenalty)) static var minimizeReviewPenalty: Bool
  @Setting(false, #keyPath(ankiMode)) static var ankiMode: Bool
  @EnumSetting(AnkiModeTaskType.both,
               #keyPath(ankiModeTaskType)) static var ankiModeTaskType: AnkiModeTaskType
  @Setting(false,
           #keyPath(ankiModeCombineReadingMeaning)) static var ankiModeCombineReadingMeaning: Bool
  @Setting(true, #keyPath(showPreviousLevelGraph)) static var showPreviousLevelGraph: Bool
  @Setting(false, #keyPath(expandLevelGraphs)) static var expandLevelGraphs: Bool
  @Setting(true, #keyPath(showKanaOnlyVocab)) static var showKanaOnlyVocab: Bool
  @Setting(false,
           #keyPath(showSimilarKanjiAboveLevel)) static var showSimilarKanjiAboveLevel: Bool

  @Setting(1.0, #keyPath(leechThreshold)) static var leechThreshold: Float

  @Setting(false, #keyPath(seenFullAnswerPrompt)) static var seenFullAnswerPrompt: Bool

  @Setting(false, #keyPath(playAudioAutomatically)) static var playAudioAutomatically: Bool
  @Setting(false, #keyPath(interruptBackgroundAudio)) static var interruptBackgroundAudio: Bool
  @Setting(false, #keyPath(offlineAudio)) static var offlineAudio: Bool
  @Setting(false, #keyPath(offlineAudioCellular)) static var offlineAudioCellular: Bool
  @Setting([], #keyPath(offlineAudioVoiceActors)) static var offlineAudioVoiceActors: Set<Int64>

  @Setting("", #keyPath(userAvatar)) static var userAvatar: String

  @Setting(true, #keyPath(animateParticleExplosion)) static var animateParticleExplosion: Bool
  @Setting(true, #keyPath(animateLevelUpPopup)) static var animateLevelUpPopup: Bool
  @Setting(true, #keyPath(animatePlusOne)) static var animatePlusOne: Bool
  @Setting(true, #keyPath(showWavesBackground)) static var showWavesBackground: Bool

  @Setting(true,
           #keyPath(subjectCatalogueViewShowAnswers)) static var subjectCatalogueViewShowAnswers: Bool
  @Setting(true, #keyPath(allowExcludeItems)) static var allowExcludeItems: Bool

  // Called with a setting's key after the app changes its value.
  @nonobjc static var onChange: ((_ key: String) -> Void)?

  // The settings that SettingsSync copies between the user's devices. Anything that depends on the
  // device is left out: login details, notifications (which need permission), offline audio and
  // fonts (which need downloads), font size, keyboard switching and Live Activities. The avatar is
  // synced separately, along with its photo.
  @nonobjc static var synced: [SyncableSetting] {
    [
      $interfaceStyle, $srsColorPalette,
      $prioritizeCurrentLevel, $lessonOrder, $lessonBatchSize, $showStatsSection, $showArtwork,
      $showRadicalMnemonic,
      $reviewOrder, $reviewBatchSize, $incorrectAnswerReturnDelay, $reviewItemsLimit,
      $apprenticeLessonsLimit, $groupMeaningReading, $reviewItemsLimitEnabled, $meaningFirst,
      $showAnswerImmediately, $showFullAnswer, $exactMatch, $enableCheats, $skipKanjiReadings,
      $showOldMnemonic, $blurContextSentences, $useKatakanaForOnyomi, $srsLevelIndicatorStyle,
      $showWaniKaniLevelIndicator, $showMinutesForNextLevelUpReview, $showAllReadings,
      $showReviewAccuracy, $allowSkippingReviews, $minimizeReviewPenalty, $ankiMode,
      $ankiModeTaskType, $ankiModeCombineReadingMeaning, $showPreviousLevelGraph,
      $expandLevelGraphs, $showKanaOnlyVocab, $showSimilarKanjiAboveLevel, $leechThreshold,
      $playAudioAutomatically, $interruptBackgroundAudio,
      $animateParticleExplosion, $animateLevelUpPopup, $animatePlusOne, $showWavesBackground,
      $subjectCatalogueViewShowAnswers, $allowExcludeItems,
    ]
  }

  // Converts settings stored by older versions of the app to their new form.
  static func migrate() {
    // The SRS level indicator used to be an on/off switch that showed dots.
    let legacyKey = "showSRSLevelIndicator"
    if UserDefaults.standard.object(forKey: legacyKey) != nil {
      if UserDefaults.standard.object(forKey: #keyPath(srsLevelIndicatorStyle)) == nil,
         getArchiveData(false, key: legacyKey) {
        srsLevelIndicatorStyle = .dots
      }
      UserDefaults.standard.removeObject(forKey: legacyKey)
    }

    // Gravatar support and Haneke image caching have been replaced with local avatars.
    let legacyGravatarKey = "gravatarCustomEmail"
    if UserDefaults.standard.object(forKey: legacyGravatarKey) != nil {
      UserDefaults.standard.removeObject(forKey: legacyGravatarKey)
    }
    if let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
      let legacyHanekeCache = cachesDir.appendingPathComponent("com.hpique.haneke",
                                                               isDirectory: true)
      if FileManager.default.fileExists(atPath: legacyHanekeCache.path) {
        DispatchQueue.global(qos: .utility).async {
          try? FileManager.default.removeItem(at: legacyHanekeCache)
        }
      }
    }
  }
}
