#if os(Linux)
import Foundation
import CSDL3
import CSDL3Mixer

/// SDL_mixer's mixer on the default playback device, made when the first sound is loaded, and the sounds it has
/// loaded. Nil where there's no audio device: the game is then silent.
@MainActor
private enum Mixer {

    static let device: OpaquePointer? = {
        guard SDL_InitSubSystem(SDL_INIT_AUDIO), MIX_Init() else { return nil }
        // SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK, a cast that Swift can't import.
        return MIX_CreateMixerDevice(SDL_AudioDeviceID(0xFFFF_FFFF), nil)
    }()

    /// Each file is loaded once, and its tracks share it.
    private static var loaded: [URL: OpaquePointer] = [:]

    static func audio(_ url: URL) -> OpaquePointer? {
        if let audio = loaded[url] { return audio }
        guard let device else { return nil }
        // Effects are decoded up front, so they start at once; the soundtracks, minutes long, are decoded as they play.
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? .max
        guard let audio = MIX_LoadAudio(device, url.path, size < 512 * 1024) else { return nil }
        loaded[url] = audio
        return audio
    }
}

/// `AVAudioPlayer`'s API, as `SoundPlayer` uses it, on an SDL_mixer track: one sound, played at `volume`, looping
/// `numberOfLoops` times more (forever when -1). The mixer adds up every track that's playing.
@MainActor
final class AVAudioPlayer {

    enum LoadError: Error {
        case unreadable(URL)
    }

    var volume: Float = 1 {
        didSet { MIX_SetTrackGain(track, volume) }
    }

    var numberOfLoops = 0

    /// `SoundPlayer` only sets it to 0, to play a sound again from its start: the next `play()` does.
    var currentTime: TimeInterval = 0 {
        didSet { isPaused = false }
    }

    var isPlaying: Bool {
        MIX_TrackPlaying(track)
    }

    private let track: OpaquePointer
    private var isPaused = false

    init(contentsOf url: URL) throws {
        guard let device = Mixer.device, let audio = Mixer.audio(url), let track = MIX_CreateTrack(device) else {
            throw LoadError.unreadable(url)
        }
        MIX_SetTrackAudio(track, audio)
        self.track = track
    }

    deinit {
        MIX_DestroyTrack(track)
    }

    @discardableResult
    func prepareToPlay() -> Bool { true }

    /// Resumes a paused sound, or plays it from the start.
    @discardableResult
    func play() -> Bool {
        MIX_SetTrackGain(track, volume)
        if isPaused {
            isPaused = false
            return MIX_ResumeTrack(track)
        }
        let options = SDL_CreateProperties()
        defer { SDL_DestroyProperties(options) }
        SDL_SetNumberProperty(options, MIX_PROP_PLAY_LOOPS_NUMBER, Int64(numberOfLoops))
        return MIX_PlayTrack(track, options)
    }

    func pause() {
        isPaused = MIX_PauseTrack(track)
    }

    func stop() {
        isPaused = false
        MIX_StopTrack(track, 0)
    }
}
#endif
