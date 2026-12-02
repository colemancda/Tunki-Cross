#if os(Linux)
import CacaoHost
import SceneKit
import SwiftUI

/// Shows an `SCNView` in SwiftUI under Cacao, which has no UIKit to host it, and drives its frames.
///
/// The view's frames are drawn offscreen and published to an `ExternalSurface`. `ExternalSurfaceView` then
/// composites them with the views around and over it. Cacao's loop runs a wake hook on the main actor each time it
/// goes round, and the hook draws a frame whenever the view needs one: while it plays, draws continuously, or has
/// changed. A published frame wakes the loop, and its presents wait for vsync, so a playing view draws once per
/// display refresh, the way a display link would.
///
/// The `SCNView` is sized to the space SwiftUI gives this view, at the display's scale. Input goes to `onInput`,
/// with the view's size: when it's set, the view takes input instead of the SwiftUI gestures around it.
struct SceneSurface: View {

    /// The view whose frames are shown. It's the caller's, and stays the same for the view's life.
    let view: SCNView

    /// Raw input over the view, and the view's size in points.
    var onInput: (@MainActor (ExternalInput, CGSize) -> Void)?

    @Environment(\.displayScale) private var displayScale

    @State private var driver = SceneSurfaceDriver()

    var body: some View {
        GeometryReader { geometry in
            surface(size: geometry.size)
                .onAppear {
                    driver.resize(view, to: geometry.size, scale: displayScale)
                    driver.start(view)
                }
                .onDisappear { driver.stop() }
                .onChange(of: geometry.size) { _, size in
                    driver.resize(view, to: size, scale: displayScale)
                }
                .onChange(of: displayScale) { _, scale in
                    driver.resize(view, to: geometry.size, scale: scale)
                }
        }
    }

    private func surface(size: CGSize) -> ExternalSurfaceView {
        // Drawn at the view's pixel size, so one frame pixel is one display pixel.
        let surface = ExternalSurfaceView(driver.surface, scale: displayScale)
        guard let onInput else { return surface }
        return surface.onInput { input in onInput(input, size) }
    }
}

/// Draws an `SCNView`'s frames from Cacao's loop and publishes them.
@MainActor
final class SceneSurfaceDriver {

    let surface = ExternalSurface()

    private var view: SCNView?

    /// Whether the view is on screen, so its frames are drawn.
    private var isActive = false

    /// Cacao can't remove a wake hook, so each driver adds one, once, that does nothing while it isn't active.
    private var isHooked = false

    /// The last frame's size, to publish a frame again after a resize even when nothing else changed.
    private var publishedSize: CGSize = .zero

    /// Frames drawn, and the time spent drawing and reading them back, for `CACAO_SCENE_STATS`.
    private var stats = FrameStats()

    func start(_ view: SCNView) {
        self.view = view
        isActive = true
        if !isHooked {
            isHooked = true
            HostRuntime.addWakeHook { [weak self] in self?.frame() }
        }
        view.setNeedsDisplay()
        HostRuntime.wake()
    }

    func stop() {
        isActive = false
    }

    func resize(_ view: SCNView, to size: CGSize, scale: CGFloat) {
        guard view.frame.size != size || view.contentScaleFactor != scale else { return }
        view.frame.size = size
        view.contentScaleFactor = scale
        view.setNeedsDisplay()
        HostRuntime.wake()
    }

    /// Draws and publishes a frame if the view needs one.
    private func frame() {
        guard isActive, let view, view.needsFrame || view.drawableSize != publishedSize else { return }
        let started = SCNRenderer.systemTime
        guard let image = view.renderFrame(atTime: started) else { return }
        // The sky fills the view, so the frame needs no blending.
        image.pixels.withUnsafeBytes { pixels in
            surface.publish(
                pixels: pixels,
                width: image.width,
                height: image.height,
                bytesPerRow: image.bytesPerRow,
                format: .rgba,
                rowOrder: .topFirst,
                isOpaque: true
            )
        }
        publishedSize = view.drawableSize
        stats.record(SCNRenderer.systemTime - started, at: started, size: image.width * image.height)
    }
}

/// Prints how long frames take to draw, each second, when `CACAO_SCENE_STATS` is set.
private struct FrameStats {

    private let isEnabled = ProcessInfo.processInfo.environment["CACAO_SCENE_STATS"] != nil

    private var start: TimeInterval?
    private var frames = 0
    private var drawing: TimeInterval = 0

    mutating func record(_ seconds: TimeInterval, at time: TimeInterval, size pixels: Int) {
        guard isEnabled else { return }
        let start = start ?? time
        self.start = start
        frames += 1
        drawing += seconds
        guard time - start >= 1 else { return }
        let rate = Double(frames) / (time - start)
        let average = drawing / Double(frames) * 1000
        // To standard error, which isn't buffered.
        let line = "SceneSurface: \(Int(rate.rounded())) fps, \(String(format: "%.1f", average)) ms to draw and read back \(pixels) pixels\n"
        FileHandle.standardError.write(Data(line.utf8))
        self.start = time
        frames = 0
        drawing = 0
    }
}
#endif
