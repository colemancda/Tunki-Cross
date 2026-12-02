#if os(Linux)
import Foundation
import SceneKit

// The few Apple types the game's shared sources use, on Linux, under the names those sources already use, so they
// build with only their imports behind `#if canImport(...)`. Each does only what the game asks of it.

/// A colour for the scene, in sRGB components from 0 to 1, as `UIColor` and `NSColor` are on Apple platforms:
/// swift-scene takes any `SCNColorContents` for materials, lights, fog and backgrounds.
final class PlatformColor: SCNColorContents, @unchecked Sendable {

    let red: CGFloat
    let green: CGFloat
    let blue: CGFloat
    let alpha: CGFloat

    init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    convenience init(white: CGFloat, alpha: CGFloat) {
        self.init(red: white, green: white, blue: white, alpha: alpha)
    }

    static let white = PlatformColor(white: 1, alpha: 1)
    static let black = PlatformColor(white: 0, alpha: 1)
    static let clear = PlatformColor(white: 0, alpha: 0)
    static let red = PlatformColor(red: 1, green: 0, blue: 0, alpha: 1)

    var scnColorComponents: SIMD4<Float> {
        SIMD4(Float(red), Float(green), Float(blue), Float(alpha))
    }
}

/// `AVAudioPlayer`'s API, as `SoundPlayer` uses it, playing nothing yet: SDL3_mixer will play the effects and
/// music behind it, once the sounds are also converted to Ogg Vorbis.
final class AVAudioPlayer {

    var volume: Float = 1
    var numberOfLoops = 0
    var currentTime: TimeInterval = 0
    private(set) var isPlaying = false

    init(contentsOf url: URL) throws {}

    @discardableResult
    func prepareToPlay() -> Bool { true }

    @discardableResult
    func play() -> Bool { false }

    func pause() {}

    func stop() {}
}

extension Bundle {
    /// Where the game's resources are: SwiftPM's resource bundle beside the executable.
    static var game: Bundle { .module }
}
#endif
