import SceneKit

#if os(macOS)
import AppKit
typealias PlatformColor = NSColor
#else
import UIKit
typealias PlatformColor = UIColor
#endif

@MainActor
final class VoxelAssetFactory {
    static let shared = VoxelAssetFactory()
    private var templateCache: [String: SCNNode] = [:]
    
    private init() {}
    
    func material(hex: UInt32, metalness: CGFloat = 0.0, roughness: CGFloat = 0.85) -> SCNMaterial {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        
        let mat = SCNMaterial()
        mat.diffuse.contents = PlatformColor(red: r, green: g, blue: b, alpha: 1.0)
        mat.metalness.contents = metalness
        mat.roughness.contents = roughness
        mat.lightingModel = .physicallyBased
        return mat
    }
    
    private func box(w: CGFloat, h: CGFloat, l: CGFloat, hex: UInt32, x: Float = 0, y: Float = 0, z: Float = 0, metalness: CGFloat = 0.0) -> SCNNode {
        let geom = SCNBox(width: w, height: h, length: l, chamferRadius: 0.015)
        geom.materials = [material(hex: hex, metalness: metalness)]
        let node = SCNNode(geometry: geom)
        node.position = SCNVector3(x, y, z)
        node.castsShadow = true
        return node
    }
    
    /// Attempts to load a textureless USDZ from bundle; falls back to procedural voxel geometry.
    func node(named name: String, fallback: () -> SCNNode) -> SCNNode {
        if let cached = templateCache[name] {
            return cached.clone()
        }
        
        if let wrapper = loadModel(named: name) {
            if let fit = Self.modelFits[name] {
                for rider in fit.riders {
                    seat(rider, in: wrapper, laneSquash: fit.depth == nil ? fit.laneSquash : 1)
                }
                normalize(wrapper, fit: fit)
            }
            templateCache[name] = wrapper
            return wrapper.clone()
        }

        let built = fallback()
        templateCache[name] = built
        return built.clone()
    }

    /// The bundled USDZ as it is, in its own units, or nil if it is missing.
    private func loadModel(named name: String) -> SCNNode? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "usdz", subdirectory: "Models") ??
                        Bundle.main.url(forResource: name, withExtension: "usdz"),
              let scene = try? SCNScene(url: url, options: nil) else { return nil }
        let wrapper = SCNNode()
        for child in scene.rootNode.childNodes {
            wrapper.addChildNode(child.clone())
        }
        return wrapper
    }

    /// A passenger seated in a vehicle. Both models are Y up and face +Z; values are in their own units.
    private struct Rider {
        var model: String
        /// The vehicle seat: cushion top (y) and the front of its backrest (z).
        var seatY: Float, seatZ: Float
        /// The passenger's own seat surface (y) and back (z).
        var anchorY: Float, anchorZ: Float
    }

    /// Passenger size against the vehicle model. Checked in Blender for the mototaxi: at 0.40 the man
    /// (driver saddle) and the woman (rear bench) clear the roof, pillars, handlebars and floor.
    private static let riderScale: Float = 0.40

    /// Adds the passenger before the vehicle is normalized, so it turns and scales with it. It is widened
    /// back by the lane squash so people keep their shape; at 0.40 they still fit the narrowed cabin.
    private func seat(_ rider: Rider, in vehicle: SCNNode, laneSquash: Float) {
        guard let person = loadModel(named: rider.model) else { return }
        let k = Self.riderScale
        person.scale = SCNVector3(k / laneSquash, k, k)
        // Lifted 0.02 so the passenger sits on the cushion instead of inside it.
        person.position = SCNVector3(0, rider.seatY + 0.02 - k * rider.anchorY, rider.seatZ + 0.02 - k * rider.anchorZ)
        vehicle.addChildNode(person)
    }

    /// How a model is placed on the grid: turned to face the game's forward direction and scaled so
    /// one axis spans `size` tiles. Models are used as generated, so this lives here, not in the files.
    private struct ModelFit {
        enum Axis { case x, y, z, footprint }
        var axis: Axis
        var size: Float
        /// Extra scale across lanes (Z) so wide vehicles stay within one lane.
        var laneSquash: Float = 1
        /// Thickness across the lane (Z); height scales with it so a slimmed log stays round.
        var depth: Float? = nil
        /// Generated models face +Z; characters face -Z and vehicles +X in the game.
        var yaw: Float = .pi
        /// Height of the model's top instead of standing it on y = 0 (floating logs ride low in the water).
        var topAt: Float? = nil
        /// Passengers seated in a vehicle.
        var riders: [Rider] = []
    }

    private static let modelFits: [String: ModelFit] = [
        "tunki_male": ModelFit(axis: .y, size: 0.95),
        "tunki_female": ModelFit(axis: .y, size: 0.9),
        "spectacled_bear": ModelFit(axis: .footprint, size: 0.92),
        "capybara": ModelFit(axis: .footprint, size: 0.88),
        "condor": ModelFit(axis: .x, size: 2.4),
        "cloud_tree": ModelFit(axis: .footprint, size: 0.95),
        "boulder": ModelFit(axis: .footprint, size: 0.86),
        // One tile long so neighbouring pieces join into a wall; the carved, mossy front faces the camera.
        "inca_wall": ModelFit(axis: .x, size: 1.0, yaw: 0),
        "inti_coin": ModelFit(axis: .y, size: 0.5, yaw: 0, topAt: 0.62),
        "llama": ModelFit(axis: .footprint, size: 0.9),
        "log_2": ModelFit(axis: .x, size: 1.88, depth: 0.76, topAt: 0.08),
        "log_3": ModelFit(axis: .x, size: 2.88, depth: 0.76, topAt: 0.08),
        // Vehicles are modelled facing +Z; a quarter turn points them along +X.
        "mototaxi_blue": ModelFit(axis: .x, size: 1.8, laneSquash: 0.66, yaw: .pi / 2, riders: [
            Rider(model: "passenger_man", seatY: 1.81, seatZ: 0.23, anchorY: 0, anchorZ: -0.8),
            Rider(model: "passenger_woman", seatY: 1.90, seatZ: -2.24, anchorY: 1.48, anchorZ: -0.8),
        ]),
        "combi_bus": ModelFit(axis: .x, size: 2.7, laneSquash: 0.66, yaw: .pi / 2),
        // Locomotive and two carriages, as long as the train the game moves; narrowed to about 0.9 tiles.
        "train": ModelFit(axis: .x, size: TrainSchedule.length, laneSquash: 0.75, yaw: .pi / 2),
    ]

    /// Re-parents the model under a turn and a holder that scales and grounds it (bottom-center at origin).
    /// The scale sits outside the turn so the lane squash narrows the game's Z axis whatever the yaw.
    private func normalize(_ wrapper: SCNNode, fit: ModelFit) {
        let turn = SCNNode()
        for child in wrapper.childNodes {
            child.removeFromParentNode()
            turn.addChildNode(child)
        }
        turn.eulerAngles = SCNVector3(0, fit.yaw, 0)
        let holder = SCNNode()
        holder.addChildNode(turn)
        wrapper.addChildNode(holder)
        var (mn, mx) = wrapper.boundingBox
        let extent: Float
        switch fit.axis {
        case .x: extent = Float(mx.x - mn.x)
        case .y: extent = Float(mx.y - mn.y)
        case .z: extent = Float(mx.z - mn.z)
        case .footprint: extent = max(Float(mx.x - mn.x), Float(mx.z - mn.z))
        }
        guard extent > 0 else { return }
        let s = fit.size / extent
        let cross = fit.depth.map { $0 / (Float(mx.z - mn.z) * s) } ?? fit.laneSquash
        holder.scale = SCNVector3(s, s * (fit.depth == nil ? 1 : cross), s * cross)
        (mn, mx) = wrapper.boundingBox
        let lift = fit.topAt.map { $0 - Float(mx.y - mn.y) } ?? 0
        holder.position = SCNVector3(Float(-(mn.x + mx.x) / 2), Float(-mn.y) + lift, Float(-(mn.z + mx.z) / 2))
    }

    // MARK: - Character & Hazard Builders
    
    func makeTunki() -> SCNNode {
        return node(named: "tunki_male") {
            let root = SCNNode()
            // Feet
            root.addChildNode(box(w: 0.12, h: 0.14, l: 0.18, hex: 0xF5A623, x: -0.14, y: 0.07, z: 0.02))
            root.addChildNode(box(w: 0.12, h: 0.14, l: 0.18, hex: 0xF5A623, x: 0.14, y: 0.07, z: 0.02))
            // Bright scarlet-orange body
            root.addChildNode(box(w: 0.52, h: 0.48, l: 0.56, hex: 0xFF3B1F, x: 0, y: 0.36, z: 0))
            // Head & fan-shaped crest
            root.addChildNode(box(w: 0.42, h: 0.34, l: 0.42, hex: 0xFF4522, x: 0, y: 0.72, z: -0.06))
            root.addChildNode(box(w: 0.18, h: 0.30, l: 0.48, hex: 0xFF5722, x: 0, y: 0.96, z: -0.10))
            // Yellow beak & eyes
            root.addChildNode(box(w: 0.14, h: 0.12, l: 0.16, hex: 0xFFD54F, x: 0, y: 0.72, z: -0.32))
            root.addChildNode(box(w: 0.44, h: 0.08, l: 0.08, hex: 0x1A1A1A, x: 0, y: 0.76, z: -0.14))
            // Black wings with silver-grey flight tips (named for flap animation)
            let leftWing = SCNNode()
            leftWing.name = "leftWing"
            leftWing.position = SCNVector3(-0.28, 0.46, 0)
            leftWing.addChildNode(box(w: 0.12, h: 0.34, l: 0.44, hex: 0x181818, x: -0.04, y: -0.08, z: 0.04))
            leftWing.addChildNode(box(w: 0.12, h: 0.12, l: 0.36, hex: 0xCFD8DC, x: -0.04, y: -0.26, z: 0.08))
            root.addChildNode(leftWing)
            
            let rightWing = SCNNode()
            rightWing.name = "rightWing"
            rightWing.position = SCNVector3(0.28, 0.46, 0)
            rightWing.addChildNode(box(w: 0.12, h: 0.34, l: 0.44, hex: 0x181818, x: 0.04, y: -0.08, z: 0.04))
            rightWing.addChildNode(box(w: 0.12, h: 0.12, l: 0.36, hex: 0xCFD8DC, x: 0.04, y: -0.26, z: 0.08))
            root.addChildNode(rightWing)
            
            // Black tail
            root.addChildNode(box(w: 0.34, h: 0.16, l: 0.24, hex: 0x181818, x: 0, y: 0.34, z: 0.34))
            return root
        }
    }
    
    /// The chosen player character; falls back to the procedural Tunki if its model is missing.
    func makeCharacter(_ character: PlayableCharacter) -> SCNNode {
        if character == .tunkiMale { return makeTunki() }
        return node(named: character.rawValue) { makeTunki() }
    }
    
    func makeLlama() -> SCNNode {
        return node(named: "llama") {
            let root = SCNNode()
            for (x, z) in [(-0.16, -0.22), (0.16, -0.22), (-0.16, 0.22), (0.16, 0.22)] as [(Float, Float)] {
                root.addChildNode(box(w: 0.12, h: 0.34, l: 0.12, hex: 0x8D6E4A, x: x, y: 0.17, z: z))
            }
            root.addChildNode(box(w: 0.46, h: 0.34, l: 0.72, hex: 0xE8D5B0, y: 0.5))
            root.addChildNode(box(w: 0.2, h: 0.5, l: 0.2, hex: 0xE8D5B0, y: 0.9, z: -0.3))
            root.addChildNode(box(w: 0.24, h: 0.2, l: 0.32, hex: 0xD9C29A, y: 1.18, z: -0.36))
            return root
        }
    }
    
    func makeAndeanCondor() -> SCNNode {
        return node(named: "condor") {
            let root = SCNNode()
            // Dark charcoal/black body
            root.addChildNode(box(w: 0.65, h: 0.45, l: 0.95, hex: 0x1C1C22, x: 0, y: 0.35, z: 0))
            // Iconic white fluffy neck ruff
            root.addChildNode(box(w: 0.56, h: 0.26, l: 0.26, hex: 0xF5F5F5, x: 0, y: 0.44, z: -0.45))
            // Bald dark-reddish head, comb & hooked ivory beak
            root.addChildNode(box(w: 0.30, h: 0.26, l: 0.34, hex: 0x7B3F3B, x: 0, y: 0.46, z: -0.68))
            root.addChildNode(box(w: 0.10, h: 0.14, l: 0.24, hex: 0x8E4A45, x: 0, y: 0.62, z: -0.68))
            root.addChildNode(box(w: 0.14, h: 0.14, l: 0.22, hex: 0xECEFF1, x: 0, y: 0.42, z: -0.92))
            // Broad wings with white upper secondary feathers
            let leftWing = SCNNode()
            leftWing.name = "leftWing"
            leftWing.position = SCNVector3(-0.32, 0.45, 0)
            leftWing.addChildNode(box(w: 1.35, h: 0.10, l: 0.68, hex: 0x18181D, x: -0.65, y: 0, z: 0.05))
            leftWing.addChildNode(box(w: 1.05, h: 0.12, l: 0.26, hex: 0xFAFAFA, x: -0.52, y: 0.02, z: -0.10))
            root.addChildNode(leftWing)
            
            let rightWing = SCNNode()
            rightWing.name = "rightWing"
            rightWing.position = SCNVector3(0.32, 0.45, 0)
            rightWing.addChildNode(box(w: 1.35, h: 0.10, l: 0.68, hex: 0x18181D, x: 0.65, y: 0, z: 0.05))
            rightWing.addChildNode(box(w: 1.05, h: 0.12, l: 0.26, hex: 0xFAFAFA, x: 0.52, y: 0.02, z: -0.10))
            root.addChildNode(rightWing)
            
            // Talons
            root.addChildNode(box(w: 0.14, h: 0.22, l: 0.18, hex: 0x90A4AE, x: -0.18, y: 0.10, z: 0.05))
            root.addChildNode(box(w: 0.14, h: 0.22, l: 0.18, hex: 0x90A4AE, x: 0.18, y: 0.10, z: 0.05))
            return root
        }
    }
    
    func makeMototaxi(direction: Float) -> SCNNode {
        let n = node(named: "mototaxi_blue") {
            let root = SCNNode()
            // Blue lower chassis & yellow canopy
            root.addChildNode(box(w: 1.45, h: 0.42, l: 0.78, hex: 0x1E56A0, x: 0, y: 0.28, z: 0))
            root.addChildNode(box(w: 1.15, h: 0.48, l: 0.74, hex: 0x163172, x: -0.12, y: 0.70, z: 0))
            root.addChildNode(box(w: 1.30, h: 0.14, l: 0.80, hex: 0xFFD600, x: -0.05, y: 0.98, z: 0))
            // Wheels
            root.addChildNode(box(w: 0.26, h: 0.26, l: 0.20, hex: 0x212121, x: 0.52, y: 0.13, z: 0))
            root.addChildNode(box(w: 0.26, h: 0.26, l: 0.84, hex: 0x212121, x: -0.45, y: 0.13, z: 0))
            return root
        }
        n.eulerAngles.y = direction > 0 ? 0 : .pi
        return n
    }
    
    func makeCombi(direction: Float) -> SCNNode {
        let n = node(named: "combi_bus") {
            let root = SCNNode()
            // White Peruvian combi with teal & magenta stripes
            root.addChildNode(box(w: 2.45, h: 0.34, l: 0.84, hex: 0xE0E0E0, x: 0, y: 0.26, z: 0))
            root.addChildNode(box(w: 2.48, h: 0.14, l: 0.86, hex: 0xD81B60, x: 0, y: 0.48, z: 0))
            root.addChildNode(box(w: 2.48, h: 0.14, l: 0.86, hex: 0x00ACC1, x: 0, y: 0.62, z: 0))
            root.addChildNode(box(w: 2.40, h: 0.44, l: 0.82, hex: 0xFAFAFA, x: 0, y: 0.90, z: 0))
            // Wheels
            root.addChildNode(box(w: 0.32, h: 0.32, l: 0.90, hex: 0x212121, x: 0.75, y: 0.16, z: 0))
            root.addChildNode(box(w: 0.32, h: 0.32, l: 0.90, hex: 0x212121, x: -0.75, y: 0.16, z: 0))
            return root
        }
        n.eulerAngles.y = direction > 0 ? 0 : .pi
        return n
    }
    
    func makeLog(length: Int) -> SCNNode {
        return node(named: "log_\(length)") {
            let w = CGFloat(length) - 0.12
            let root = SCNNode()
            root.addChildNode(box(w: w, h: 0.26, l: 0.76, hex: 0x6D4C41, x: 0, y: -0.10, z: 0))
            root.addChildNode(box(w: w - 0.16, h: 0.08, l: 0.64, hex: 0x8D6E63, x: 0, y: 0.04, z: 0))
            return root
        }
    }
    
    func makeTree() -> SCNNode {
        return node(named: "cloud_tree") {
            let root = SCNNode()
            root.addChildNode(box(w: 0.34, h: 0.65, l: 0.34, hex: 0x5D4037, x: 0, y: 0.325, z: 0))
            root.addChildNode(box(w: 0.86, h: 0.55, l: 0.86, hex: 0x2E7D32, x: 0, y: 0.85, z: 0))
            root.addChildNode(box(w: 0.62, h: 0.45, l: 0.62, hex: 0x43A047, x: 0, y: 1.30, z: 0))
            return root
        }
    }
    
    func makeBoulder() -> SCNNode {
        return node(named: "boulder") {
            let root = SCNNode()
            root.addChildNode(box(w: 0.82, h: 0.64, l: 0.82, hex: 0x757575, x: 0, y: 0.32, z: 0))
            root.addChildNode(box(w: 0.58, h: 0.24, l: 0.58, hex: 0x689F38, x: 0.04, y: 0.68, z: -0.04))
            return root
        }
    }
    
    func makeIncaWall() -> SCNNode {
        return node(named: "inca_wall") {
            let root = SCNNode()
            root.addChildNode(box(w: 1.0, h: 0.28, l: 0.4, hex: 0x9E9E98, y: 0.14))
            root.addChildNode(box(w: 0.7, h: 0.24, l: 0.4, hex: 0xAAAAA4, x: -0.12, y: 0.4))
            return root
        }
    }
    
    /// Painted dashes along the near edge of a road row, merged into one node (one draw call).
    func makeLaneDashes() -> SCNNode {
        if let cached = templateCache["lane_dashes"] { return cached.clone() }
        let root = SCNNode()
        let dash = SCNBox(width: 0.7, height: 0.02, length: 0.09, chamferRadius: 0)
        dash.materials = [material(hex: 0xE8DCC0)]
        for i in 0..<24 {
            let d = SCNNode(geometry: dash)
            d.position = SCNVector3(-18 + Float(i) * 1.5, -0.025, 0.5)
            root.addChildNode(d)
        }
        let merged = root.flattenedClone()
        merged.castsShadow = false
        templateCache["lane_dashes"] = merged
        return merged.clone()
    }
    
    /// A mountain train, locomotive and two carriages, `TrainSchedule.length` tiles long and centred
    /// on its node; it faces +X and is turned to face `direction`.
    func makeTrain(direction: Float) -> SCNNode {
        let n = node(named: "train") {
            let root = SCNNode()
            let body: UInt32 = 0x1F3F73, stripe: UInt32 = 0xE0B23A, roof: UInt32 = 0xEDE3CF
            let window: UInt32 = 0x23303F, wheel: UInt32 = 0x212121
            // Two carriages behind the locomotive, which takes the front three tiles.
            for x: Float in [-3.0, 0.0] {
                root.addChildNode(box(w: 2.85, h: 0.62, l: 0.86, hex: body, x: x, y: 0.5))
                root.addChildNode(box(w: 2.86, h: 0.08, l: 0.87, hex: stripe, x: x, y: 0.62))
                root.addChildNode(box(w: 2.4, h: 0.2, l: 0.88, hex: window, x: x, y: 0.94))
                root.addChildNode(box(w: 2.85, h: 0.22, l: 0.86, hex: body, x: x, y: 1.15))
                root.addChildNode(box(w: 2.7, h: 0.1, l: 0.8, hex: roof, x: x, y: 1.31))
                for wx: Float in [-0.95, 0.95] {
                    root.addChildNode(box(w: 0.36, h: 0.3, l: 0.9, hex: wheel, x: x + wx, y: 0.15))
                }
            }
            root.addChildNode(box(w: 2.9, h: 0.62, l: 0.86, hex: body, x: 3.0, y: 0.5))
            root.addChildNode(box(w: 2.91, h: 0.08, l: 0.87, hex: stripe, x: 3.0, y: 0.62))
            root.addChildNode(box(w: 1.2, h: 0.62, l: 0.86, hex: body, x: 2.2, y: 1.12))
            root.addChildNode(box(w: 0.9, h: 0.24, l: 0.88, hex: window, x: 2.2, y: 1.1))
            root.addChildNode(box(w: 1.3, h: 0.1, l: 0.8, hex: roof, x: 2.2, y: 1.48))
            root.addChildNode(box(w: 1.5, h: 0.44, l: 0.7, hex: 0x2A2A2E, x: 3.65, y: 1.0))
            root.addChildNode(box(w: 0.12, h: 0.2, l: 0.3, hex: 0xFFF3B0, x: 4.42, y: 1.0))
            for wx: Float in [2.0, 3.1, 4.0] {
                root.addChildNode(box(w: 0.4, h: 0.34, l: 0.9, hex: wheel, x: wx, y: 0.17))
            }
            return root
        }
        n.eulerAngles.y = direction > 0 ? 0 : .pi
        return n
    }
    
    /// Two steel rails on wooden sleepers across the whole lane loop, merged into one node.
    func makeRailTracks() -> SCNNode {
        if let cached = templateCache["rail_tracks"] { return cached.clone() }
        let root = SCNNode()
        let sleeper = SCNBox(width: 0.2, height: 0.05, length: 0.78, chamferRadius: 0)
        sleeper.materials = [material(hex: 0x5D4037)]
        for i in 0..<60 {
            let n = SCNNode(geometry: sleeper)
            n.position = SCNVector3(-18 + Float(i) * 0.6, 0.025, 0)
            root.addChildNode(n)
        }
        let rail = SCNBox(width: 36, height: 0.07, length: 0.07, chamferRadius: 0)
        rail.materials = [material(hex: 0x9AA0A6, metalness: 0.7, roughness: 0.4)]
        for z: Float in [-0.24, 0.24] {
            let n = SCNNode(geometry: rail)
            n.position = SCNVector3(0, 0.085, z)
            root.addChildNode(n)
        }
        let merged = root.flattenedClone()
        merged.castsShadow = false
        templateCache["rail_tracks"] = merged
        return merged.clone()
    }
    
    /// A signal post beside the tracks. Its light is the child named "lamp", dark until it flashes.
    func makeRailSignal() -> SCNNode {
        if let cached = templateCache["rail_signal"] { return cached.clone() }
        let root = SCNNode()
        root.addChildNode(box(w: 0.08, h: 1.1, l: 0.08, hex: 0x8A8A86, y: 0.55))
        root.addChildNode(box(w: 0.5, h: 0.08, l: 0.04, hex: 0xF5F5F5, y: 0.95))
        root.addChildNode(box(w: 0.3, h: 0.3, l: 0.14, hex: 0x212121, y: 1.2))
        let lamp = box(w: 0.18, h: 0.18, l: 0.06, hex: 0x5A1010, y: 1.2, z: 0.07)
        lamp.name = "lamp"
        root.addChildNode(lamp)
        templateCache["rail_signal"] = root
        return root.clone()
    }
    
    func makeCoin() -> SCNNode {
        return node(named: "inti_coin") {
            let root = SCNNode()
            root.addChildNode(box(w: 0.44, h: 0.44, l: 0.14, hex: 0xFFD700, x: 0, y: 0.38, z: 0, metalness: 0.85))
            root.addChildNode(box(w: 0.26, h: 0.26, l: 0.18, hex: 0xFFA000, x: 0, y: 0.38, z: 0, metalness: 0.85))
            return root
        }
    }
}
