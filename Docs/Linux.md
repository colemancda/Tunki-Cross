# Tunki Cross on Linux

The Linux build runs the same game sources as the iOS, macOS and tvOS apps. SwiftUI comes from
[Cacao](https://github.com/PureSwift/Cacao) and SceneKit from [swift-scene](https://github.com/PureSwift/swift-scene).
The window, input and GPU go through SDL3, and text is drawn with Cairo and fontconfig.

## Layout

- `Package.swift` (repository root) builds the `TunkiCross` executable with `swift build`. It takes its sources from
  `TunkiCross.swiftpm/Sources` and `Sources/Linux`, and its resources from `TunkiCross.swiftpm/Resources`. Xcode and
  Swift Playgrounds keep using `TunkiCross.swiftpm` and `TunkiCross.xcodeproj`.
- `Sources/Linux` has what Linux needs in place of Apple frameworks:
  - `SceneSurface.swift` shows the offscreen SceneKit frames in Cacao.
  - `LinuxStandIns.swift` has `PlatformColor` and `Bundle.game`.
  - `LinuxAudioPlayer.swift` is an `AVAudioPlayer` on an SDL_mixer track, so `SoundPlayer` plays the same way.
  - `LinuxGameCenter.swift` is a Game Center that is never signed in.
  - `SceneKitAdditions.swift` adds the SceneKit calls swift-scene doesn't have yet.
- `Resources/Linux/Sounds` has Ogg Vorbis copies of the game's sounds, because SDL_mixer can't read AAC. The m4a
  files are left out of the Linux build. After changing a sound, run `Tools/Linux/convert_sounds.sh` (its header
  says how to run it through Docker).
- In the shared sources, the Apple-only parts are behind `#if canImport(...)`: GameKit, AVFoundation, GameController,
  CoreText and UIKit. `GameView` shows the scene through `SceneSurface` on Linux.

## Build and run

On Linux with Swift 6 (the Docker image uses 6.4), SDL 3.4, SDL3_mixer 3.2, Cairo and fontconfig. Debian 13 has
neither SDL version, so `Tools/Linux/Dockerfile` builds both from source; it also lists the other packages:

```bash
swift build
```

```bash
.build/debug/TunkiCross
```

From macOS, through Docker:

```bash
docker build -t tunkicross-linux Tools/Linux
```

```bash
docker run --rm -v "$PWD":/src -w /src tunkicross-linux swift build
```

Without a sound card, `SDL_AUDIO_DRIVER=disk` makes SDL write what it plays to `sdlaudio.raw` in the working
directory (16-bit stereo).

To see a frame without a display, Cacao saves a screenshot after a delay and quits:

```bash
docker run --rm -v "$PWD":/src -w /src -e CACAO_SCREENSHOT=/src/.build/shot.png -e CACAO_SCREENSHOT_DELAY=10 -e LIBGL_ALWAYS_SOFTWARE=1 tunkicross-linux xvfb-run -a -s "-screen 0 720x1000x24" .build/debug/TunkiCross
```

The image has `xdotool` to press keys in the virtual display. Run `xdotool windowfocus` on the game's window first,
because there is no window manager to give it focus.

## Package

`Tools/build_linux.sh` makes a release build and packs it as `.build/dist/tunki-cross-linux-<arch>.tar.gz`:

```bash
docker run --rm -v "$PWD":/src -w /src tunkicross-linux Tools/build_linux.sh
```

The archive contains:

- the stripped binary, with the Swift runtime linked in;
- the resources bundle;
- `libSDL3` and `libSDL3_mixer` in `lib/`, found through an `$ORIGIN` rpath.

The machine still has to provide glibc, libstdc++, Cairo, fontconfig, the GPU driver and the display server. For
x86_64, add `--platform linux/amd64` to both Docker commands.

## Differences from the Apple apps

- **Models.** The USDZ files say Z is up but are modelled Y up, which is how Apple's SceneKit shows them.
  swift-scene follows OpenUSD and stands Z-up stages up, so `VoxelAssetFactory.loadModel` turns them back on Linux.
- **Keys.** The arrows and Return work. Space and the letter keys (WASD, Z/C, Q/E, G, M) don't reach the game yet:
  Cacao's SDL host only sends a plain character as text input, which is off unless a text field has focus.
- **Controllers and Game Center.** Neither is available. The leaderboard button stays hidden.
- **Performance.** `flattenedClone()` is a plain clone, so each piece of the scenery is its own draw call.

## Follow-ups

- Cacao: send plain character keys as key presses when no text field has focus, so space and the letter shortcuts
  work.
- Gamepads through SDL3's gamepad API, feeding `InputRouter`.
- Upstream `Sources/Linux/SceneKitAdditions.swift` to swift-scene: `flattenedClone`, `convertVector(_:to:)`,
  `presentation`, `currentViewport` and `SCNBox.chamferSegmentCount`.
