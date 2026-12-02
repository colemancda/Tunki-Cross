import Foundation
import GameController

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
@MainActor
final class InputRouter: ObservableObject {
    var onHop: ((HopDirection) -> Void)?
    var onCommand: ((MenuCommand) -> Void)?

    @Published private(set) var style: InputStyle = .touch

    private var stickXEngaged = false
    private var stickYEngaged = false
    private var observers: [NSObjectProtocol] = []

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

    // MARK: - GameController Support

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
        guard let gamepad = controller.extendedGamepad else { return }

        func onPress(_ button: GCControllerButtonInput?, _ action: @escaping @MainActor (InputRouter) -> Void) {
            button?.pressedChangedHandler = { [weak self] _, _, pressed in
                guard pressed else { return }
                Task { @MainActor in
                    guard let self else { return }
                    action(self)
                }
            }
        }

        onPress(gamepad.dpad.up) { $0.emit(.forward) }
        onPress(gamepad.dpad.down) { $0.emit(.backward) }
        onPress(gamepad.dpad.left) { $0.emit(.left) }
        onPress(gamepad.dpad.right) { $0.emit(.right) }

        onPress(gamepad.buttonA) { $0.emit(.confirm) }
        onPress(gamepad.buttonMenu) { $0.emit(.confirm) }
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
