import SwiftUI

/// Shared app state.
@MainActor
@Observable
final class AppModel {
    let immersiveSpaceID = "ObjectTrackingSpace"

    enum ImmersiveSpaceState {
        case closed
        case inTransition
        case open
    }
    var immersiveSpaceState = ImmersiveSpaceState.closed

    /// The tutorial shows two code paths for tracking a reference object.
    enum TrackingAPI: String, CaseIterable, Identifiable {
        /// "Using a reference object with ARKit in visionOS": ObjectTrackingProvider + ObjectAnchor updates.
        case arkit = "ARKit"
        /// "Using a reference object with RealityKit": AnchorEntity(.referenceObject(from:)).
        case realityKit = "RealityKit"
        var id: Self { self }
    }
    var trackingAPI: TrackingAPI = .arkit

    /// How the reference object's own USDZ model is drawn over the real object.
    enum OverlayStyle: String, CaseIterable, Identifiable {
        /// See-through copy of the model, to check how well tracking lines up.
        case translucent = "Translucent"
        /// OcclusionMaterial: the real object hides virtual content behind it.
        case occlusion = "Occlusion"
        /// Draw nothing over the object (labels only).
        case hidden = "Hidden"
        var id: Self { self }
    }
    var overlayStyle: OverlayStyle = .translucent

    /// Floating SwiftUI label above each tracked object.
    var showsInfoLabels = true

    /// Show the virtual content placed on detected objects. It stays where the object was last
    /// seen after the object is moved away or leaves the view; turn this off to hide it.
    var showsVirtualContent = true

    // MARK: visionOS 27 (WWDC26) options

    /// High frame rate tracking for moving / handheld objects (visionOS 27 SDK).
    var highFrameRateTracking = false
    /// Show the metric pose (`coordinateSpace(correction: .none)`) instead of the rendered pose (visionOS 27 SDK).
    var showsMetricPose = false

    /// True only when the project is built with the `VISIONOS_27_SDK` compilation condition (Xcode 27+).
    static var supportsVisionOS27Features: Bool {
        #if VISIONOS_27_SDK
        return true
        #else
        return false
        #endif
    }

    // MARK: Tracking state

    let referenceObjectLoader = ReferenceObjectLoader()
    var status = "Press Start Tracking, then look at your object."
    /// Incremented by the "Drop a ball" button; the immersive view reacts to the change.
    var dropBallRequest = 0
    /// Incremented by the "Place test object" button.
    var testObjectRequest = 0
    /// How many times ARKit / RealityKit has detected a real object since tracking started.
    /// If this stays 0, the real object was never recognized.
    var detectionCount = 0
}
