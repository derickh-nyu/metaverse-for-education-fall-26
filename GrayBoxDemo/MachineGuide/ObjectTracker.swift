import ARKit
import RealityKit
import SwiftUI

/// Object tracking, following Apple's "Implementing object tracking in your app"
/// and WWDC26 "Explore enhancements to visionOS object tracking".
///
/// Pipeline:  USDZ model ──Create ML──▶ .referenceobject ──ARKit──▶ ObjectAnchor ──▶ RealityKit content
///
/// `machineRoot` follows the real object's pose. Anything you add as a child of it
/// (labels, arrows, the model overlay) moves with the physical object.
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
        case searching([String])
        case tracking(String)
        case lost(String)
        case simulatorFallback
        case failed(String)

        var message: String {
            switch self {
            case .idle: "Tap Start to begin tracking."
            case .loading: "Loading reference objects…"
            case .requestingPermission: "Requesting world-sensing permission…"
            case .searching(let names): "Looking for: \(names.joined(separator: ", ")). Look at the object…"
            case .tracking(let name): "Found \(name). Labels attached."
            case .lost(let name): "Lost sight of \(name). Look back at it."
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
            case .idle, .simulatorFallback: "info.circle"
            }
        }
    }

    var status: Status = .idle

    /// Show the USDZ packaged inside the reference object as a translucent overlay,
    /// so you can judge tracking quality (tutorial: "Export the reference object file").
    var showModelOverlay = true {
        didSet { updateOverlayVisibility() }
    }

    /// Bounding box of the tracked object, in the anchor's own space. Used to lay out labels.
    private(set) var objectCenter: SIMD3<Float> = .zero
    private(set) var objectExtent: SIMD3<Float> = [0.5, 0.4, 0.4]

    /// Root entity that follows the physical object.
    let machineRoot = Entity()

    private var session = ARKitSession()
    /// One translucent model per reference object, keyed by ReferenceObject.id.
    private var overlays: [UUID: Entity] = [:]
    /// The anchor the labels are currently attached to (if several objects are visible, the first one wins).
    private var activeAnchorID: UUID?
    private var activeReferenceObjectID: UUID?
    private var activeIsTracked = false

    init() {
        machineRoot.name = "TrackedMachine"
        machineRoot.isEnabled = false
    }

    // MARK: - Lifecycle

    func run() async {
        // Simulator / unsupported device: keep the week 1–2 gray box so the demo still works.
        guard ObjectTrackingProvider.isSupported else {
            showGrayBoxFallback()
            return
        }

        // 1. Load EVERY .referenceobject trained in Create ML that is in the app bundle.
        //    To track another object, just drag its .referenceobject into the MachineGuide folder
        //    (make sure "MachineGuide" is ticked under Target Membership).
        setStatus(.loading)
        let urls = Bundle.main.urls(forResourcesWithExtension: "referenceobject", subdirectory: nil) ?? []
        guard !urls.isEmpty else {
            setStatus(.failed("No .referenceobject file in the app bundle. Select the file in Xcode and tick MachineGuide under Target Membership."))
            print("[ObjectTracker] No .referenceobject files found in \(Bundle.main.bundlePath)")
            return
        }

        var referenceObjects: [ReferenceObject] = []
        var loadErrors: [String] = []
        for url in urls {
            do {
                let object = try await ReferenceObject(from: url)
                referenceObjects.append(object)
                await addModelOverlay(for: object)
                print("[ObjectTracker] Loaded \(url.lastPathComponent)")
            } catch {
                loadErrors.append("\(url.lastPathComponent): \(error.localizedDescription)")
                print("[ObjectTracker] Failed to load \(url.lastPathComponent): \(error)")
            }
        }
        guard !referenceObjects.isEmpty else {
            setStatus(.failed("Couldn't load reference objects. \(loadErrors.joined(separator: " "))"))
            return
        }
        let names = referenceObjects.map(\.name)

        // 2. Ask for world-sensing permission (needs NSWorldSensingUsageDescription).
        setStatus(.requestingPermission)
        let authorization = await session.requestAuthorization(for: ObjectTrackingProvider.requiredAuthorizations)
        guard authorization.values.allSatisfy({ $0 == .allowed }) else {
            setStatus(.failed("World-sensing permission was denied. Turn it on in Settings › Privacy & Security."))
            return
        }

        // 3. Run an ObjectTrackingProvider with all reference objects in an ARKitSession.
        let provider = ObjectTrackingProvider(referenceObjects: referenceObjects)
        do {
            try await session.run([provider])
        } catch {
            setStatus(.failed("Couldn't start object tracking: \(error.localizedDescription)"))
            return
        }
        setStatus(.searching(names))
        print("[ObjectTracker] Tracking started for \(names)")

        // 4. Consume anchor updates and move the content with the object.
        for await update in provider.anchorUpdates {
            let anchor = update.anchor
            switch update.event {
            case .added, .updated:
                if anchor.isTracked {
                    // Another object already has the labels and is still visible: leave it.
                    if let active = activeAnchorID, active != anchor.id, activeIsTracked { continue }
                    follow(anchor)
                } else if anchor.id == activeAnchorID {
                    activeIsTracked = false
                    machineRoot.isEnabled = false
                    setStatus(.lost(anchor.referenceObject.name))
                }
            case .removed:
                if anchor.id == activeAnchorID {
                    activeAnchorID = nil
                    activeIsTracked = false
                    machineRoot.isEnabled = false
                    setStatus(.searching(names))
                }
            }
        }
    }

    func stop() {
        session.stop()
        session = ARKitSession()   // a stopped session can't be reused; get a fresh one for next time
        activeAnchorID = nil
        activeIsTracked = false
        machineRoot.isEnabled = false
        setStatus(.idle)
    }

    // MARK: - Helpers

    // High frame rate tracking (WWDC26) needs the visionOS 27 SDK / Xcode 27. Once you have it, load with:
    //   var configuration = ReferenceObject.Configuration()
    //   configuration.highFrameRateTrackingEnabled = true
    //   try await ReferenceObject(from: url, configuration: configuration)

    private func follow(_ anchor: ObjectAnchor) {
        if activeAnchorID != anchor.id {
            // Labels move to this object: lay them out around its bounding box.
            print("[ObjectTracker] Found \(anchor.referenceObject.name)")
            activeAnchorID = anchor.id
            activeReferenceObjectID = anchor.referenceObject.id
            objectCenter = anchor.boundingBox.center
            objectExtent = anchor.boundingBox.extent
            updateOverlayVisibility()
        }
        activeIsTracked = true
        machineRoot.transform = Transform(matrix: anchor.originFromAnchorTransform)
        machineRoot.isEnabled = true
        setStatus(.tracking(anchor.referenceObject.name))
    }

    private func addModelOverlay(for referenceObject: ReferenceObject) async {
        // usdzFile is nil if "Strip USDZ Files from Reference Object" is turned on in Build Settings.
        guard overlays[referenceObject.id] == nil,
              let usdz = referenceObject.usdzFile,
              let model = try? await Entity(contentsOf: usdz) else { return }
        model.name = "ModelOverlay"
        model.components.set(OpacityComponent(opacity: 0.35))
        model.isEnabled = false
        machineRoot.addChild(model)
        overlays[referenceObject.id] = model
    }

    private func updateOverlayVisibility() {
        for (id, overlay) in overlays {
            overlay.isEnabled = showModelOverlay && id == activeReferenceObjectID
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
        machineRoot.isEnabled = true
        setStatus(.simulatorFallback)
    }

    /// Only write when the value changes, so SwiftUI doesn't redraw on every tracking frame.
    private func setStatus(_ newStatus: Status) {
        if status != newStatus { status = newStatus }
    }
}
