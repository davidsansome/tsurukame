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

protocol DownloadTableDelegate: AnyObject {
  func urlForFilename(_ filename: String) -> URL
  func didFinishDownload(filename: String, url: URL)
  func toggleItem(filename: String, selected: Bool)
  func rerender()
  func startCustomDownload(_ downloadItem: DownloadModelItem) -> Bool
  func cancelCustomDownload(_ downloadItem: DownloadModelItem) -> Bool
}

extension DownloadTableDelegate {
  func startCustomDownload(_: DownloadModelItem) -> Bool { false }
  func cancelCustomDownload(_: DownloadModelItem) -> Bool { false }
}

// Bridges URLSessionDownloadDelegate without creating a permanent retain cycle. While at least
// one download is active it strongly retains the controller and its delegate so navigating away
// from the Fonts screen lets in-flight downloads finish installing in the background; once idle
// the references are cleared so DownloadTableController deallocates and invalidates its session.
private final class SessionDownloadDelegate: NSObject, URLSessionDownloadDelegate {
  weak var target: DownloadTableController?
  var retainedTarget: DownloadTableController?
  var retainedDelegate: DownloadTableDelegate?

  init(target: DownloadTableController) {
    self.target = target
  }

  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                  didFinishDownloadingTo location: URL) {
    target?.urlSession(session, downloadTask: downloadTask, didFinishDownloadingTo: location)
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    target?.urlSession(session, task: task, didCompleteWithError: error)
  }

  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                  didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                  totalBytesExpectedToWrite: Int64) {
    target?.urlSession(session, downloadTask: downloadTask, didWriteData: bytesWritten,
                       totalBytesWritten: totalBytesWritten,
                       totalBytesExpectedToWrite: totalBytesExpectedToWrite)
  }
}

// Manages URLSession downloads and cell progress updates for a table of DownloadModelItems,
// independent of the container view controller hosting the table.
class DownloadTableController: NSObject, DownloadModelDelegate {
  private weak var tableView: UITableView?
  weak var presentingViewController: UIViewController?
  weak var delegate: DownloadTableDelegate?

  private var sessionDelegate: SessionDownloadDelegate!
  private var urlSession: URLSession!
  private var downloads = [String: URLSessionDownloadTask]()
  private var indexPaths = [String: IndexPath]()

  init(tableView: UITableView, presentingViewController: UIViewController) {
    self.tableView = tableView
    self.presentingViewController = presentingViewController
    super.init()

    let config = URLSessionConfiguration.default
    sessionDelegate = SessionDownloadDelegate(target: self)
    urlSession = URLSession(configuration: config,
                            delegate: sessionDelegate,
                            delegateQueue: nil)
  }

  deinit {
    urlSession.invalidateAndCancel()
  }

  private func updateSessionRetention() {
    if downloads.isEmpty {
      sessionDelegate.retainedTarget = nil
      sessionDelegate.retainedDelegate = nil
    } else {
      sessionDelegate.retainedTarget = self
      sessionDelegate.retainedDelegate = delegate
    }
  }

  private func finishTask(filename: String, matching task: URLSessionTask? = nil) {
    if let task, downloads[filename] !== task {
      return
    }
    downloads.removeValue(forKey: filename)
    delegate?.rerender()
    updateSessionRetention()
  }

  func activeDownload(filename: String) -> URLSessionDownloadTask? {
    downloads[filename]
  }

  func indexItems(in model: TableModel) {
    indexPaths.removeAll()
    for section in 0 ..< model.sectionCount {
      let items = model.items(inSection: section)
      for i in 0 ..< items.count {
        if let downloadItem = items[i] as? DownloadModelItem {
          indexPaths[downloadItem.filename] = IndexPath(item: i, section: section)
        }
      }
    }
  }

  func didTap(downloadItem: DownloadModelItem) {
    guard let delegate else { return }

    switch downloadItem.state {
    case .notInstalled:
      if !delegate.startCustomDownload(downloadItem) {
        startDownload(downloadItem)
      }
    case .downloading:
      if !delegate.cancelCustomDownload(downloadItem) {
        cancelDownload(downloadItem)
      }
    case .installedNotSelected:
      delegate.toggleItem(filename: downloadItem.filename, selected: true)
      delegate.rerender()
    case .installedSelected:
      delegate.toggleItem(filename: downloadItem.filename, selected: false)
      delegate.rerender()
    case .installing:
      break
    }
  }

  private func startDownload(_ downloadItem: DownloadModelItem) {
    guard let delegate else { return }
    let url = delegate.urlForFilename(downloadItem.filename)
    let task = urlSession.downloadTask(with: url)

    downloads[downloadItem.filename] = task
    updateSessionRetention()
    task.resume()
    delegate.rerender()
  }

  private func cancelDownload(_ downloadItem: DownloadModelItem) {
    guard let task = downloads[downloadItem.filename] else {
      return
    }
    task.cancel()
    finishTask(filename: downloadItem.filename)
  }

  func urlSession(_: URLSession, downloadTask: URLSessionDownloadTask,
                  didFinishDownloadingTo location: URL) {
    guard let url = downloadTask.originalRequest?.url else {
      return
    }
    let filename = url.lastPathComponent
    guard let delegate,
          let httpResponse = downloadTask.response as? HTTPURLResponse else {
      DispatchQueue.main.async { [weak self] in
        self?.finishTask(filename: filename, matching: downloadTask)
      }
      return
    }

    if httpResponse.statusCode != 200 {
      reportErrorOnMainThread(filename: filename, title: "HTTP error \(httpResponse.statusCode)",
                              message: url.absoluteString)
      return
    }

    delegate.didFinishDownload(filename: filename, url: location)
  }

  func updateProgressOnMainThread(filename: String,
                                  fn: @escaping (_: DownloadModelItem) -> Void) {
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      // Try to update the visible cell without reloading the whole table.  This is a bit of a hack.
      if let indexPath = self.indexPaths[filename],
         let cell = self.tableView?.cellForRow(at: indexPath),
         let view = cell as? DownloadModelView,
         let item = view.$item {
        fn(item)
        view.updateProgress()
      }
    }
  }

  func reportErrorOnMainThread(filename: String?, title: String, message: String) {
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      if let filename = filename {
        self.downloads.removeValue(forKey: filename)
      }

      if let presentingViewController = self.presentingViewController {
        let ac = UIAlertController(title: title, message: message, preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "OK", style: .default, handler: nil))
        presentingViewController.present(ac, animated: true, completion: nil)
      }
      self.delegate?.rerender()
      self.updateSessionRetention()
    }
  }

  func markDownloadComplete(filename: String) {
    finishTask(filename: filename)
  }

  func urlSession(_: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    guard let error,
          let url = task.originalRequest?.url else {
      return
    }
    let filename = url.lastPathComponent
    if let urlError = error as? URLError, urlError.code == .cancelled {
      DispatchQueue.main.async { [weak self] in
        self?.finishTask(filename: filename, matching: task)
      }
      return
    }

    reportErrorOnMainThread(filename: filename, title: error.localizedDescription,
                            message: url.absoluteString)
  }

  func urlSession(_: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                  totalBytesWritten: Int64, totalBytesExpectedToWrite _: Int64) {
    guard let filename = downloadTask.originalRequest?.url?.lastPathComponent else {
      return
    }

    updateProgressOnMainThread(filename: filename) { item in
      item.state = .downloading
      item.downloadingProgressBytes = totalBytesWritten
    }
  }
}
