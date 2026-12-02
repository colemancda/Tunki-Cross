import SceneKit

/// Moves the named parts of the voxel models (see Tools/Config/voxai.json): wheels roll, legs walk,
/// wings flap. Each part turns about its own pivot, in the model's frame, where the model faces +Z.
/// A positive turn about X swings a leg's foot backward and rolls a wheel toward the nose.
@MainActor
enum PartAnimator {
    private static let actionKey = "partAnimation"

    /// Rolls every wheel as fast as the vehicle drives, in tiles per second.
    static func spinWheels(of vehicle: SCNNode, speed: Float) {
        guard speed > 0 else { return }
        for wheel in parts(of: vehicle, where: { $0.hasSuffix("Wheel") }) {
            let (mn, mx) = wheel.boundingBox
            let radius = simd_length(SIMD3<Float>(wheel.convertVector(SCNVector3(0, (mx.y - mn.y) / 2, 0), to: vehicle)))
            guard radius > 0 else { continue }
            let turn = SCNAction.rotateBy(x: .pi * 2, y: 0, z: 0, duration: TimeInterval(2 * .pi * radius / speed))
            wheel.runAction(.repeatForever(turn), forKey: actionKey)
        }
    }

    /// A four-legged walk: legs swing in diagonal pairs, the body bobs each step, the head nods and the
    /// tail sways. One stride (two steps) takes `stride` seconds.
    static func walk(_ animal: SCNNode, stride: TimeInterval) {
        let step = stride / 2
        for leg in parts(of: animal, where: { $0.hasSuffix("Leg") }) {
            let name = leg.name ?? ""
            let swing: CGFloat = name.hasPrefix("frontLeft") || name.hasPrefix("backRight") || name.hasPrefix("left") ? 0.35 : -0.35
            leg.runAction(.sequence([turn(x: swing, over: step / 2), .repeatForever(.sequence([turn(x: -swing, over: step), turn(x: swing, over: step)]))]), forKey: actionKey)
        }
        if let head = part(of: animal, named: "head") {
            head.runAction(.repeatForever(.sequence([turn(x: 0.08, over: step / 2), turn(x: -0.04, over: step / 2)])), forKey: actionKey)
        }
        if let tail = part(of: animal, named: "tail") {
            tail.runAction(.repeatForever(.sequence([turn(z: 0.25, over: step), turn(z: -0.25, over: step)])), forKey: actionKey)
        }
        let bob = SCNAction.sequence([.moveBy(x: 0, y: 0.06, z: 0, duration: step / 2), .moveBy(x: 0, y: -0.06, z: 0, duration: step / 2)])
        animal.runAction(.repeatForever(bob), forKey: actionKey)
    }

    /// Wings beating steadily, one down-and-up stroke every `beat` seconds, raised `lift` radians at
    /// the top of the stroke; a bird in flight also bobs gently with each beat.
    static func flap(_ bird: SCNNode, beat: TimeInterval, lift: CGFloat = 0.5, flying: Bool = false) {
        let half = beat / 2
        for (name, side) in [("leftWing", CGFloat(1)), ("rightWing", -1)] {
            part(of: bird, named: name)?.runAction(.repeatForever(.sequence([
                turn(z: side * lift, over: half), turn(z: -side * lift * 0.6, over: half),
            ])), forKey: actionKey)
        }
        guard flying else { return }
        if let tail = part(of: bird, named: "tail") {
            tail.runAction(.repeatForever(.sequence([turn(x: 0.12, over: half), turn(x: -0.08, over: half)])), forKey: actionKey)
        }
        let bob = SCNAction.sequence([.moveBy(x: 0, y: 0.08, z: 0, duration: half), .moveBy(x: 0, y: -0.08, z: 0, duration: half)])
        bird.runAction(.repeatForever(bob), forKey: actionKey)
    }

    /// A sea lion's gallop on land: both front flippers plant and push back together, then both hind
    /// flippers swing forward together; the body surges and rocks, and the head and neck throw forward
    /// with each push to carry its weight along. One stride takes `stride` seconds.
    static func flipperGallop(_ animal: SCNNode, stride: TimeInterval) {
        let half = stride / 2
        for flipper in parts(of: animal, where: { $0.hasSuffix("Flipper") }) {
            let swing: CGFloat = (flipper.name ?? "").hasPrefix("front") ? 0.45 : -0.4
            flipper.runAction(.sequence([turn(x: swing, over: half / 2), .repeatForever(.sequence([turn(x: -swing, over: half), turn(x: swing, over: half)]))]), forKey: actionKey)
        }
        if let head = part(of: animal, named: "head") {
            head.runAction(.repeatForever(.sequence([turn(x: 0.22, over: half), turn(x: -0.12, over: half)])), forKey: actionKey)
        }
        let surge = SCNAction.sequence([
            .group([.moveBy(x: 0, y: 0.07, z: 0, duration: half), turn(x: -0.07, over: half)]),
            .group([.moveBy(x: 0, y: -0.07, z: 0, duration: half), turn(x: 0.05, over: half)]),
        ])
        animal.runAction(.repeatForever(surge), forKey: actionKey)
    }

    /// One hop lasting `duration` seconds. In the air the legs reach out (a mammal's front legs
    /// forward and hind legs back, a bird's tucked back), the wings beat up, the head lifts and the
    /// tail rises; on landing the wings beat down and everything settles over a little longer than the
    /// hop, so the stroke reads even on short legs and quick hops.
    static func hop(_ character: SCNNode, duration: TimeInterval) {
        let settle = duration * 1.5
        func stroke(_ node: SCNNode?, x: CGFloat = 0, z: CGFloat = 0, down: CGFloat = 0) {
            node?.runAction(.sequence([
                turn(x: x, z: z, over: duration * 0.7), .wait(duration: duration * 0.3),
                turn(x: x * down, z: z * down, over: settle / 2), turn(over: settle / 2),
            ]), forKey: actionKey)
        }
        stroke(part(of: character, named: "leftWing"), z: 0.9, down: -0.3)
        stroke(part(of: character, named: "rightWing"), z: -0.9, down: -0.3)
        for leg in parts(of: character, where: { $0.hasSuffix("Leg") }) {
            let name = leg.name ?? ""
            stroke(leg, x: name.hasPrefix("front") ? -0.65 : name.hasPrefix("back") ? 0.65 : 0.7)
        }
        stroke(part(of: character, named: "head"), x: -0.15)
        stroke(part(of: character, named: "tail"), x: -0.3)
    }

    private static func turn(x: CGFloat = 0, z: CGFloat = 0, over duration: TimeInterval) -> SCNAction {
        let action = SCNAction.rotateTo(x: x, y: 0, z: z, duration: duration, usesShortestUnitArc: true)
        action.timingMode = .easeInEaseOut
        return action
    }

    /// The part called `name`. Blender adds a number when a part's name was already taken
    /// ("head_001", "tail_001"), so that is allowed too.
    private static func part(of node: SCNNode, named name: String) -> SCNNode? {
        node.childNodes { child, stop in
            let found = child.name.map { baseName($0) == name } ?? false
            if found { stop.pointee = true }
            return found
        }.first
    }

    private static func parts(of node: SCNNode, where match: (String) -> Bool) -> [SCNNode] {
        node.childNodes { child, _ in child.name.map { match(baseName($0)) } ?? false }
    }

    /// A part's name without the number Blender adds to a repeated name: "head_001" is "head".
    private static func baseName(_ name: String) -> String {
        guard let cut = name.lastIndex(of: "_"), name[name.index(after: cut)...].allSatisfy(\.isNumber),
              name.index(after: cut) < name.endIndex else { return name }
        return String(name[..<cut])
    }
}
