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

import ActivityKit
import SwiftUI
import WidgetKit

@main
struct ReviewLiveActivityWidget: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: ReviewLiveActivityAttributes.self) { context in
      let total = max(context.state.total, 1)
      let completed = min(max(context.state.completed, 0), total)
      VStack(alignment: .leading, spacing: 8) {
        Text("Reviews").font(.headline)
        ProgressView(value: Double(completed), total: Double(total))
        Text("\(completed) of \(total) completed")
          .font(.subheadline)
          .monospacedDigit()
      }
      .padding()
    } dynamicIsland: { context in
      let total = max(context.state.total, 1)
      let completed = min(max(context.state.completed, 0), total)
      let progressAccessibilityLabel = "\(completed) of \(total) reviews completed"
      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) { Text("Reviews").font(.headline) }
        DynamicIslandExpandedRegion(.trailing) {
          Text("\(completed)/\(total)")
            .font(.headline)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .accessibilityLabel(progressAccessibilityLabel)
        }
        DynamicIslandExpandedRegion(.bottom) {
          ProgressView(value: Double(completed), total: Double(total))
        }
      } compactLeading: {
        Image(systemName: "checkmark.circle")
          .accessibilityHidden(true)
      } compactTrailing: {
        Text("\(completed)/\(total)")
          .font(.caption2)
          .monospacedDigit()
          .lineLimit(1)
          .minimumScaleFactor(0.6)
          .accessibilityLabel(progressAccessibilityLabel)
      } minimal: {
        Text("\(completed)")
          .font(.caption2)
          .monospacedDigit()
          .lineLimit(1)
          .minimumScaleFactor(0.5)
          .accessibilityLabel(progressAccessibilityLabel)
      }
    }
  }
}
