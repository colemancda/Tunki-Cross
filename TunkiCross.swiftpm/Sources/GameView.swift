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
    /// Draw the menus as on a touch screen even with a keyboard or controller connected, for App Store
    /// screenshots taken in a simulator (which reports the Mac's controller).
    static let forcesTouchStyle = ProcessInfo.processInfo.arguments.contains("-TunkiTouchStyle")
    /// Leave Game Center signed out, so its welcome screen doesn't cover App Store screenshots taken in a
    /// fresh simulator.
    static let skipsGameCenter = ProcessInfo.processInfo.arguments.contains("-TunkiNoGameCenter")
    /// The Mac window's first size, e.g. `-TunkiWindowSize 1440x900` for App Store screenshots.
    static let windowSize: CGSize? = {
        let arguments = ProcessInfo.processInfo.arguments
        guard let i = arguments.firstIndex(of: "-TunkiWindowSize"), i + 1 < arguments.count else { return nil }
        let parts = arguments[i + 1].split(separator: "x").compactMap { Double($0) }
        return parts.count == 2 ? CGSize(width: parts[0], height: parts[1]) : nil
    }()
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
