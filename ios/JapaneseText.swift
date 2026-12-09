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

import UIKit
import WaniKaniAPI

enum RadicalCharacterImageCache {
  static var cacheDirectoryPath: String {
    "\(NSSearchPathForDirectoriesInDomains(.documentDirectory, .userDomainMask, true)[0])/radical-images"
  }

  // Size in points before screen pixel scaling. Matches the maximum review question font size
  // (60pt base * 2.5 max font scale, times 2.5 on iPad) so images stay crisp at all settings.
  static let imageSizePt = UIDevice.current.userInterfaceIdiom == .pad ? 375 : 150

  static var currentFileSuffix: String {
    let scale = Int(UIScreen.main.scale)
    return "-\(imageSizePt)px@\(scale)x.png"
  }

  private static let imageCache = NSCache<NSNumber, UIImage>()

  static func pathForSubjectId(_ subjectId: Int64) -> String {
    "\(cacheDirectoryPath)/radical-\(subjectId)\(currentFileSuffix)"
  }

  static func hasCachedImageForSubjectId(_ subjectId: Int64) -> Bool {
    FileManager.default.fileExists(atPath: pathForSubjectId(subjectId))
  }

  static func cachedImage(forSubjectId subjectId: Int64) -> UIImage? {
    let key = NSNumber(value: subjectId)
    if let cached = imageCache.object(forKey: key) {
      return cached
    }
    let path = pathForSubjectId(subjectId)
    guard let image = UIImage(contentsOfFile: path)?.withRenderingMode(.alwaysTemplate) else {
      return nil
    }
    imageCache.setObject(image, forKey: key)
    return image
  }

  static func evictCachedImage(forSubjectId subjectId: Int64) {
    imageCache.removeObject(forKey: NSNumber(value: subjectId))
  }
}

func japaneseText(_ subject: TKMSubject, imageSize: CGFloat) -> NSAttributedString {
  guard subject.hasRadical, subject.radical.hasCharacterImageFile_p,
        let templateImage = RadicalCharacterImageCache.cachedImage(forSubjectId: subject.id) else {
    return NSAttributedString(string: subject.japanese)
  }

  let imageAttachment = NSTextAttachment()
  imageAttachment.image = templateImage

  let size = imageSize > 0 ? imageSize : templateImage.size.width
  imageAttachment.bounds = CGRect(x: 0, y: 0, width: size, height: size)
  return NSAttributedString(attachment: imageAttachment)
}
