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

class FontsViewController: DownloadViewController {
  let fileManager = FileManager()
  var services: TKMServices!
  private var systemFontDownloads = [String: SystemFontDownload]()

  func setup(services: TKMServices) {
    self.services = services
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    TKMStyle.Metrics.configureAdaptiveTable(tableView)
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    navigationController?.isNavigationBarHidden = false
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    TKMStyle.Metrics.updateReadableMargins(for: tableView)
  }

  func populateModel(_ model: MutableTableModel) {
    model.add(section: "",
              footer: "Choose the fonts you want to use while doing reviews. " +
                "Tsurukame will pick a random font from the ones you've selected for every new " +
                "word.")
    model.addSection()

    for font in services.fontLoader.allFonts {
      let item = StyledFontDownloadItem(filename: font.fileName, title: font.displayName,
                                        totalSizeBytes: font.sizeBytes, delegate: self)

      if activeDownload(filename: font.fileName) != nil ||
        systemFontDownloads[font.fileName] != nil {
        item.previewImage = font.loadScreenshot()
        item.state = .downloading
      } else if font.available {
        item.previewText = Font.fontPreviewText
        item.previewFontName = font.fontName
        if Settings.selectedFonts.contains(font.fileName) {
          item.state = .installedSelected
        } else {
          item.state = .installedNotSelected
        }
      } else {
        item.previewImage = font.loadScreenshot()
        item.state = .notInstalled
      }
      model.add(item)
    }

    if fileManager.fileExists(atPath: FontLoader.cacheDirectoryPath) {
      model.addSection()
      let deleteItem = BasicModelItem(style: .default, title: "Delete all downloaded fonts") {
        [unowned self] in
        self.didTapDeleteAllFonts()
      }
      deleteItem.textColor = TKMStyle.Color.accent
      model.add(deleteItem)
    }
  }

  override func startDownload(_ downloadItem: DownloadModelItem) {
    guard let font = services.fontLoader.font(fileName: downloadItem.filename),
          font.isSystemFont else {
      super.startDownload(downloadItem)
      return
    }

    let filename = font.fileName
    let handle = font.downloadSystemFont(progress: { [weak self] percent in
                                           self?
                                             .updateProgressOnMainThread(filename: filename) { item in
                                               item.state = .downloading
                                               item.downloadingProgressPercent = percent
                                             }
                                         },
                                         completion: { [weak self] error in
                                           if let error = error {
                                             self?.systemFontDownloads.removeValue(forKey: filename)
                                             self?.reportErrorOnMainThread(filename: filename,
                                                                           title: "Error downloading font",
                                                                           message: error
                                                                             .localizedDescription)
                                             return
                                           }

                                           self?.systemFontDownloads.removeValue(forKey: filename)
                                           if let self = self {
                                             self.toggleItem(filename: filename, selected: true)
                                             self.markDownloadComplete(filename: filename)
                                           } else {
                                             var selectedFonts = Settings.selectedFonts
                                             selectedFonts.insert(filename)
                                             Settings.selectedFonts = selectedFonts
                                           }
                                         })
    systemFontDownloads[filename] = handle
    rerender()
  }

  override func cancelDownload(_ downloadItem: DownloadModelItem) {
    if let handle = systemFontDownloads.removeValue(forKey: downloadItem.filename) {
      handle.cancel()
      rerender()
      return
    }
    super.cancelDownload(downloadItem)
  }

  func urlForFilename(_ filename: String) -> URL {
    URL(string: "https://tsurukame.app/fonts/\(filename)")!
  }

  func didFinishDownload(filename: String, url: URL) {
    // Create the cache directory.
    do {
      try fileManager.createDirectory(atPath: FontLoader.cacheDirectoryPath,
                                      withIntermediateDirectories: true,
                                      attributes: nil)
    } catch {
      reportErrorOnMainThread(filename: filename, title: "Error creating directory",
                              message: error.localizedDescription)
      return
    }

    // Move the downloaded file to the cache directory.
    let destination = URL(fileURLWithPath: "\(FontLoader.cacheDirectoryPath)/\(filename)")
    do {
      try fileManager.moveItem(at: url, to: destination)
    } catch {
      reportErrorOnMainThread(filename: filename, title: "Error moving downloaded file",
                              message: error.localizedDescription)
    }

    DispatchQueue.main.async {
      self.services.fontLoader.font(fileName: filename)?.reload()
      self.toggleItem(filename: filename, selected: true)
      self.markDownloadComplete(filename: filename)
    }
  }

  func toggleItem(filename: String, selected: Bool) {
    var selectedFonts = Settings.selectedFonts
    if selected {
      selectedFonts.insert(filename)
    } else {
      selectedFonts.remove(filename)
    }
    Settings.selectedFonts = selectedFonts
  }

  private func didTapDeleteAllFonts() {
    let ac = UIAlertController(title: "Delete all downloaded fonts", message: "Are you sure?",
                               preferredStyle: .alert)
    ac.addAction(UIAlertAction(title: "Delete", style: .destructive, handler: { [unowned self] _ in
      self.deleteAllFonts()
    }))
    ac.addAction(UIAlertAction(title: "Cancel", style: .cancel))
    present(ac, animated: true, completion: nil)
  }

  private func deleteAllFonts() {
    do {
      try fileManager.removeItem(atPath: FontLoader.cacheDirectoryPath)
    } catch {
      reportErrorOnMainThread(filename: nil, title: "Error deleting files",
                              message: error.localizedDescription)
      return
    }

    Settings.selectedFonts = Settings.selectedFonts.filter {
      services.fontLoader.font(fileName: $0)?.isSystemFont == true
    }
    for font in services.fontLoader.allFonts {
      font.didDelete()
    }
    rerender()
  }
}

private class StyledFontDownloadItem: DownloadModelItem {
  override var cellFactory: TableModelCellFactory {
    .fromFunction {
      let nib = UINib(nibName: "DownloadModelItem", bundle: nil)
      let cell = nib.instantiate(withOwner: nil, options: nil).first as! DownloadModelView
      cell.title.textColor = TKMStyle.Color.label
      cell.subtitle.textColor = TKMStyle.Color.grey33
      return cell
    }
  }
}
