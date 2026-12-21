import RealityKit
import SwiftUI

/// Builds what is drawn over a tracked object: the reference object's USDZ model in the chosen
/// style, or a bounding-box wireframe when the reference object has no USDZ inside it.
@MainActor
enum ObjectOverlay {
    /// Returns a styled copy of the USDZ model, or nil for `.hidden`.
    static func makeModel(from template: Entity, style: AppModel.OverlayStyle) -> Entity? {
        switch style {
        case .hidden:
            return nil
        case .translucent:
            let model = template.clone(recursive: true)
            model.components.set(OpacityComponent(opacity: 0.4))
            return model
        case .occlusion:
            // "Add occlusion to your object": swap every material for OcclusionMaterial so the
            // real object correctly hides virtual content that passes behind it.
            let model = template.clone(recursive: true)
            model.forEachDescendant { entity in
                guard var modelComponent = entity.components[ModelComponent.self] else { return }
                modelComponent.materials = modelComponent.materials.map { _ in OcclusionMaterial() }
                entity.components.set(modelComponent)
            }
            return model
        }
    }

    /// Thin cyan edges around the object's bounding box (fallback when there's no USDZ).
    static func makeBoxWireframe(center: SIMD3<Float>, extent: SIMD3<Float>) -> Entity {
        let root = Entity()
        root.position = center
        let thickness: Float = 0.003
        let material = UnlitMaterial(color: .cyan)
        let half = extent / 2

        func addEdge(size: SIMD3<Float>, at position: SIMD3<Float>) {
            let edge = ModelEntity(mesh: .generateBox(size: size), materials: [material])
            edge.position = position
            root.addChild(edge)
        }
        for y in [-half.y, half.y] {
            for z in [-half.z, half.z] { addEdge(size: [extent.x, thickness, thickness], at: [0, y, z]) }
        }
        for x in [-half.x, half.x] {
            for z in [-half.z, half.z] { addEdge(size: [thickness, extent.y, thickness], at: [x, 0, z]) }
        }
        for x in [-half.x, half.x] {
            for y in [-half.y, half.y] { addEdge(size: [thickness, thickness, extent.z], at: [x, y, 0]) }
        }
        return root
    }
}

extension Entity {
    /// Calls `body` on this entity and all of its descendants.
    func forEachDescendant(_ body: (Entity) -> Void) {
        body(self)
        for child in children {
            child.forEachDescendant(body)
        }
    }

    /// True if `entity` is this entity or one of its descendants.
    func isAncestor(of entity: Entity) -> Bool {
        var current: Entity? = entity
        while let candidate = current {
            if candidate === self { return true }
            current = candidate.parent
        }
        return false
    }
}
