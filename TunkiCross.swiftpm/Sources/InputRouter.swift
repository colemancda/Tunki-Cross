import Observation
import Foundation
#if canImport(GameController)
import GameController
#endif

/// The title-screen and game-over choices a controller button or key can make.
enum MenuCommand {
    /// Starts a run with a hop forward, or after a loss plays again.
    case confirm
    case previousCharacter, nextCharacter
    case previousLevel, nextLevel
    case gameCenter, leaderboard, toggleSound
}

/// The keyboard keys for each menu command, shown as hints on screen and bound to the buttons.
enum MenuKey {
    static let previousLevel = "Z", nextLevel = "C"
    static let previousCharacter = "Q", nextCharacter = "E"
    static let leaderboard = "L", gameCenter = "G", toggleSound = "M"
    static let confirm = "SPACE"
}

/// The SF Symbols for the connected controller's buttons, so hints match its own markings
/// (Xbox, PlayStation, Switch and so on).
struct ControllerGlyphs: Equatable {
    var confirm = "a.circle"
    var previousCharacter = "lb.rectangle.roundedbottom"
    var nextCharacter = "rb.rectangle.roundedbottom"
    var previousLevel = "lt.rectangle.roundedtop"
    var nextLevel = "rt.rectangle.roundedtop"
    var leaderboard = "x.circle"
    var gameCenter = "y.circle"
    var toggleSound = "rectangle.on.rectangle.circle"

    init() {}

    #if canImport(GameController)
    init(_ pad: GCExtendedGamepad) {
        confirm = pad.buttonA.sfSymbolsName ?? confirm
        previousCharacter = pad.leftShoulder.sfSymbolsName ?? previousCharacter
        nextCharacter = pad.rightShoulder.sfSymbolsName ?? nextCharacter
        previousLevel = pad.leftTrigger.sfSymbolsName ?? previousLevel
        nextLevel = pad.rightTrigger.sfSymbolsName ?? nextLevel
        leaderboard = pad.buttonX.sfSymbolsName ?? leaderboard
        gameCenter = pad.buttonY.sfSymbolsName ?? gameCenter
        toggleSound = pad.buttonOptions?.sfSymbolsName ?? toggleSound
    }
    #endif
}

/// What the player is holding, for the hints beside the buttons: none on touch, keys with a
/// keyboard, the controller's own button symbols with a controller (which wins when both are there).
enum InputStyle: Equatable {
    case touch
    case keyboard
    case controller(ControllerGlyphs)
}

/// Turns game controller buttons into hops and menu commands, and tracks which kind of input is
/// connected. Keys are bound in the SwiftUI view with keyboard shortcuts.
/// On Apple TV the focus engine moves through the menus with the Siri Remote and controllers, so
/// there their pads, sticks and select buttons only steer hops while a run is on.
@Observable
@MainActor
final class InputRouter {
    @ObservationIgnored var onHop: ((HopDirection) -> Void)?
    @ObservationIgnored var onCommand: ((MenuCommand) -> Void)?
    /// Whether the title screen or the game-over card is up.
    @ObservationIgnored var menuIsOpen: (() -> Bool)?

    /// Controller presses before this time are ignored: the press that hit a menu button.
    @ObservationIgnored private var quietUntil = Date.distantPast

    private(set) var style: InputStyle = .touch

    @ObservationIgnored private var stickXEngaged = false
    @ObservationIgnored private var stickYEngaged = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init() {
        setupGameControllers()
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    func emit(_ direction: HopDirection) {
        onHop?(direction)
    }

    func emit(_ command: MenuCommand) {
        onCommand?(command)
    }

    /// Ignores controller presses for a moment, so the press that hit a menu button (the remote's
    /// click, a controller's A) does not also hop once the run starts.
    func holdOff() {
        quietUntil = Date().addingTimeInterval(0.3)
    }

    /// Whether a controller's pad, stick or select button should act now.
    private var steersFromController: Bool {
        guard Date() >= quietUntil else { return false }
        #if os(tvOS)
        return !(menuIsOpen?() ?? false)
        #else
        return true
        #endif
    }

    // MARK: - GameController Support

    #if !canImport(GameController)
    /// Linux has no GameController framework: the keys come through the view's keyboard shortcuts.
    private func setupGameControllers() {
        style = .keyboard
    }
    #else

    private func setupGameControllers() {
        for controller in GCController.controllers() {
            bind(controller: controller)
        }
        let changes: [Notification.Name] = [
            .GCControllerDidConnect, .GCControllerDidDisconnect, .GCKeyboardDidConnect, .GCKeyboardDidDisconnect
        ]
        for name in changes {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let controller = name == .GCControllerDidConnect ? note.object as? GCController : nil
                Task { @MainActor in
                    if let controller { self?.bind(controller: controller) }
                    self?.updateStyle()
                }
            })
        }
        updateStyle()
    }

    private func updateStyle() {
        if let pad = GCController.controllers().lazy.compactMap(\.extendedGamepad).first {
            style = .controller(ControllerGlyphs(pad))
        } else if GCKeyboard.coalesced != nil {
            style = .keyboard
        } else {
            style = .touch
        }
    }

    private func bind(controller: GCController) {
        func onPress(_ button: GCControllerButtonInput?, steers: Bool = false,
                     _ action: @escaping @MainActor (InputRouter) -> Void) {
            button?.pressedChangedHandler = { [weak self] _, _, pressed in
                guard pressed else { return }
                Task { @MainActor in
                    guard let self, !steers || self.steersFromController else { return }
                    action(self)
                }
            }
        }

        guard let gamepad = controller.extendedGamepad else {
            // The Siri Remote: swipes or clicks on the edges of its touch surface hop, a click or
            // Play/Pause hops forward. In the menus the focus engine has them.
            guard let remote = controller.microGamepad else { return }
            remote.reportsAbsoluteDpadValues = false
            remote.allowsRotation = false
            onPress(remote.dpad.up, steers: true) { $0.emit(.forward) }
            onPress(remote.dpad.down, steers: true) { $0.emit(.backward) }
            onPress(remote.dpad.left, steers: true) { $0.emit(.left) }
            onPress(remote.dpad.right, steers: true) { $0.emit(.right) }
            onPress(remote.buttonA, steers: true) { $0.emit(.confirm) }
            onPress(remote.buttonX, steers: true) { $0.emit(.confirm) }
            return
        }

        onPress(gamepad.dpad.up, steers: true) { $0.emit(.forward) }
        onPress(gamepad.dpad.down, steers: true) { $0.emit(.backward) }
        onPress(gamepad.dpad.left, steers: true) { $0.emit(.left) }
        onPress(gamepad.dpad.right, steers: true) { $0.emit(.right) }

        onPress(gamepad.buttonA, steers: true) { $0.emit(.confirm) }
        #if !os(tvOS)
        // On Apple TV the Menu button goes back to the Home screen.
        onPress(gamepad.buttonMenu, steers: true) { $0.emit(.confirm) }
        #endif
        onPress(gamepad.leftShoulder) { $0.emit(.previousCharacter) }
        onPress(gamepad.rightShoulder) { $0.emit(.nextCharacter) }
        onPress(gamepad.leftTrigger) { $0.emit(.previousLevel) }
        onPress(gamepad.rightTrigger) { $0.emit(.nextLevel) }
        onPress(gamepad.buttonX) { $0.emit(.leaderboard) }
        onPress(gamepad.buttonY) { $0.emit(.gameCenter) }
        onPress(gamepad.buttonOptions) { $0.emit(.toggleSound) }

        // Analog thumbstick with Schmitt trigger to prevent accidental double-hops
        gamepad.leftThumbstick.valueChangedHandler = { [weak self] _, xValue, yValue in
            Task { @MainActor in
                guard let self else { return }
                guard self.steersFromController else {
                    self.stickXEngaged = false
                    self.stickYEngaged = false
                    return
                }
                let engage: Float = 0.58
                let reset: Float = 0.25

                if !self.stickXEngaged {
                    if xValue > engage {
                        self.stickXEngaged = true
                        self.emit(.right)
                    } else if xValue < -engage {
                        self.stickXEngaged = true
                        self.emit(.left)
                    }
                } else if abs(xValue) < reset {
                    self.stickXEngaged = false
                }

                if !self.stickYEngaged {
                    if yValue > engage {
                        self.stickYEngaged = true
                        self.emit(.forward)
                    } else if yValue < -engage {
                        self.stickYEngaged = true
                        self.emit(.backward)
                    }
                } else if abs(yValue) < reset {
                    self.stickYEngaged = false
                }
            }
        }
    }
    #endif
}

extension ControllerGlyphs {
    /// The symbol of the button that makes `command`.
    func symbol(for command: MenuCommand) -> String {
        switch command {
        case .confirm: return confirm
        case .previousCharacter: return previousCharacter
        case .nextCharacter: return nextCharacter
        case .previousLevel: return previousLevel
        case .nextLevel: return nextLevel
        case .leaderboard: return leaderboard
        case .gameCenter: return gameCenter
        case .toggleSound: return toggleSound
        }
    }
}

extension MenuKey {
    /// The key that makes `command`, as printed on it.
    static func label(for command: MenuCommand) -> String {
        switch command {
        case .confirm: return confirm
        case .previousCharacter: return previousCharacter
        case .nextCharacter: return nextCharacter
        case .previousLevel: return previousLevel
        case .nextLevel: return nextLevel
        case .leaderboard: return leaderboard
        case .gameCenter: return gameCenter
        case .toggleSound: return toggleSound
        }
    }
}
