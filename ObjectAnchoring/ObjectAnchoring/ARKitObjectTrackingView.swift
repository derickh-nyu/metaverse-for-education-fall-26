import ARKit
import RealityKit
import SwiftUI

/// Object tracking with ARKit, following "Using a reference object with ARKit in visionOS":
///   1. load reference objects  2. request world-sensing authorization
///   3. run an ObjectTrackingProvider in an ARKitSession  4. handle anchor updates.
struct ARKitObjectTrackingView: View {
    @Environment(AppModel.self) private var appModel

    @State private var root = Entity()
    @State private var arkitSession = ARKitSession()
    /// One visualization per reference object (not per anchor), so content that stays behind
    /// after the object is lost is reused when the object is found again.
    @State private var visualizations: [UUID: ObjectAnchorVisualization] = [:]
    @State private var testObject: ObjectAnchorVisualization?

    var body: some View {
        RealityView { content in
            content.add(root)
        }
        // Tapping a tracked object shows or hides its details.
        .gesture(
            SpatialTapGesture()
                .targetedToAnyEntity()
                .onEnded { value in
                    allVisualizations
                        .first { $0.entity.isAncestor(of: value.entity) }?
                        .toggleDetails()
                }
        )
        .task {
            await runObjectTracking()
        }
        .onChange(of: appModel.overlayStyle) { _, style in
            allVisualizations.forEach { $0.apply(style: style) }
        }
        .onChange(of: appModel.showsInfoLabels) { _, shows in
            allVisualizations.forEach { $0.setShowsLabel(shows) }
        }
        .onChange(of: appModel.showsVirtualContent) { _, shows in
            allVisualizations.forEach { $0.setVisible(shows) }
        }
        .onChange(of: appModel.testObjectRequest) {
            toggleTestObject()
        }
        .onChange(of: appModel.dropBallRequest) {
            dropBall()
        }
        .onDisappear {
            arkitSession.stop()
        }
    }

    /// Real detections plus the test object, if placed.
    private var allVisualizations: [ObjectAnchorVisualization] {
        Array(visualizations.values) + (testObject.map { [$0] } ?? [])
    }

    private func runObjectTracking() async {
        let loader = appModel.referenceObjectLoader
        appModel.detectionCount = 0

        // 1. Reference objects from the app bundle (plus any imported with the + button).
        await loader.loadBuiltInReferenceObjects(highFrameRate: appModel.highFrameRateTracking)
        let referenceObjects = loader.objects.map(\.referenceObject)
        guard !referenceObjects.isEmpty else {
            appModel.status = "No reference objects loaded. Add a .referenceobject to the app, or tap + to import one."
            return
        }

        guard ObjectTrackingProvider.isSupported else {
            appModel.status = "Object tracking isn't supported here. The Simulator can't track objects: run on Apple Vision Pro."
            return
        }

        // 2. World-sensing authorization (needs NSWorldSensingUsageDescription in Info.plist).
        let authorization = await arkitSession.requestAuthorization(for: ObjectTrackingProvider.requiredAuthorizations)
        guard authorization.values.allSatisfy({ $0 == .allowed }) else {
            appModel.status = "World-sensing permission was denied. Turn it on in Settings › Privacy & Security."
            return
        }

        // 3. A new provider every time the immersive space opens.
        //    (Enterprise apps can pass ObjectTrackingProvider.TrackingConfiguration here, which
        //    needs the object-tracking-parameter-adjustment entitlement. See README.)
        let objectTracking = ObjectTrackingProvider(referenceObjects: referenceObjects)
        do {
            try await arkitSession.run([objectTracking])
        } catch {
            appModel.status = "Couldn't start object tracking: \(error.localizedDescription)"
            return
        }
        let names = loader.objects.map(\.name).joined(separator: ", ")
        appModel.status = "Looking for: \(names). Look at the object."
        print("[ARKit] Tracking started for \(names)")

        // 4. Anchor updates. Content stays where the object was last seen when it's lost or
        //    removed, and moves back onto the object when ARKit finds it again.
        for await anchorUpdate in objectTracking.anchorUpdates {
            let anchor = anchorUpdate.anchor
            let objectID = anchor.referenceObject.id
            switch anchorUpdate.event {
            case .added:
                print("[ARKit] Added: \(anchor.referenceObject.name)")
                appModel.detectionCount += 1
                if let existing = visualizations[objectID] {
                    existing.update(with: anchor, showsMetricPose: appModel.showsMetricPose)
                } else {
                    let visualization = ObjectAnchorVisualization(
                        for: anchor,
                        model: loader.models[objectID],
                        overlayStyle: appModel.overlayStyle,
                        showsLabel: appModel.showsInfoLabels
                    )
                    visualization.update(with: anchor, showsMetricPose: appModel.showsMetricPose)
                    visualization.setVisible(appModel.showsVirtualContent)
                    visualizations[objectID] = visualization
                    root.addChild(visualization.entity)
                }
            case .updated:
                visualizations[objectID]?.update(with: anchor, showsMetricPose: appModel.showsMetricPose)
            case .removed:
                // Keep the content in place instead of deleting it.
                print("[ARKit] Removed: \(anchor.referenceObject.name) (content stays at last position)")
                visualizations[objectID]?.markLost()
            }
            updateStatus(lookingFor: names)
        }
    }

    private func updateStatus(lookingFor names: String) {
        let tracked = visualizations.values.filter(\.isTracked).map(\.labelModel.name)
        let newStatus: String
        if !tracked.isEmpty {
            newStatus = "Tracking: \(tracked.sorted().joined(separator: ", "))"
        } else if !visualizations.isEmpty {
            newStatus = "Object not in view. Virtual content stays where it was last seen."
        } else {
            newStatus = "Looking for: \(names). Look at the object."
        }
        if appModel.status != newStatus { appModel.status = newStatus }
    }

    /// Test mode: places (or removes) a virtual copy of the first reference object about 0.8 m in
    /// front of where you stood when tracking started, so labels, overlay styles, hide/show and
    /// the ball can be tried without the real object.
    private func toggleTestObject() {
        if let testObject {
            testObject.entity.removeFromParent()
            self.testObject = nil
            return
        }
        let loader = appModel.referenceObjectLoader
        let object = loader.objects.first
        let template = object.flatMap { loader.models[$0.id] }
        var center: SIMD3<Float> = [0, 0.08, 0]
        var extent: SIMD3<Float> = [0.06, 0.16, 0.06]
        if let template {
            let bounds = template.visualBounds(relativeTo: nil)
            center = bounds.center
            extent = bounds.extents
        }
        let visualization = ObjectAnchorVisualization(name: object?.name ?? "Test object",
                                                      center: center,
                                                      extent: extent,
                                                      model: template,
                                                      overlayStyle: appModel.overlayStyle,
                                                      showsLabel: appModel.showsInfoLabels)
        visualization.markAsTestObject(at: [0, 1.0, -0.8])
        visualization.setVisible(appModel.showsVirtualContent)
        root.addChild(visualization.entity)
        testObject = visualization
    }

    /// Physics demo: drop a ball onto the tracked object and watch it bounce off.
    private func dropBall() {
        guard appModel.showsVirtualContent,
              let target = visualizations.values.first(where: \.isTracked) ?? visualizations.values.first ?? testObject
        else {
            appModel.status = appModel.showsVirtualContent
                ? "No object yet: the real object hasn't been detected. Look at it, or place a test object."
                : "Virtual content is hidden. Tap Show virtual object first."
            return
        }
        let radius: Float = 0.015
        let ball = ModelEntity(mesh: .generateSphere(radius: radius),
                               materials: [SimpleMaterial(color: .systemPink, isMetallic: false)])
        ball.components.set(CollisionComponent(shapes: [.generateSphere(radius: radius)]))
        ball.components.set(PhysicsBodyComponent(massProperties: .default,
                                                 material: .generate(friction: 0.5, restitution: 0.6),
                                                 mode: .dynamic))
        ball.position = target.topCenterInWorld + [0, 0.25, 0]
        root.addChild(ball)
        Task {
            try? await Task.sleep(for: .seconds(6))
            ball.removeFromParent()
        }
    }
}
