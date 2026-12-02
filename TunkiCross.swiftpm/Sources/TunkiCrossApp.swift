import SwiftUI
import SceneKit

@main
struct TunkiCrossApp: App {
    // Made once here: a view's `@State` builds its value again each time the view is recreated.
    @State private var controller = GameSceneController()
    @State private var inputRouter = InputRouter()

    var body: some Scene {
        WindowGroup {
            ContentView(controller: controller, inputRouter: inputRouter)
                #if os(macOS)
                .frame(minWidth: 480, minHeight: 600)
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 720, height: 900)
        #endif
    }
}

struct ContentView: View {
    /// The game logo (Resources/Images/logo.png), or nil if it is missing from the bundle.
    private static let logo = bundleImage("logo")
    /// The Inti coin beside the coin count (Resources/Images/inti_coin_icon.png).
    private static let coinIcon = bundleImage("inti_coin_icon")

    private static func bundleImage(_ name: String) -> Image? {
        guard let url = Bundle.game.url(forResource: name, withExtension: "png") else { return nil }
        #if os(macOS)
        return NSImage(contentsOf: url).map { Image(nsImage: $0) }
        #elseif canImport(UIKit)
        return UIImage(contentsOfFile: url.path).map { Image(uiImage: $0) }
        #else
        return (try? Data(contentsOf: url)).map { Image(pngData: $0) }
        #endif
    }

    let controller: GameSceneController
    let inputRouter: InputRouter
    private let gameCenter = GameCenter.shared
    private let sound = SoundPlayer.shared
    /// The menu button the keyboard or a controller has picked; Space, Return or A presses it.
    @State private var selection: MenuItem = .play
    /// The menu button the Apple TV focus engine has picked (the Siri Remote and controllers move it).
    @FocusState private var focus: MenuItem?

    var body: some View {
        ZStack {
            GameView(scene: controller.scene, delegate: controller)
            .ignoresSafeArea()
            #if !os(tvOS)
            .gesture(
                DragGesture(minimumDistance: 18)
                    .onEnded { value in
                        let dx = value.translation.width
                        let dy = value.translation.height
                        if abs(dx) > abs(dy) {
                            controller.handleHop(dx > 0 ? .right : .left)
                        } else {
                            controller.handleHop(dy < 0 ? .forward : .backward)
                        }
                    }
            )
            .onTapGesture {
                // After a loss only the Play Again button goes back to the menu.
                if case .gameOver = controller.gameState { return }
                controller.handleHop(.forward)
            }
            #endif
            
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
                        if showsPlayButton {
                            menuButton(.play) {
                                HStack(spacing: 10) {
                                    hint(for: .confirm)
                                    Text("PLAY")
                                        .blockText(size: 22)
                                }
                                .padding(.horizontal, 40)
                                .padding(.vertical, 12)
                                .background(GameFont.orange)
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(GameFont.outline, lineWidth: 3))
                            }
                            .padding(.vertical, 4)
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
                        
                        // Space, Return and the controller's A button press this too when it is picked.
                        menuButton(.playAgain) {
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
                        
                        leaderboardButton
                    }
                    .padding(24)
                    .background(Color.black.opacity(0.72))
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .padding(.horizontal, 20)
                    .padding(.bottom, 48)
                }
            }
            
            #if !os(tvOS)
            // Invisible keyboard capture buttons for macOS & iPadOS external keyboards: the arrows and
            // WASD move through the menus and hop in a run; Space and Return press the picked button.
            VStack {
                Button("") { inputRouter.emit(.confirm) }
                    .keyboardShortcut(.space, modifiers: [])
                Button("") { inputRouter.emit(.confirm) }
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
            #endif
        }
        #if os(tvOS)
        .defaultFocus($focus, .play)
        #endif
        .onChange(of: controller.gameState, initial: true) { _, state in
            // Each menu opens with its main button picked.
            let first: MenuItem? = switch state {
            case .ready: .play
            case .gameOver: .playAgain
            case .playing: nil
            }
            if let first {
                selection = first
                #if os(tvOS)
                focus = first
                #endif
            }
        }
        .onAppear {
            gameCenter.authenticate()
            inputRouter.menuIsOpen = { [controller] in controller.gameState != .playing }
            inputRouter.onHop = { direction in
                steer(direction)
            }
            inputRouter.onCommand = { command in
                perform(command)
            }
        }
    }

    // MARK: - Menu navigation

    /// Whether the title screen shows a Play button: with a keyboard, a controller or the Apple TV
    /// remote. On touch the player taps the scene to start.
    private var showsPlayButton: Bool {
        #if os(tvOS)
        return true
        #else
        return inputRouter.style != .touch
        #endif
    }

    /// The menu buttons on screen, row by row from the top, for moving the pick with arrows or a pad.
    private var menuRows: [[MenuItem]] {
        switch controller.gameState {
        case .ready:
            var rows: [[MenuItem]] = [[.previousLevel, .nextLevel], [.previousCharacter, .nextCharacter]]
            if showsPlayButton { rows.append([.play]) }
            rows.append((gameCenter.isAuthenticated ? [.leaderboard] : []) + [.gameCenter, .sound])
            return rows
        case .gameOver:
            return gameCenter.isAuthenticated ? [[.playAgain], [.leaderboard]] : [[.playAgain]]
        case .playing:
            return []
        }
    }

    /// Whether `item` is drawn picked: the focused button on Apple TV, otherwise the keyboard or
    /// controller pick (not shown on touch).
    private func isPicked(_ item: MenuItem) -> Bool {
        #if os(tvOS)
        return focus == item
        #else
        return inputRouter.style != .touch && selection == item
        #endif
    }

    /// An arrow key, WASD, a pad or a stick: moves the pick while a menu is open, hops in a run.
    private func steer(_ direction: HopDirection) {
        guard controller.gameState != .playing else {
            controller.handleHop(direction)
            return
        }
        let rows = menuRows
        guard let row = rows.firstIndex(where: { $0.contains(selection) }),
              let column = rows[row].firstIndex(of: selection) else {
            selection = rows.first?.first ?? .play
            return
        }
        // Up and down keep to the button nearest across, as the rows have different counts.
        func pick(inRow target: Int) {
            let across = (Double(column) + 0.5) / Double(rows[row].count)
            selection = rows[target][min(Int(across * Double(rows[target].count)), rows[target].count - 1)]
        }
        switch direction {
        case .left where column > 0: selection = rows[row][column - 1]
        case .right where column < rows[row].count - 1: selection = rows[row][column + 1]
        case .forward where row > 0: pick(inRow: row - 1)
        case .backward where row < rows.count - 1: pick(inRow: row + 1)
        default: return
        }
        SoundPlayer.shared.play(.select)
    }

    /// Presses a menu button, from a click, a tap or the remote.
    private func press(_ item: MenuItem) {
        selection = item
        // The remote's or controller's own press of this button must not also hop.
        inputRouter.holdOff()
        activate(item)
    }

    private func activate(_ item: MenuItem) {
        switch item {
        case .play, .playAgain: perform(.confirm)
        case .previousLevel: perform(.previousLevel)
        case .nextLevel: perform(.nextLevel)
        case .previousCharacter: perform(.previousCharacter)
        case .nextCharacter: perform(.nextCharacter)
        case .leaderboard: perform(.leaderboard)
        case .gameCenter: perform(.gameCenter)
        case .sound: perform(.toggleSound)
        }
    }

    /// A menu button that shows when it is picked and takes the Apple TV focus.
    private func menuButton<Content: View>(_ item: MenuItem, @ViewBuilder label: () -> Content) -> some View {
        Button { press(item) } label: { label() }
            .buttonStyle(MenuButtonStyle(picked: isPicked(item)))
            #if os(tvOS)
            .focused($focus, equals: item)
            #endif
    }

    /// Does what a menu button, its key or its controller button asks; the title-screen choices only
    /// work on the title screen. Confirm (Space, Return, A) presses the picked menu button.
    private func perform(_ command: MenuCommand) {
        let onTitle = controller.gameState == .ready
        switch command {
        case .confirm:
            if case .gameOver = controller.gameState {
                if selection == .leaderboard, menuRows.joined().contains(.leaderboard) {
                    return perform(.leaderboard)
                }
                SoundPlayer.shared.play(.click)
                controller.resetGame()
            } else if onTitle, selection != .play, menuRows.joined().contains(selection) {
                activate(selection)
            } else {
                controller.handleHop(.forward)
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

    /// A title-screen choice with arrows either side (level, character), each with its key or
    /// controller button beside it.
    private func picker(_ name: String, systemImage: String, previous: MenuCommand, next: MenuCommand) -> some View {
        HStack(spacing: 10) {
            menuButton(previous == .previousLevel ? .previousLevel : .previousCharacter) {
                HStack(spacing: 4) {
                    hint(for: previous, color: GameFont.cream)
                    Image(systemName: "chevron.left.circle.fill").font(.system(size: 30))
                }
            }
            .menuShortcut(previous)
            Label(name, systemImage: systemImage)
                .blockText(size: 16)
                .frame(minWidth: inputRouter.style == .touch ? 220 : 196)
            menuButton(next == .nextLevel ? .nextLevel : .nextCharacter) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right.circle.fill").font(.system(size: 30))
                    hint(for: next, color: GameFont.cream)
                }
            }
            .menuShortcut(next)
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
            menuButton(.leaderboard) {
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
            .menuShortcut(.leaderboard)
        }
    }
    
    /// Opens Game Center (achievements, friends), or its sign-in if the player is not signed in.
    private var gameCenterButton: some View {
        menuButton(.gameCenter) {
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
        .menuShortcut(.gameCenter)
        .accessibilityLabel("Game Center")
    }

    /// Turns the sound effects on or off; the choice is remembered.
    private var soundButton: some View {
        menuButton(.sound) {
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
        .menuShortcut(.toggleSound)
        .accessibilityLabel(sound.isMuted ? "Sound off" : "Sound on")
    }
}

/// A button on the title screen or the game-over card.
enum MenuItem: Hashable {
    case play, playAgain
    case previousLevel, nextLevel, previousCharacter, nextCharacter
    case leaderboard, gameCenter, sound
}

/// Draws a menu button, ringed and lifted when the keyboard, a controller or the Apple TV focus has
/// picked it.
struct MenuButtonStyle: ButtonStyle {
    var picked: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay(
                Capsule()
                    .stroke(GameFont.cream, lineWidth: 3)
                    .padding(-5)
                    .opacity(picked ? 1 : 0)
            )
            .scaleEffect(configuration.isPressed ? 0.94 : picked ? 1.1 : 1)
            .shadow(color: .black.opacity(picked ? 0.45 : 0), radius: 6, x: 0, y: 4)
            .animation(.easeOut(duration: 0.12), value: picked)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
            .contentShape(Capsule())
    }
}

extension View {
    /// Binds `command`'s letter key (no modifiers) to this button; Apple TV has no keyboard shortcuts.
    @ViewBuilder
    func menuShortcut(_ command: MenuCommand) -> some View {
        #if os(tvOS)
        self
        #else
        keyboardShortcut(KeyEquivalent(Character(MenuKey.label(for: command).lowercased())), modifiers: [])
        #endif
    }
}
