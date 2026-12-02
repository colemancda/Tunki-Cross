import SwiftUI
import SceneKit

@main
struct TunkiCrossApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    /// The game logo (Resources/Images/logo.png), or nil if it is missing from the bundle.
    private static let logo = bundleImage("logo")
    /// The Inti coin beside the coin count (Resources/Images/inti_coin_icon.png).
    private static let coinIcon = bundleImage("inti_coin_icon")

    private static func bundleImage(_ name: String) -> Image? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "png") else { return nil }
        #if os(macOS)
        return NSImage(contentsOf: url).map { Image(nsImage: $0) }
        #else
        return UIImage(contentsOfFile: url.path).map { Image(uiImage: $0) }
        #endif
    }

    @StateObject private var controller = GameSceneController()
    @StateObject private var inputRouter = InputRouter()
    @ObservedObject private var gameCenter = GameCenter.shared
    @ObservedObject private var sound = SoundPlayer.shared
    
    var body: some View {
        ZStack {
            GameView(scene: controller.scene, delegate: controller)
            .ignoresSafeArea()
            .gesture(
                DragGesture(minimumDistance: 18)
                    .onEnded { value in
                        let dx = value.translation.width
                        let dy = value.translation.height
                        if abs(dx) > abs(dy) {
                            inputRouter.emit(dx > 0 ? .right : .left)
                        } else {
                            inputRouter.emit(dy < 0 ? .forward : .backward)
                        }
                    }
            )
            .onTapGesture {
                // After a loss only the Play Again button goes back to the menu.
                if case .gameOver = controller.gameState { return }
                inputRouter.emit(.forward)
            }
            
            // Top HUD
            VStack {
                HStack {
                    Text("\(controller.score)")
                        .blockText(size: 44)
                    
                    Spacer()
                    
                    HStack(spacing: 6) {
                        if let coinIcon = Self.coinIcon {
                            coinIcon
                                .resizable()
                                .interpolation(.high)
                                .frame(width: 32, height: 32)
                                .accessibilityHidden(true)
                        } else {
                            Circle()
                                .fill(GameFont.gold)
                                .frame(width: 22, height: 22)
                                .overlay(Circle().stroke(GameFont.orange, lineWidth: 2))
                        }
                        Text("\(controller.coins)")
                            .blockText(size: 24, color: GameFont.gold)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.35))
                    .clipShape(Capsule())
                }
                .padding(.horizontal, 24)
                .padding(.top, 16)
                
                // The logo sits at the top of the title screen, clear of the player below.
                if controller.gameState == .ready {
                    Group {
                        if let logo = Self.logo {
                            logo
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                                .frame(maxWidth: 300)
                                .shadow(color: .black.opacity(0.35), radius: 3, x: 0, y: 3)
                                .accessibilityLabel("Tunki Cross")
                        } else {
                            Text("TUNKI CROSS")
                                .blockText(size: 40, color: GameFont.orange)
                        }
                    }
                    .padding(.horizontal, 24)
                }
                
                Spacer()
                
                if controller.gameState == .ready {
                    VStack(spacing: 8) {
                        picker(controller.level.displayName, systemImage: "map.fill",
                               previous: .previousLevel, next: .nextLevel)
                        picker(controller.character.displayName, systemImage: "bird.fill",
                               previous: .previousCharacter, next: .nextCharacter)
                        HStack(spacing: 10) {
                            leaderboardButton
                            gameCenterButton
                            soundButton
                        }
                    }
                    .padding(.bottom, 48)
                }
                
                if case .gameOver(let reason) = controller.gameState {
                    VStack(spacing: 14) {
                        Text(reason.title)
                            .blockText(size: 20)
                            .multilineTextAlignment(.center)
                            .lineSpacing(6)
                        
                        // Space, Return and the controller's A button press this too (see `perform`).
                        Button(action: { perform(.confirm) }) {
                            HStack(spacing: 10) {
                                hint(for: .confirm)
                                Text("PLAY AGAIN")
                                    .blockText(size: 20)
                            }
                            .padding(.horizontal, 28)
                            .padding(.vertical, 12)
                            .background(GameFont.orange)
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(GameFont.outline, lineWidth: 3))
                        }
                        .buttonStyle(.plain)
                        
                        leaderboardButton
                    }
                    .padding(24)
                    .background(Color.black.opacity(0.72))
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .padding(.horizontal, 20)
                    .padding(.bottom, 48)
                }
            }
            
            // Invisible keyboard capture buttons for macOS & iPadOS external keyboards
            VStack {
                Button("") { perform(.confirm) }
                    .keyboardShortcut(.space, modifiers: [])
                Button("") { perform(.confirm) }
                    .keyboardShortcut(.return, modifiers: [])
                Button("") { inputRouter.emit(.forward) }
                    .keyboardShortcut(.upArrow, modifiers: [])
                Button("") { inputRouter.emit(.forward) }
                    .keyboardShortcut("w", modifiers: [])
                Button("") { inputRouter.emit(.backward) }
                    .keyboardShortcut(.downArrow, modifiers: [])
                Button("") { inputRouter.emit(.backward) }
                    .keyboardShortcut("s", modifiers: [])
                Button("") { inputRouter.emit(.left) }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                Button("") { inputRouter.emit(.left) }
                    .keyboardShortcut("a", modifiers: [])
                Button("") { inputRouter.emit(.right) }
                    .keyboardShortcut(.rightArrow, modifiers: [])
                Button("") { inputRouter.emit(.right) }
                    .keyboardShortcut("d", modifiers: [])
            }
            .frame(width: 0, height: 0)
            .opacity(0.001)
        }
        .onAppear {
            gameCenter.authenticate()
            inputRouter.onHop = { direction in
                controller.handleHop(direction)
            }
            inputRouter.onCommand = { command in
                perform(command)
            }
        }
    }

    /// Does what a menu button, its key or its controller button asks; the title-screen choices only
    /// work on the title screen.
    private func perform(_ command: MenuCommand) {
        let onTitle = controller.gameState == .ready
        switch command {
        case .confirm:
            if case .gameOver = controller.gameState {
                SoundPlayer.shared.play(.click)
                controller.resetGame()
            } else {
                inputRouter.emit(.forward)
            }
        case .previousLevel, .nextLevel:
            guard onTitle else { return }
            SoundPlayer.shared.play(.select)
            controller.selectLevel(controller.level.cycled(by: command == .nextLevel ? 1 : -1))
        case .previousCharacter, .nextCharacter:
            guard onTitle else { return }
            SoundPlayer.shared.play(.select)
            controller.selectCharacter(controller.character.cycled(by: command == .nextCharacter ? 1 : -1))
        case .leaderboard:
            guard controller.gameState != .playing, gameCenter.isAuthenticated else { return }
            SoundPlayer.shared.play(.click)
            gameCenter.showLeaderboard()
        case .gameCenter:
            guard onTitle else { return }
            SoundPlayer.shared.play(.click)
            gameCenter.showDashboard()
        case .toggleSound:
            guard onTitle else { return }
            sound.toggleMute()
        }
    }

    /// The key or controller button for `command`, beside its on-screen button; nothing on touch.
    @ViewBuilder
    private func hint(for command: MenuCommand, color: Color = .white) -> some View {
        switch inputRouter.style {
        case .touch:
            EmptyView()
        case .keyboard:
            Text(MenuKey.label(for: command))
                .font(GameFont.font(size: 10))
                .foregroundColor(GameFont.outline)
                .padding(.horizontal, 4)
                .frame(minWidth: 18, minHeight: 18)
                .background(GameFont.cream)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(GameFont.outline, lineWidth: 1.5))
                .accessibilityHidden(true)
        case .controller(let glyphs):
            Image(systemName: glyphs.symbol(for: command))
                .font(.system(size: 18, weight: .bold))
                .foregroundColor(color)
                .accessibilityHidden(true)
        }
    }

    /// The keyboard shortcut for `command`'s button: its letter key, no modifiers.
    private func key(_ command: MenuCommand) -> KeyEquivalent {
        KeyEquivalent(Character(MenuKey.label(for: command).lowercased()))
    }
    
    /// A title-screen choice with arrows either side (level, character), each with its key or
    /// controller button beside it.
    private func picker(_ name: String, systemImage: String, previous: MenuCommand, next: MenuCommand) -> some View {
        HStack(spacing: 10) {
            Button { perform(previous) } label: {
                HStack(spacing: 4) {
                    hint(for: previous, color: GameFont.cream)
                    Image(systemName: "chevron.left.circle.fill").font(.system(size: 30))
                }
            }
            .keyboardShortcut(key(previous), modifiers: [])
            Label(name, systemImage: systemImage)
                .blockText(size: 16)
                .frame(minWidth: inputRouter.style == .touch ? 220 : 196)
            Button { perform(next) } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right.circle.fill").font(.system(size: 30))
                    hint(for: next, color: GameFont.cream)
                }
            }
            .keyboardShortcut(key(next), modifiers: [])
        }
        .foregroundColor(GameFont.orange)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.45))
        .clipShape(Capsule())
    }
    
    /// Opens the Game Center leaderboards (high score and coins); hidden until the player is signed in.
    @ViewBuilder
    private var leaderboardButton: some View {
        if gameCenter.isAuthenticated {
            Button(action: { perform(.leaderboard) }) {
                HStack(spacing: 8) {
                    hint(for: .leaderboard)
                    Label("LEADERBOARD", systemImage: "trophy.fill")
                        .blockText(size: 14)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(GameFont.orange)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(GameFont.outline, lineWidth: 2))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(key(.leaderboard), modifiers: [])
        }
    }
    
    /// Opens Game Center (achievements, friends), or its sign-in if the player is not signed in.
    private var gameCenterButton: some View {
        Button(action: { perform(.gameCenter) }) {
            HStack(spacing: 6) {
                hint(for: .gameCenter)
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: 16, weight: .black))
                    .foregroundColor(.white)
            }
            .frame(minWidth: 44, minHeight: 34)
            .padding(.horizontal, inputRouter.style == .touch ? 0 : 8)
            .background(Color.black.opacity(0.45))
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(key(.gameCenter), modifiers: [])
        .accessibilityLabel("Game Center")
    }

    /// Turns the sound effects on or off; the choice is remembered.
    private var soundButton: some View {
        Button(action: { perform(.toggleSound) }) {
            HStack(spacing: 6) {
                hint(for: .toggleSound)
                Image(systemName: sound.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 16, weight: .black))
                    .foregroundColor(.white)
            }
            .frame(minWidth: 38, minHeight: 34)
            .padding(.horizontal, inputRouter.style == .touch ? 0 : 8)
            .background(Color.black.opacity(0.45))
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(key(.toggleSound), modifiers: [])
        .accessibilityLabel(sound.isMuted ? "Sound off" : "Sound on")
    }
}
