import SwiftUI

/// Control window. Tracking itself runs in the immersive space (see ImmersiveView).
struct ContentView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace

    @State private var fileImporterIsOpen = false

    private var isOpen: Bool { appModel.immersiveSpaceState == .open }
    private var isClosed: Bool { appModel.immersiveSpaceState == .closed }

    var body: some View {
        @Bindable var appModel = appModel
        let loader = appModel.referenceObjectLoader

        NavigationStack {
            Form {
                Section {
                    Label(appModel.status, systemImage: isOpen ? "viewfinder" : "info.circle")
                        .font(.headline)
                    if isOpen {
                        LabeledContent("Real object detected", value: appModel.detectionCount == 0
                                       ? "not yet"
                                       : "\(appModel.detectionCount) time(s)")
                    }
                }

                Section {
                    if loader.isLoading {
                        ProgressView("Loading reference objects…")
                    }
                    if loader.objects.isEmpty && !loader.isLoading {
                        Text("No reference objects yet. Drag a .referenceobject into the ObjectAnchoring folder in Xcode and rebuild, or tap + to import one from Files.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(loader.objects) { object in
                        LabeledContent(object.name) {
                            Text(object.hasModel ? "with 3D model" : "no 3D model (box outline)")
                                .foregroundStyle(.secondary)
                        }
                    }
                    ForEach(loader.errors, id: \.self) { error in
                        Label(error, systemImage: "xmark.octagon.fill")
                            .foregroundStyle(.red)
                    }
                } header: {
                    HStack {
                        Text("Reference objects")
                        Spacer()
                        Button {
                            fileImporterIsOpen = true
                        } label: {
                            Label("Import", systemImage: "plus")
                        }
                        .disabled(!isClosed)
                    }
                } footer: {
                    Text("ARKit tracks up to \(ReferenceObjectLoader.maximumObjects) objects at once. Imported files are used the next time you start tracking.")
                }

                Section("Tracking") {
                    Picker("API", selection: $appModel.trackingAPI) {
                        ForEach(AppModel.TrackingAPI.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .disabled(!isClosed)

                    Picker("Model overlay", selection: $appModel.overlayStyle) {
                        ForEach(AppModel.OverlayStyle.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    Toggle("Info labels", isOn: $appModel.showsInfoLabels)
                }

                Section {
                    if AppModel.supportsVisionOS27Features {
                        Toggle("High frame rate tracking (handheld objects)", isOn: $appModel.highFrameRateTracking)
                            .disabled(!isClosed || appModel.trackingAPI != .arkit)
                        Toggle("Show metric pose", isOn: $appModel.showsMetricPose)
                            .disabled(appModel.trackingAPI != .arkit)
                    } else {
                        Text("High frame rate tracking and metric poses need Xcode 27 / visionOS 27. See README, section \"visionOS 27 features\".")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("visionOS 27 (WWDC26)")
                }

                Section {
                    Button {
                        appModel.showsVirtualContent.toggle()
                    } label: {
                        Label(appModel.showsVirtualContent ? "Hide virtual object" : "Show virtual object",
                              systemImage: appModel.showsVirtualContent ? "eye.slash" : "eye")
                    }

                    Button {
                        appModel.testObjectRequest += 1
                    } label: {
                        Label("Place / remove test object", systemImage: "cube.transparent")
                    }
                    .disabled(!isOpen || appModel.trackingAPI != .arkit)
                } header: {
                    Text("Virtual object")
                } footer: {
                    Text("Virtual content appears only after the real object is detected, then stays where the object was last seen. Hide it here. The test object puts a virtual copy about 0.8 m in front of you, to try the features without the real object.")
                }

                Section {
                    Button(isOpen ? "Stop Tracking" : "Start Tracking") {
                        Task { await toggleImmersiveSpace() }
                    }
                    .font(.title3.bold())
                    .disabled(appModel.immersiveSpaceState == .inTransition)

                    Button("Drop a ball on the object") {
                        appModel.dropBallRequest += 1
                    }
                    .disabled(!isOpen || appModel.trackingAPI != .arkit)
                }
            }
            .navigationTitle("Object Anchoring")
        }
        .task {
            // Show the bundled reference objects right away.
            await loader.loadBuiltInReferenceObjects(highFrameRate: appModel.highFrameRateTracking)
        }
        .onChange(of: appModel.highFrameRateTracking) { _, enabled in
            // High frame rate is chosen when a reference object is loaded, so reload them.
            Task { await loader.reloadAll(highFrameRate: enabled) }
        }
        .fileImporter(isPresented: $fileImporterIsOpen,
                      allowedContentTypes: [ReferenceObjectLoader.fileType],
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                Task { await loader.importReferenceObjects(urls, highFrameRate: appModel.highFrameRateTracking) }
            case .failure(let error):
                appModel.status = "Couldn't open the file: \(error.localizedDescription)"
            }
        }
    }

    private func toggleImmersiveSpace() async {
        switch appModel.immersiveSpaceState {
        case .open:
            appModel.immersiveSpaceState = .inTransition
            await dismissImmersiveSpace()
            appModel.status = "Press Start Tracking, then look at your object."
        case .closed:
            appModel.immersiveSpaceState = .inTransition
            switch await openImmersiveSpace(id: appModel.immersiveSpaceID) {
            case .opened:
                break
            default:
                appModel.immersiveSpaceState = .closed
            }
        case .inTransition:
            break
        }
    }
}

#Preview(windowStyle: .automatic) {
    ContentView()
        .environment(AppModel())
}
