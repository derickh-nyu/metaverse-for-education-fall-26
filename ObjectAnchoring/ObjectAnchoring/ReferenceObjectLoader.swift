import ARKit
import RealityKit
import SwiftUI
import UniformTypeIdentifiers

/// Loads `.referenceobject` files, the output of Create ML's Object Tracking template.
///
/// Two sources, like Apple's "Exploring object tracking with ARKit" sample:
///  1. Every `.referenceobject` in the app bundle (drag the file into the ObjectAnchoring folder in Xcode).
///  2. A file picked at runtime with the + button, so you can test a new reference object without rebuilding.
@MainActor
@Observable
final class ReferenceObjectLoader {
    struct LoadedObject: Identifiable {
        let id: UUID
        let name: String
        let referenceObject: ReferenceObject
        let url: URL
        let hasModel: Bool
    }

    /// ARKit tracks at most 10 reference objects at once.
    static let maximumObjects = 10

    /// Type used by the file importer.
    static let fileType = UTType(filenameExtension: "referenceobject") ?? .data

    private(set) var objects: [LoadedObject] = []
    private(set) var errors: [String] = []
    private(set) var isLoading = false

    /// The USDZ model packaged inside each reference object, keyed by `ReferenceObject.id`.
    /// Visualizations clone these templates.
    private(set) var models: [UUID: Entity] = [:]

    private var didLoadBundle = false

    // MARK: Loading

    func loadBuiltInReferenceObjects(highFrameRate: Bool) async {
        guard !didLoadBundle else { return }
        didLoadBundle = true
        isLoading = true
        defer { isLoading = false }

        let urls = Self.bundleReferenceObjectURLs()
        print("[Loader] Found \(urls.count) reference object(s) in the app bundle")
        for url in urls {
            await addReferenceObject(url, highFrameRate: highFrameRate)
        }
    }

    /// Files picked in the file importer are security-scoped, so copy them into the app first.
    func importReferenceObjects(_ urls: [URL], highFrameRate: Bool) async {
        for url in urls {
            guard url.startAccessingSecurityScopedResource() else {
                errors.append("No permission to open \(url.lastPathComponent).")
                continue
            }
            let destination = FileManager.default.temporaryDirectory.appending(path: url.lastPathComponent)
            try? FileManager.default.removeItem(at: destination)
            do {
                try FileManager.default.copyItem(at: url, to: destination)
            } catch {
                url.stopAccessingSecurityScopedResource()
                errors.append("Couldn't copy \(url.lastPathComponent): \(error.localizedDescription)")
                continue
            }
            url.stopAccessingSecurityScopedResource()
            await addReferenceObject(destination, highFrameRate: highFrameRate)
        }
    }

    /// Reloads everything, e.g. after the high frame rate option changes (it's a load-time setting).
    func reloadAll(highFrameRate: Bool) async {
        let urls = objects.map(\.url)
        objects = []
        models = [:]
        errors = []
        isLoading = true
        defer { isLoading = false }
        for url in urls {
            await addReferenceObject(url, highFrameRate: highFrameRate)
        }
    }

    func addReferenceObject(_ url: URL, highFrameRate: Bool) async {
        guard !objects.contains(where: { $0.url.lastPathComponent == url.lastPathComponent }) else { return }
        guard objects.count < Self.maximumObjects else {
            errors.append("Skipped \(url.lastPathComponent): ARKit tracks at most \(Self.maximumObjects) reference objects at once.")
            return
        }
        do {
            let referenceObject = try await Self.load(url, highFrameRate: highFrameRate)

            // The reference object may bundle the USDZ that Create ML trained with
            // (unless "Strip USDZ Files from Reference Object" is on in Build Settings).
            var model: Entity?
            if let usdzURL = referenceObject.usdzFile {
                model = try? await Entity(contentsOf: usdzURL)
            }
            if let model { models[referenceObject.id] = model }

            objects.append(LoadedObject(id: referenceObject.id,
                                        name: referenceObject.name,
                                        referenceObject: referenceObject,
                                        url: url,
                                        hasModel: model != nil))
            print("[Loader] Loaded \(url.lastPathComponent) (USDZ model: \(model != nil))")
        } catch {
            errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
            print("[Loader] Failed to load \(url.lastPathComponent): \(error)")
        }
    }

    private static func load(_ url: URL, highFrameRate: Bool) async throws -> ReferenceObject {
        #if VISIONOS_27_SDK
        if highFrameRate {
            // WWDC26: per-frame pose updates for moving / handheld objects.
            // Not a training setting, but Apple recommends training in extended mode with it.
            var configuration = ReferenceObject.Configuration()
            configuration.highFrameRateTrackingEnabled = true
            return try await ReferenceObject(from: url, configuration: configuration)
        }
        #endif
        return try await ReferenceObject(from: url)
    }

    /// All `.referenceobject` files anywhere in the app bundle's resources.
    static func bundleReferenceObjectURLs() -> [URL] {
        guard let resourceURL = Bundle.main.resourceURL,
              let enumerator = FileManager.default.enumerator(at: resourceURL, includingPropertiesForKeys: nil)
        else { return [] }

        var urls: [URL] = []
        for case let url as URL in enumerator where url.pathExtension.lowercased() == "referenceobject" {
            urls.append(url)
            enumerator.skipDescendants()
        }
        return urls.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
