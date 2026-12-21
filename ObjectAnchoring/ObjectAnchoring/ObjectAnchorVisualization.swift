import ARKit
import RealityKit
import SwiftUI

/// Everything drawn for one tracked object (ARKit path), in the object's own coordinate space:
/// the model overlay, a floating label, and an invisible collider for taps and physics.
///
/// Mirrors `ObjectAnchorVisualization` in Apple's "Exploring object tracking with ARKit" sample.
@MainActor
final class ObjectAnchorVisualization {
    /// Root entity; its transform follows the ObjectAnchor.
    let entity = Entity()

    private let template: Entity?
    private let center: SIMD3<Float>
    private let extent: SIMD3<Float>
    private let overlayRoot = Entity()
    private let labelEntity = Entity()
    let labelModel: ObjectLabelModel

    private(set) var isTracked = true
    private var hasPose = false

    convenience init(for anchor: ObjectAnchor,
                     model template: Entity?,
                     overlayStyle: AppModel.OverlayStyle,
                     showsLabel: Bool) {
        self.init(name: anchor.referenceObject.name,
                  center: anchor.boundingBox.center,
                  extent: anchor.boundingBox.extent,
                  model: template,
                  overlayStyle: overlayStyle,
                  showsLabel: showsLabel)
    }

    init(name: String,
         center: SIMD3<Float>,
         extent: SIMD3<Float>,
         model template: Entity?,
         overlayStyle: AppModel.OverlayStyle,
         showsLabel: Bool) {
        self.template = template
        self.center = center
        self.extent = extent
        labelModel = ObjectLabelModel(name: name)
        entity.name = "Object: \(name)"

        // Interaction ("Configure interaction with gestures" + "Set up collision and physics"):
        // a collider the size of the object, so it can be tapped, highlights on gaze,
        // and balls dropped from the control window bounce off it.
        // The overlay root holds the collider, so the gaze highlight (HoverEffectComponent)
        // lights up the overlay model drawn under it.
        let shape = ShapeResource.generateBox(size: extent).offsetBy(translation: center)
        overlayRoot.components.set(CollisionComponent(shapes: [shape]))
        overlayRoot.components.set(InputTargetComponent(allowedInputTypes: .all))
        overlayRoot.components.set(HoverEffectComponent())
        overlayRoot.components.set(PhysicsBodyComponent(massProperties: .default,
                                                        material: .generate(friction: 0.6, restitution: 0.5),
                                                        mode: .kinematic))
        entity.addChild(overlayRoot)
        apply(style: overlayStyle)

        // Label above the object, always facing the viewer.
        labelEntity.components.set(ViewAttachmentComponent(rootView: ObjectInfoLabel(model: labelModel)))
        labelEntity.components.set(BillboardComponent())
        labelEntity.position = center + [0, extent.y / 2 + 0.08, 0]
        labelEntity.isEnabled = showsLabel
        entity.addChild(labelEntity)
    }

    /// A stand-in that isn't attached to a real object (test mode).
    func markAsTestObject(at position: SIMD3<Float>) {
        entity.position = position
        hasPose = true
        isTracked = false
        labelModel.isTracked = false
        labelModel.notTrackedText = "Test object (no real object detected)"
        labelModel.showsTapHint = true
    }

    /// Rebuilds the overlay in a new style.
    func apply(style: AppModel.OverlayStyle) {
        for child in Array(overlayRoot.children) { child.removeFromParent() }
        if let template {
            if let model = ObjectOverlay.makeModel(from: template, style: style) {
                overlayRoot.addChild(model)
            }
        } else if style != .hidden {
            // No USDZ in the reference object: show its bounding box instead.
            overlayRoot.addChild(ObjectOverlay.makeBoxWireframe(center: center, extent: extent))
        }
    }

    func setShowsLabel(_ showsLabel: Bool) {
        labelEntity.isEnabled = showsLabel
    }

    func toggleDetails() {
        labelModel.showsDetails.toggle()
    }

    /// Shows or hides all of this object's virtual content.
    func setVisible(_ visible: Bool) {
        entity.isEnabled = visible
    }

    /// The object was lost: keep the content where the object was last seen.
    func markLost() {
        isTracked = false
        labelModel.isTracked = false
    }

    /// Called for `.added` and `.updated` events.
    func update(with anchor: ObjectAnchor, showsMetricPose: Bool) {
        isTracked = anchor.isTracked
        labelModel.isTracked = anchor.isTracked

        // Follow the object while it's tracked. When it isn't, keep the last good pose,
        // so the content stays where the object was last seen.
        guard anchor.isTracked || !hasPose else { return }
        entity.transform = Transform(matrix: anchor.originFromAnchorTransform)
        hasPose = true

        let (position, isMetric) = Self.position(of: anchor, metric: showsMetricPose)
        let text = String(format: "x %.2f   y %.2f   z %.2f", position.x, position.y, position.z)
        if labelModel.positionText != text { labelModel.positionText = text }
        if labelModel.isMetricPose != isMetric { labelModel.isMetricPose = isMetric }
    }

    /// Top of the object in world space (where dropped balls start).
    var topCenterInWorld: SIMD3<Float> {
        entity.convert(position: center + [0, extent.y / 2, 0], to: nil)
    }

    /// Rendered pose by default. With the visionOS 27 SDK, the metric pose from the
    /// coordinate-space correction API: `.rendered` keeps content visually aligned,
    /// `.none` is the true metric position for measuring.
    private static func position(of anchor: ObjectAnchor, metric: Bool) -> (SIMD3<Float>, Bool) {
        #if VISIONOS_27_SDK
        if metric {
            let metricSpace = anchor.coordinateSpace(correction: .none)
            let column = metricSpace.ancestorFromSpaceTransformFloat().columns.3
            return ([column.x, column.y, column.z], true)
        }
        #endif
        let column = anchor.originFromAnchorTransform.columns.3
        return ([column.x, column.y, column.z], false)
    }
}
