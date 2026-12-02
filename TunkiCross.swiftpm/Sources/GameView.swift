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
        view.backgroundColor = .clear
        return view
    }
}

#if os(macOS)
extension GameView: NSViewRepresentable {
    func makeNSView(context: Context) -> SCNView { makeSceneView() }
    func updateNSView(_ view: SCNView, context: Context) {}
}
#else
extension GameView: UIViewRepresentable {
    func makeUIView(context: Context) -> SCNView { makeSceneView() }
    func updateUIView(_ view: SCNView, context: Context) {}
}
#endif
