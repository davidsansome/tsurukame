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

import CoreGraphics
import XCTest

final class LessonPickerGridLayoutTest: XCTestCase {
  func testColumnSpanWidthThreshold() {
    // On a 393pt iPhone (4 cols), singleTileInnerWidth is ~72pt; threshold is 72 * 1.35 = 97.2pt.
    XCTAssertEqual(LessonPickerGridLayout.columnSpan(textWidth: 26,
                                                     singleTileInnerWidth: 72,
                                                     columns: 4), 1)
    XCTAssertEqual(LessonPickerGridLayout.columnSpan(textWidth: 78,
                                                     singleTileInnerWidth: 72,
                                                     columns: 4), 1)
    XCTAssertEqual(LessonPickerGridLayout.columnSpan(textWidth: 97.2,
                                                     singleTileInnerWidth: 72,
                                                     columns: 4), 1)
    XCTAssertEqual(LessonPickerGridLayout.columnSpan(textWidth: 104,
                                                     singleTileInnerWidth: 72,
                                                     columns: 4), 2)

    // On iPad/Mac (6 cols), singleTileInnerWidth is ~104pt; threshold is ~140.4pt.
    XCTAssertEqual(LessonPickerGridLayout.columnSpan(textWidth: 104,
                                                     singleTileInnerWidth: 104,
                                                     columns: 6), 1)
    XCTAssertEqual(LessonPickerGridLayout.columnSpan(textWidth: 130,
                                                     singleTileInnerWidth: 104,
                                                     columns: 6), 1)
    XCTAssertEqual(LessonPickerGridLayout.columnSpan(textWidth: 156,
                                                     singleTileInnerWidth: 104,
                                                     columns: 6), 2)

    // Single-column grid or invalid width always falls back to 1.
    XCTAssertEqual(LessonPickerGridLayout.columnSpan(textWidth: 200,
                                                     singleTileInnerWidth: 72,
                                                     columns: 1), 1)
    XCTAssertEqual(LessonPickerGridLayout.columnSpan(textWidth: 200,
                                                     singleTileInnerWidth: 0,
                                                     columns: 4), 1)
  }

  func testPackEmpty() {
    let result = LessonPickerGridLayout.pack(spans: [], columns: 4)
    XCTAssertEqual(result.placements, [])
    XCTAssertEqual(result.rowCount, 0)
    XCTAssertEqual(LessonPickerGridLayout.totalHeight(rowCount: 0, tileHeight: 84, spacing: 8), 0)
  }

  func testPackUniformSingleSpan() {
    let result = LessonPickerGridLayout.pack(spans: [1, 1, 1, 1, 1], columns: 4)
    XCTAssertEqual(result.rowCount, 2)
    XCTAssertEqual(result.placements, [
      LessonPickerGridPlacement(itemIndex: 0, row: 0, column: 0, columnSpan: 1),
      LessonPickerGridPlacement(itemIndex: 1, row: 0, column: 1, columnSpan: 1),
      LessonPickerGridPlacement(itemIndex: 2, row: 0, column: 2, columnSpan: 1),
      LessonPickerGridPlacement(itemIndex: 3, row: 0, column: 3, columnSpan: 1),
      LessonPickerGridPlacement(itemIndex: 4, row: 1, column: 0, columnSpan: 1),
    ])
  }

  func testPackDenseBackfillsTrailingSlot() {
    // Item 3 (span 2) doesn't fit in row 0 col 3, so it starts row 1 and item 4 (span 1)
    // backfills row 0 col 3.
    let result = LessonPickerGridLayout.pack(spans: [1, 1, 1, 2, 1, 2], columns: 4)
    XCTAssertEqual(result.rowCount, 2)
    XCTAssertEqual(result.placements, [
      LessonPickerGridPlacement(itemIndex: 0, row: 0, column: 0, columnSpan: 1),
      LessonPickerGridPlacement(itemIndex: 1, row: 0, column: 1, columnSpan: 1),
      LessonPickerGridPlacement(itemIndex: 2, row: 0, column: 2, columnSpan: 1),
      LessonPickerGridPlacement(itemIndex: 3, row: 1, column: 0, columnSpan: 2),
      LessonPickerGridPlacement(itemIndex: 4, row: 0, column: 3, columnSpan: 1),
      LessonPickerGridPlacement(itemIndex: 5, row: 1, column: 2, columnSpan: 2),
    ])
  }

  func testPackBackfillsAcrossMultipleWideItems() {
    let result = LessonPickerGridLayout.pack(spans: [1, 1, 1, 2, 2, 1], columns: 4)
    XCTAssertEqual(result.rowCount, 2)
    XCTAssertEqual(result.placements, [
      LessonPickerGridPlacement(itemIndex: 0, row: 0, column: 0, columnSpan: 1),
      LessonPickerGridPlacement(itemIndex: 1, row: 0, column: 1, columnSpan: 1),
      LessonPickerGridPlacement(itemIndex: 2, row: 0, column: 2, columnSpan: 1),
      LessonPickerGridPlacement(itemIndex: 3, row: 1, column: 0, columnSpan: 2),
      LessonPickerGridPlacement(itemIndex: 4, row: 1, column: 2, columnSpan: 2),
      LessonPickerGridPlacement(itemIndex: 5, row: 0, column: 3, columnSpan: 1),
    ])
  }

  func testPackTrailingWideItemWithoutBackfillCandidate() {
    let result = LessonPickerGridLayout.pack(spans: [1, 1, 1, 2], columns: 4)
    XCTAssertEqual(result.rowCount, 2)
    XCTAssertEqual(result.placements, [
      LessonPickerGridPlacement(itemIndex: 0, row: 0, column: 0, columnSpan: 1),
      LessonPickerGridPlacement(itemIndex: 1, row: 0, column: 1, columnSpan: 1),
      LessonPickerGridPlacement(itemIndex: 2, row: 0, column: 2, columnSpan: 1),
      LessonPickerGridPlacement(itemIndex: 3, row: 1, column: 0, columnSpan: 2),
    ])
  }

  func testPackSixColumns() {
    let result = LessonPickerGridLayout.pack(spans: [1, 1, 1, 1, 1, 2, 1, 1], columns: 6)
    XCTAssertEqual(result.rowCount, 2)
    XCTAssertEqual(result.placements[5],
                   LessonPickerGridPlacement(itemIndex: 5, row: 1, column: 0, columnSpan: 2))
    XCTAssertEqual(result.placements[6],
                   LessonPickerGridPlacement(itemIndex: 6, row: 0, column: 5, columnSpan: 1))
    XCTAssertEqual(result.placements[7],
                   LessonPickerGridPlacement(itemIndex: 7, row: 1, column: 2, columnSpan: 1))
  }

  func testFrameAndTotalHeightGeometry() {
    let single = LessonPickerGridLayout.frame(for: LessonPickerGridPlacement(itemIndex: 0, row: 0,
                                                                             column: 1,
                                                                             columnSpan: 1),
                                              columnWidth: 84,
                                              tileHeight: 84,
                                              spacing: 8)
    XCTAssertEqual(single, CGRect(x: 92, y: 0, width: 84, height: 84))

    let wide = LessonPickerGridLayout.frame(for: LessonPickerGridPlacement(itemIndex: 1, row: 1,
                                                                           column: 2,
                                                                           columnSpan: 2),
                                            columnWidth: 84,
                                            tileHeight: 84,
                                            spacing: 8)
    XCTAssertEqual(wide, CGRect(x: 184, y: 92, width: 176, height: 84))

    XCTAssertEqual(LessonPickerGridLayout.totalHeight(rowCount: 3, tileHeight: 84, spacing: 8),
                   268)
  }
}
