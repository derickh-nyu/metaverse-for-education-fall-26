import SwiftUI

/// The immersive space. Object tracking only works here, never in a window or volume.
struct ImmersiveView: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        switch appModel.trackingAPI {
        case .arkit:
            ARKitObjectTrackingView()
        case .realityKit:
            RealityKitObjectAnchoringView()
        }
    }
}
