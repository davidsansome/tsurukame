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

protocol DownloadModelDelegate: AnyObject {
  func didTap(downloadItem: DownloadModelItem)
}

class DownloadModelItem: TableModelItem {
  enum State {
    case notInstalled
    case downloading
    case installing
    case installedNotSelected
    case installedSelected
  }

  let filename: String
  let title: String
  let totalSizeBytes: Int64
  weak var delegate: DownloadModelDelegate?

  var transparentBackground = false
  var previewText: String?
  var previewFontName: String?
  var previewAccessibilityLabel: String?
  var previewImage: UIImage?

  var state: State = .notInstalled
  var downloadingProgressBytes: Int64 = 0
  var downloadingProgressPercent: Int?
  var installingProgress: Float = 0.0

  init(filename: String, title: String, totalSizeBytes: Int64, delegate: DownloadModelDelegate?) {
    self.filename = filename
    self.title = title
    self.totalSizeBytes = totalSizeBytes
    self.delegate = delegate
  }

  var cellFactory: TableModelCellFactory {
    .fromInterfaceBuilder(nibName: "DownloadModelItem")
  }
}

class DownloadModelView: TableModelCell {
  @TypedModelItem var item: DownloadModelItem

  @IBOutlet var previewContainer: UIView!
  @IBOutlet var preview: UILabel!
  @IBOutlet var previewImageView: UIImageView!
  @IBOutlet var subtitle: UILabel!
  @IBOutlet var title: UILabel!
  @IBOutlet var icon: UIImageView!

  override func update() {
    if item.transparentBackground {
      backgroundColor = .clear
    } else {
      backgroundColor = TKMStyle.Color.cellBackground
    }

    title.text = item.title

    switch item.state {
    case .notInstalled:
      if item.totalSizeBytes > 0 {
        subtitle.text = "not installed - \(friendlySize(bytes: item.totalSizeBytes))"
      } else {
        subtitle.text = "not installed"
      }
      icon.image = Asset.baselineCloudDownloadBlack24pt.image
      icon.tintColor = TKMStyle.defaultTintColor
    case .downloading, .installing:
      updateProgress()
      icon.image = Asset.baselineCancelBlack24pt.image
      icon.tintColor = TKMStyle.Color.grey66
    case .installedSelected:
      subtitle.text = nil
      icon.image = Asset.tick.image
      icon.tintColor = TKMStyle.defaultTintColor
    case .installedNotSelected:
      subtitle.text = nil
      icon.image = Asset.tick.image
      icon.tintColor = TKMStyle.Color.grey66
    }

    preview.isHidden = true
    previewImageView.isHidden = true
    if let previewText = item.previewText {
      preview.isHidden = false
      preview.text = previewText
      if let previewFontName = item.previewFontName {
        preview.font = UIFont(name: previewFontName, size: 24.0)
      } else {
        preview.font = nil
      }
      preview.accessibilityLabel = item.previewAccessibilityLabel
    } else if let previewImage = item.previewImage {
      previewImageView.isHidden = false
      previewImageView.image = previewImage
      previewImageView.contentMode = .scaleAspectFit
    }
    previewContainer.isHidden = preview.isHidden && previewImageView.isHidden
  }

  private func friendlySize(bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
  }

  func updateProgress() {
    guard let item = $item else { return }
    switch item.state {
    case .downloading:
      if let percent = item.downloadingProgressPercent {
        subtitle.text = "downloading \(percent)%"
      } else if item.totalSizeBytes > 0 {
        let percent = item.downloadingProgressBytes * 100 / item.totalSizeBytes
        subtitle.text = "downloading \(percent)%"
      } else {
        subtitle.text = "downloading..."
      }
    case .installing:
      let percent = Int(item.installingProgress * 100)
      subtitle.text = "installing \(percent)%"

    default:
      break
    }
  }

  override func didSelect() {
    if let delegate = item.delegate {
      delegate.didTap(downloadItem: item)
    }
  }
}
