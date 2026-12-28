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

struct FontsListAppearance {
  let sectionTitle: String?
  let backgroundColor: UIColor?
  let titleColor: UIColor
  let subtitleColor: UIColor
  let previewColor: UIColor
  let activeIconColor: UIColor
  let inactiveIconColor: UIColor
  let deleteTextColor: UIColor

  static let settings = FontsListAppearance(sectionTitle: "",
                                            backgroundColor: nil,
                                            titleColor: TKMStyle.Color.label,
                                            subtitleColor: TKMStyle.Color.grey33,
                                            previewColor: TKMStyle.Color.label,
                                            activeIconColor: TKMStyle.defaultTintColor,
                                            inactiveIconColor: TKMStyle.Color.grey66,
                                            deleteTextColor: TKMStyle.Color.accent)

  static let quickSettings = FontsListAppearance(sectionTitle: "Fonts",
                                                 backgroundColor: TKMStyle.Color.night,
                                                 titleColor: TKMStyle.Color.onNight,
                                                 subtitleColor: TKMStyle.Color.onNightSecondary,
                                                 previewColor: TKMStyle.Color.onNight,
                                                 activeIconColor: TKMStyle.Color.onNight,
                                                 inactiveIconColor: TKMStyle.Color.onNightSecondary
                                                   .withAlphaComponent(0.45),
                                                 deleteTextColor: TKMStyle.Color.accent
                                                   .resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)))
}

// Populates and manages the font selection & download list, shared between main Settings
// (FontsViewController) and the Review Quick Settings menu (ReviewQuickSettingsFontsMenu).
class FontsListController: DownloadTableDelegate {
  private let fileManager = FileManager()
  private let services: TKMServices
  private let appearance: FontsListAppearance
  private let downloadController: DownloadTableController
  private var systemFontDownloads = [String: SystemFontDownload]()
  private let onSelectionChanged: (() -> Void)?
  private let onRerender: () -> Void

  init(services: TKMServices,
       tableView: UITableView,
       presentingViewController: UIViewController,
       appearance: FontsListAppearance,
       onSelectionChanged: (() -> Void)? = nil,
       onRerender: @escaping () -> Void) {
    self.services = services
    self.appearance = appearance
    self.onSelectionChanged = onSelectionChanged
    self.onRerender = onRerender
    downloadController = DownloadTableController(tableView: tableView,
                                                 presentingViewController: presentingViewController)
    downloadController.delegate = self
  }

  func populate(_ model: MutableTableModel) {
    model.add(section: appearance.sectionTitle,
              footer: "Choose the fonts you want to use while doing reviews. " +
                "Tsurukame will pick a random font from the ones you've selected for every new " +
                "word.")
    model.addSection()

    for font in services.fontLoader.allFonts {
      let item = DownloadModelItem(filename: font.fileName, title: font.displayName,
                                   totalSizeBytes: font.sizeBytes, delegate: downloadController)
      item.backgroundColor = appearance.backgroundColor
      item.titleColor = appearance.titleColor
      item.subtitleColor = appearance.subtitleColor
      item.previewColor = appearance.previewColor
      item.activeIconColor = appearance.activeIconColor
      item.inactiveIconColor = appearance.inactiveIconColor

      if downloadController.activeDownload(filename: font.fileName) != nil ||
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
        [weak self] in
        self?.didTapDeleteAllFonts()
      }
      deleteItem.textColor = appearance.deleteTextColor
      model.add(deleteItem)
    }

    downloadController.indexItems(in: model)
  }

  func rerender() {
    onRerender()
  }

  func startCustomDownload(_ downloadItem: DownloadModelItem) -> Bool {
    guard let font = services.fontLoader.font(fileName: downloadItem.filename),
          font.isSystemFont else {
      return false
    }

    let filename = font.fileName
    let handle = font.downloadSystemFont(reachability: services.reachability,
                                         progress: { [weak self] percent in
                                           self?.downloadController
                                             .updateProgressOnMainThread(filename: filename) { item in
                                               item.state = .downloading
                                               item.downloadingProgressPercent = percent
                                             }
                                         },
                                         completion: { [weak self] error in
                                           if let error = error {
                                             self?.systemFontDownloads.removeValue(forKey: filename)
                                             self?.downloadController
                                               .reportErrorOnMainThread(filename: filename,
                                                                        title: error.alertTitle,
                                                                        message: error
                                                                          .localizedDescription)
                                             return
                                           }

                                           self?.systemFontDownloads.removeValue(forKey: filename)
                                           if let self = self {
                                             self.toggleItem(filename: filename, selected: true)
                                             self.downloadController
                                               .markDownloadComplete(filename: filename)
                                           } else {
                                             var selectedFonts = Settings.selectedFonts
                                             selectedFonts.insert(filename)
                                             Settings.selectedFonts = selectedFonts
                                           }
                                         })
    systemFontDownloads[filename] = handle
    rerender()
    return true
  }

  func cancelCustomDownload(_ downloadItem: DownloadModelItem) -> Bool {
    guard let handle = systemFontDownloads.removeValue(forKey: downloadItem.filename) else {
      return false
    }
    handle.cancel()
    rerender()
    return true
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
      downloadController.reportErrorOnMainThread(filename: filename,
                                                 title: "Error creating directory",
                                                 message: error.localizedDescription)
      return
    }

    // Move the downloaded file to the cache directory.
    let destination = URL(fileURLWithPath: "\(FontLoader.cacheDirectoryPath)/\(filename)")
    do {
      try fileManager.moveItem(at: url, to: destination)
    } catch {
      downloadController.reportErrorOnMainThread(filename: filename,
                                                 title: "Error moving downloaded file",
                                                 message: error.localizedDescription)
      return
    }

    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.services.fontLoader.font(fileName: filename)?.reload()
      self.toggleItem(filename: filename, selected: true)
      self.downloadController.markDownloadComplete(filename: filename)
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
    onSelectionChanged?()
  }

  private func didTapDeleteAllFonts() {
    guard let presentingViewController = downloadController.presentingViewController else {
      return
    }
    let ac = UIAlertController(title: "Delete all downloaded fonts", message: "Are you sure?",
                               preferredStyle: .alert)
    ac.addAction(UIAlertAction(title: "Delete", style: .destructive, handler: { [weak self] _ in
      self?.deleteAllFonts()
    }))
    ac.addAction(UIAlertAction(title: "Cancel", style: .cancel))
    presentingViewController.present(ac, animated: true, completion: nil)
  }

  private func deleteAllFonts() {
    do {
      try fileManager.removeItem(atPath: FontLoader.cacheDirectoryPath)
    } catch {
      downloadController.reportErrorOnMainThread(filename: nil, title: "Error deleting files",
                                                 message: error.localizedDescription)
      return
    }

    Settings.selectedFonts = Settings.selectedFonts.filter {
      services.fontLoader.font(fileName: $0)?.isSystemFont == true
    }
    for font in services.fontLoader.allFonts {
      font.didDelete()
    }
    onSelectionChanged?()
    rerender()
  }
}

class FontsViewController: UITableViewController {
  var services: TKMServices!
  private var fontsController: FontsListController!
  private var model: TableModel!

  func setup(services: TKMServices) {
    self.services = services
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    TKMStyle.Metrics.configureAdaptiveTable(tableView)
    fontsController = FontsListController(services: services,
                                          tableView: tableView,
                                          presentingViewController: self,
                                          appearance: .settings) { [weak self] in
      self?.rerender()
    }
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    navigationController?.isNavigationBarHidden = false
    rerender()
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    TKMStyle.Metrics.updateReadableMargins(for: tableView)
  }

  private func rerender() {
    let model = MutableTableModel(tableView: tableView)
    fontsController.populate(model)
    self.model = model
    model.reloadTable()
  }
}
