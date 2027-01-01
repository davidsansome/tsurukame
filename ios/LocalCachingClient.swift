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

import FMDB
import Foundation
import PromiseKit
import Reachability
import WaniKaniAPI

extension Notification.Name {
  static let lccUnauthorized = Notification.Name(rawValue: "lccUnauthorized")
  static let lccHibernating = Notification.Name(rawValue: "lccHibernating")
  static let lccAvailableItemsChanged = Notification.Name("lccAvailableItemsChanged")
  static let lccPendingItemsChanged = Notification.Name("lccPendingItemsChanged")
  static let lccUserInfoChanged = Notification.Name("lccUserInfoChanged")
  static let lccSRSCategoryCountsChanged = Notification.Name("lccSRSCategoryCountsChanged")
  static let lccRecentMistakesCountChanged = Notification.Name("lccRecentMistakesCountChanged")
  static let lccSubjectsChanged = Notification.Name("lccSubjectsChanged")
}

struct ReviewComposition {
  var availableReviews = 0,
      countByType: [TKMSubject.TypeEnum: Int] = [.radical: 0, .kanji: 0, .vocabulary: 0],
      countByCategory: [SRSStageCategory: Int] = [.apprentice: 0, .guru: 0, .master: 0,
                                                  .enlightened: 0]

  static func + (left: ReviewComposition, right: ReviewComposition) -> ReviewComposition {
    ReviewComposition(availableReviews: left.availableReviews + right.availableReviews,
                      countByType: left.countByType.merging(right.countByType, uniquingKeysWith: +),
                      countByCategory: left.countByCategory.merging(right.countByCategory,
                                                                    uniquingKeysWith: +))
  }
}

// Tracks the live state of each high-level phase during a full refresh so the UI can present
// accurate stage feedback alongside the overall `Progress` bar.
final class SyncStageTracker {
  enum Stage: Int, CaseIterable {
    case pendingProgress
    case subjects
    case assignmentsAndStats
  }

  enum State: Equatable {
    case pending
    case inProgress
    case completed
  }

  private let lock = NSLock()
  private var states: [Stage: State] = [
    .pendingProgress: .pending,
    .subjects: .pending,
    .assignmentsAndStats: .pending,
  ]
  private var onChange: (([Stage: State]) -> Void)?

  func setState(_ state: State, for stage: Stage) {
    lock.lock()
    states[stage] = state
    let hasObserver = onChange != nil
    lock.unlock()

    guard hasObserver else { return }
    DispatchQueue.main.async { [weak self] in
      self?.deliverLatest()
    }
  }

  func observe(_ handler: @escaping ([Stage: State]) -> Void) {
    lock.lock()
    onChange = handler
    lock.unlock()

    if Thread.isMainThread {
      deliverLatest()
    } else {
      DispatchQueue.main.async { [weak self] in
        self?.deliverLatest()
      }
    }
  }

  func clearObserver() {
    lock.lock()
    onChange = nil
    lock.unlock()
  }

  private func deliverLatest() {
    lock.lock()
    let snapshot = states
    let handler = onChange
    lock.unlock()
    handler?(snapshot)
  }
}

private func postNotificationOnMainQueue(_ notification: Notification.Name) {
  DispatchQueue.main.async {
    NotificationCenter.default.post(name: notification, object: nil)
  }
}

class LocalCachingClient: NSObject, SubjectLevelGetter {
  let excludedText = "#tsurukameExclude"

  let client: WaniKaniAPIClient
  let reachability: Reachability

  private var db: FMDatabaseQueue!
  private var dateFormatter: DateFormatter
  private var keyValueStore: NSUbiquitousKeyValueStore
  private var recentMistakeHandler: RecentMistakeHandler
  private var busySyncing = false
  private var gotRecentMistakesCloudNotificationWhileSyncing = false

  @Cached(notificationName: .lccPendingItemsChanged) var pendingProgressCount: Int
  @Cached(notificationName: .lccPendingItemsChanged) var pendingStudyMaterialsCount: Int
  @Cached(notificationName: .lccAvailableItemsChanged) var availableSubjects: (lessonCount: Int,
                                                                               reviewComposition: [
                                                                                 ReviewComposition
                                                                               ])

  @Cached var guruKanjiCount: Int
  @Cached var apprenticeCount: Int
  @Cached var recentLessonCount: Int
  @Cached(notificationName: .lccSRSCategoryCountsChanged) var srsCategoryCounts: [Int]
  @Cached var maxLevelGrantedBySubscription: Int
  @Cached var leechCount: Int

  init(client: WaniKaniAPIClient, reachability: Reachability, skipDatabaseSetup: Bool = false) {
    self.client = client
    self.reachability = reachability

    dateFormatter = DateFormatter()
    dateFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    keyValueStore = NSUbiquitousKeyValueStore.default
    recentMistakeHandler = RecentMistakeHandler()

    super.init()
    if !skipDatabaseSetup {
      openDatabase()

      // register for notifications before setting up key store so that we don't
      // run into any crazy race conditions
      NotificationCenter.default.addObserver(self,
                                             selector: #selector(receivedRecentMistakesFromCloud),
                                             name: NSUbiquitousKeyValueStore
                                               .didChangeExternallyNotification,
                                             object: keyValueStore)

      let user = getUserInfo()
      recentMistakeHandler.setup(keyStore: keyValueStore,
                                 storageFileNamePrefix: user?.username ?? "")
      // ensure we have latest mistakes all merged in from cloud in case we downloaded
      // data but did not trigger the notification (e.g. app got killed before local merge
      // or similar)
      updateRecentMistakesFromCloud(skipReuploadToCloud: true)
    }

    _pendingProgressCount.updateBlock = {
      self.countRows(inTable: "pending_progress")
    }
    _pendingStudyMaterialsCount.updateBlock = {
      self.countRows(inTable: "pending_study_materials")
    }
    _availableSubjects.updateBlock = {
      self.updateAvailableSubjects()
    }
    _guruKanjiCount.updateBlock = {
      self.updateGuruKanjiCount()
    }
    _apprenticeCount.updateBlock = {
      self.updateApprenticeCount()
    }
    _recentLessonCount.updateBlock = {
      self.updateRecentLessonCount()
    }
    _leechCount.updateBlock = {
      self.updateLeechCount()
    }
    _srsCategoryCounts.updateBlock = {
      self.updateSrsCategoryCounts()
    }
    _maxLevelGrantedBySubscription.updateBlock = {
      if FeatureFlags.showAllLevelsForFreeUsers {
        return 60
      }
      return Int(self.getUserInfo()?.maxLevelGrantedBySubscription ?? 0)
    }
  }

  func updateGuruKanjiCount() -> Int {
    db.inDatabase { db in
      let cursor = db.query("SELECT COUNT(*) FROM subject_progress " +
        "WHERE srs_stage >= 5 AND subject_type = \(TKMSubject.TypeEnum.kanji.rawValue)")
      if cursor.next() {
        return Int(cursor.int(forColumnIndex: 0))
      }
      return 0
    }
  }

  func updateApprenticeCount() -> Int {
    db.inDatabase { db in
      let cursor = db.query("SELECT COUNT(*) FROM subject_progress " +
        "WHERE srs_stage >= 1 AND srs_stage <= 4")
      if cursor.next() {
        return Int(cursor.int(forColumnIndex: 0))
      }
      return 0
    }
  }

  func updateRecentLessonCount() -> Int {
    getAllRecentLessonAssignments().count
  }

  func updateLeechCount() -> Int {
    getAllLeeches().count
  }

  func updateSrsCategoryCounts() -> [Int] {
    db.inDatabase { db in
      let cursor = db.query("SELECT srs_stage, COUNT(*) FROM subject_progress " +
        "WHERE srs_stage >= 1 GROUP BY srs_stage")

      var ret = Array(repeating: 0, count: 6)
      for cursor in cursor {
        let srsStage = cursor.int(forColumnIndex: 0)
        let count = Int(cursor.int(forColumnIndex: 1))
        let srsCategory = SRSStage(rawValue: Int(srsStage))!.category.rawValue
        ret[srsCategory] += count
      }
      return ret
    }
  }

  func updateAvailableSubjects() -> (Int, [ReviewComposition]) {
    guard getUserInfo() != nil else {
      return (0, [])
    }

    let now = Date()
    var lessonCount = 0,
        reviewComposition = Array(repeating: ReviewComposition(),
                                  count: Int(SRSStage.maxDuration / 60 / 60) + 1)

    func iterateValidReview(_ type: TKMSubject.TypeEnum, hours: Int, stage: SRSStage) {
      guard hours < reviewComposition.count else { return }
      reviewComposition[hours].availableReviews += 1
      reviewComposition[hours].countByType[type, default: 0] += 1
      reviewComposition[hours].countByCategory[stage.category, default: 0] += 1
    }

    let showKanaOnlyVocab = Settings.showKanaOnlyVocab
    for assignment in getNonExcludedAssignments() {
      // Don't count assignments with invalid subjects.  This includes assignments for levels higher
      // than the user's max subscription level.
      if !isValid(subjectId: assignment.subjectID) {
        continue
      }

      // Don't count assignments for kana-only vocabs if the user has disabled those.
      if !showKanaOnlyVocab, assignment.isKanaOnlyVocab {
        continue
      }

      if assignment.isLessonStage {
        lessonCount += 1
      } else if assignment.isReviewStage {
        let stage = assignment.srsStage,
            interval = max(0, assignment.availableAtDate.timeIntervalSince(now))
        iterateValidReview(assignment.subjectType, hours: Int(ceil(interval / 3600)), stage: stage)
      }
    }

    return (lessonCount, reviewComposition)
  }

  class func databaseUrl() -> URL {
    let paths = NSSearchPathForDirectoriesInDomains(.documentDirectory, .userDomainMask, true)
    return URL(fileURLWithPath: "\(paths[0])/local-cache.db")
  }

  private let schemas = [
    // Version 9.
    """
    CREATE TABLE sync (
      assignments_updated_after TEXT,
      study_materials_updated_after TEXT,
      subjects_updated_after TEXT,
      voice_actors_updated_after TEXT
    );
    INSERT INTO sync (
      assignments_updated_after,
      study_materials_updated_after,
      subjects_updated_after,
      voice_actors_updated_after
    ) VALUES (\"\", \"\", \"\", \"\");
    CREATE TABLE assignments (
      id INTEGER PRIMARY KEY,
      subject_id INTEGER,
      pb BLOB
    );
    CREATE TABLE pending_progress (
      id INTEGER PRIMARY KEY,
      pb BLOB
    );
    CREATE TABLE study_materials (
      id INTEGER PRIMARY KEY,
      pb BLOB
    );
    CREATE TABLE user (
      id INTEGER PRIMARY KEY CHECK (id = 0),
      pb BLOB
    );
    CREATE TABLE pending_study_materials (
      id INTEGER PRIMARY KEY
    );
    CREATE TABLE subject_progress (
      id INTEGER PRIMARY KEY,
      level INTEGER,
      srs_stage INTEGER,
      subject_type INTEGER
    );
    CREATE TABLE subjects (
      id INTEGER PRIMARY KEY,
      japanese TEXT,
      level INTEGER,
      type INTEGER,
      pb BLOB
    );
    CREATE TABLE error_log (
      date TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
      stack TEXT,
      code INTEGER,
      description TEXT,
      request_url TEXT,
      response_url TEXT,
      request_data TEXT,
      request_headers TEXT,
      response_headers TEXT,
      response_data TEXT
    );
    CREATE TABLE level_progressions (
      id INTEGER PRIMARY KEY,
      level INTEGER,
      pb BLOB
    );
    CREATE TABLE voice_actors (
      id INTEGER PRIMARY KEY,
      pb BLOB
    );
    CREATE TABLE audio_urls (
      subject_id INTEGER,
      voice_actor_id INTEGER,
      level INTEGER,
      url STRING,
      PRIMARY KEY (subject_id, voice_actor_id)
    );

    CREATE INDEX idx_subject_id ON assignments (subject_id);
    CREATE INDEX idx_japanese ON subjects (japanese);
    CREATE INDEX idx_level ON subjects (level);
    CREATE INDEX idx_audio_url_by_level ON audio_urls (level, voice_actor_id);
    """,

    // Version 10. Only added to set the assignment is_kana_only_vocab field.
    "",
    // Version 11. Added most_recent_mistake_time to allow for recent mistake reviews
    "ALTER TABLE subject_progress ADD COLUMN last_mistake_time TIMESTAMP;",
    // Version 12. Review stats and last review stat sync time.
    """
    ALTER TABLE sync ADD COLUMN review_stats_updated_after TEXT DEFAULT \"\";

    CREATE TABLE review_stats (
        id INTEGER PRIMARY KEY,
        subject_id INTEGER,
        pb BLOB
    );
    CREATE INDEX idx_stat_subject_id ON review_stats (subject_id);
    """,
    // Version 13. WaniKani sometimes gives an existing subject a new assignment ID. Older
    // versions kept the stale assignments alongside the new one, so subjects appeared several
    // times in lists. Keep only the newest (highest ID) assignment for each subject.
    """
    DELETE FROM assignments WHERE id NOT IN (
      SELECT MAX(id) FROM assignments GROUP BY subject_id
    );
    """,
    // Version 14. New parts of speech were added. Clear the sync marker so all subjects are
    // downloaded again with the new values.
    "UPDATE sync SET subjects_updated_after = \"\";",
    // Version 15. Vocabulary with several readings has a recording of each one by each voice actor,
    // so key audio_urls on the URL instead of the voice actor. Clear the sync marker so all
    // subjects
    // are downloaded again with the current URLs and the reading of each recording.
    """
    DROP TABLE audio_urls;
    CREATE TABLE audio_urls (
      subject_id INTEGER,
      voice_actor_id INTEGER,
      level INTEGER,
      url TEXT,
      PRIMARY KEY (subject_id, url)
    );
    CREATE INDEX idx_audio_url_by_level ON audio_urls (level, voice_actor_id);
    UPDATE sync SET subjects_updated_after = "";
    """,
  ]

  private let kInitialSchemaVersion = 8
  private let kSchemaVersion = 15

  // Run when the user logs out. Clears everything in the database.
  private let kClearAllData = """
  UPDATE sync SET
    assignments_updated_after = "",
    study_materials_updated_after = "",
    subjects_updated_after = "",
    voice_actors_updated_after = ""
  ;
  DELETE FROM assignments;
  DELETE FROM pending_progress;
  DELETE FROM study_materials;
  DELETE FROM user;
  DELETE FROM pending_study_materials;
  DELETE FROM subject_progress;
  DELETE FROM error_log;
  DELETE FROM level_progressions;
  DELETE FROM subjects;
  DELETE FROM voice_actors;
  DELETE FROM audio_urls;
  DELETE FROM review_stats;
  """

  // Run when the user pulls down on the main screen. Clears all locally cached data so it can be
  // re-downloaded, but doesn't log out the user.
  private let kFullSync = """
  UPDATE sync
    SET assignments_updated_after = \"\",
        subjects_updated_after = \"\",
        voice_actors_updated_after = \"\",
        study_materials_updated_after = \"\",
        review_stats_updated_after = \"\";
  DELETE FROM assignments;
  DELETE FROM subjects;
  DELETE FROM subject_progress;
  DELETE FROM voice_actors;
  DELETE FROM audio_urls;
  DELETE FROM study_materials;
  DELETE FROM review_stats;
  """

  private func openDatabase() {
    db = FMDatabaseQueue(url: LocalCachingClient.databaseUrl())!
    db.inTransaction { db, _ in
      NSLog("Database URL: %@", LocalCachingClient.databaseUrl().absoluteString)
      // Get the current version.
      let targetVersion = kSchemaVersion
      var currentVersion = Int(db.userVersion)
      if currentVersion >= targetVersion {
        NSLog("Database up to date (version \(currentVersion))")
        return
      }

      // If the database doesn't exist yet its version will be 0. Jump to the last version the
      // schema was squashed.
      if currentVersion == 0 {
        currentVersion = kInitialSchemaVersion
      }

      // If the user is at a version before the schema was squashed, we can't upgrade, so delete the
      // database and crash so we can start over.
      if currentVersion < kInitialSchemaVersion {
        try! FileManager.default.removeItem(at: LocalCachingClient.databaseUrl())
        fatalError("Database version \(currentVersion) is too old")
      }

      // Update the table schema.
      for version in currentVersion ..< targetVersion {
        db.mustExecuteStatements(schemas[version - kInitialSchemaVersion])

        // Set the is_kana_only_vocab field.
        if version == 9 {
          for cursor in db.query("SELECT a.pb, s.pb FROM assignments AS a " +
            "JOIN subjects AS s ON a.subject_id = s.id") {
            var assignment: TKMAssignment = cursor.proto(forColumnIndex: 0)!
            let subject: TKMSubject = cursor.proto(forColumnIndex: 1)!
            if subject.hasVocabulary, subject.readings.isEmpty {
              assignment.isKanaOnlyVocab = true
              db.mustExecuteUpdate("UPDATE assignments SET pb = ? WHERE id = ?", args: [
                try! assignment.serializedData(), assignment.id,
              ])
            }
          }
        }
      }

      // Set the new schema version
      db.mustExecuteUpdate("PRAGMA user_version = \(targetVersion)")
      NSLog("Database updated to schema version \(targetVersion)")
    }
  }

  func getAllAssignments() -> [TKMAssignment] {
    db.inDatabase { db in
      getAllAssignments(transaction: db)
    }
  }

  func isExcluded(studyMaterials: TKMStudyMaterials) -> Bool {
    studyMaterials.meaningNote.contains(excludedText)
  }

  func getMeaningNoteDisplay(studyMaterials: TKMStudyMaterials) -> String {
    studyMaterials.meaningNote.replacingOccurrences(of: excludedText, with: "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  func setExcluded(studyMaterials: inout TKMStudyMaterials,
                   shouldExclude: Bool) -> Promise<Void> {
    if shouldExclude {
      studyMaterials.meaningNote = studyMaterials.meaningNote.appending("\n\(excludedText)")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    } else {
      studyMaterials.meaningNote = getMeaningNoteDisplay(studyMaterials: studyMaterials)
    }
    return updateStudyMaterial(studyMaterials)
  }

  func makeMeaningNote(studyMaterials: TKMStudyMaterials,
                       note: String) -> String {
    let excluded = isExcluded(studyMaterials: studyMaterials)
    return excluded ? note.appending(excludedText) : note
  }

  func getExcludedAssignments() -> [TKMAssignment] {
    getAllAssignments().filter { assignment in
      if assignment.subjectType != .vocabulary {
        return false
      }
      if let activeStudyMaterials = getStudyMaterial(subjectId: assignment.subjectID) {
        return isExcluded(studyMaterials: activeStudyMaterials)
      }
      return false
    }
  }

  func excludedCount() -> Int {
    getExcludedAssignments().count
  }

  func getNonExcludedAssignments() -> [TKMAssignment] {
    getAllAssignments().filter { assignment in
      if assignment.subjectType != .vocabulary {
        return true
      }
      if Settings.allowExcludeItems,
         let activeStudyMaterials = getStudyMaterial(subjectId: assignment.subjectID) {
        return !isExcluded(studyMaterials: activeStudyMaterials)
      }
      return true
    }
  }

  func getAllRecentMistakeAssignments() -> [TKMAssignment] {
    db.inDatabase { db in
      getAllRecentMistakeAssignments(transaction: db)
    }
  }

  func getAllBurnedAssignments() -> [TKMAssignment] {
    db.inDatabase { db in
      getAllBurnedAssignments(transaction: db)
    }
  }

  func getAllRecentLessonAssignments() -> [TKMAssignment] {
    db.inDatabase { db in
      getAllRecentLessonAssignments(transaction: db)
    }
  }

  func getAllLeeches() -> [TKMAssignment] {
    db.inDatabase { db in
      getAllLeechAssignments(transaction: db)
    }
  }

  private func getAllAssignments(transaction db: FMDatabase) -> [TKMAssignment] {
    var ret = [TKMAssignment]()
    for cursor in db.query("SELECT pb FROM assignments") {
      ret.append(cursor.proto(forColumnIndex: 0)!)
    }
    return ret
  }

  private func getAllRecentMistakeAssignments(transaction db: FMDatabase) -> [TKMAssignment] {
    var ret = [TKMAssignment]()
    let dayAgo = Calendar.current.date(byAdding: .hour, value: -24, to: Date())!
    for cursor in db.query("SELECT a.pb " +
      "FROM subject_progress AS p " +
      "LEFT JOIN assignments AS a " +
      "ON p.id = a.subject_id " +
      "WHERE last_mistake_time >= \"\(dateFormatter.string(from: dayAgo))\"") {
      if let pb: TKMAssignment = cursor.proto(forColumnIndex: 0) {
        ret.append(pb)
      }
    }
    return ret
  }

  private func getAllLeechAssignments(transaction db: FMDatabase) -> [TKMAssignment] {
    var ret = [TKMAssignment]()
    for cursor in db.query("SELECT a.pb, rs.pb " +
      "FROM assignments AS a " +
      "JOIN review_stats AS rs " +
      "ON a.subject_id = rs.subject_id ") {
      if let reviewStatPb: TKMReviewStatistic = cursor.proto(forColumnIndex: 1) {
        let incorrect = max(reviewStatPb.meaningIncorrect, reviewStatPb.readingIncorrect)
        let currentStreak = min(reviewStatPb.meaningCurrentStreak,
                                reviewStatPb.readingCurrentStreak)
        // formula for leeches from: https://community.wanikani.com/t/userscript-wanikani-open-framework-additional-filters-recent-lessons-leech-training-related-items-and-more/30512
        if currentStreak > 0,
           Float(incorrect) / pow(Float(currentStreak), 1.5) >= Settings.leechThreshold,
           let assignmentPb: TKMAssignment = cursor.proto(forColumnIndex: 0),
           assignmentPb.hasPassedAt, !assignmentPb.hasBurnedAt {
          ret.append(assignmentPb)
        }
      }
    }
    return ret
  }

  private func getAllBurnedAssignments(transaction db: FMDatabase) -> [TKMAssignment] {
    var ret = [TKMAssignment]()
    for cursor in db.query("SELECT a.pb " +
      "FROM subject_progress AS p " +
      "LEFT JOIN assignments AS a " +
      "ON p.id = a.subject_id " +
      "WHERE srs_stage = \(SRSStage.burned.rawValue)") {
      ret.append(cursor.proto(forColumnIndex: 0)!)
    }
    return ret
  }

  private func getAllRecentLessonAssignments(transaction db: FMDatabase) -> [TKMAssignment] {
    // Any item you’ve learned in lessons and haven’t Guru’d in your reviews
    // will be part of Recent Lessons mode. Once you complete your reviews
    // and the item moves to the Guru stage, this will no longer remain in Recent Lessons.
    // https://knowledge.wanikani.com/getting-started/extra-study/
    var ret = [TKMAssignment]()
    for cursor in db.query("SELECT a.pb " +
      "FROM subject_progress AS p " +
      "LEFT JOIN assignments AS a " +
      "ON p.id = a.subject_id " +
      "WHERE srs_stage >= \(SRSStage.apprentice1.rawValue) AND srs_stage <= \(SRSStage.apprentice4.rawValue)") {
      let assignment = cursor.proto(forColumnIndex: 0) as TKMAssignment?
      if let assignment = assignment, assignment.hasPassedAt == false {
        ret.append(assignment)
      }
    }
    return ret
  }

  func getAllPendingProgress(limit: Int? = nil) -> [TKMProgress] {
    db.inDatabase { db in
      getAllPendingProgress(transaction: db, limit: limit)
    }
  }

  private func getAllPendingProgress(transaction db: FMDatabase,
                                     limit: Int? = nil) -> [TKMProgress] {
    if let limit = limit, limit <= 0 {
      return [TKMProgress]()
    }

    var ret = [TKMProgress]()
    var query = "SELECT pb FROM pending_progress"
    if let limit = limit {
      query += " LIMIT \(limit)"
    }
    for cursor in db.query(query) {
      ret.append(cursor.proto(forColumnIndex: 0)!)
    }
    return ret
  }

  func getStudyMaterial(subjectId: Int64) -> TKMStudyMaterials? {
    db.inDatabase { db in
      let cursor = db.query("SELECT pb FROM study_materials WHERE id = ?", args: [subjectId])
      if cursor.next() {
        return cursor.proto(forColumnIndex: 0)
      }
      return nil
    }
  }

  func getUserInfo() -> TKMUser? {
    db.inDatabase { db in
      let cursor = db.query("SELECT pb FROM user")
      if cursor.next() {
        return cursor.proto(forColumnIndex: 0)
      }
      return nil
    }
  }

  func countRows(inTable table: String) -> Int {
    db.inDatabase { db in
      let cursor = db.query("SELECT COUNT(*) FROM \(table)")
      if cursor.next() {
        return Int(cursor.int(forColumnIndex: 0))
      }
      return 0
    }
  }

  func getAssignment(subjectId: Int64) -> TKMAssignment? {
    db.inDatabase { db in
      var cursor = db.query("SELECT pb FROM assignments WHERE subject_id = ?", args: [subjectId])
      if cursor.next() {
        return cursor.proto(forColumnIndex: 0)
      }

      cursor = db.query("SELECT pb FROM pending_progress WHERE id = ?", args: [subjectId])
      if cursor.next() {
        let progress: TKMProgress = cursor.proto(forColumnIndex: 0)!
        return progress.assignment
      }

      return nil
    }
  }

  func getAssignments(level: Int) -> [TKMAssignment] {
    db.inDatabase { db in
      getAssignments(level: level, transaction: db)
    }
  }

  func getAssignmentsInCategory(category: SRSStageCategory) -> [TKMAssignment] {
    db.inDatabase { db in
      getAssignmentsInCategory(category: category, transaction: db)
    }
  }

  func getLearnedKanjiSubjects() -> [TKMSubject] {
    db.inDatabase { db in
      getLearnedKanjiSubjects(transaction: db)
    }
  }

  func getAssignmentsAtUsersCurrentLevel() -> [TKMAssignment] {
    guard let userInfo = getUserInfo() else {
      return []
    }
    return getAssignments(level: Int(userInfo.currentLevel))
  }

  func hasCompletedPreviousLevel() -> Bool {
    guard let userInfo = getUserInfo() else {
      return false
    }
    var level = Int(userInfo.currentLevel)
    if level > 1 {
      level = level - 1
    }
    let assignments = getAssignments(level: level)
    // if any assignment has not been passed, they have not passed the prior level
    return !assignments.contains { !$0.hasPassedAt }
  }

  private func getAssignments(level: Int, transaction db: FMDatabase) -> [TKMAssignment] {
    var ret = [TKMAssignment]()
    var subjectIds = Set<Int>()

    for cursor in db.query("SELECT p.id, p.level, p.srs_stage, p.subject_type, a.pb " +
      "FROM subject_progress AS p " +
      "LEFT JOIN assignments AS a " +
      "ON p.id = a.subject_id " +
      "WHERE p.level = ?", args: [level]) {
      var assignment: TKMAssignment? = cursor.proto(forColumnIndex: 4)
      if assignment == nil {
        assignment = TKMAssignment()
        assignment!.subjectID = cursor.longLongInt(forColumnIndex: 0)
        assignment!.level = cursor.int(forColumnIndex: 1)
        assignment!.subjectType = TKMSubject.TypeEnum(rawValue: Int(cursor.int(forColumnIndex: 3)))!
      }
      assignment!.srsStageNumber = cursor.int(forColumnIndex: 2)

      ret.append(assignment!)
      subjectIds.insert(Int(assignment!.subjectID))
    }

    // Add fake assignments for any other subjects at this level that don't have assignments yet
    // (the user hasn't unlocked the prerequisite radicals/kanji).
    let subjectsByLevel = getSubjects(byLevel: level, transaction: db)
    addFakeAssignments(to: &ret, subjectIds: subjectsByLevel.radicals, type: .radical,
                       level: level, excludeSubjectIds: subjectIds)
    addFakeAssignments(to: &ret, subjectIds: subjectsByLevel.kanji, type: .kanji, level: level,
                       excludeSubjectIds: subjectIds)
    addFakeAssignments(to: &ret, subjectIds: subjectsByLevel.vocabulary, type: .vocabulary,
                       level: level, excludeSubjectIds: subjectIds)

    return ret
  }

  private func getAssignmentsInCategory(category: SRSStageCategory,
                                        transaction db: FMDatabase) -> [TKMAssignment] {
    var ret = [TKMAssignment]()
    for cursor in db.query("SELECT a.pb " +
      "FROM subject_progress AS p " +
      "LEFT JOIN assignments AS a " +
      "ON p.id = a.subject_id " +
      "WHERE srs_stage >= \(category.firstSrsStage.rawValue) AND srs_stage <= \(category.lastSrsStage.rawValue)") {
      if let pb: TKMAssignment = cursor.proto(forColumnIndex: 0) {
        ret.append(pb)
      }
    }
    return ret
  }

  private func getLearnedKanjiSubjects(transaction db: FMDatabase) -> [TKMSubject] {
    var ret = [TKMSubject]()
    for cursor in db.query("SELECT s.pb " +
      "FROM subject_progress AS p " +
      "JOIN subjects AS s " +
      "ON p.id = s.id " +
      "WHERE p.srs_stage >= 5 AND p.subject_type = \(TKMSubject.TypeEnum.kanji.rawValue)") {
      if let pb: TKMSubject = cursor.proto(forColumnIndex: 0) {
        ret.append(pb)
      }
    }
    return ret
  }

  private func addFakeAssignments(to assignments: inout [TKMAssignment],
                                  subjectIds: [Int64],
                                  type: TKMSubject.TypeEnum,
                                  level: Int,
                                  excludeSubjectIds: Set<Int>) {
    for id in subjectIds {
      if excludeSubjectIds.contains(Int(id)) {
        continue
      }
      var assignment = TKMAssignment()
      assignment.subjectID = id
      assignment.subjectType = type
      assignment.level = Int32(level)
      assignments.append(assignment)
    }
  }

  func getAllSubjects() -> [TKMSubject] {
    db.inDatabase { db in
      getAllSubjects(transaction: db)
    }
  }

  // Radicals that are drawn with an image instead of a character. Only radicals are decoded, so
  // this is much quicker than filtering getAllSubjects().
  func getRadicalsWithCharacterImages() -> [TKMSubject] {
    db.inDatabase { db in
      var ret = [TKMSubject]()
      for cursor in db.query("SELECT pb FROM subjects WHERE type = ?",
                             args: [TKMSubject.TypeEnum.radical.rawValue]) {
        let subject: TKMSubject = cursor.proto(forColumnIndex: 0)!
        if subject.hasRadical, subject.radical.hasCharacterImageFile_p {
          ret.append(subject)
        }
      }
      return ret
    }
  }

  func getRadicals(byLevel level: Int) -> [TKMSubject] {
    db.inDatabase { db in
      var ret = [TKMSubject]()
      for cursor in db.query("SELECT pb FROM subjects WHERE type = ? AND level = ?",
                             args: [TKMSubject.TypeEnum.radical.rawValue, level]) {
        let subject: TKMSubject = cursor.proto(forColumnIndex: 0)!
        ret.append(subject)
      }
      return ret
    }
  }

  private func getAllSubjects(transaction db: FMDatabase) -> [TKMSubject] {
    var ret = [TKMSubject]()
    for cursor in db.query("SELECT pb FROM subjects") {
      ret.append(cursor.proto(forColumnIndex: 0)!)
    }
    return ret
  }

  func getSubject(id: Int64) -> TKMSubject? {
    db.inDatabase { db in
      let cursor = db.query("SELECT pb FROM subjects WHERE id = ?", args: [id])
      if cursor.next() {
        return cursor.proto(forColumnIndex: 0)
      }
      return nil
    }
  }

  func getSubject(japanese: String, type: TKMSubject.TypeEnum) -> TKMSubject? {
    db.inDatabase { db in
      let cursor = db.query("SELECT pb FROM subjects WHERE japanese = ? AND type = ?", args: [
        japanese, type.rawValue,
      ])
      if cursor.next() {
        return cursor.proto(forColumnIndex: 0)
      }
      return nil
    }
  }

  typealias AudioUrl = (subjectId: Int64, voiceActorId: Int64, level: Int, url: String)

  func getAudioUrls(levels: [Int], voiceActorIds: [Int64]) -> [AudioUrl] {
    var ret = [AudioUrl]()
    db.inDatabase { db in
      let levelList = levels.map { String($0) }.joined(separator: ",")
      let voiceActorIdList = voiceActorIds.map { String($0) }.joined(separator: ",")

      let cursor = db.query("SELECT subject_id, voice_actor_id, level, url " +
        "FROM audio_urls " +
        "WHERE level IN (\(levelList)) " +
        "AND voice_actor_id IN (\(voiceActorIdList))")
      while cursor.next() {
        ret.append(AudioUrl(subjectId: cursor.longLongInt(forColumnIndex: 0),
                            voiceActorId: cursor.longLongInt(forColumnIndex: 1),
                            level: Int(cursor.int(forColumnIndex: 2)),
                            url: cursor.string(forColumnIndex: 3)!))
      }
    }
    return ret
  }

  func isValid(subjectId: Int64) -> Bool {
    guard let level = levelOf(subjectId: subjectId) else {
      return false
    }
    return level <= maxLevelGrantedBySubscription
  }

  func levelOf(subjectId: Int64) -> Int? {
    db.inDatabase { db in
      let cursor = db.query("SELECT level FROM subjects WHERE id = ?", args: [subjectId])
      if cursor.next() {
        return Int(cursor.int(forColumnIndex: 0))
      }
      return nil
    }
  }

  private func getSubjects(byLevel level: Int, transaction db: FMDatabase) -> TKMSubjectsByLevel {
    var ret = TKMSubjectsByLevel()
    let cursor = db.query("SELECT id, type FROM subjects WHERE level = ?", args: [level])
    while cursor.next() {
      let id = cursor.longLongInt(forColumnIndex: 0)
      let type = Int(cursor.int(forColumnIndex: 1))

      switch type {
      case TKMSubject.TypeEnum.radical.rawValue:
        ret.radicals.append(id)
      case TKMSubject.TypeEnum.kanji.rawValue:
        ret.kanji.append(id)
      case TKMSubject.TypeEnum.vocabulary.rawValue:
        ret.vocabulary.append(id)
      default:
        break
      }
    }
    return ret
  }

  func getAllLevelProgressions() -> [TKMLevel] {
    db.inDatabase { db in
      var ret = [TKMLevel]()
      for cursor in db.query("SELECT pb FROM level_progressions") {
        ret.append(cursor.proto(forColumnIndex: 0)!)
      }
      return ret
    }
  }

  func getRecentMistakesCount() -> Int {
    let dayAgo = Calendar.current.date(byAdding: .hour, value: -24, to: Date())!
    return db.inDatabase { db in
      let cursor = db.query("SELECT COUNT(*) FROM subject_progress " +
        "WHERE srs_stage >= \(SRSStage.apprentice1.rawValue) AND last_mistake_time >= \"\(dateFormatter.string(from: dayAgo))\"")
      if cursor.next() {
        return Int(cursor.int(forColumnIndex: 0))
      }
      return 0
    }
  }

  /**
      Return array of subject/assignment ID (which is the same as subject_progress.id) to last_mistake_time (Date)
   */
  func getRecentMistakeTimes() -> [Int32: Date] {
    let dayAgo = Calendar.current.date(byAdding: .hour, value: -24, to: Date())!
    var mistakeTimes = [Int32: Date]()
    db.inDatabase { db in
      for cursor in db.query("SELECT id, last_mistake_time " +
        "FROM subject_progress " +
        "WHERE last_mistake_time >= \"\(dateFormatter.string(from: dayAgo))\"") {
        let subjectId = cursor.int(forColumnIndex: 0)
        if let lastMistakeTime = cursor.string(forColumnIndex: 1),
           let date = dateFormatter.date(from: lastMistakeTime) {
          mistakeTimes[subjectId] = date
        }
      }
    }
    return mistakeTimes
  }

  func sendProgress(_ progress: [TKMProgress]) -> Promise<Void> {
    db.inTransaction { db in
      for p in progress {
        // Delete the assignment.
        db.mustExecuteUpdate("DELETE FROM assignments WHERE id = ?", args: [p.assignment.id])

        // Store the progress locally.
        db.mustExecuteUpdate("REPLACE INTO pending_progress (id, pb) VALUES (?, ?)",
                             args: [p.assignment.subjectID, try! p.serializedData()])

        var newSrsStage = p.assignment.srsStage
        if p.isLesson || (!p.meaningWrong && !p.readingWrong) {
          newSrsStage = newSrsStage.next
        } else if p.meaningWrong || p.readingWrong {
          newSrsStage = newSrsStage.previous
        }
        db
          .mustExecuteUpdate("REPLACE INTO subject_progress (id, level, srs_stage, subject_type, last_mistake_time) " +
            "VALUES (?, ?, ?, ?, ?)",
            args: [
              p.assignment.subjectID,
              p.assignment.level,
              newSrsStage.rawValue,
              p.assignment.subjectType.rawValue,
              !p.isLesson && (p.meaningWrong || p.readingWrong)
                ? dateFormatter.string(from: Date()) : "",
            ])
      }
    }

    _pendingProgressCount.invalidate()
    _availableSubjects.invalidate()
    _srsCategoryCounts.invalidate()
    _guruKanjiCount.invalidate()
    _apprenticeCount.invalidate()
    _recentLessonCount.invalidate()
    _leechCount.invalidate()

    return sendPendingProgress(progress, progress: Progress(totalUnitCount: -1))
  }

  private func clearPendingProgress(_ progress: TKMProgress) {
    db.inTransaction { db in
      db.mustExecuteUpdate("DELETE FROM pending_progress WHERE id = ?",
                           args: [progress.assignment.subjectID])
    }
    _pendingProgressCount.invalidate()
  }

  private func sendPendingProgress(_ items: [TKMProgress], progress: Progress) -> Promise<Void> {
    if items.isEmpty {
      progress.totalUnitCount = 1
      progress.completedUnitCount = 1
      return .value(())
    }

    progress.totalUnitCount = Int64(items.count)

    // Send all progress, one at a time.
    var promise = Promise()
    for p in items {
      promise = promise.then { _ in
        self.client.sendProgress(p).asVoid()
      }.recover { err in
        if let apiError = err as? WaniKaniAPIError, apiError.code == 422 {
          // Drop the data if the server is clearly telling us our data is invalid and
          // cannot be accepted. This most commonly happens when doing reviews before
          // progress from elsewhere has synced, leaving the app trying to report
          // progress on reviews you already did elsewhere.
          return
        } else {
          throw err
        }
      }.map {
        self.clearPendingProgress(p)
      }.ensure {
        progress.completedUnitCount += 1
      }
    }
    return promise
  }

  func updateStudyMaterial(_ material: TKMStudyMaterials) -> Promise<Void> {
    db.inTransaction { db in
      // Store the study material locally.
      db.mustExecuteUpdate("REPLACE INTO study_materials (id, pb) VALUES(?, ?)",
                           args: [material.subjectID, try! material.serializedData()])
      db.mustExecuteUpdate("REPLACE INTO pending_study_materials (id) VALUES(?)",
                           args: [material.subjectID])
    }

    _pendingStudyMaterialsCount.invalidate()
    return sendPendingStudyMaterials([material], progress: Progress(totalUnitCount: 1))
  }

  private func getAllPendingStudyMaterials(limit: Int) -> [TKMStudyMaterials] {
    if limit <= 0 {
      return [TKMStudyMaterials]()
    }

    return db.inDatabase { db in
      var ret = [TKMStudyMaterials]()
      let query = """
        SELECT s.pb
        FROM study_materials AS s,
             pending_study_materials AS p ON s.id = p.id
        LIMIT \(limit)
      """
      for cursor in db.query(query) {
        ret.append(cursor.proto(forColumnIndex: 0)!)
      }
      return ret
    }
  }

  private func sendPendingStudyMaterials(_ materials: [TKMStudyMaterials],
                                         progress: Progress) -> Promise<Void> {
    if materials.isEmpty {
      progress.totalUnitCount = 1
      progress.completedUnitCount = 1
      return .value(())
    }

    progress.totalUnitCount = Int64(materials.count)

    // Send all study materials, one at a time.
    var promise = Promise.value(())
    for m in materials {
      promise = promise.then { _ in
        firstly {
          self.client.updateStudyMaterial(m).asVoid()
        }.map {
          self.clearPendingStudyMaterial(m)
        }.ensure {
          progress.completedUnitCount += 1
        }
      }
    }
    return promise
  }

  private func handleError(err: Error) {
    switch err {
    case let err as WaniKaniAPIError:
      switch err.code {
      case 401:
        postNotificationOnMainQueue(.lccUnauthorized)
      case 403:
        // For hibernating acconts, message is: "403: The user is hibernating"
        if (err.message?.contains("hibernating")) ?? false {
          postNotificationOnMainQueue(.lccHibernating)
        } else {
          logError(code: err.code,
                   description: err.message,
                   request: err.request,
                   response: err.response,
                   responseData: nil)
        }

      default:
        logError(code: err.code,
                 description: err.message,
                 request: err.request,
                 response: err.response,
                 responseData: nil)
      }
      return

    case let err as WaniKaniJSONDecodeError:
      logError(code: nil,
               description: err.error.localizedDescription,
               request: err.request,
               response: err.response,
               responseData: err.data)
      return

    case let err as URLError:
      if err.code == .notConnectedToInternet || err.code == .timedOut {
        return
      }

    case let err as POSIXError:
      if err.code == .ECONNABORTED {
        return
      }

    default:
      break
    }

    logError(code: nil,
             description: err.localizedDescription,
             request: nil,
             response: nil,
             responseData: nil)
  }

  private func logError(code: Int?, description: String?, request: URLRequest?,
                        response: HTTPURLResponse?, responseData: Data?) {
    let requestHeaders = request?.allHTTPHeaderFields?.description
    let responseHeaders = response?.allHeaderFields.description

    NSLog("Logging error: \(code ?? 0) \(description ?? "")")
    if let request = request {
      if let url = request.url {
        NSLog("Failed request URL: \(url)")
      }
      if let body = request.httpBody {
        NSLog("Failed request body: \(String(data: body, encoding: .utf8) ?? "")")
      }
    }
    if let response = response {
      NSLog("Failed response: \(response)")
    }
    if let responseData = responseData {
      NSLog("Failed response body: \(String(data: responseData, encoding: .utf8)!)")
    }

    db.inTransaction { db in
      // Delete old log entries.
      db.mustExecuteUpdate("""
          DELETE FROM error_log WHERE ROWID IN (
            SELECT ROWID FROM error_log ORDER BY ROWID DESC LIMIT -1 OFFSET 99
          )
      """)

      db.mustExecuteUpdate("""
          INSERT INTO error_log (
            code, description, request_url, response_url,
            request_data, request_headers, response_headers, response_data)
          VALUES (?,?,?,?,?,?,?,?)
      """, args: [code ?? NSNull(),
                  description ?? NSNull(),
                  request?.url?.absoluteString ?? NSNull(),
                  response?.url?.absoluteString ?? NSNull(),
                  request?.httpBody ?? NSNull(),
                  requestHeaders ?? NSNull(),
                  responseHeaders ?? NSNull(),
                  responseData ?? NSNull()])
    }
  }

  private func clearPendingStudyMaterial(_ material: TKMStudyMaterials) {
    db.inTransaction { db in
      db.mustExecuteUpdate("DELETE FROM pending_study_materials WHERE id = ?",
                           args: [material.subjectID])
    }
    _pendingStudyMaterialsCount.invalidate()
  }

  func getVoiceActors() -> [TKMVoiceActor] {
    db.inDatabase { db in
      getVoiceActors(transaction: db)
    }
  }

  private func getVoiceActors(transaction db: FMDatabase) -> [TKMVoiceActor] {
    var ret = [TKMVoiceActor]()
    for cursor in db.query("SELECT pb FROM voice_actors") {
      ret.append(cursor.proto(forColumnIndex: 0)!)
    }
    return ret
  }

  // MARK: - Syncing

  private func fetchAssignments(progress: Progress) -> Promise<Void> {
    // Get the last assignment update time.
    let updatedAfter: String = db.inDatabase { db in
      let cursor = db.query("SELECT assignments_updated_after FROM sync")
      if cursor.next() {
        return cursor.string(forColumnIndex: 0) ?? ""
      }
      return ""
    }

    return firstly { () -> Promise<WaniKaniAPIClient.Assignments> in
      client.assignments(progress: progress, updatedAfter: updatedAfter)
    }.done { assignments, updatedAt in
      NSLog("Updated %d assignments at %@", assignments.count, updatedAt)
      self.db.inTransaction { db in
        for assignment in assignments {
          // A subject can be given a new assignment ID; drop any older assignment for it so the
          // subject isn't stored twice.
          db.mustExecuteUpdate("DELETE FROM assignments WHERE subject_id = ? AND id != ?",
                               args: [assignment.subjectID, assignment.id])
          db.mustExecuteUpdate("REPLACE INTO assignments (id, pb, subject_id) " +
            "VALUES (?, ?, ?)",
            args: [
              assignment.id,
              try! assignment.serializedData(),
              assignment.subjectID,
            ])
          // perform an upsert since we don't want to lose any existing last_mistake_time
          // data via REPLACE INTO.
          db.mustExecuteUpdate("INSERT INTO subject_progress (id, level, " +
            "srs_stage, subject_type, last_mistake_time) VALUES (?, ?, ?, ?, ?) " +
            "ON CONFLICT (id) DO UPDATE SET level = excluded.level, " +
            "srs_stage = excluded.srs_stage, subject_type = excluded.subject_type",
            args: [assignment.subjectID, assignment.level,
                   assignment.srsStage.rawValue,
                   assignment.subjectType.rawValue, "",
                   assignment.level, assignment.srsStage.rawValue,
                   assignment.subjectType.rawValue])
        }
        db.mustExecuteUpdate("UPDATE sync SET assignments_updated_after = ?",
                             args: [updatedAt])
      }
    }
  }

  private func fetchStudyMaterials(progress: Progress) -> Promise<Void> {
    // Get the last assignment update time.
    let updatedAfter: String = db.inDatabase { db in
      let cursor = db.query("SELECT study_materials_updated_after FROM sync")
      if cursor.next() {
        return cursor.string(forColumnIndex: 0) ?? ""
      }
      return ""
    }

    return firstly { () -> Promise<WaniKaniAPIClient.StudyMaterials> in
      client.studyMaterials(progress: progress, updatedAfter: updatedAfter)
    }.done { materials, updatedAt in
      NSLog("Updated %d study materials at %@", materials.count, updatedAt)
      self.db.inTransaction { db in
        for material in materials {
          db.mustExecuteUpdate("REPLACE INTO study_materials (id, pb) " +
            "VALUES (?, ?)",
            args: [material.subjectID, try! material.serializedData()])
        }
        db.mustExecuteUpdate("UPDATE sync SET study_materials_updated_after = ?",
                             args: [updatedAt])
      }
    }
  }

  // TODO: do everything on database queue.
  private func fetchUserInfo(progress: Progress) -> Promise<Void> {
    firstly {
      client.user(progress: progress)
    }.done { user in
      NSLog("Updated user: %@", user.debugDescription)
      let oldMaxLevel = self.maxLevelGrantedBySubscription
      self.db.inTransaction { db in
        db.mustExecuteUpdate("REPLACE INTO user (id, pb) VALUES (0, ?)",
                             args: [try! user.serializedData()])

        if oldMaxLevel > 0, user.maxLevelGrantedBySubscription > oldMaxLevel {
          // The user's max level increased, so more subjects might be available now. Clear the
          // sync marker to force all the subjects to be downloaded again next sync.
          db.mustExecuteUpdate("UPDATE sync SET subjects_updated_after = \"\"")
        }
      }
      if user.maxLevelGrantedBySubscription != oldMaxLevel {
        self._maxLevelGrantedBySubscription.invalidate()
      }
    }
  }

  private func fetchLevelProgression(progress: Progress) -> Promise<Void> {
    firstly {
      client.levelProgressions(progress: progress)
    }.done { progressions, _ in
      NSLog("Updated %d level progressions", progressions.count)
      self.db.inTransaction { db in
        for level in progressions {
          db.mustExecuteUpdate("REPLACE INTO level_progressions (id, level, pb) VALUES (?, ?, ?)",
                               args: [level.id, level.level, try! level.serializedData()])
        }
      }
    }
  }

  private func fetchSubjects(progress: Progress) -> Promise<Void> {
    // Get the last subject update time.
    let updatedAfter: String = db.inDatabase { db in
      let cursor = db.query("SELECT subjects_updated_after FROM sync")
      if cursor.next() {
        return cursor.string(forColumnIndex: 0) ?? ""
      }
      return ""
    }

    return firstly { () -> Promise<WaniKaniAPIClient.Subjects> in
      client.subjects(progress: progress, updatedAfter: updatedAfter)
    }.done { subjects, updatedAt in
      NSLog("Updated %d subjects at %@", subjects.count, updatedAt)
      self.db.inTransaction { db in
        for subject in subjects {
          db.mustExecuteUpdate("REPLACE INTO subjects (id, japanese, level, type, pb) " +
            "VALUES (?, ?, ?, ?, ?)",
            args: [
              subject.id,
              subject.japanese,
              subject.level,
              subject.subjectType.rawValue,
              try! subject.serializedData(),
            ])
          self.insertAudioUrls(subject: subject, transaction: db)
        }
        db.mustExecuteUpdate("UPDATE sync SET subjects_updated_after = ?",
                             args: [updatedAt])
      }
      if !subjects.isEmpty {
        postNotificationOnMainQueue(.lccSubjectsChanged)
      }
    }
  }

  private func insertAudioUrls(subject: TKMSubject, transaction db: FMDatabase) {
    guard subject.hasVocabulary else { return }
    // Remove the URLs of any recordings that have been replaced.
    db.mustExecuteUpdate("DELETE FROM audio_urls WHERE subject_id = ?", args: [subject.id])
    for audio in subject.vocabulary.audio {
      db.mustExecuteUpdate("REPLACE INTO audio_urls (subject_id, voice_actor_id, level, url) " +
        "VALUES (?, ?, ?, ?)", args: [
          subject.id,
          audio.voiceActorID,
          subject.level,
          audio.url,
        ])
    }
  }

  private func fetchVoiceActors(progress: Progress) -> Promise<Void> {
    // Get the last voice actors update time.
    let updatedAfter: String = db.inDatabase { db in
      let cursor = db.query("SELECT voice_actors_updated_after FROM sync")
      if cursor.next() {
        return cursor.string(forColumnIndex: 0) ?? ""
      }
      return ""
    }

    return firstly { () -> Promise<WaniKaniAPIClient.VoiceActors> in
      client.voiceActors(progress: progress, updatedAfter: updatedAfter)
    }.done { voiceActors, updatedAt in
      NSLog("Updated %d voice actors at %@", voiceActors.count, updatedAt)
      self.db.inTransaction { db in
        for voiceActor in voiceActors {
          db.mustExecuteUpdate("REPLACE INTO voice_actors (id, pb) " +
            "VALUES (?, ?)",
            args: [
              voiceActor.id,
              try! voiceActor.serializedData(),
            ])
        }
        db.mustExecuteUpdate("UPDATE sync SET voice_actors_updated_after = ?",
                             args: [updatedAt])
      }
    }
  }

  private func fetchReviewStatistics(progress: Progress) -> Promise<Void> {
    // Get the last review stats update time.
    let updatedAfter: String = db.inDatabase { db in
      let cursor = db.query("SELECT review_stats_updated_after FROM sync")
      if cursor.next() {
        return cursor.string(forColumnIndex: 0) ?? ""
      }
      return ""
    }

    return firstly { () -> Promise<WaniKaniAPIClient.ReviewStatistics> in
      client.reviewStatistics(progress: progress, updatedAfter: updatedAfter)
    }.done { reviewStats, updatedAt in
      NSLog("Updated %d review stats at %@", reviewStats.count, updatedAt)
      self.db.inTransaction { db in
        for stat in reviewStats {
          db.mustExecuteUpdate("REPLACE INTO review_stats (id, subject_id, pb) " +
            "VALUES (?, ?, ?)",
            args: [
              stat.id,
              stat.subjectID,
              try! stat.serializedData(),
            ])
        }
        db.mustExecuteUpdate("UPDATE sync SET review_stats_updated_after = ?",
                             args: [updatedAt])
      }
    }
  }

  func updateRecentMistakesFromCloud(skipReuploadToCloud: Bool) {
    let mergedMistakes = RecentMistakeHandler.mergeMistakes(original: getRecentMistakeTimes(),
                                                            other: recentMistakeHandler
                                                              .getCloudMistakes())
    // write data to db
    db.inDatabase { db in
      mergedMistakes.forEach { item in
        db
          .mustExecuteUpdate("UPDATE subject_progress SET last_mistake_time = ? WHERE id = ?",
                             args: [
                               dateFormatter.string(from: item.value),
                               item.key,
                             ])
      }
    }
    // make sure cloud is up to date in case we synced incomplete data earlier.
    // we need to upload mistakes as we have just merged the cloud data
    // with our local data so that the cloud has the latest data.
    // for example, if we get a cloud update while we are syncing local data,
    // we wait until that sync is done. Then, we realize that we got a cloud update,
    // so we download the cloud update (getCloudMistakes(), and merge it with our local
    // data. At that point, our local data is up to date, but the cloud has not
    // received the latest updates that were in our local copy, so we upload those
    // in the following line.
    if !skipReuploadToCloud {
      recentMistakeHandler.uploadMistakesToCloud(mistakes: mergedMistakes)
    }
    postNotificationOnMainQueue(.lccRecentMistakesCountChanged)
  }

  @objc func receivedRecentMistakesFromCloud(notification: Notification) {
    // Ignore changes to anything else in iCloud, such as settings. Merging uploads the mistakes
    // again, which would notify the user's other devices and make them do the same.
    if let changedKeys = notification
      .userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String],
      !changedKeys.contains(recentMistakeHandler.getCloudStorageKey()) {
      return
    }
    if !busySyncing {
      // we aren't syncing, so go ahead and update our local data with the data
      // from in the cloud
      updateRecentMistakesFromCloud(skipReuploadToCloud: false)
    } else {
      gotRecentMistakesCloudNotificationWhileSyncing = true
    }
  }

  func sync(quick: Bool, progress: Progress,
            stageTracker: SyncStageTracker? = nil) -> PMKFinalizer {
    guard !busySyncing && reachability.isReachable() else {
      // Set isFinished to true so the caller knows we didn't do any work.
      progress.totalUnitCount = 1
      progress.completedUnitCount = 1
      return Promise.value(()).cauterize()
    }
    busySyncing = true

    let assignmentProgressUnits: Int64 = quick ? 1 : 8
    let subjectProgressUnits: Int64 = quick ? 1 : 20

    // Limit how many progress to send from the remaining rate limit quota.
    var requestsAvailable = client
      .requestsRemainingInInterval - Int(assignmentProgressUnits + subjectProgressUnits + 4 + 2)
    let pendingProgress = getAllPendingProgress(limit: requestsAvailable)
    requestsAvailable -= pendingProgress.count
    let pendingStudyMaterials = getAllPendingStudyMaterials(limit: requestsAvailable)

    // if you add/edit items in the `.then { _ in when(fulfilled: [` section below,
    // make sure to update the progress.totalUnitCount calculation here.
    progress.totalUnitCount =
      Int64(pendingProgress.count) +
      Int64(pendingStudyMaterials.count) +
      subjectProgressUnits +
      assignmentProgressUnits +
      5

    let childProgress = { (units: Int64) in
      Progress(totalUnitCount: -1, parent: progress, pendingUnitCount: units)
    }

    let recentMistakes = getRecentMistakeTimes()
    if !quick {
      // Clear the sync table before doing anything else. This forces us to re-download all
      // assignments and subjects.
      db.inTransaction { db in
        db.mustExecuteStatements(kFullSync)
      }
    }

    let hasPendingUploads = !pendingProgress.isEmpty || !pendingStudyMaterials.isEmpty
    stageTracker?.setState(hasPendingUploads ? .inProgress : .completed, for: .pendingProgress)
    stageTracker?.setState(.inProgress, for: .subjects)
    stageTracker?.setState(.pending, for: .assignmentsAndStats)

    let uploadPromise = when(fulfilled: [
      sendPendingProgress(pendingProgress, progress: childProgress(Int64(pendingProgress.count))),
      sendPendingStudyMaterials(pendingStudyMaterials,
                                progress: childProgress(Int64(pendingStudyMaterials.count))),
    ]).done {
      stageTracker?.setState(.completed, for: .pendingProgress)
    }

    // Fetch subjects before fetching anything else - we need to know subject levels to use them
    // in assignment protos.
    let subjectsPromise = fetchSubjects(progress: childProgress(subjectProgressUnits)).done {
      stageTracker?.setState(.completed, for: .subjects)
    }

    return when(fulfilled: [uploadPromise, subjectsPromise]).then { _ -> Promise<Void> in
      stageTracker?.setState(.inProgress, for: .assignmentsAndStats)
      return when(fulfilled: [
        // progress.totalUnitCount takes into account the items in this section when
        // calculating the total things that must be completed.
        // assignmentProgressUnits is accounted for already, but the other items
        // (e.g. self.fetchStudyMaterials) need to be manually counted up and manually
        // added to progress.totalUnitCount. So, if you add/remove items to this section,
        // make sure also to update the calculations for progress.totalUnitCount.
        self.fetchAssignments(progress: childProgress(assignmentProgressUnits)),
        self.fetchStudyMaterials(progress: childProgress(1)),
        self.fetchUserInfo(progress: childProgress(1)),
        self.fetchLevelProgression(progress: childProgress(1)),
        self.fetchVoiceActors(progress: childProgress(1)),
        self.fetchReviewStatistics(progress: childProgress(1)),
      ]).done {
        stageTracker?.setState(.completed, for: .assignmentsAndStats)
      }
    }.ensure {
      // we need to make sure that our current, local batch of recent mistakes go up to the cloud
      let mergedMistakes = RecentMistakeHandler.mergeMistakes(original: recentMistakes,
                                                              other: self.recentMistakeHandler
                                                                .getCloudMistakes())
      self.recentMistakeHandler.uploadMistakesToCloud(mistakes: mergedMistakes)

      if !quick && recentMistakes.count != 0 {
        // re-insert recent mistakes into database
        self.db.inDatabase { db in
          recentMistakes.forEach { item in
            db
              .mustExecuteUpdate("UPDATE subject_progress SET last_mistake_time = ? WHERE id = ?",
                                 args: [
                                   self.dateFormatter.string(from: item.value),
                                   item.key,
                                 ])
          }
        }
      }

      self._availableSubjects.invalidate()
      self._srsCategoryCounts.invalidate()
      self._apprenticeCount.invalidate()
      self._recentLessonCount.invalidate()
      self._leechCount.invalidate()
      postNotificationOnMainQueue(.lccUserInfoChanged)

      self.busySyncing = false
      progress.completedUnitCount = progress.totalUnitCount
      if self.gotRecentMistakesCloudNotificationWhileSyncing {
        // recent mistake data was updated while we were busy doing other syncing,
        // so let's make sure to grab the latest data from the cloud now that we're done syncing
        // and update our local data.
        // (subject_progress is being updated/rebuilt during sync,
        // so we don't want to touch it during with data from the cloud until the
        // subject_progress is done updating)
        self.updateRecentMistakesFromCloud(skipReuploadToCloud: false)
        self.gotRecentMistakesCloudNotificationWhileSyncing = false
      }
    }.catch(handleError)
  }

  func clearAllData() {
    db.inDatabase { db in
      db.mustExecuteStatements(kClearAllData)
    }
    _maxLevelGrantedBySubscription.invalidate()
    _pendingProgressCount.invalidate()
    _pendingStudyMaterialsCount.invalidate()
    _availableSubjects.invalidate()
    _srsCategoryCounts.invalidate()
    _guruKanjiCount.invalidate()
    _apprenticeCount.invalidate()
    _recentLessonCount.invalidate()
    _leechCount.invalidate()
  }

  func clearAllDataAndClose() {
    clearAllData()
    db.close()
  }

  // Invalidate any cached data that depends on the hour component of the current time.
  func currentHourChanged() {
    _availableSubjects.invalidate()
  }

  func invalidateAllCachedValues() {
    _pendingProgressCount.invalidate()
    _pendingStudyMaterialsCount.invalidate()
    _availableSubjects.invalidate()
    _guruKanjiCount.invalidate()
    _apprenticeCount.invalidate()
    _recentLessonCount.invalidate()
    _leechCount.invalidate()
    _srsCategoryCounts.invalidate()
    _maxLevelGrantedBySubscription.invalidate()
  }

  // MARK: - Objective-C support

  var availableReviewCount: Int {
    availableSubjects.reviewComposition.first?.availableReviews ?? 0
  }

  var availableLessonCount: Int {
    availableSubjects.lessonCount
  }

  var upcomingReviews: [Int] {
    availableSubjects.reviewComposition.dropFirst().map { $0.availableReviews }
  }
}

@propertyWrapper
struct Cached<T> {
  private var stale = true
  var value: T?
  var updateBlock: (() -> (T))?
  var notificationName: Notification.Name?

  init() {}

  init(notificationName: Notification.Name) {
    self.notificationName = notificationName
  }

  mutating func invalidate() {
    stale = true
    if let notificationName = notificationName {
      postNotificationOnMainQueue(notificationName)
    }
  }

  var wrappedValue: T {
    mutating get {
      if stale {
        value = updateBlock!()
        stale = false
      }
      return value!
    }
  }
}
