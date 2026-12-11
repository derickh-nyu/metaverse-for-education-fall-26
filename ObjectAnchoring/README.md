# Object Anchoring (Project 2)

A visionOS app that recognizes a real object with Apple Vision Pro and anchors virtual content to it.
It follows Apple's article **Implementing object tracking in your app** step by step, together with its
four companion articles, and the WWDC26 session **Explore enhancements to visionOS object tracking** (283).

```
physical object ──(Object Capture / CAD)──▶ USDZ ──(Create ML)──▶ .referenceobject ──(ARKit / RealityKit)──▶ anchor ──▶ virtual content
```

The default object is an **Apple Magic Keyboard**, using the ready-made reference object from Apple's
sample *Exploring object tracking with ARKit*, so you can test without scanning or training anything.
Any other `.referenceobject` works too (see "Train your own object").

---

## 1. Requirements

| | |
|---|---|
| Headset | Apple Vision Pro (the Simulator **cannot** track objects) |
| Xcode | Xcode 26 or later on a Mac with Apple silicon |
| Object | Apple Magic Keyboard (or your own object + its `.referenceobject`) |
| Training your own object | Mac with Apple silicon (M2 or later recommended), macOS 15+, and a USDZ model of the object |

## 2. Quick start with the Magic Keyboard

1. **Get the reference object.** Open Apple's sample page
   <https://developer.apple.com/documentation/visionos/exploring_object_tracking_with_arkit>, click **Download**,
   unzip it, and find the Magic Keyboard `.referenceobject` file inside the sample project
   (in Finder, search the unzipped folder for `.referenceobject`). You don't need to build the sample.
2. **Add it to this app.** In Xcode, open `ObjectAnchoring/ObjectAnchoring.xcodeproj` and drag the
   `.referenceobject` into the **ObjectAnchoring** folder in the Project navigator. Select the file and make sure
   **ObjectAnchoring** is ticked under *Target Membership* (File inspector, right panel).
   The app loads **every** `.referenceobject` in its bundle, up to 10.
3. **Signing.** Project › target **ObjectAnchoring** › *Signing & Capabilities* › choose your **Team**.
   Change the bundle identifier if Xcode reports a conflict.
4. **Run on the Vision Pro.** Pair the headset (Vision Pro: *Settings › General › Remote Devices*; Mac: Xcode
   *Window › Devices and Simulators*), turn on *Settings › Privacy & Security › Developer Mode*, pick the headset as
   the run destination, then press **⌘R**.
5. **Test.** Put the keyboard on a desk in good light. In the app, press **Start Tracking**, allow world sensing,
   and look at the keyboard from 0.5–1.5 m.

**No rebuild needed:** AirDrop a `.referenceobject` to the Vision Pro (save it in Files), then tap **+ Import** in the
app and pick it. This is handy for trying a newly trained object.

> If the reference object fails to load with a version error, it was trained with a newer Create ML than your
> headset supports (files trained with macOS 27 / Xcode 27 need visionOS 27). Update the headset to visionOS 27,
> or train your own object with the Create ML you have.

## 3. What you'll see / test checklist

| # | Do this | Expected |
|---|---|---|
| 1 | Launch the app | Control window lists the loaded reference object(s) |
| 2 | **Start Tracking** | World-sensing permission prompt → Allow. Status: "Looking for: …" |
| 3 | Look at the keyboard | Status "Tracking: …"; a translucent copy of the keyboard sits on the real one, with a label above it |
| 4 | Walk around it | Overlay and label stay on the keyboard |
| 5 | Look at it (gaze) | It highlights (hover effect) |
| 6 | Tap it (pinch) | Label shows the object's position in meters |
| 7 | **Model overlay → Occlusion** | Overlay disappears visually; the real keyboard now hides virtual things behind it |
| 8 | **Drop a ball on the object** | A pink ball falls and bounces off the keyboard (physics + collision) |
| 9 | Move the object away (or look away) | Virtual content **stays where the object was last seen**, label says "Last seen here"; it jumps back onto the object when it's found again |
| 9a | Check **Real object detected** in the control window | Shows how many times the real object was recognized. "not yet" means ARKit never saw it: virtual content, the ball and hide/show have nothing to act on |
| 9c | **Place / remove test object** (no real object needed) | A virtual copy of the object appears ~0.8 m in front of where you stood; labels, overlay styles, hide/show and the ball all work on it |
| 9b | **Hide virtual object** button | All virtual content disappears; **Show virtual object** brings it back (shown by default) |
| 10 | Stop, switch **API → RealityKit**, Start | Same overlay and label, now anchored with `AnchorEntity(.referenceObject(...))` |

## 4. How the code maps to the tutorial

| Tutorial step | Where |
|---|---|
| Object tracking only works in an `ImmersiveSpace` | `ObjectAnchoringApp.swift`, `ImmersiveView.swift` |
| World-sensing usage description | Build setting `INFOPLIST_KEY_NSWorldSensingUsageDescription` |
| Load reference objects from the bundle / at runtime (file importer) | `ReferenceObjectLoader.swift` |
| Max 10 reference objects | `ReferenceObjectLoader.maximumObjects` |
| ARKit: request authorization, run `ObjectTrackingProvider` in `ARKitSession`, handle `.added / .updated (isTracked) / .removed` | `ARKitObjectTrackingView.swift` |
| Visualize the USDZ packaged in the reference object (or a bounding box if it has none) | `ObjectOverlay.swift`, `ObjectAnchorVisualization.swift` |
| RealityKit: `AnchorEntity(.referenceObject(from: ObjectAnchoringSource))` + `SpatialTrackingSession(.object)` | `RealityKitObjectAnchoringView.swift` |
| Occlusion with `OcclusionMaterial` | `ObjectOverlay.makeModel(style: .occlusion)` |
| SwiftUI attachments on the object | `ObjectInfoLabel.swift` (`ViewAttachmentComponent` + `BillboardComponent`) |
| Collision, physics, gestures, hover (`CollisionComponent`, `PhysicsBodyComponent`, `InputTargetComponent`, `HoverEffectComponent`, `SpatialTapGesture`) | `ObjectAnchorVisualization.swift`, `ARKitObjectTrackingView.swift` |
| High frame rate tracking (WWDC26) | `ReferenceObjectLoader.load` (behind `VISIONOS_27_SDK`) |
| Metric vs rendered pose, `coordinateSpace(correction:)` (WWDC26) | `ObjectAnchorVisualization.position` (behind `VISIONOS_27_SDK`) |

## 5. Train your own object (Create ML)

Pick a **rigid** object (it must not change shape), ideally matte with texture or print on it. Shiny, transparent
or plain single-colour objects are hard. Small boxes with printing (cereal or tea box), a printed mug or a book work well.

**a) Get a USDZ model.** Either model it in CAD with realistic (PBR) materials, or scan it with **Object Capture**
in the Reality Composer app on an iPhone/iPad. Make the model as photorealistic as possible, and make sure its
**scale matches the real object**: if the scale is off, content appears in front of or behind the object.

**b) Train in the Create ML app.**
1. Xcode › *Open Developer Tool* › **Create ML** › new project › **Object Tracking** template (Spatial category).
2. Drag the USDZ into the 3D viewport. Check the dimensions shown at the bottom right against the real object
   (rescale in Reality Composer Pro if needed).
3. **Viewing angles:** *All Angles* (handheld, seen from every side), *Upright* (stands on a surface, no bottom view)
   or *Front* (stands on a surface, front only). The more restricted, the more accurate.
4. **Training mode:** *Standard* (default) or *Extended* (larger model, best quality, several times longer;
   recommended with high frame rate tracking).
5. Optional: *More Options › Objects to avoid* — add USDZs of similar-looking objects so they aren't confused.
   Use **+** under *Model Sources* to train several objects in one project.
6. Click **Train** (can take a few hours), then save the `.referenceobject` from the **Output** tab.

**Or from the command line** (Xcode 26+):
```sh
xcode-select -p   # check the command-line tools are installed
xcrun createml objecttracker -s MyObject.usdz -o MyObject.referenceobject
xcrun createml objecttracker -s MyObject.usdz -o MyObject.referenceobject -m extended --all-angles
xcrun createml objecttracker -h   # all options (viewing angles, objects to avoid, …)
```

**c) Add it to the app** exactly like step 2 of the quick start (or import it at runtime with +).

Build setting **Strip USDZ Files from Reference Object** (`REFERENCEOBJECT_STRIP_USDZ`) removes the model from the
reference object to save space. Leave it **No** in this app: the overlay and occlusion use that model. Without it the
app falls back to a bounding-box outline.

## 6. visionOS 27 features (WWDC26)

These APIs need the visionOS 27 SDK, so they're compiled out by default (they don't build in Xcode 26).
After upgrading to **Xcode 27** and **visionOS 27** on the headset:

1. Target **ObjectAnchoring** › *Build Settings* › **Active Compilation Conditions** (`SWIFT_ACTIVE_COMPILATION_CONDITIONS`)
   › add `VISIONOS_27_SDK` for Debug and Release.
2. Two new toggles appear in the control window:
   - **High frame rate tracking**: `ReferenceObject.Configuration().highFrameRateTrackingEnabled = true` for per-frame
     poses of moving / handheld objects. It costs more power, and the anchor is removed as soon as the object leaves the view.
   - **Show metric pose**: the label shows `anchor.coordinateSpace(correction: .none)` (true metric position, for
     measuring) instead of the default rendered pose (`.rendered`, display-corrected so content stays visually aligned).
3. Retrain reference objects with the latest Create ML to get more accurate, lower-latency tracking.

## 7. Covered by the links but not built into the app

- **Reality Composer Pro** (no code): new visionOS app with *Immersive Space Renderer: RealityKit* › open the
  `.realitycomposerpro` package › delete the default spheres › **+ › Transform** › *Add Component › Anchoring* ›
  *Target: Object* › *Anchor Object*: choose the `.referenceobject` › place content on the semi-transparent visual cue.
  The app's **RealityKit** mode does the same in code.
- **Enterprise tracking parameters:** with the *Object Tracking Parameter Adjustment* entitlement
  (Apple Developer Enterprise Program) you can pass `ObjectTrackingProvider.TrackingConfiguration`
  (`maximumTrackableInstances`, `maximumInstancesPerReferenceObject`, `detectionRate`). Not available to normal teams.
- **iOS 27:** the same `.referenceobject` loads as an `ARReferenceObject`; put stationary objects in
  `ARWorldTrackingConfiguration.detectionObjects` and moving ones in `trackingObjects`, then handle `ARObjectAnchor`
  in an `ARSessionDelegate`.
- **3D-printed marker:** Apple's sample includes a printable marker you can mount on any object instead of training it.
- **Spatial accessories:** devices with LEDs, an IMU and Bluetooth tracked by `AccessoryTrackingProvider`. Needs hardware.

## 8. Troubleshooting

| Problem | Fix |
|---|---|
| "No reference objects loaded" | The file isn't in the app: tick *Target Membership*, or import it with + |
| Red error when loading | Read the message. A version error means the file needs a newer visionOS (see quick start note) |
| Stays on "Looking for …" | Wrong object, poor light, too far, or an angle excluded at training time (e.g. *Front* only) |
| Content floats in front of / behind the object | USDZ scale didn't match the real object when training: fix the scale and retrain |
| "Object tracking isn't supported here" | You're in the Simulator: run on the Vision Pro |
| Content stays after the object is moved | By design: it marks the last seen position. Use **Hide virtual object** |
| Nothing happens in a window | Tracking only runs in the immersive space: press **Start Tracking** |

## Files

```
ObjectAnchoring/
├── ObjectAnchoring.xcodeproj
├── Info.plist
└── ObjectAnchoring/
    ├── ObjectAnchoringApp.swift          App, window + immersive space
    ├── AppModel.swift                    Shared state and options
    ├── ContentView.swift                 Control window
    ├── ReferenceObjectLoader.swift       Loads .referenceobject files (bundle + import)
    ├── ImmersiveView.swift               Picks the ARKit or RealityKit path
    ├── ARKitObjectTrackingView.swift     ARKit ObjectTrackingProvider path
    ├── RealityKitObjectAnchoringView.swift  RealityKit AnchorEntity path
    ├── ObjectAnchorVisualization.swift   Overlay, label, collider for one tracked object
    ├── ObjectOverlay.swift               Translucent / occlusion model, bounding-box fallback
    └── ObjectInfoLabel.swift             Floating SwiftUI label
```
