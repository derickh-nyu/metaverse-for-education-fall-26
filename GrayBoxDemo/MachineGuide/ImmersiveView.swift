import SwiftUI
import RealityKit

/// Labels follow the REAL tracked object.
///
/// `appModel.tracker.machineRoot` is moved by ARKit object tracking to the physical
/// object's pose. Every label is a child of it, so they move with the object.
/// Which labels appear, and where, comes from ObjectGuides.swift.
///
/// On the Simulator (no object tracking) the tracker shows the scanned model instead.
struct ImmersiveView: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        RealityView { content, attachments in
            let machine = appModel.tracker.machineRoot
            content.add(machine)

            // Rebuild the labels each time the space opens, so reopening doesn't duplicate them.
            machine.findEntity(named: "Labels")?.removeFromParent()
            let labels = Entity()
            labels.name = "Labels"
            machine.addChild(labels)

            placeLabels(attachments: attachments)
        } update: { _, attachments in
            // Re-runs when a new object is found or its bounding box changes.
            placeLabels(attachments: attachments)
        } attachments: {
            ForEach(appModel.tracker.activeGuide?.labels ?? []) { label in
                Attachment(id: label.id) {
                    InfoLabel(label: label)
                }
            }
        }
        .task {
            await appModel.tracker.run()
        }
        .onDisappear {
            appModel.tracker.stop()
        }
    }

    /// Puts an arrow and a label at each spot in the current object's guide.
    /// Spots are fractions of the object's bounding box, so they fit whatever object you trained.
    private func placeLabels(attachments: RealityViewAttachments) {
        let tracker = appModel.tracker
        guard let container = tracker.machineRoot.findEntity(named: "Labels") else { return }
        let guideLabels = tracker.activeGuide?.labels ?? []

        // Remove labels that belonged to a previously shown object.
        let ids = Set(guideLabels.map(\.id))
        for child in Array(container.children) where !ids.contains(child.name) {
            child.removeFromParent()
        }

        for label in guideLabels {
            var group = container.findEntity(named: label.id)
            if group == nil {
                let newGroup = Entity()
                newGroup.name = label.id
                newGroup.addChild(makeArrow())
                container.addChild(newGroup)
                group = newGroup
            }
            guard let group else { continue }
            if let view = attachments.entity(for: label.id), view.parent != group {
                view.name = "Label"
                group.addChild(view)
            }

            // The point on the object, and the outward direction the label sits in.
            let point = tracker.objectCenter + label.spot * tracker.objectExtent / 2
            let direction = length(label.spot) > 0.001 ? normalize(label.spot) : [0, 1, 0]

            if let arrow = group.findEntity(named: "Arrow") {
                arrow.position = point + direction * 0.03
                // A cone points up (+y) by default; turn it to point back at the object.
                arrow.orientation = simd_quatf(from: [0, 1, 0], to: -direction)
            }
            // Side labels go further out, since labels are wider than they are tall.
            group.findEntity(named: "Label")?.position = point + direction * (0.1 + abs(direction.x) * 0.12)
        }
    }

    private func makeArrow() -> Entity {
        let arrow = ModelEntity(
            mesh: .generateCone(height: 0.035, radius: 0.012),
            materials: [SimpleMaterial(color: .systemYellow, isMetallic: false)]
        )
        arrow.name = "Arrow"
        return arrow
    }
}

/// A floating glass label with an icon.
struct InfoLabel: View {
    let label: GuideLabel

    var body: some View {
        Label(label.text, systemImage: label.icon)
            .font(.title2)
            .foregroundStyle(label.color)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .glassBackgroundEffect()
    }
}
