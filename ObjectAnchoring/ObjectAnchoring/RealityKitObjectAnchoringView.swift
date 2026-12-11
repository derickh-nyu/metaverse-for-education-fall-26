import ARKit
import RealityKit
import SwiftUI

/// Object anchoring with RealityKit, following "Using a reference object with RealityKit":
/// an AnchorEntity with a `.referenceObject` target follows the real object automatically.
/// A SpatialTrackingSession asks for authorization so the anchor transforms are available.
///
/// This is the same thing the Anchoring component (Target: Object) does in Reality Composer Pro.
///
/// An AnchorEntity hides its children whenever the object is lost. To keep the virtual content
/// where the object was last seen, the content lives in a separate "pinned" entity that copies
/// the anchor's world transform every frame while the object is anchored.
struct RealityKitObjectAnchoringView: View {
    @Environment(AppModel.self) private var appModel

    /// One object anchor plus the content that follows it.
    @MainActor
    final class PinnedContent {
        let name: String
        let anchor: AnchorEntity
        let holder = Entity()
        let label = Entity()
        var hasPose = false

        init(name: String, anchor: AnchorEntity) {
            self.name = name
            self.anchor = anchor
            holder.name = name
        }
    }

    @State private var spatialTrackingSession = SpatialTrackingSession()
    @State private var pinned: [PinnedContent] = []
    @State private var anchoredStateSubscription: EventSubscription?
    @State private var updateSubscription: EventSubscription?

    var body: some View {
        RealityView { content in
            let loader = appModel.referenceObjectLoader
            appModel.detectionCount = 0
            await loader.loadBuiltInReferenceObjects(highFrameRate: false)
            guard !loader.objects.isEmpty else {
                appModel.status = "No reference objects loaded. Add a .referenceobject to the app, or tap + to import one."
                return
            }

            // "Access the transform with a tracking session".
            let configuration = SpatialTrackingSession.Configuration(tracking: [.object])
            let unavailable = await spatialTrackingSession.run(configuration)
            let objectTrackingUnavailable = unavailable?.anchor.contains(.object) ?? false
            if objectTrackingUnavailable {
                appModel.status = "Object anchoring isn't available here (the Simulator can't track objects) or permission was denied."
            }

            for object in loader.objects {
                // Create an object-anchoring entity from the reference object file.
                let source = AnchoringComponent.ObjectAnchoringSource(object.url)
                let anchor = AnchorEntity(.referenceObject(from: source),
                                          trackingMode: .continuous,
                                          physicsSimulation: .none)
                anchor.name = object.name
                let item = PinnedContent(name: object.name, anchor: anchor)

                // Content goes on the pinned holder, hidden until the object is first found.
                item.holder.isEnabled = false
                addOverlay(to: item.holder, style: appModel.overlayStyle)

                var labelHeight: Float = 0.15
                if let template = loader.models[object.id] {
                    labelHeight = template.visualBounds(relativeTo: nil).max.y + 0.08
                }
                let labelModel = ObjectLabelModel(name: object.name)
                labelModel.showsTapHint = false   // tapping is shown in the ARKit mode
                item.label.components.set(ViewAttachmentComponent(rootView: ObjectInfoLabel(model: labelModel)))
                item.label.components.set(BillboardComponent())
                item.label.position = [0, labelHeight, 0]
                item.label.isEnabled = appModel.showsInfoLabels
                item.holder.addChild(item.label)

                content.add(anchor)
                content.add(item.holder)
                pinned.append(item)
            }

            let names = loader.objects.map(\.name).joined(separator: ", ")
            if !objectTrackingUnavailable {
                appModel.status = "Looking for: \(names). Look at the object."
            }

            // Every frame: copy the pose of anchored objects onto their content.
            updateSubscription = content.subscribe(to: SceneEvents.Update.self) { _ in
                MainActor.assumeIsolated {
                    for item in pinned where item.anchor.isAnchored {
                        item.holder.setTransformMatrix(item.anchor.transformMatrix(relativeTo: nil), relativeTo: nil)
                        if !item.hasPose {
                            item.hasPose = true
                            appModel.detectionCount += 1
                            item.holder.isEnabled = appModel.showsVirtualContent
                        }
                    }
                }
            }

            anchoredStateSubscription = content.subscribe(to: SceneEvents.AnchoredStateChanged.self) { _ in
                Task { @MainActor in
                    let found = pinned.filter { $0.anchor.isAnchored }.map(\.name)
                    if !found.isEmpty {
                        appModel.status = "Anchored: \(found.sorted().joined(separator: ", "))"
                    } else if pinned.contains(where: \.hasPose) {
                        appModel.status = "Object not in view. Virtual content stays where it was last seen."
                    } else {
                        appModel.status = "Looking for: \(names). Look at the object."
                    }
                }
            }
        }
        .onChange(of: appModel.overlayStyle) { _, style in
            pinned.forEach { addOverlay(to: $0.holder, style: style) }
        }
        .onChange(of: appModel.showsInfoLabels) { _, shows in
            pinned.forEach { $0.label.isEnabled = shows }
        }
        .onChange(of: appModel.showsVirtualContent) { _, shows in
            pinned.forEach { $0.holder.isEnabled = shows && $0.hasPose }
        }
        .onDisappear {
            spatialTrackingSession = SpatialTrackingSession()
        }
    }

    /// Replaces the overlay model under an object's content holder.
    private func addOverlay(to holder: Entity, style: AppModel.OverlayStyle) {
        holder.findEntity(named: "Overlay")?.removeFromParent()
        let loader = appModel.referenceObjectLoader
        guard let object = loader.objects.first(where: { $0.name == holder.name }),
              let template = loader.models[object.id],
              let model = ObjectOverlay.makeModel(from: template, style: style)
        else { return }
        model.name = "Overlay"
        holder.addChild(model)
    }
}
