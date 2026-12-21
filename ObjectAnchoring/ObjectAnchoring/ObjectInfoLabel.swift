import SwiftUI

/// Data shown in the floating label above a tracked object.
@MainActor
@Observable
final class ObjectLabelModel {
    let name: String
    var isTracked = true
    var showsDetails = false
    var positionText = "–"
    var isMetricPose = false
    var showsTapHint = true
    /// Caption shown when the object isn't currently tracked.
    var notTrackedText = "Last seen here"

    init(name: String) {
        self.name = name
    }
}

/// SwiftUI label attached above a tracked object ("Add attachments to the model").
struct ObjectInfoLabel: View {
    let model: ObjectLabelModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(model.name, systemImage: model.isTracked ? "scope" : "eye.slash")
                .font(.title3.bold())

            if !model.isTracked {
                Text(model.notTrackedText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if model.showsDetails {
                Text(model.isMetricPose ? "Metric position (m, from origin)" : "Position (m, from origin)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(model.positionText)
                    .font(.body.monospacedDigit())
            } else if model.showsTapHint {
                Text("Tap the object for details")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .glassBackgroundEffect()
    }
}
