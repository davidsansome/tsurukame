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
import XCTest

class RadicalCharacterImagesTest: XCTestCase {
  private let testSubjectId: Int64 = 999_999_991

  override func tearDown() {
    RadicalCharacterImageCache.evictCachedImage(forSubjectId: testSubjectId)
    let path = RadicalCharacterImageCache.pathForSubjectId(testSubjectId)
    try? FileManager.default.removeItem(atPath: path)
    super.tearDown()
  }

  private func writeDummyCachedImage(for subjectId: Int64) throws {
    let path = RadicalCharacterImageCache.pathForSubjectId(subjectId)
    let dir = (path as NSString).deletingLastPathComponent
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

    let size = CGSize(width: RadicalCharacterImageCache.imageSizePt,
                      height: RadicalCharacterImageCache.imageSizePt)
    let renderer = UIGraphicsImageRenderer(size: size)
    let image = renderer.image { ctx in
      UIColor.black.setFill()
      ctx.fill(CGRect(origin: .zero, size: size))
    }
    let data = try XCTUnwrap(image.pngData())
    try data.write(to: URL(fileURLWithPath: path))
    RadicalCharacterImageCache.evictCachedImage(forSubjectId: subjectId)
  }

  private func makeImageRadical(id: Int64, japanese: String = "兪") -> TKMSubject {
    var subject = TKMSubject()
    subject.id = id
    subject.japanese = japanese
    subject.radical = TKMRadical()
    subject.radical.hasCharacterImageFile_p = true
    return subject
  }

  func testImageRadicalRespectsRequestedImageSize() throws {
    try writeDummyCachedImage(for: testSubjectId)
    let subject = makeImageRadical(id: testSubjectId)

    for requestedSize: CGFloat in [22, 60, 150, 375] {
      let attributed = japaneseText(subject, imageSize: requestedSize)
      XCTAssertEqual(attributed.length, 1)

      let attachment = try XCTUnwrap(attributed.attribute(.attachment, at: 0,
                                                          effectiveRange: nil) as? NSTextAttachment)
      XCTAssertEqual(attachment.bounds,
                     CGRect(x: 0, y: 0, width: requestedSize, height: requestedSize))
      XCTAssertEqual(attachment.image?.renderingMode, .alwaysTemplate)
    }
  }

  func testNonImageRadicalReturnsPlainText() {
    var subject = TKMSubject()
    subject.id = testSubjectId
    subject.japanese = "一"
    subject.radical = TKMRadical()
    subject.radical.hasCharacterImageFile_p = false

    let attributed = japaneseText(subject, imageSize: 150)
    XCTAssertEqual(attributed.string, "一")
    XCTAssertNil(attributed.attribute(.attachment, at: 0, effectiveRange: nil))
  }

  func testMissingCachedImageFallsBackToJapaneseText() {
    let subject = makeImageRadical(id: testSubjectId, japanese: "兪")

    let attributed = japaneseText(subject, imageSize: 150)
    XCTAssertEqual(attributed.string, "兪")
    XCTAssertNil(attributed.attribute(.attachment, at: 0, effectiveRange: nil))
  }

  func testCachedImageSizeCoversMaxReviewSize() {
    let expectedMaxSize = UIDevice.current.userInterfaceIdiom == .pad ? 375 : 150
    XCTAssertGreaterThanOrEqual(RadicalCharacterImageCache.imageSizePt, expectedMaxSize)

    let path = RadicalCharacterImageCache.pathForSubjectId(testSubjectId)
    XCTAssertTrue(path.hasSuffix(RadicalCharacterImageCache.currentFileSuffix))
  }
}
