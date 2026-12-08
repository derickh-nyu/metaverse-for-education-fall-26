import ARKit
import RealityKit
import SwiftUI

/// Object tracking, following Apple's "Implementing object tracking in your app"
/// and WWDC26 "Explore enhancements to visionOS object tracking".
///
/// Pipeline:  USDZ model ──Create ML──▶ .referenceobject ──ARKit──▶ ObjectAnchor ──▶ RealityKit content
///
/// Tracks EVERY .referenceobject in the app bundle, so changing the object means dropping in a
/// new file (see ObjectGuides.swift). `machineRoot` follows whichever object is found. Anything
/// added as a child of it (labels, arrows, the model overlay) moves with the physical object.
///
/// IMPORTANT (from the tutorial): object tracking only works inside an ImmersiveSpace.
/// In a regular window it fails silently, so `run()` is called from ImmersiveView.
@MainActor
@Observable
final class ObjectTracker {
    enum Status: Equatable {
        case idle
        case loading
        case requestingPermission
        case searching
        case tracking(String)
        case lost
        case simulatorPreview(String)
        case simulatorFallback
        case failed(String)

        var message: String {
            switch self {
            case .idle: "Tap Start to begin tracking."
            case .loading: "Loading reference objects…"
            case .requestingPermission: "Requesting world-sensing permission…"
            case .searching: "Look at the object to find it…"
            case .tracking(let title): "Found: \(title). Labels attached."
            case .lost: "Lost sight of the object. Look back at it."
            case .simulatorPreview(let title): "Simulator: showing the \(title) scan. Drag it, or lift it to pick it up. Real tracking needs a Vision Pro."
            case .simulatorFallback: "Object tracking isn't available here (Simulator). Showing the gray-box stand-in."
            case .failed(let reason): reason
            }
        }

        var icon: String {
            switch self {
            case .tracking: "checkmark.circle.fill"
            case .searching, .loading, .requestingPermission: "viewfinder"
            case .lost: "eye.slash"
            case .failed: "xmark.octagon.fill"
            case .idle, .simulatorPreview, .simulatorFallback: "info.circle"
            }
        }
    }

    var status: Status = .idle

    /// Labels for the object currently shown. Nil until an object is found.
    private(set) var activeGuide: ObjectGuide?

    /// Show the USDZ packaged inside the reference object as a translucent overlay,
    /// so you can judge tracking quality (tutorial: "Export the reference object file").
    var showModelOverlay = true {
        didSet { overlay?.isEnabled = showModelOverlay }
    }

    /// Bounding box of the shown object, in its own space. Used to lay out labels.
    private(set) var objectCenter: SIMD3<Float> = .zero
    private(set) var objectExtent: SIMD3<Float> = [0.5, 0.4, 0.4]

    /// True while the object is lifted 5 cm or more, or tilted more than 30°.
    /// The labels switch to the guide's pick-up warning while it's true.
    private(set) var isPickedUp = false

    /// Shows an enlarged, spinning copy of the object's 3D model above it.
    var isExploring = false {
        didSet { Task { await updateExploreModel() } }
    }

    /// Root entity that follows the physical object.
    let machineRoot = Entity()

    private var session = ARKitSession()
    private var overlay: Entity?

    /// Loaded reference objects, by id, with the file name they came from.
    private var referenceObjects: [UUID: (name: String, object: ReferenceObject)] = [:]
    /// The anchor `machineRoot` is following, and whether it's currently in view.
    private var activeAnchorID: UUID?
    private var activeAnchorIsTracked = false

    /// The lowest the object has been since it was found, to tell when it's lifted.
    private var restingHeight: Float?
    /// The shown object's 3D model, for Explore.
    private var modelURL: URL?
    private var exploreModel: Entity?
    private var spinTask: Task<Void, Never>?

    init() {
        machineRoot.name = "TrackedMachine"
        machineRoot.isEnabled = false
    }

    // MARK: - Lifecycle

    func run() async {
        // Simulator / unsupported device: show the scanned model at a fixed spot instead.
        guard ObjectTrackingProvider.isSupported else {
            await showSimulatorPreview()
            return
        }

        // 1. Load every .referenceobject trained in Create ML.
        setStatus(.loading)
        let urls = referenceObjectURLs()
        guard !urls.isEmpty else {
            setStatus(.failed("No .referenceobject files in the app. Drag one into the MachineGuide folder."))
            return
        }
        for url in urls {
            do {
                let object = try await loadReferenceObject(from: url)
                referenceObjects[object.id] = (url.deletingPathExtension().lastPathComponent, object)
            } catch {
                setStatus(.failed("Couldn't load \(url.lastPathComponent): \(error.localizedDescription)"))
                return
            }
        }

        // 2. Ask for world-sensing permission (needs NSWorldSensingUsageDescription).
        setStatus(.requestingPermission)
        let authorization = await session.requestAuthorization(for: ObjectTrackingProvider.requiredAuthorizations)
        guard authorization.values.allSatisfy({ $0 == .allowed }) else {
            setStatus(.failed("World-sensing permission was denied. Turn it on in Settings › Privacy & Security."))
            return
        }

        // 3. Run an ObjectTrackingProvider in an ARKitSession.
        let provider = ObjectTrackingProvider(referenceObjects: referenceObjects.values.map(\.object))
        do {
            try await session.run([provider])
        } catch {
            setStatus(.failed("Couldn't start object tracking: \(error.localizedDescription)"))
            return
        }
        setStatus(.searching)

        // 4. Consume anchor updates and move the content with the object.
        for await update in provider.anchorUpdates {
            let anchor = update.anchor
            switch update.event {
            case .added, .updated:
                follow(anchor)
            case .removed:
                if anchor.id == activeAnchorID {
                    activeAnchorID = nil
                    machineRoot.isEnabled = false
                    setStatus(.searching)
                }
            }
        }
    }

    func stop() {
        session.stop()
        session = ARKitSession()   // a stopped session can't be reused; get a fresh one for next time
        referenceObjects = [:]
        activeAnchorID = nil
        restingHeight = nil
        isPickedUp = false
        isExploring = false
        machineRoot.isEnabled = false
        setStatus(.idle)
    }

    // MARK: - Helpers

    private func referenceObjectURLs() -> [URL] {
        (Bundle.main.urls(forResourcesWithExtension: "referenceobject", subdirectory: nil) ?? [])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func loadReferenceObject(from url: URL) async throws -> ReferenceObject {
        // High frame rate tracking (WWDC26) needs the visionOS 27 SDK / Xcode 27.
        // Once you have it, you can replace this line with:
        //   var configuration = ReferenceObject.Configuration()
        //   configuration.highFrameRateTrackingEnabled = true
        //   return try await ReferenceObject(from: url, configuration: configuration)
        return try await ReferenceObject(from: url)
    }

    private func follow(_ anchor: ObjectAnchor) {
        // If two trained objects are in view, stay on the current one while it's visible.
        if anchor.id != activeAnchorID {
            guard anchor.isTracked, activeAnchorID == nil || !activeAnchorIsTracked else { return }
            activeAnchorID = anchor.id
            show(referenceObjects[anchor.referenceObject.id], boundingBox: anchor.boundingBox)
        }
        activeAnchorIsTracked = anchor.isTracked

        machineRoot.transform = Transform(matrix: anchor.originFromAnchorTransform)
        // Hide content while the object isn't visible, like `isEnabled = anchor.isTracked` in the WWDC sample.
        machineRoot.isEnabled = anchor.isTracked
        if anchor.isTracked { updatePickUp() }
        setStatus(anchor.isTracked ? .tracking(activeGuide?.title ?? "object") : .lost)
    }

    /// Simulator: moves the stand-in object, like picking up the real one.
    func moveStandIn(to position: SIMD3<Float>) {
        machineRoot.setPosition(position, relativeTo: nil)
        updatePickUp()
    }

    private func updatePickUp() {
        let transform = machineRoot.transformMatrix(relativeTo: nil)
        let height = transform.columns.3.y
        let up = simd_normalize(SIMD3<Float>(transform.columns.1.x, transform.columns.1.y, transform.columns.1.z))
        let tilt = acos(min(1, max(-1, simd_dot(up, [0, 1, 0]))))

        let rest = min(restingHeight ?? height, height)
        restingHeight = rest
        let pickedUp = height - rest > 0.05 || tilt > .pi / 6
        if isPickedUp != pickedUp { isPickedUp = pickedUp }
    }

    /// Switches labels and overlay to a newly found object.
    private func show(_ entry: (name: String, object: ReferenceObject)?, boundingBox: ObjectAnchor.AxisAlignedBoundingBox) {
        guard let entry else { return }
        activeGuide = ObjectGuides.guide(for: entry.name)
        objectCenter = boundingBox.center
        objectExtent = boundingBox.extent
        restingHeight = nil
        modelURL = entry.object.usdzFile
        Task { await updateExploreModel() }

        overlay?.removeFromParent()
        overlay = nil
        Task { await addModelOverlay(for: entry.object) }
    }

    private func addModelOverlay(for referenceObject: ReferenceObject) async {
        // usdzFile is nil if "Strip USDZ Files from Reference Object" is turned on in Build Settings.
        guard let usdz = referenceObject.usdzFile,
              let model = try? await Entity(contentsOf: usdz) else { return }
        model.name = "ModelOverlay"
        model.components.set(OpacityComponent(opacity: 0.35))
        model.isEnabled = showModelOverlay
        overlay?.removeFromParent()
        machineRoot.addChild(model)
        overlay = model
    }

    /// Simulator: put the object's scanned model (.usdz) at eye level, to the left of the window,
    /// with its labels. Its origin is at the bottom of the object, like a tracked anchor.
    ///
    /// Never load a .referenceobject here: on the Simulator, ReferenceObject(from:) crashes
    /// the app instead of throwing. Uses the .usdz with the same name as the first reference
    /// object if there is one, otherwise any .usdz in the app.
    private func showSimulatorPreview() async {
        let name = referenceObjectURLs().first?.deletingPathExtension().lastPathComponent
        let usdzURLs = (Bundle.main.urls(forResourcesWithExtension: "usdz", subdirectory: nil) ?? [])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let usdz = usdzURLs.first { $0.deletingPathExtension().lastPathComponent == name } ?? usdzURLs.first
        guard let usdz, let model = try? await Entity(contentsOf: usdz) else {
            showGrayBoxFallback()
            return
        }
        let guideName = name ?? usdz.deletingPathExtension().lastPathComponent
        machineRoot.findEntity(named: "PreviewModel")?.removeFromParent()
        model.name = "PreviewModel"
        // Lets ImmersiveView's drag gesture grab the model.
        let modelBounds = model.visualBounds(relativeTo: model)
        model.components.set(CollisionComponent(shapes: [
            .generateBox(size: modelBounds.extents).offsetBy(translation: modelBounds.center)
        ]))
        model.components.set(InputTargetComponent())
        machineRoot.addChild(model)
        machineRoot.transform = Transform(translation: [-0.5, 1.25, -0.8])
        modelURL = usdz
        restingHeight = nil

        let bounds = model.visualBounds(relativeTo: machineRoot)
        objectCenter = bounds.center
        objectExtent = bounds.extents
        activeGuide = ObjectGuides.guide(for: guideName)
        machineRoot.isEnabled = true
        updatePickUp()   // records the starting height, so a later lift is noticed
        setStatus(.simulatorPreview(activeGuide?.title ?? guideName))
    }

    private func updateExploreModel() async {
        spinTask?.cancel()
        exploreModel?.removeFromParent()
        exploreModel = nil
        guard isExploring, let modelURL, let model = try? await Entity(contentsOf: modelURL),
              isExploring else { return }   // check again: it may have been turned off while loading

        // Twice the size, floating just above the object (its origin is at its bottom).
        machineRoot.findEntity(named: "ExploreModel")?.removeFromParent()
        model.name = "ExploreModel"
        model.scale = [2, 2, 2]
        model.position = [objectCenter.x, objectCenter.y + objectExtent.y / 2 + 0.1, objectCenter.z]
        machineRoot.addChild(model)
        exploreModel = model

        spinTask = Task { [weak model] in
            while !Task.isCancelled, let model {
                model.orientation *= simd_quatf(angle: 0.02, axis: [0, 1, 0])
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func showGrayBoxFallback() {
        if machineRoot.findEntity(named: "GrayBox") == nil {
            let box = ModelEntity(
                mesh: .generateBox(width: 0.5, height: 0.4, depth: 0.4, cornerRadius: 0.02),
                materials: [SimpleMaterial(color: .gray, isMetallic: true)]
            )
            box.name = "GrayBox"
            machineRoot.addChild(box)
        }
        machineRoot.transform = Transform(translation: [0, 1.0, -1.5])
        objectCenter = .zero
        objectExtent = [0.5, 0.4, 0.4]
        activeGuide = ObjectGuides.guide(for: "Gray Box")
        machineRoot.isEnabled = true
        setStatus(.simulatorFallback)
    }

    /// Only write when the value changes, so SwiftUI doesn't redraw on every tracking frame.
    private func setStatus(_ newStatus: Status) {
        if status != newStatus { status = newStatus }
    }
}
