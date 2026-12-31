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

import WaniKaniAPI
import XCTest

final class OfflineAudioTest: XCTestCase {
  private var files: OfflineAudioFiles!

  override func setUpWithError() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    files = OfflineAudioFiles(directory: directory)
  }

  override func tearDownWithError() throws {
    try FileManager.default.removeItem(at: files.directory)
  }

  private func recording(_ url: String, actor: Int64 = 1) -> OfflineAudioFiles.Recording {
    (subjectId: 10, voiceActorId: actor, level: 1, url: url)
  }

  private func create(_ name: String) {
    XCTAssertTrue(FileManager.default.createFile(atPath: path(name), contents: Data()))
  }

  private func create(_ recording: OfflineAudioFiles.Recording) {
    create(files.fileUrl(recording).lastPathComponent)
  }

  private func path(_ name: String) -> String {
    files.directory.appendingPathComponent(name).path
  }

  private func names(_ urls: [URL]) -> [String] {
    urls.map(\.lastPathComponent)
  }

  // MARK: - Files

  func testFileNameIsStableAndDependsOnUrl() {
    // The name must never change between app versions, or everything is downloaded again.
    XCTAssertEqual(files.fileUrl(recording("https://example.com/a")).lastPathComponent,
                   "a10-1-2dce0a4c50441bfc.mp3")
    XCTAssertNotEqual(files.fileUrl(recording("https://example.com/a.mp3?1")),
                      files.fileUrl(recording("https://example.com/a.mp3?2")))
  }

  func testLegacyFileIsReplacedOnlyWhenEveryReadingIsDownloaded() {
    let a = recording("https://example.com/a")
    let b = recording("https://example.com/b")
    create("a10-1.mp3")
    create("a10-2.mp3") // Another voice actor.
    create("a101-1.mp3") // Another subject.

    let groups = files.groups(for: [a, b])
    XCTAssertEqual(groups.count, 1)
    XCTAssertEqual(groups[0].missing.map(\.url), [a.url, b.url])
    XCTAssertEqual(names(groups[0].obsolete), ["a10-1.mp3"])

    create(a)
    files.removeObsoleteFiles(in: groups[0])
    XCTAssertTrue(FileManager.default.fileExists(atPath: path("a10-1.mp3")))

    create(b)
    files.removeObsoleteFiles(in: groups[0])
    XCTAssertFalse(FileManager.default.fileExists(atPath: path("a10-1.mp3")))
    XCTAssertTrue(FileManager.default.fileExists(atPath: path("a10-2.mp3")))
    XCTAssertTrue(FileManager.default.fileExists(atPath: path("a101-1.mp3")))
    XCTAssertTrue(files.exists(files.fileUrl(a)))
    XCTAssertTrue(files.exists(files.fileUrl(b)))
  }

  func testChangedUrlIsDownloadedAgain() {
    let old = recording("https://example.com/old")
    let new = recording("https://example.com/new")
    create(old)

    XCTAssertTrue(files.groups(for: [old])[0].missing.isEmpty)
    XCTAssertTrue(files.groups(for: [old])[0].obsolete.isEmpty)

    let group = files.groups(for: [new])[0]
    XCTAssertEqual(group.missing.map(\.url), [new.url])
    XCTAssertEqual(names(group.obsolete), names([files.fileUrl(old)]))
  }

  // MARK: - Playback

  private func makeSubject(pronunciations: Bool = true) -> TKMSubject {
    var subject = TKMSubject()
    subject.id = 10
    for (reading, isPrimary) in [("ふるさと", false), ("こきょう", true)] {
      var pb = TKMReading()
      pb.reading = reading
      pb.isPrimary = isPrimary
      subject.readings.append(pb)
      for actor in 1 ... 2 {
        var audio = TKMVocabulary.PronunciationAudio()
        audio.url = "https://example.com/\(isPrimary ? "primary" : "other")\(actor)"
        audio.voiceActorID = Int64(actor)
        if pronunciations {
          audio.pronunciation = reading
        }
        subject.vocabulary.audio.append(audio)
      }
    }
    return subject
  }

  func testStreamsPrimaryReadingFirst() {
    let sources = files.playbackSources(for: makeSubject(), isReachable: true)
    XCTAssertEqual(names(sources.primary), ["primary1", "primary2"])
    XCTAssertEqual(names(sources.other), ["other1", "other2"])
  }

  func testUnknownPronunciationsAreAllPrimary() {
    let sources = files.playbackSources(for: makeSubject(pronunciations: false), isReachable: true)
    XCTAssertEqual(sources.primary.count, 4)
    XCTAssertTrue(sources.other.isEmpty)
  }

  func testPrefersDownloadedFiles() {
    let primary = recording("https://example.com/primary2", actor: 2)
    let other = recording("https://example.com/other2", actor: 2)
    create(other)

    // Only the other reading is downloaded, so stream the primary one if possible.
    var sources = files.playbackSources(for: makeSubject(), isReachable: true)
    XCTAssertEqual(names(sources.primary), ["primary1", "primary2"])
    sources = files.playbackSources(for: makeSubject(), isReachable: false)
    XCTAssertEqual(sources.primary, [])
    XCTAssertEqual(sources.other, [files.fileUrl(other)])

    create(primary)
    sources = files.playbackSources(for: makeSubject(), isReachable: true)
    XCTAssertEqual(sources.primary, [files.fileUrl(primary)])
    XCTAssertEqual(sources.other, [files.fileUrl(other)])
  }

  func testOutdatedFilesAreOnlyUsedOffline() {
    let old = recording("https://example.com/old", actor: 2)
    create("a10-1.mp3")
    create(old)

    var sources = files.playbackSources(for: makeSubject(), isReachable: true)
    XCTAssertEqual(names(sources.primary), ["primary1", "primary2"])
    sources = files.playbackSources(for: makeSubject(), isReachable: false)
    XCTAssertEqual(names(sources.primary), ["a10-1.mp3"] + names([files.fileUrl(old)]))
  }

  func testNothingAvailableOffline() {
    let sources = files.playbackSources(for: makeSubject(), isReachable: false)
    XCTAssertTrue(sources.primary.isEmpty && sources.other.isEmpty)
  }

  func testNextIndex() {
    func next(_ index: Int, isRepeat: Bool, primaryCount: Int = 2) -> Int {
      OfflineAudioFiles.nextIndex(after: index, primaryCount: primaryCount, totalCount: 4,
                                  isRepeat: isRepeat)
    }
    // Different subjects alternate between the primary recordings.
    XCTAssertEqual(next(0, isRepeat: false), 1)
    XCTAssertEqual(next(1, isRepeat: false), 0)
    // Repeating a subject goes through every recording.
    XCTAssertEqual(next(1, isRepeat: true), 2)
    XCTAssertEqual(next(3, isRepeat: true), 0)
    XCTAssertEqual(next(2, isRepeat: false, primaryCount: 0), 3)
  }
}
