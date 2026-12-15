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
import PromiseKit
import Reachability
import WaniKaniAPI

#if !DEBUG && !TSURUKAME_CONFIG_DEVELOPER_DEBUG

  // In release mode this class does nothing.
  @objc(TKMScreenshotter)
  @objcMembers
  class Screenshotter: NSObject {
    static let isActive = false
    class func setUp() {}
    static func createLocalCachingClient(client: WaniKaniAPIClient,
                                         reachability: Reachability) -> LocalCachingClient {
      LocalCachingClient(client: client, reachability: reachability)
    }
  }

#else

  // In debug mode this class detects whether the app is being run under "fastlane snapshot", and
  // if so will provide a LocalCachingClient that returns fake data for taking screenshots for the
  // app store.
  @objc(TKMScreenshotter)
  @objcMembers
  class Screenshotter: NSObject {
    static let isActive: Bool = UserDefaults.standard.bool(forKey: "FASTLANE_SNAPSHOT")

    class func setUp() {
      if isActive {
        if ProcessInfo.processInfo.arguments.contains("ResetUserDefaults") {
          // We're run again after testing finishes to remove the dummy user.
          Settings.userApiToken = ""
          Settings.userEmailAddress = ""
        } else {
          // Pretend there's a logged in user.
          Settings.userApiToken = "dummy"
          Settings.userEmailAddress = "dummy"
          Settings.srsLevelIndicatorStyle = .bubble
        }
      }
    }

    static func createLocalCachingClient(client: WaniKaniAPIClient,
                                         reachability: Reachability) -> LocalCachingClient {
      isActive ? FakeLocalCachingClient(client: client, reachability: reachability)
        : LocalCachingClient(client: client, reachability: reachability)
    }
  }
#endif
