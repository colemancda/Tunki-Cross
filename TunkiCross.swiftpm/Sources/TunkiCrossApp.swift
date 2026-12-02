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
                        picker(controller.level.displayName, systemImage: "map.fill", previousKey: "z", nextKey: "c") { step in
                            controller.selectLevel(controller.level.cycled(by: step))
                        }
                        picker(controller.character.displayName, systemImage: "bird.fill", previousKey: "q", nextKey: "e") { step in
                            controller.selectCharacter(controller.character.cycled(by: step))
                        }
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
                        
                        Button(action: {
                            SoundPlayer.shared.play(.click)
                            controller.resetGame()
                        }) {
                            Text("PLAY AGAIN")
                                .blockText(size: 20)
                                .padding(.horizontal, 28)
                                .padding(.vertical, 12)
                                .background(GameFont.orange)
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(GameFont.outline, lineWidth: 3))
                        }
                        .keyboardShortcut(.space, modifiers: [])
                        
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
        }
    }
    
    /// A title-screen choice with arrows either side (level, character); `choose` gets -1 or +1.
    private func picker(_ name: String, systemImage: String, previousKey: KeyEquivalent, nextKey: KeyEquivalent,
                        choose: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 14) {
            Button {
                SoundPlayer.shared.play(.select)
                choose(-1)
            } label: {
                Image(systemName: "chevron.left.circle.fill").font(.system(size: 30))
            }
            .keyboardShortcut(previousKey, modifiers: [])
            Label(name, systemImage: systemImage)
                .blockText(size: 16)
                .frame(minWidth: 220)
            Button {
                SoundPlayer.shared.play(.select)
                choose(1)
            } label: {
                Image(systemName: "chevron.right.circle.fill").font(.system(size: 30))
            }
            .keyboardShortcut(nextKey, modifiers: [])
        }
        .foregroundColor(GameFont.orange)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.45))
        .clipShape(Capsule())
    }
    
    /// Opens the Game Center leaderboard; hidden until the player is signed in.
    @ViewBuilder
    private var leaderboardButton: some View {
        if gameCenter.isAuthenticated {
            Button(action: {
                SoundPlayer.shared.play(.click)
                gameCenter.showLeaderboard()
            }) {
                Label("LEADERBOARD", systemImage: "trophy.fill")
                    .blockText(size: 14)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(GameFont.orange)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(GameFont.outline, lineWidth: 2))
            }
            .buttonStyle(.plain)
        }
    }
    
    /// Opens Game Center (achievements, friends), or its sign-in if the player is not signed in.
    private var gameCenterButton: some View {
        Button(action: {
            SoundPlayer.shared.play(.click)
            gameCenter.showDashboard()
        }) {
            Image(systemName: "gamecontroller.fill")
                .font(.system(size: 16, weight: .black))
                .foregroundColor(.white)
                .frame(width: 44, height: 34)
                .background(Color.black.opacity(0.45))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Game Center")
    }

    /// Turns the sound effects on or off; the choice is remembered.
    private var soundButton: some View {
        Button(action: { sound.toggleMute() }) {
            Image(systemName: sound.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 16, weight: .black))
                .foregroundColor(.white)
                .frame(width: 38, height: 34)
                .background(Color.black.opacity(0.45))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(sound.isMuted ? "Sound off" : "Sound on")
    }
}
