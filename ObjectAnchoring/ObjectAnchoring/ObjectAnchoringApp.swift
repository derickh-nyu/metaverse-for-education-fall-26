import SwiftUI

/// Object Anchoring — Project 2.
///
/// Follows Apple's "Implementing object tracking in your app" and its four companion
/// articles, plus WWDC26 session 283 "Explore enhancements to visionOS object tracking":
///
///   USDZ model ──Create ML──▶ .referenceobject ──ARKit / RealityKit──▶ anchor ──▶ virtual content
///
/// IMPORTANT (from the tutorial): object tracking only works inside an ImmersiveSpace.
/// In a window or volume it fails silently, so all tracking happens in `ImmersiveView`.
@main
struct ObjectAnchoringApp: App {
    @State private var appModel = AppModel()

    var body: some Scene {
        // Control window: reference objects, options, Start/Stop.
        WindowGroup {
            ContentView()
                .environment(appModel)
        }
        .defaultSize(width: 640, height: 820)

        // Mixed immersion: virtual content is drawn on top of the real room.
        ImmersiveSpace(id: appModel.immersiveSpaceID) {
            ImmersiveView()
                .environment(appModel)
                .onAppear { appModel.immersiveSpaceState = .open }
                .onDisappear { appModel.immersiveSpaceState = .closed }
        }
        .immersionStyle(selection: .constant(.mixed), in: .mixed)
    }
}
