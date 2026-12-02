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
    private static let logo: Image? = {
        guard let url = Bundle.main.url(forResource: "logo", withExtension: "png") else { return nil }
        #if os(macOS)
        return NSImage(contentsOf: url).map { Image(nsImage: $0) }
        #else
        return UIImage(contentsOfFile: url.path).map { Image(uiImage: $0) }
        #endif
    }()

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
                if case .gameOver = controller.gameState {
                    controller.resetGame()
                } else {
                    inputRouter.emit(.forward)
                }
            }
            
            // Top HUD
            VStack {
                HStack {
                    Text("\(controller.score)")
                        .font(.system(size: 44, weight: .black, design: .rounded))
                        .foregroundColor(.white)
                        .shadow(color: .black.opacity(0.6), radius: 2, x: 2, y: 2)
                    
                    Spacer()
                    
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color.yellow)
                            .frame(width: 22, height: 22)
                            .overlay(Circle().stroke(Color.orange, lineWidth: 2))
                        Text("\(controller.coins)")
                            .font(.system(size: 24, weight: .heavy, design: .rounded))
                            .foregroundColor(.yellow)
                            .shadow(color: .black.opacity(0.6), radius: 2, x: 1, y: 1)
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
                                .font(.system(size: 40, weight: .black, design: .rounded))
                                .foregroundColor(.orange)
                                .shadow(color: .black, radius: 2, x: 2, y: 2)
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
                            soundButton
                        }
                        Text("Tap, Swipe, WASD / Arrows, or Gamepad to Hop")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(Color.black.opacity(0.45))
                            .clipShape(Capsule())
                    }
                    .padding(.bottom, 48)
                }
                
                if case .gameOver(let reason) = controller.gameState {
                    VStack(spacing: 14) {
                        Text(reason.title)
                            .font(.system(size: 24, weight: .black, design: .rounded))
                            .foregroundColor(.white)
                        
                        Button(action: {
                            SoundPlayer.shared.play(.click)
                            controller.resetGame()
                        }) {
                            Text("PLAY AGAIN")
                                .font(.system(size: 20, weight: .black, design: .rounded))
                                .foregroundColor(.black)
                                .padding(.horizontal, 28)
                                .padding(.vertical, 12)
                                .background(Color.yellow)
                                .clipShape(Capsule())
                        }
                        .keyboardShortcut(.space, modifiers: [])
                        
                        leaderboardButton
                    }
                    .padding(24)
                    .background(Color.black.opacity(0.72))
                    .clipShape(RoundedRectangle(cornerRadius: 20))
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
                .font(.system(size: 20, weight: .heavy, design: .rounded))
                .foregroundColor(.white)
                .frame(minWidth: 220)
            Button {
                SoundPlayer.shared.play(.select)
                choose(1)
            } label: {
                Image(systemName: "chevron.right.circle.fill").font(.system(size: 30))
            }
            .keyboardShortcut(nextKey, modifiers: [])
        }
        .foregroundColor(.orange)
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
                    .font(.system(size: 15, weight: .black, design: .rounded))
                    .foregroundColor(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.orange)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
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
