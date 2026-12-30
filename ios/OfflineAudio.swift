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
import PromiseKit

extension Notification.Name {
  static let offlineAudioProgressChanged = Notification.Name("offlineAudioProgressChanged")
}

class OfflineAudio {
  let files = OfflineAudioFiles(directory: FileManager.default
    .urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("audio"))

  private let services: TKMServices

  // Serial queue that has one job - finding out what audio files need to be downloaded and adding
  // them to the downloadQueue.
  private let updateQueue: DispatchQueue

  // Serial queue that has one task for each audio file that needs to be downloaded.
  private let downloadQueue: DispatchQueue

  // List of work items that were added to downloadQueue last time. These will be cancelled on the
  // next call to queueDownloads. Only updateQueue is allowed to touch this list.
  private var downloadWorkItems = [DispatchWorkItem]()

  // The session used by downloadWorkItems. Only updateQueue is allowed to touch this.
  private var downloadSession: URLSession?

  // Overall download progress. This Progress object is replaced on each call to queueDownloads.
  private(set) var lastProgress: Progress?

  private let nd = NotificationDispatcher()

  init(services: TKMServices) {
    self.services = services
    updateQueue = DispatchQueue(label: "offlineaudio.update", qos: .utility)
    downloadQueue = DispatchQueue(label: "offlineaudio.download", qos: .background)

    // Create the cache directory.
    try? FileManager.default.createDirectory(at: files.directory,
                                             withIntermediateDirectories: true)

    nd.add(name: .lccUserInfoChanged) { [weak self] _ in self?.userInfoChanged() }
    nd.add(name: .lccSubjectsChanged) { [weak self] _ in self?.queueDownloads() }
  }

  // MARK: - Filesystem access

  // Calculates the total size in bytes of the audio cache.
  func cacheDirectorySize() -> Promise<Int64> {
    DispatchQueue.global(qos: .userInitiated).async(.promise) {
      var ret: Int64 = 0
      let it = FileManager.default.enumerator(at: self.files.directory,
                                              includingPropertiesForKeys: [.fileAllocatedSizeKey])!
      for url in it {
        if let url = url as? URL,
           let values = try? url.resourceValues(forKeys: [.fileAllocatedSizeKey]),
           let size = values.fileAllocatedSize {
          ret += Int64(size)
        }
      }
      return ret
    }
  }

  // Deletes all files in the offline audio directory.
  func deleteAll() -> Promise<Void> {
    DispatchQueue.global(qos: .userInitiated).async(.promise) {
      let fm = FileManager.default
      let it = fm.enumerator(at: self.files.directory,
                             includingPropertiesForKeys: nil)!
      for url in it {
        if let url = url as? URL {
          try? fm.removeItem(at: url)
        }
      }
    }
  }

  // MARK: - Downloading audio

  // Starts downloading any recordings that do not already exist in the cache, and deletes the files
  // that they replace. Sets lastProgress to a new Progress that can be used to track the downloads.
  // Calling this a second time will cancel and re-queue all pending downloads.
  func queueDownloads() {
    let voiceActorIds = Array(Settings.offlineAudioVoiceActors)

    // Download levels in priority order, starting at the current level, then all previous levels,
    // then finally the next level.
    let currentLevel = Int(services.localCachingClient.getUserInfo()?.currentLevel ?? 1)
    let levels = [currentLevel] + (1 ..< currentLevel).reversed() + [currentLevel + 1]

    let progress = Progress(totalUnitCount: -1)
    lastProgress = progress
    NotificationCenter.default.post(name: .offlineAudioProgressChanged, object: self)

    updateQueue.async { [unowned self] in
      // Cancel all the work items that we started last time.
      self.downloadWorkItems.forEach { item in item.cancel() }
      self.downloadWorkItems.removeAll()

      // Cancel the downloads they started. Do this on downloadQueue because a work item that is
      // already running would crash if it used an invalidated session.
      if let oldSession = self.downloadSession {
        self.downloadQueue.async { oldSession.invalidateAndCancel() }
        self.downloadSession = nil
      }

      // Don't do anything if offline audio is disabled.
      if !Settings.offlineAudio {
        progress.totalUnitCount = 0
        return
      }

      // Create a URL session.
      let config = URLSessionConfiguration.default
      config.allowsCellularAccess = Settings.offlineAudioCellular
      config.httpCookieStorage = nil
      if #available(iOS 11.0, *) {
        config.waitsForConnectivity = true
      }
      let session = URLSession(configuration: config)
      self.downloadSession = session

      // Create a work item for each audio file.
      var workItems = [DispatchWorkItem]()
      let urls = self.services.localCachingClient.getAudioUrls(levels: levels,
                                                               voiceActorIds: voiceActorIds)

      // Sort by level, in the order of the levels list.
      let sortedUrls = urls.map { ($0, levels.firstIndex(of: $0.level) ?? 0) }
        .sorted(by: { $0.1 < $1.1 })
        .map { $0.0 }

      for group in self.files.groups(for: sortedUrls) {
        self.files.removeObsoleteFiles(in: group)
        for recording in group.missing {
          guard let url = URL(string: recording.url) else { continue }
          workItems.append(DispatchWorkItem { [unowned self] in
            self.download(url, to: self.files.fileUrl(recording), in: group, session: session,
                          progress: progress)
          })
        }
      }

      // Start each item.
      progress.totalUnitCount = Int64(workItems.count)
      workItems.forEach { item in self.downloadQueue.async(execute: item) }
      self.downloadWorkItems = workItems
    }
  }

  private func download(_ url: URL, to destination: URL, in group: OfflineAudioFiles.Group,
                        session: URLSession, progress: Progress) {
    let files = files

    let task = session.downloadTask(with: url) { tempUrl, response, err in
      defer { progress.completedUnitCount += 1 }

      if let err = err {
        if (err as? URLError)?.code != .cancelled {
          NSLog("Failed to download audio from %@: %@", url.absoluteString, String(describing: err))
        }
        return
      }
      // Don't save an error page as if it was audio.
      if let status = (response as? HTTPURLResponse)?.statusCode, !(200 ..< 300).contains(status) {
        NSLog("Failed to download audio from %@: HTTP %d", url.absoluteString, status)
        return
      }
      guard let tempUrl = tempUrl else { return }
      do {
        try FileManager.default.moveItem(at: tempUrl, to: destination)
      } catch {
        // A download that was cancelled too late might have saved this file already.
        if !files.exists(destination) {
          NSLog("Failed to move downloaded audio from %@ to %@: %@",
                tempUrl.absoluteString, destination.absoluteString, String(describing: error))
          return
        }
      }
      files.removeObsoleteFiles(in: group)
    }

    task.resume()
  }

  // MARK: - Notification handlers

  private var lastLevel: Int32 = 0
  private func userInfoChanged() {
    // Queue any audio downloads when the user's level changes.
    if let level = services.localCachingClient.getUserInfo()?.level, level != lastLevel {
      lastLevel = level
      queueDownloads()
    }
  }
}
