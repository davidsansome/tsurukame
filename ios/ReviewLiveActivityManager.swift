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

#if targetEnvironment(macCatalyst)
  // Live Activities aren't available on Mac Catalyst.
  @available(iOS 16.2, *)
  @MainActor
  final class ReviewLiveActivityManager {
    static let shared = ReviewLiveActivityManager()
    static var areActivitiesEnabled: Bool { false }

    func setProgress(sessionID _: UUID, completed _: Int, total _: Int) {}
    func end(sessionID _: UUID? = nil) {}
    func endAllSynchronously() {}
  }
#else
  import ActivityKit

  /// Shows review progress on the Lock Screen and Dynamic Island. The activity is started with the
  /// first progress update of a session, but is only refreshed when the app leaves the foreground,
  /// since nobody can see it before then.
  @available(iOS 16.2, *)
  @MainActor
  final class ReviewLiveActivityManager {
    static let shared = ReviewLiveActivityManager()

    static var areActivitiesEnabled: Bool {
      ActivityAuthorizationInfo().areActivitiesEnabled
    }

    private var activity: Activity<ReviewLiveActivityAttributes>?
    private var activeSessionID: UUID?
    private var dismissedSessionID: UUID?
    private var state = ReviewLiveActivityAttributes.ContentState(completed: 0, total: 0)
    private var observer: NSObjectProtocol?
    private var stateUpdatesTask: Task<Void, Never>?

    func setProgress(sessionID: UUID, completed: Int, total: Int) {
      guard Settings.reviewLiveActivity, total > 0, sessionID != dismissedSessionID else { return }
      state = .init(completed: completed, total: total)
      activeSessionID = sessionID
      if activity == nil { start(sessionID: sessionID) }
    }

    /// Ends the current review activity, or every review activity when `sessionID` is nil (e.g.
    /// cleaning up ones left behind after a crash). Local state and the list of activities to end
    /// are snapshotted synchronously so a new session starting immediately afterward cannot be
    /// torn down by an in-flight cleanup task.
    func end(sessionID: UUID? = nil) {
      if let sessionID, sessionID != activeSessionID {
        if sessionID == dismissedSessionID { dismissedSessionID = nil }
        return
      }
      clearLocalState()
      let activitiesToEnd = Activity<ReviewLiveActivityAttributes>.activities
      guard !activitiesToEnd.isEmpty else { return }
      Task.detached {
        for activity in activitiesToEnd {
          await activity.end(nil, dismissalPolicy: .immediate)
        }
      }
    }

    /// Best-effort synchronous cleanup for `applicationWillTerminate`.
    func endAllSynchronously() {
      clearLocalState()
      let activitiesToEnd = Activity<ReviewLiveActivityAttributes>.activities
      guard !activitiesToEnd.isEmpty else { return }
      let semaphore = DispatchSemaphore(value: 0)
      Task.detached {
        for activity in activitiesToEnd {
          await activity.end(nil, dismissalPolicy: .immediate)
        }
        semaphore.signal()
      }
      _ = semaphore.wait(timeout: .now() + 0.5)
    }

    private func start(sessionID: UUID) {
      guard ActivityAuthorizationInfo().areActivitiesEnabled,
            let activity = try? Activity.request(attributes: ReviewLiveActivityAttributes(),
                                                 content: ActivityContent(state: state,
                                                                          staleDate: nil))
      else { return }
      self.activity = activity
      activeSessionID = sessionID
      if let observer { NotificationCenter.default.removeObserver(observer) }
      observer = NotificationCenter.default
        .addObserver(forName: UIApplication.willResignActiveNotification, object: nil,
                     queue: .main) { [weak self] _ in
          Task { @MainActor in self?.refresh() }
        }
      stateUpdatesTask?.cancel()
      stateUpdatesTask = Task { @MainActor [weak self] in
        for await activityState in activity.activityStateUpdates {
          guard let self, self.activity?.id == activity.id else { break }
          switch activityState {
          case .dismissed:
            self.dismissedSessionID = self.activeSessionID
            self.clearActivityTracking()
            return
          case .ended:
            self.clearActivityTracking()
            return
          default:
            break
          }
        }
      }
    }

    private func refresh() {
      // The setting was turned off during the session.
      guard Settings.reviewLiveActivity else {
        end()
        return
      }
      guard let activity else { return }
      let content = ActivityContent(state: state, staleDate: nil)
      var taskID = UIBackgroundTaskIdentifier.invalid
      let endTask: @MainActor () -> Void = {
        guard taskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(taskID)
        taskID = .invalid
      }
      taskID = UIApplication.shared
        .beginBackgroundTask(withName: "ReviewLiveActivityRefresh") {
          endTask()
        }
      Task { @MainActor in
        await activity.update(content)
        endTask()
      }
    }

    private func clearActivityTracking() {
      if let observer { NotificationCenter.default.removeObserver(observer) }
      observer = nil
      stateUpdatesTask?.cancel()
      stateUpdatesTask = nil
      activity = nil
    }

    private func clearLocalState() {
      clearActivityTracking()
      activeSessionID = nil
      dismissedSessionID = nil
    }
  }
#endif
