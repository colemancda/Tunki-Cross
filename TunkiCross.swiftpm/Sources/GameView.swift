import SwiftUI
import SceneKit

/// Launch options for playtesting, e.g. `open TunkiCross.app --args -TunkiStats -TunkiNoIdleCondor`.
enum DebugOptions {
    /// Show SceneKit's frame rate, draw call and triangle counts.
    static let showsStatistics = ProcessInfo.processInfo.arguments.contains("-TunkiStats")
    /// Keep the camera from creeping forward, so standing still is safe (backtracking still summons the condor).
    static let disablesIdleCondor = ProcessInfo.processInfo.arguments.contains("-TunkiNoIdleCondor")
    /// Put one of each lane right after the safe start: a llama pasture on row 4, a river on 5,
    /// Inca stone on 6, a busy road on 7 and a railway on 8.
    static let featureTest = ProcessInfo.processInfo.arguments.contains("-TunkiFeatureTest")
}

/// Hosts the game scene in an `SCNView`, which (unlike SwiftUI's `SceneView`) exposes statistics and frame pacing.
struct GameView {
    let scene: SCNScene
    let delegate: SCNSceneRendererDelegate

    private func makeSceneView() -> SCNView {
        let view = SCNView(frame: .zero)
        view.scene = scene
        view.delegate = delegate
        view.rendersContinuously = true
        view.preferredFramesPerSecond = 60
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = false
        view.showsStatistics = DebugOptions.showsStatistics
        view.backgroundColor = PlatformColor.clear
        return view
    }
}

#if os(macOS)
extension GameView: NSViewRepresentable {
    func makeNSView(context: Context) -> SCNView { makeSceneView() }
    func updateNSView(_ view: SCNView, context: Context) {}
}
#elseif canImport(UIKit)
extension GameView: UIViewRepresentable {
    func makeUIView(context: Context) -> SCNView { makeSceneView() }
    func updateUIView(_ view: SCNView, context: Context) {}
}
#else
/// On Linux, Cacao's SwiftUI has no platform views: the scene's frames are drawn offscreen and shown by
/// `SceneSurface`, and the SwiftUI taps and drags around it reach the game as they do on iOS.
extension GameView: View {
    var body: some View {
        SceneHost(make: makeSceneView)
    }
}

/// Makes the `SCNView` once, when first shown, as `makeUIView` does: `GameView` itself is made again whenever
/// the HUD around it changes.
private struct SceneHost: View {
    let make: () -> SCNView
    @State private var view: SCNView?

    var body: some View {
        ZStack {
            if let view {
                SceneSurface(view: view)
            }
        }
        .onAppear {
            if view == nil { view = make() }
        }
    }
}
#endif

#if !os(Linux)
extension Bundle {
    /// Where the game's resources are: the app bundle.
    static var game: Bundle { .main }
}
#endif
