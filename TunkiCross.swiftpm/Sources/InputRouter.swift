import Foundation
import GameController

@MainActor
final class InputRouter: ObservableObject {
    var onHop: ((HopDirection) -> Void)?
    var onRestart: (() -> Void)?
    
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
    
    // MARK: - GameController Support
    
    private func setupGameControllers() {
        for controller in GCController.controllers() {
            bind(controller: controller)
        }
        
        let connectObs = NotificationCenter.default.addObserver(
            forName: .GCControllerDidConnect,
            object: nil,
            queue: .main
        ) { [weak self] note in
            if let controller = note.object as? GCController {
                Task { @MainActor in
                    self?.bind(controller: controller)
                }
            }
        }
        observers.append(connectObs)
    }
    
    private func bind(controller: GCController) {
        guard let gamepad = controller.extendedGamepad else { return }
        
        gamepad.dpad.up.pressedChangedHandler = { [weak self] _, _, pressed in
            if pressed { Task { @MainActor in self?.emit(.forward) } }
        }
        gamepad.dpad.down.pressedChangedHandler = { [weak self] _, _, pressed in
            if pressed { Task { @MainActor in self?.emit(.backward) } }
        }
        gamepad.dpad.left.pressedChangedHandler = { [weak self] _, _, pressed in
            if pressed { Task { @MainActor in self?.emit(.left) } }
        }
        gamepad.dpad.right.pressedChangedHandler = { [weak self] _, _, pressed in
            if pressed { Task { @MainActor in self?.emit(.right) } }
        }
        
        gamepad.buttonA.pressedChangedHandler = { [weak self] _, _, pressed in
            if pressed { Task { @MainActor in self?.emit(.forward) } }
        }
        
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
