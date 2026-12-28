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

import Reachability
import XCTest

final class SystemFontDownloadErrorTest: XCTestCase {
  func testCellularFailureReturnsCellularNotSupported() {
    let underlying = NSError(domain: "CoreText",
                             code: -1,
                             userInfo: [
                               NSLocalizedDescriptionKey: "Font asset catalog download failed.",
                             ])
    let error = Font.classifySystemFontError(matched: false,
                                             underlyingError: underlying,
                                             reachabilityStatus: .ReachableViaWWAN)
    XCTAssertEqual(error, .cellularNotSupported)
    XCTAssertEqual(error.alertTitle, "Wi-Fi Required")
    XCTAssertTrue(error.localizedDescription.contains("Wi-Fi"))
  }

  func testOfflineFailureReturnsOffline() {
    let error = Font.classifySystemFontError(matched: false,
                                             underlyingError: nil,
                                             reachabilityStatus: .NotReachable)
    XCTAssertEqual(error, .offline)
    XCTAssertEqual(error.alertTitle, "No Internet Connection")
    XCTAssertTrue(error.localizedDescription.contains("Wi-Fi"))
  }

  func testWiFiServerErrorIncludesUnderlyingDescription() {
    let underlying = NSError(domain: "CoreText",
                             code: -1,
                             userInfo: [
                               NSLocalizedDescriptionKey: "Font asset catalog download failed.",
                             ])
    let error = Font.classifySystemFontError(matched: false,
                                             underlyingError: underlying,
                                             reachabilityStatus: .ReachableViaWiFi)
    XCTAssertEqual(error,
                   .catalogOrServerFailure(underlyingDescription: "Font asset catalog download failed."))
    XCTAssertEqual(error.alertTitle, "Error downloading font")
    XCTAssertTrue(error.localizedDescription.contains("Apple's servers"))
    XCTAssertTrue(error.localizedDescription.contains("Font asset catalog download failed."))
  }

  func testWiFiUnmatchedWithoutUnderlyingErrorReturnsFontUnavailable() {
    let error = Font.classifySystemFontError(matched: false,
                                             underlyingError: nil,
                                             reachabilityStatus: .ReachableViaWiFi)
    XCTAssertEqual(error, .fontUnavailableOnDevice)
    XCTAssertEqual(error.alertTitle, "Error downloading font")
    XCTAssertTrue(error.localizedDescription.contains("Wi-Fi"))
  }

  func testMatchedButNotLoadedReturnsActivationPendingEvenOnCellular() {
    let error = Font.classifySystemFontError(matched: true,
                                             underlyingError: nil,
                                             reachabilityStatus: .ReachableViaWWAN)
    XCTAssertEqual(error, .activationPending)
    XCTAssertEqual(error.alertTitle, "Font Activation Pending")
    XCTAssertTrue(error.localizedDescription.contains("activating"))
  }

  func testCouldNotStartHasClearMessage() {
    let error = SystemFontDownloadError.couldNotStart
    XCTAssertEqual(error.alertTitle, "Error downloading font")
    XCTAssertFalse(error.localizedDescription.isEmpty)
  }
}
