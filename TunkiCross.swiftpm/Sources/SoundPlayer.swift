import Observation
#if canImport(AVFoundation)
import AVFoundation
#endif
import SwiftUI

/// Plays the game's sound effects (Resources/Sounds, from Kenney's CC0 audio packs; the train horn and
/// pass-by and the jaguar's snarl are CC0 recordings from Freesound, sounds 455157 by L83, 254778 by
/// GreekIrish and 811790 by eZZin) and each level's soundtrack.
/// Sounds mix with other audio and play even with the ring/silent switch on silent (the silent
/// switch muted the whole game); the sound button on the title screen turns them off.
@Observable
@MainActor
final class SoundPlayer {
    static let shared = SoundPlayer()

    enum Effect: String, CaseIterable {
        case hop, log, coin, hit, kick, splash, swoop, screech, bell
        case gameOver = "gameover"
        case achievement, click, select
        case trainHorn = "train_horn"
        case trainPass = "train_pass"
        /// A big cat's snarl (a tigress; no jaguar recordings were to be had) as a jaguar pounces.
        case jaguar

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
            case .trainHorn: return 0.6
            default: return 0.85
            }
        }
    }

    private(set) var isMuted = UserDefaults.standard.bool(forKey: "tunki_muted")

    /// Two players per recording, so a sound can start again before it has finished.
    @ObservationIgnored private var players: [String: [AVAudioPlayer]] = [:]
    /// The level's soundtrack, looping behind the effects, and the file it plays.
    @ObservationIgnored private var music: AVAudioPlayer?
    @ObservationIgnored private var musicName: String?

    private init() {
        #if os(iOS) || os(tvOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        for effect in Effect.allCases {
            for name in Self.files(of: effect) {
                guard let url = Bundle.game.url(forResource: name, withExtension: Self.fileType) else { continue }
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

    /// Loops the soundtrack `name` (a recording in Sounds) from the start, or stops the music when nil.
    /// Asking for the track already playing leaves it running.
    func playMusic(_ name: String?) {
        guard name != musicName else { return }
        music?.stop()
        music = nil
        musicName = name
        guard let name, let url = Bundle.game.url(forResource: name, withExtension: Self.fileType),
              let player = try? AVAudioPlayer(contentsOf: url) else { return }
        player.numberOfLoops = -1
        player.volume = 0.45
        player.prepareToPlay()
        music = player
        if !isMuted { player.play() }
    }

    func toggleMute() {
        isMuted.toggle()
        UserDefaults.standard.set(isMuted, forKey: "tunki_muted")
        if isMuted {
            music?.pause()
        } else {
            music?.play()
            play(.click)
        }
    }

    /// The recordings' format: AAC on Apple platforms, and on Linux, where SDL_mixer can't read AAC, Ogg Vorbis
    /// copies (Tools/Linux/convert_sounds.sh).
    #if os(Linux)
    private static let fileType = "ogg"
    #else
    private static let fileType = "m4a"
    #endif

    private static func files(of effect: Effect) -> [String] {
        effect.variants == 1 ? ["sfx_\(effect.rawValue)"] : (1...effect.variants).map { "sfx_\(effect.rawValue)_\($0)" }
    }
}
