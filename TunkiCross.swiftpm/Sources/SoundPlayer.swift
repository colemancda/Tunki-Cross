import AVFoundation
import SwiftUI

/// Plays the game's sound effects (Resources/Sounds, from Kenney's CC0 audio packs).
/// Sounds mix with other audio and follow the ring/silent switch; the player can also mute them.
@MainActor
final class SoundPlayer: ObservableObject {
    static let shared = SoundPlayer()

    enum Effect: String, CaseIterable {
        case hop, log, coin, hit, kick, splash, swoop, screech, bell
        case gameOver = "gameover"
        case achievement, click, select

        /// How many recordings there are (sfx_<name>_1 ... _n); one picked at random each time.
        var variants: Int {
            switch self {
            case .hop: return 3
            case .log, .coin, .hit, .splash: return 2
            default: return 1
            }
        }

        var volume: Float {
            switch self {
            case .hop, .log: return 0.45
            case .click, .select: return 0.6
            case .bell: return 0.5
            default: return 0.85
            }
        }
    }

    @Published private(set) var isMuted = UserDefaults.standard.bool(forKey: "tunki_muted")

    /// Two players per recording, so a sound can start again before it has finished.
    private var players: [String: [AVAudioPlayer]] = [:]

    private init() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        for effect in Effect.allCases {
            for name in Self.files(of: effect) {
                guard let url = Bundle.main.url(forResource: name, withExtension: "m4a") else { continue }
                players[name] = (0..<2).compactMap { _ in
                    let player = try? AVAudioPlayer(contentsOf: url)
                    player?.volume = effect.volume
                    player?.prepareToPlay()
                    return player
                }
            }
        }
    }

    func play(_ effect: Effect) {
        guard !isMuted, let name = Self.files(of: effect).randomElement(), let pool = players[name] else { return }
        let player = pool.first(where: { !$0.isPlaying }) ?? pool[0]
        player.currentTime = 0
        player.play()
    }

    func toggleMute() {
        isMuted.toggle()
        UserDefaults.standard.set(isMuted, forKey: "tunki_muted")
        if !isMuted { play(.click) }
    }

    private static func files(of effect: Effect) -> [String] {
        effect.variants == 1 ? ["sfx_\(effect.rawValue)"] : (1...effect.variants).map { "sfx_\(effect.rawValue)_\($0)" }
    }
}
