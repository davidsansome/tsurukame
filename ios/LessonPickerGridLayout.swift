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
import Foundation

struct LessonPickerGridPlacement: Equatable {
  let itemIndex: Int
  let row: Int
  let column: Int
  let columnSpan: Int
}

struct LessonPickerGridLayoutResult: Equatable {
  let placements: [LessonPickerGridPlacement]
  let rowCount: Int
}

enum LessonPickerGridLayout {
  /// Threshold above which a tile expands to span two columns: when the unscaled Japanese text
  /// exceeds this multiple of a single tile's inner text width (i.e. would shrink below ~0.74x).
  static let wideTileWidthMultiplier: CGFloat = 1.35

  static func columnSpan(textWidth: CGFloat,
                         singleTileInnerWidth: CGFloat,
                         columns: Int) -> Int {
    guard columns >= 2, singleTileInnerWidth > 0 else {
      return 1
    }
    return textWidth > singleTileInnerWidth * wideTileWidthMultiplier ? 2 : 1
  }

  /// Packs height-1 items with 1- or 2-column spans into a grid using dense backfill
  /// (`grid-auto-flow: dense`): when a 2-column item does not fit at the end of a row, it starts a
  /// new row and a subsequent 1-column item backfills the remaining slot.
  ///
  /// The returned `placements` are ordered by `itemIndex` (`placements[i].itemIndex == i`).
  static func pack(spans: [Int], columns: Int) -> LessonPickerGridLayoutResult {
    guard !spans.isEmpty else {
      return LessonPickerGridLayoutResult(placements: [], rowCount: 0)
    }

    let safeColumns = max(1, columns)
    var rowUsed = [Int]()
    var firstOpenRow = 0
    var placements = [LessonPickerGridPlacement]()
    placements.reserveCapacity(spans.count)

    for (itemIndex, rawSpan) in spans.enumerated() {
      let span = max(1, min(rawSpan, safeColumns))
      var targetRow: Int?
      for row in firstOpenRow ..< rowUsed.count where rowUsed[row] + span <= safeColumns {
        targetRow = row
        break
      }

      if let row = targetRow {
        let column = rowUsed[row]
        rowUsed[row] += span
        placements.append(LessonPickerGridPlacement(itemIndex: itemIndex,
                                                    row: row,
                                                    column: column,
                                                    columnSpan: span))
        while firstOpenRow < rowUsed.count, rowUsed[firstOpenRow] >= safeColumns {
          firstOpenRow += 1
        }
      } else {
        let row = rowUsed.count
        rowUsed.append(span)
        placements.append(LessonPickerGridPlacement(itemIndex: itemIndex,
                                                    row: row,
                                                    column: 0,
                                                    columnSpan: span))
        if firstOpenRow == row, span >= safeColumns {
          firstOpenRow += 1
        }
      }
    }

    return LessonPickerGridLayoutResult(placements: placements, rowCount: rowUsed.count)
  }

  static func frame(for placement: LessonPickerGridPlacement,
                    columnWidth: CGFloat,
                    tileHeight: CGFloat,
                    spacing: CGFloat) -> CGRect {
    let x = CGFloat(placement.column) * (columnWidth + spacing)
    let y = CGFloat(placement.row) * (tileHeight + spacing)
    let width = CGFloat(placement.columnSpan) * columnWidth +
      CGFloat(placement.columnSpan - 1) * spacing
    return CGRect(x: x, y: y, width: width, height: tileHeight)
  }

  static func totalHeight(rowCount: Int, tileHeight: CGFloat, spacing: CGFloat) -> CGFloat {
    guard rowCount > 0 else { return 0 }
    return CGFloat(rowCount) * tileHeight + CGFloat(rowCount - 1) * spacing
  }
}
