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
import XCTest

final class SettingsTest: XCTestCase {
  private let legacyKey = "showSRSLevelIndicator"
  private let styleKey = #keyPath(Settings.srsLevelIndicatorStyle)

  private var savedLegacyValue: Any?
  private var savedStyleValue: Any?

  override func setUp() {
    super.setUp()
    savedLegacyValue = UserDefaults.standard.object(forKey: legacyKey)
    savedStyleValue = UserDefaults.standard.object(forKey: styleKey)
    UserDefaults.standard.removeObject(forKey: legacyKey)
    UserDefaults.standard.removeObject(forKey: styleKey)
  }

  override func tearDown() {
    if let savedLegacyValue {
      UserDefaults.standard.set(savedLegacyValue, forKey: legacyKey)
    } else {
      UserDefaults.standard.removeObject(forKey: legacyKey)
    }
    if let savedStyleValue {
      UserDefaults.standard.set(savedStyleValue, forKey: styleKey)
    } else {
      UserDefaults.standard.removeObject(forKey: styleKey)
    }
    super.tearDown()
  }

  func testMigrateLegacyArchivedTruePreservesDots() throws {
    let archived = try NSKeyedArchiver.archivedData(withRootObject: true,
                                                    requiringSecureCoding: true)
    UserDefaults.standard.set(archived, forKey: legacyKey)

    Settings.migrate()

    XCTAssertEqual(Settings.srsLevelIndicatorStyle, .dots)
    XCTAssertNil(UserDefaults.standard.object(forKey: legacyKey))
  }

  func testMigrateLegacyRawBoolTruePreservesDots() {
    UserDefaults.standard.set(true, forKey: legacyKey)

    Settings.migrate()

    XCTAssertEqual(Settings.srsLevelIndicatorStyle, .dots)
    XCTAssertNil(UserDefaults.standard.object(forKey: legacyKey))
  }

  func testMigrateLegacyArchivedFalseLeavesNone() throws {
    let archived = try NSKeyedArchiver.archivedData(withRootObject: false,
                                                    requiringSecureCoding: true)
    UserDefaults.standard.set(archived, forKey: legacyKey)

    Settings.migrate()

    XCTAssertEqual(Settings.srsLevelIndicatorStyle, .none)
    XCTAssertNil(UserDefaults.standard.object(forKey: legacyKey))
  }

  func testMigrateDoesNotOverwriteExistingStyle() throws {
    for existingStyle in SRSLevelIndicatorStyle.allCases {
      UserDefaults.standard.removeObject(forKey: styleKey)
      Settings.srsLevelIndicatorStyle = existingStyle
      let archived = try NSKeyedArchiver.archivedData(withRootObject: true,
                                                      requiringSecureCoding: true)
      UserDefaults.standard.set(archived, forKey: legacyKey)

      Settings.migrate()

      XCTAssertEqual(Settings.srsLevelIndicatorStyle, existingStyle)
      XCTAssertNil(UserDefaults.standard.object(forKey: legacyKey))
    }
  }

  func testDotsSettingPreservedAcrossMigrate() {
    Settings.srsLevelIndicatorStyle = .dots
    Settings.migrate()
    XCTAssertEqual(Settings.srsLevelIndicatorStyle, .dots)
  }
}
