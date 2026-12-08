import SwiftUI

/// What to show on each tracked object. THIS is the file to edit when you change the object.
///
/// HOW TO ADD OR CHANGE THE OBJECT
/// 1. Scan the object (.usdz) and train a .referenceobject in Create ML.
/// 2. Drag the .referenceobject into the MachineGuide folder. That's enough: the app tracks
///    every .referenceobject in the folder, and an object with no entry below gets one label
///    with its file name on top.
/// 3. To preview it in the Simulator (which can't track), also drag in the scan's .usdz.
///    Give it the same name as the .referenceobject if you have more than one object.
/// 4. To give it real labels, add an entry to `guides`, keyed by the file name
///    without ".referenceobject".
///
/// WHERE LABELS GO
/// `spot` is the point on the object the arrow points at, measured from the object's center
/// as a fraction of its size, so the same numbers fit a soda can or a whole machine:
///   x: -1 = left side,  1 = right side
///   y: -1 = bottom,     1 = top
///   z: -1 = back,       1 = front
/// The label floats just outside the object in that direction.
struct ObjectGuide {
    let title: String
    let labels: [GuideLabel]
}

struct GuideLabel: Identifiable {
    let text: String
    let icon: String          // SF Symbol name
    var color: Color = .white
    let spot: SIMD3<Float>

    var id: String { text }
}

enum ObjectGuides {
    static let guides: [String: ObjectGuide] = [
        // Derick's Celsius Peach Vibe can. Tracking expects it upright, seen from the front.
        "MyObjectTracker 1": ObjectGuide(
            title: "Celsius Peach Vibe",
            labels: [
                GuideLabel(text: "Pull Tab: Lift, Then Push Back",
                           icon: "hand.point.up.left.fill",
                           spot: [0, 1, 0]),
                GuideLabel(text: "200 mg Caffeine: Check the Label",
                           icon: "exclamationmark.triangle.fill",
                           color: .orange,
                           spot: [1, 0.3, 0]),
                GuideLabel(text: "Aluminum: Recyclable",
                           icon: "arrow.3.trianglepath",
                           color: .green,
                           spot: [-1, -0.3, 0]),
            ]
        ),
    ]

    /// The guide for a reference object, or a single name label if it has no entry yet.
    static func guide(for referenceObjectName: String) -> ObjectGuide {
        guides[referenceObjectName] ?? ObjectGuide(
            title: referenceObjectName,
            labels: [GuideLabel(text: referenceObjectName, icon: "info.circle.fill", spot: [0, 1, 0])]
        )
    }
}
