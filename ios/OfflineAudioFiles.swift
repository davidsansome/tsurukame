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

import CryptoKit
import Foundation
import WaniKaniAPI

/** The audio files in the offline cache directory. */
struct OfflineAudioFiles {
  typealias Recording = LocalCachingClient.AudioUrl

  /** All of one voice actor's recordings for one subject. There is one for each reading. */
  struct Group {
    fileprivate(set) var recordings = [Recording]()
    fileprivate(set) var missing = [Recording]()
    /// Files for this subject and voice actor that aren't any of the current recordings.
    fileprivate(set) var obsolete = [URL]()
  }

  let directory: URL

  private static func prefix(subjectId: Int64, voiceActorId: Int64) -> String {
    "a\(subjectId)-\(voiceActorId)"
  }

  /// The local file for a recording. The name includes a hash of the URL, because WaniKani gives a
  /// recording a new URL when it is replaced. The file might not exist.
  func fileUrl(subjectId: Int64, voiceActorId: Int64, url: String) -> URL {
    let hash = SHA256.hash(data: Data(url.utf8)).prefix(8)
      .map { String(format: "%02x", $0) }.joined()
    let prefix = Self.prefix(subjectId: subjectId, voiceActorId: voiceActorId)
    return directory.appendingPathComponent("\(prefix)-\(hash).mp3")
  }

  func fileUrl(_ recording: Recording) -> URL {
    fileUrl(subjectId: recording.subjectId, voiceActorId: recording.voiceActorId,
            url: recording.url)
  }

  /// All the files for a subject by any of the voice actors, including any that are out of date.
  /// Files from older versions of the app don't have a hash in their name, so might contain an old
  /// recording.
  func allFiles(subjectId: Int64, voiceActorIds: [Int64]) -> [URL] {
    let prefixes = Set(voiceActorIds.map { Self.prefix(subjectId: subjectId, voiceActorId: $0) })
    return existingNames().filter { prefixes.contains(Self.prefix(ofName: $0)) }.sorted()
      .map { directory.appendingPathComponent($0) }
  }

  private func existingNames() -> [String] {
    (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
  }

  private static func prefix(ofName name: String) -> String {
    name.replacingOccurrences(of: ".mp3", with: "")
      .split(separator: "-").prefix(2).joined(separator: "-")
  }

  func exists(_ file: URL) -> Bool {
    FileManager.default.fileExists(atPath: file.path)
  }

  /// Compares recordings with the files on disk. Groups are returned in the order that they first
  /// appear in the list of recordings.
  func groups(for recordings: [Recording]) -> [Group] {
    // List the directory once - there can be thousands of files.
    let names = Set(existingNames())
    let namesByPrefix = Dictionary(grouping: names, by: Self.prefix(ofName:))

    var groups = [Group]()
    var indexes = [String: Int]()
    for recording in recordings {
      let prefix = Self.prefix(subjectId: recording.subjectId,
                               voiceActorId: recording.voiceActorId)
      let index = indexes[prefix] ?? groups.count
      if index == groups.count {
        indexes[prefix] = index
        groups.append(Group())
        groups[index].obsolete = (namesByPrefix[prefix] ?? [])
          .map { directory.appendingPathComponent($0) }
      }

      let name = fileUrl(recording).lastPathComponent
      groups[index].recordings.append(recording)
      groups[index].obsolete.removeAll { $0.lastPathComponent == name }
      if !names.contains(name) {
        groups[index].missing.append(recording)
      }
    }
    return groups
  }

  /// Deletes a group's obsolete files, but only once all its current recordings are downloaded.
  func removeObsoleteFiles(in group: Group) {
    guard !group.obsolete.isEmpty,
          group.recordings.allSatisfy({ exists(fileUrl($0)) }) else {
      return
    }
    for file in group.obsolete {
      try? FileManager.default.removeItem(at: file)
    }
  }

  // MARK: - Playback

  /// Returns the URLs that can be played for a subject, split into recordings of its primary
  /// reading and recordings of its other readings.
  func playbackSources(for subject: TKMSubject,
                       isReachable: Bool) -> (primary: [URL], other: [URL]) {
    let audio = subject.vocabulary.audio
    let primaryReadings = subject.primaryReadings.map(\.reading)
    var primary = audio.filter { primaryReadings.contains($0.pronunciation) }
    var other = audio.filter { !primaryReadings.contains($0.pronunciation) }
    if primary.isEmpty {
      (primary, other) = (other, [])
    }

    // Use downloaded recordings if there are any. When online, don't let another reading that
    // happened to download first replace the primary one.
    func downloaded(_ audio: [TKMVocabulary.PronunciationAudio]) -> [URL] {
      audio.map { fileUrl(subjectId: subject.id, voiceActorId: $0.voiceActorID, url: $0.url) }
        .filter(exists)
    }
    let downloadedPrimary = downloaded(primary)
    let downloadedOther = downloaded(other)
    if !downloadedPrimary.isEmpty || (!isReachable && !downloadedOther.isEmpty) {
      return (downloadedPrimary, downloadedOther)
    }

    if isReachable {
      return (primary.compactMap { URL(string: $0.url) }, other.compactMap { URL(string: $0.url) })
    }

    // Out of date recordings are better than nothing.
    return (allFiles(subjectId: subject.id, voiceActorIds: audio.map(\.voiceActorID)), [])
  }

  /// Alternates between voice actors. The first time a subject is played this only picks from its
  /// primary recordings, then playing it again goes through all of them.
  static func nextIndex(after index: Int, primaryCount: Int, totalCount: Int,
                        isRepeat: Bool) -> Int {
    (index + 1) % (isRepeat || primaryCount == 0 ? totalCount : primaryCount)
  }
}
