import SceneKit

#if os(macOS)
import AppKit
typealias PlatformColor = NSColor
#elseif canImport(UIKit)
import UIKit
typealias PlatformColor = UIColor
#endif

@MainActor
final class VoxelAssetFactory {
    static let shared = VoxelAssetFactory()
    private var templateCache: [String: SCNNode] = [:]
    /// Each bundled model as loaded from its file, so color and passenger variants don't read it again.
    private var loadedModels: [String: SCNNode] = [:]
    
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
    /// A `variant` is a differently dressed copy of the model, kept as its own template: other
    /// `riders` than the model's own, and materials repainted by name (`colors`).
    func node(named name: String, variant: String = "", riders: [Rider]? = nil, colors: [String: UInt32] = [:],
              fit fitOverride: ModelFit? = nil, cargo: [SCNNode] = [], fallback: () -> SCNNode) -> SCNNode {
        let key = variant.isEmpty ? name : "\(name)#\(variant)"
        if let cached = templateCache[key] {
            return cached.clone()
        }
        
        if let wrapper = loadModel(named: name) {
            if let fit = fitOverride ?? Self.modelFits[name] {
                for rider in riders ?? fit.riders {
                    seat(rider, in: wrapper, scale: fit.riderScale, laneSquash: fit.depth == nil ? fit.laneSquash : 1)
                }
                // Cargo is placed in the model's own units, so it is fitted along with the model.
                cargo.forEach(wrapper.addChildNode)
                normalize(wrapper, fit: fit)
            }
            repaint(wrapper, colors)
            templateCache[key] = wrapper
            return wrapper.clone()
        }

        let built = templateCache[name] ?? fallback()
        templateCache[name] = built
        templateCache[key] = built
        return built.clone()
    }

    /// The bundled USDZ as it is, in its own units, or nil if it is missing. Every call gets its own
    /// nodes; they share geometry, so `repaint` copies a geometry before changing it.
    private func loadModel(named name: String) -> SCNNode? {
        if loadedModels[name] == nil {
            guard let url = Bundle.game.url(forResource: name, withExtension: "usdz", subdirectory: "Models") ??
                            Bundle.game.url(forResource: name, withExtension: "usdz"),
                  let scene = try? SCNScene(url: url, options: nil) else { return nil }
            let model = SCNNode()
            #if os(Linux)
            // The files say Z is up but are modelled Y up, as Apple's SceneKit shows them. swift-scene turns Z-up
            // stages a quarter turn about X to stand them up, so the model is turned back.
            let stage = SCNNode()
            stage.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
            model.addChildNode(stage)
            #else
            let stage = model
            #endif
            for child in scene.rootNode.childNodes {
                stage.addChildNode(child)
            }
            loadedModels[name] = model
        }
        let wrapper = SCNNode()
        for child in loadedModels[name]!.childNodes {
            wrapper.addChildNode(child.clone())
        }
        return wrapper
    }

    /// Gives the named materials new base colors, on copies, so other variants keep theirs.
    private func repaint(_ root: SCNNode, _ colors: [String: UInt32]) {
        guard !colors.isEmpty else { return }
        root.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry,
                  geometry.materials.contains(where: { colors[$0.name ?? ""] != nil }),
                  let copy = geometry.copy() as? SCNGeometry else { return }
            copy.materials = geometry.materials.map { original in
                guard let hex = colors[original.name ?? ""], let painted = original.copy() as? SCNMaterial else { return original }
                painted.diffuse.contents = Self.color(hex)
                return painted
            }
            node.geometry = copy
        }
    }

    private static func color(_ hex: UInt32) -> PlatformColor {
        PlatformColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                      blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    /// `hex` darkened (k < 1) or blended toward white (k > 1, where 2 is white).
    private static func shade(_ hex: UInt32, _ k: Float) -> UInt32 {
        func channel(_ shift: UInt32) -> UInt32 {
            let c = Float((hex >> shift) & 0xFF)
            let v = k <= 1 ? c * k : c + (255 - c) * (k - 1)
            return UInt32(min(max(v.rounded(), 0), 255)) << shift
        }
        return channel(16) | channel(8) | channel(0)
    }

    /// One color for a group of materials, each a shade of it: [material name: shade factor].
    private static func paint(_ hex: UInt32, _ group: [String: Float]) -> [String: UInt32] {
        group.mapValues { shade(hex, $0) }
    }

    /// A passenger seated in a vehicle. Both models are Y up and face +Z; values are in their own units.
    struct Rider {
        var model: String
        /// The vehicle seat: cushion top (y) and the front of its backrest (z); x is across the vehicle.
        var seatY: Float, seatZ: Float
        var seatX: Float = 0
        /// The passenger's own seat surface (y) and back (z).
        var anchorY: Float, anchorZ: Float
        /// Repainted materials of this passenger (clothing).
        var colors: [String: UInt32] = [:]
    }

    /// Adds the passenger before the vehicle is normalized, so it turns and scales with it, at `scale`
    /// against the vehicle model (ModelFit.riderScale). It is widened back by the lane squash so people
    /// keep their shape.
    private func seat(_ rider: Rider, in vehicle: SCNNode, scale k: Float, laneSquash: Float) {
        guard let person = loadModel(named: rider.model) else { return }
        repaint(person, rider.colors)
        person.scale = SCNVector3(k / laneSquash, k, k)
        // Lifted a little so the passenger sits on the cushion instead of inside it.
        let lift = 0.02 * k / 0.4
        person.position = SCNVector3(rider.seatX, rider.seatY + lift - k * rider.anchorY, rider.seatZ + lift - k * rider.anchorZ)
        vehicle.addChildNode(person)
    }

    /// How a model is placed on the grid: turned to face the game's forward direction and scaled so
    /// one axis spans `size` tiles. Models are used as generated, so this lives here, not in the files.
    struct ModelFit {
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
        /// Passenger size against the vehicle model, small enough that a seated person clears the roof.
        /// At 0.40 in the mototaxi the man (driver saddle) and the woman (rear bench) clear the roof,
        /// pillars, handlebars and floor (checked in Blender).
        var riderScale: Float = 0.40
        /// For a boat: the height of its deck in model units. topAt then places the deck, not the
        /// model's top, so the bow and stern rise above the water.
        var deck: Float? = nil
    }

    private static let modelFits: [String: ModelFit] = [
        "tunki_male": ModelFit(axis: .y, size: 0.95),
        "tunki_female": ModelFit(axis: .y, size: 0.9),
        "spectacled_bear": ModelFit(axis: .footprint, size: 0.92),
        "capybara": ModelFit(axis: .footprint, size: 0.88),
        "humboldt_penguin": ModelFit(axis: .y, size: 0.85),
        "anuje": ModelFit(axis: .footprint, size: 0.9),
        "cuy": ModelFit(axis: .footprint, size: 0.72),
        "condor": ModelFit(axis: .x, size: 2.4),
        "boulder": ModelFit(axis: .footprint, size: 0.86),
        // One tile long so neighbouring pieces join into a wall; the carved, mossy front faces the camera.
        "inti_coin": ModelFit(axis: .y, size: 0.5, yaw: 0, topAt: 0.62),
        "llama": ModelFit(axis: .footprint, size: 0.9),
        "jaguar": ModelFit(axis: .footprint, size: 1.5),
        "sea_lion": ModelFit(axis: .footprint, size: 1.25),
        "horse": ModelFit(axis: .footprint, size: 1.9),
        "wild_boar": ModelFit(axis: .footprint, size: 1.15),
        "sheep": ModelFit(axis: .footprint, size: 0.95),
        "vulture": ModelFit(axis: .x, size: 1.7),  // wingspan: it stands with its wings spread
        "green_parrot": ModelFit(axis: .footprint, size: 1.0),
        // A full tile wide so neighbouring walls join; the mossy front faces the camera. The model is
        // thin, so it is thickened across the row to stand like the stone around it.
        "inca_wall": ModelFit(axis: .x, size: 1.0, laneSquash: 1.6, yaw: 0),
        "log_2": ModelFit(axis: .x, size: 1.88, depth: 0.76, topAt: floatingDeck),
        "log_3": ModelFit(axis: .x, size: 2.88, depth: 0.76, topAt: floatingDeck),
        // Vehicles are modelled facing +Z; a quarter turn points them along +X.
        // The driver always rides; makeMototaxi adds a back passenger to some.
        "mototaxi_blue": ModelFit(axis: .x, size: 1.8, laneSquash: 0.66, yaw: .pi / 2, riders: [mototaxiDriver]),
        "combi_bus": ModelFit(axis: .x, size: 2.7, laneSquash: 0.66, yaw: .pi / 2),
        // Seats in the open cabins (VoxAI models): at 0.33 (pickup) and 0.155 (the lower wagon) the
        // woman, the taller passenger, clears the roof, and people fit side by side on the rear bench.
        "pickup_4x4": ModelFit(axis: .x, size: VehicleKind.pickup.length, laneSquash: 0.66, yaw: .pi / 2, riderScale: 0.33),
        "station_wagon": ModelFit(axis: .x, size: VehicleKind.stationWagon.length, laneSquash: 0.72, yaw: .pi / 2, riderScale: 0.155),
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
        let top = fit.deck.map { $0 * Float(holder.scale.y) } ?? Float(mx.y - mn.y)
        let lift = fit.topAt.map { $0 - top } ?? 0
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
    
    /// Llama coats: caramel (as modelled), cream, brown and dark chocolate, each with its pale parts.
    private static let llamaCoats: [(wool: UInt32, pale: UInt32)?] = [nil, (0xE6D0A4, 0xFFF4DE), (0x9A6438, 0xE9D3B0), (0x5E3A24, 0xD2B68E)]

    func makeLlama() -> SCNNode {
        let coat = Int.random(in: 0..<Self.llamaCoats.count)
        var colors: [String: UInt32] = [:]
        if let c = Self.llamaCoats[coat] {
            colors.merge(Self.paint(c.wool, ["Honey_tan_wool": 1, "Sunlit_caramel_fleece": 1.07, "Deep_caramel_locks": 0.86])) { $1 }
            colors.merge(Self.paint(c.pale, ["Warm_ivory_wool": 1, "Pale_ivory_tips": 1.04, "Oatmeal_wool_shade": 0.92])) { $1 }
        }
        return node(named: "llama", variant: "\(coat)", colors: colors) {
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
    
    /// A jaguar for the Amazon clearings, walking the way the llamas do elsewhere.
    func makeJaguar() -> SCNNode {
        return node(named: "jaguar") {
            let root = SCNNode()
            for (x, z) in [(-0.14, -0.3), (0.14, -0.3), (-0.14, 0.26), (0.14, 0.26)] as [(Float, Float)] {
                root.addChildNode(box(w: 0.11, h: 0.26, l: 0.11, hex: 0xC98A2E, x: x, y: 0.13, z: z))
            }
            root.addChildNode(box(w: 0.36, h: 0.26, l: 0.8, hex: 0xD9952F, y: 0.38))
            root.addChildNode(box(w: 0.3, h: 0.26, l: 0.26, hex: 0xD9952F, y: 0.5, z: 0.48))
            root.addChildNode(box(w: 0.08, h: 0.08, l: 0.46, hex: 0xD9952F, y: 0.46, z: -0.6))
            return root
        }
    }

    /// A wild boar (white-lipped peccary) for the Amazon clearings.
    func makeWildBoar() -> SCNNode {
        return node(named: "wild_boar") {
            let root = SCNNode()
            for (x, z) in [(-0.12, -0.24), (0.12, -0.24), (-0.12, 0.22), (0.12, 0.22)] as [(Float, Float)] {
                root.addChildNode(box(w: 0.09, h: 0.2, l: 0.09, hex: 0x3A2A20, x: x, y: 0.1, z: z))
            }
            root.addChildNode(box(w: 0.34, h: 0.32, l: 0.66, hex: 0x4A3628, y: 0.36))
            root.addChildNode(box(w: 0.26, h: 0.24, l: 0.3, hex: 0x4A3628, y: 0.36, z: 0.44))
            root.addChildNode(box(w: 0.14, h: 0.1, l: 0.08, hex: 0xC99A8E, y: 0.32, z: 0.62))
            return root
        }
    }

    /// An Andean sheep for the highland pastures.
    func makeSheep() -> SCNNode {
        return node(named: "sheep") {
            let root = SCNNode()
            for (x, z) in [(-0.14, -0.2), (0.14, -0.2), (-0.14, 0.2), (0.14, 0.2)] as [(Float, Float)] {
                root.addChildNode(box(w: 0.1, h: 0.28, l: 0.1, hex: 0x2E2A28, x: x, y: 0.14, z: z))
            }
            root.addChildNode(box(w: 0.46, h: 0.38, l: 0.62, hex: 0xF1E8D4, y: 0.46))
            root.addChildNode(box(w: 0.2, h: 0.24, l: 0.24, hex: 0x2E2A28, y: 0.6, z: 0.38))
            return root
        }
    }

    /// A black vulture for the Titicaca shore, hopping with its wings half open.
    func makeVulture() -> SCNNode {
        return node(named: "vulture") {
            let root = SCNNode()
            root.addChildNode(box(w: 0.3, h: 0.36, l: 0.4, hex: 0x1C1C1E, y: 0.42))
            root.addChildNode(box(w: 0.14, h: 0.2, l: 0.16, hex: 0x5A5A5E, y: 0.68, z: 0.2))
            for x: Float in [-0.32, 0.32] {
                root.addChildNode(box(w: 0.34, h: 0.06, l: 0.3, hex: 0x1C1C1E, x: x, y: 0.5))
            }
            return root
        }
    }

    /// A green parrot for the Amazon, flying low across a clearing.
    func makeParrot() -> SCNNode {
        return node(named: "green_parrot") {
            let root = SCNNode()
            root.addChildNode(box(w: 0.2, h: 0.2, l: 0.42, hex: 0x2FA84F, y: 0.2))
            root.addChildNode(box(w: 0.16, h: 0.16, l: 0.14, hex: 0xD8342C, y: 0.28, z: 0.24))
            for x: Float in [-0.3, 0.3] {
                root.addChildNode(box(w: 0.4, h: 0.04, l: 0.22, hex: 0x2FA84F, x: x, y: 0.24))
            }
            return root
        }
    }

    /// A Peruvian Paso horse for the desert coast.
    func makeHorse() -> SCNNode {
        return node(named: "horse") {
            let root = SCNNode()
            for (x, z) in [(-0.16, -0.42), (0.16, -0.42), (-0.16, 0.4), (0.16, 0.4)] as [(Float, Float)] {
                root.addChildNode(box(w: 0.12, h: 0.6, l: 0.12, hex: 0x9A4E22, x: x, y: 0.3, z: z))
            }
            root.addChildNode(box(w: 0.42, h: 0.42, l: 1.1, hex: 0xA5562A, y: 0.8))
            root.addChildNode(box(w: 0.2, h: 0.5, l: 0.22, hex: 0xA5562A, y: 1.18, z: 0.56))
            root.addChildNode(box(w: 0.2, h: 0.2, l: 0.42, hex: 0xA5562A, y: 1.4, z: 0.72))
            root.addChildNode(box(w: 0.12, h: 0.5, l: 0.12, hex: 0xE9D7AE, y: 0.8, z: -0.6))
            return root
        }
    }

    /// A sea lion for the desert coast, galloping on its flippers.
    func makeSeaLion() -> SCNNode {
        return node(named: "sea_lion") {
            let root = SCNNode()
            root.addChildNode(box(w: 0.4, h: 0.3, l: 0.8, hex: 0xA8743F, y: 0.3))
            root.addChildNode(box(w: 0.24, h: 0.42, l: 0.24, hex: 0xA8743F, y: 0.6, z: 0.36))
            for x: Float in [-0.24, 0.24] {
                root.addChildNode(box(w: 0.14, h: 0.06, l: 0.3, hex: 0x4E2F1E, x: x, y: 0.03, z: 0.28))
                root.addChildNode(box(w: 0.14, h: 0.06, l: 0.24, hex: 0x4E2F1E, x: x, y: 0.03, z: -0.36))
            }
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
    
    private static let mototaxiDriver = Rider(model: "passenger_man", seatY: 1.81, seatZ: 0.23, anchorY: 0, anchorZ: -0.8)
    /// Back bench passengers; the man sits as he does on the driver's saddle.
    private static let mototaxiBackSeat = [
        Rider(model: "passenger_man", seatY: 1.90, seatZ: -2.24, anchorY: 0, anchorZ: -0.8),
        Rider(model: "passenger_woman", seatY: 1.90, seatZ: -2.24, anchorY: 1.48, anchorZ: -0.8),
    ]
    /// Mototaxi paint: canopy, body and the stripe along it. The first is the model's own.
    private static let mototaxiPaints: [(canopy: UInt32, body: UInt32, stripe: UInt32)] = [
        (0xFFD100, 0x0057E5, 0xFF0013), (0x2F6BEB, 0xE3201B, 0xFFD100),
        (0xE3201B, 0xFFC400, 0x0057E5), (0xFFD100, 0xE3201B, 0x0057E5),
    ]
    /// Clothing colors for the people: the modelled reds and pinks, blue, green and purple.
    private static let clothing: [UInt32?] = [nil, 0x1E5BD6, 0x1E9E4A, 0x7B2FB5]

    private static func clothes(_ index: Int, of model: String) -> [String: UInt32] {
        guard let hex = clothing[index] else { return [:] }
        switch model {
        case "passenger_man":
            return paint(hex, ["Vermilion_wool": 1, "Scarlet_edge_yarn": 1.1, "Crimson_shadow_yarn": 0.72])
        case "passenger_woman":
            return paint(hex, ["Bougainvillea_pink_woven_cloth": 1, "Rose_pink_skirt_light": 1.06,
                               "Deep_raspberry_lower_flounce": 0.78, "Pale_pink_skirt_ribbon": 1.6])
        default:
            return [:]
        }
    }

    func makeMototaxi(direction: Float) -> SCNNode {
        let paint = Int.random(in: 0..<Self.mototaxiPaints.count)
        let driverClothes = Int.random(in: 0..<Self.clothing.count)
        // No back passenger, the man or the woman.
        let back = Int.random(in: -1..<Self.mototaxiBackSeat.count)
        let backClothes = Int.random(in: 0..<Self.clothing.count)
        var driver = Self.mototaxiDriver
        driver.colors = Self.clothes(driverClothes, of: driver.model)
        var riders = [driver]
        var variant = "\(paint)-\(driverClothes)"
        if back >= 0 {
            var passenger = Self.mototaxiBackSeat[back]
            passenger.colors = Self.clothes(backClothes, of: passenger.model)
            riders.append(passenger)
            variant += "-\(back)\(backClothes)"
        }
        var colors: [String: UInt32] = [:]
        if paint > 0 {
            let p = Self.mototaxiPaints[paint]
            colors.merge(Self.paint(p.canopy, ["Taxi_yellow_structural_enamel": 1, "Golden_yellow_roof_crown": 1.1, "Yellow_folded_edge": 0.93])) { $1 }
            colors.merge(Self.paint(p.body, ["Royal_blue_enamel": 1, "Cobalt_fender_enamel": 1.08, "Shadow_blue_lower_valance": 0.82])) { $1 }
            colors["Signal_red_painted_beltline"] = p.stripe
        }
        let n = node(named: "mototaxi_blue", variant: variant, riders: riders, colors: colors) {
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
    
    /// Combi paint: body, the livery band and its accent stripe. The first is the model's own.
    private static let combiPaints: [(body: UInt32, livery: UInt32, accent: UInt32)] = [
        (0xF2F2F2, 0xCE0091, 0x008A94), (0x1FB5C4, 0xF5C400, 0xD0218B),
        (0xF2F2F2, 0x2E9E44, 0xE3201B), (0xF5C400, 0x1E56C8, 0xF2F2F2),
    ]

    func makeCombi(direction: Float) -> SCNNode {
        let paint = Int.random(in: 0..<Self.combiPaints.count)
        var colors: [String: UInt32] = [:]
        if paint > 0 {
            let p = Self.combiPaints[paint]
            colors.merge(Self.paint(p.body, ["Warm_white_enamel": 1, "Cool_white_roof_edging": 0.93])) { $1 }
            colors.merge(Self.paint(p.livery, ["Fuchsia_route_livery": 1, "Shadowed_magenta_returns": 0.58])) { $1 }
            colors["Turquoise_route_accent"] = p.accent
        }
        let n = node(named: "combi_bus", variant: "\(paint)", colors: colors) {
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
    
    /// Height of a log's top, or a reed boat's deck, above the river row: what the player stands on.
    static let floatingDeck: Float = 0.08

    /// A totora reed boat `length` tiles long (2 or 3) for Lake Titicaca, sailing bow first along `direction`.
    /// One model serves both lengths, fitted like the log of that length; its deck is 2.0 high in model units.
    func makeReedBoat(length: Int, direction: Float) -> SCNNode {
        let fit = ModelFit(axis: .x, size: Float(length) - 0.12, depth: 0.76, yaw: 0, topAt: Self.floatingDeck, deck: 2.0)
        let n = node(named: "reed_boat", variant: "\(length)", fit: fit) { makeLog(length: length) }
        // The curved reed bundles at bow and stern come wound inside out in places; drawing both sides
        // keeps the hull closed (the model's normals still light it from outside).
        n.enumerateHierarchy { child, _ in
            child.geometry?.materials.forEach { $0.isDoubleSided = true }
        }
        n.eulerAngles.y = direction > 0 ? 0 : .pi
        return n
    }

    /// Height of a dugout canoe's floor above the river row: the player stands inside the canoe, just
    /// above the water (VoxAI model floor 0.22 high, hull 1.6 at the raised ends).
    static let canoeFloor: Float = -0.12

    /// A dugout canoe `length` tiles long (2 or 3) for Amazon rivers, paddled bow first along `direction`.
    /// One model serves both lengths, fitted like the log of that length but a little narrower.
    func makeDugoutCanoe(length: Int, direction: Float) -> SCNNode {
        let fit = ModelFit(axis: .x, size: Float(length) - 0.12, depth: 0.62, yaw: .pi / 2, topAt: Self.canoeFloor, deck: 0.22)
        let n = node(named: "dugout_canoe", variant: "\(length)", fit: fit) { makeLog(length: length) }
        n.eulerAngles.y = direction > 0 ? 0 : .pi
        return n
    }

    func makeVehicle(_ kind: VehicleKind, direction: Float, taxiWagons: Bool = true) -> SCNNode {
        switch kind {
        case .mototaxi: return makeMototaxi(direction: direction)
        case .combi: return makeCombi(direction: direction)
        case .pickup: return makePickup(direction: direction)
        case .stationWagon: return makeStationWagon(direction: direction, taxi: taxiWagons)
        }
    }

    /// A seat in a car's open cabin, in the model's units: cushion top (y), front of the backrest (z), and x.
    private struct Seat { let x: Float, y: Float, z: Float }

    /// The people who ride, sitting as they do on the mototaxi: seat surface (anchorY) and back (anchorZ).
    private static let people: [(model: String, anchorY: Float, anchorZ: Float)] = [
        ("passenger_man", 0, -0.8), ("passenger_woman", 1.48, -0.8),
    ]

    /// A driver in the first seat and 0 or more passengers in random other seats, each a random person in
    /// random clothes; `key` names the combination for the template cache.
    private static func riders(in seats: [Seat]) -> (riders: [Rider], key: String) {
        let others = Array(seats.indices.dropFirst()).shuffled().prefix(Int.random(in: 0..<seats.count))
        var riders: [Rider] = []
        var key = ""
        for index in [0] + others.sorted() {
            let who = Int.random(in: 0..<people.count)
            let clothes = Int.random(in: 0..<clothing.count)
            let person = people[who]
            let seat = seats[index]
            riders.append(Rider(model: person.model, seatY: seat.y, seatZ: seat.z, seatX: seat.x,
                                anchorY: person.anchorY, anchorZ: person.anchorZ, colors: Self.clothes(clothes, of: person.model)))
            key += "\(index)\(who)\(clothes)"
        }
        return (riders, key)
    }

    /// Driver on the left front; front passenger; the rear bench for two.
    private static let pickupSeats = [
        Seat(x: 0.76, y: 1.78, z: 0.09), Seat(x: -0.76, y: 1.78, z: 0.09),
        Seat(x: 0.68, y: 1.74, z: -1.05), Seat(x: -0.68, y: 1.74, z: -1.05),
    ]
    /// Pickup paint: body and the stripe along it. White with a red stripe is the model's own; the other
    /// is the dark blue Hilux with its grey side stripe.
    private static let pickupPaints: [(body: UInt32, stripe: UInt32)] = [(0xF2F2F2, 0xD32F2F), (0x1E2C55, 0x8C9096)]

    /// Petrol drum paints: blue, black and red.
    private static let barrelPaints: [UInt32] = [0x1F4FA8, 0x1C1C1E, 0xC62828]

    /// A petrol drum (the petrol_barrel model) painted `hex`, standing in the pickup's bed at `x`, in the
    /// pickup model's units: the bed floor is at y = 2.0 and runs from z = -1.4 back to -3.5.
    private func pickupBarrel(hex: UInt32, x: Float) -> SCNNode? {
        guard let drum = loadModel(named: "petrol_barrel") else { return nil }
        repaint(drum, ["barrel_paint": hex])
        let (mn, mx) = drum.boundingBox
        // A 0.9 m drum in a bed about 1.5 m wide.
        let scale = 1.6 / Float(mx.y - mn.y)
        let holder = SCNNode()
        holder.addChildNode(drum)
        holder.scale = SCNVector3(scale, scale, scale)
        holder.position = SCNVector3(x - Float(mn.x + mx.x) / 2 * scale, 2.0 - Float(mn.y) * scale,
                                     -2.75 - Float(mn.z + mx.z) / 2 * scale)
        holder.eulerAngles.y = .init(Float.random(in: 0..<(2 * .pi)))  // CGFloat on macOS
        return holder
    }

    func makePickup(direction: Float) -> SCNNode {
        let paint = Int.random(in: 0..<Self.pickupPaints.count)
        let (riders, seating) = Self.riders(in: Self.pickupSeats)
        var key = seating
        // One pickup in four carries a petrol drum in its bed, on one side or the other.
        var cargo: [SCNNode] = []
        if Int.random(in: 0..<4) == 0 {
            let barrelPaint = Int.random(in: 0..<Self.barrelPaints.count)
            let side: Float = Bool.random() ? 1 : -1
            if let drum = pickupBarrel(hex: Self.barrelPaints[barrelPaint], x: side * 0.62) {
                cargo.append(drum)
                key += "-drum\(barrelPaint)\(side > 0 ? "L" : "R")"
            }
        }
        var colors: [String: UInt32] = [:]
        if paint > 0 {
            colors["Recolorable_solid_white_body_paint"] = Self.pickupPaints[paint].body
            colors["Recolorable_signal_red_coach_stripe"] = Self.pickupPaints[paint].stripe
        }
        let n = node(named: "pickup_4x4", variant: "\(paint)-\(key)", riders: riders, colors: colors, cargo: cargo) {
            makeCombi(direction: 1)
        }
        n.eulerAngles.y = direction > 0 ? 0 : .pi
        return n
    }

    /// Driver on the left front; front passenger; the rear bench for three.
    private static let wagonSeats = [
        Seat(x: 0.43, y: 0.59, z: -0.07), Seat(x: -0.43, y: 0.59, z: -0.07),
        Seat(x: 0.48, y: 0.62, z: -1.01), Seat(x: 0, y: 0.62, z: -1.01), Seat(x: -0.48, y: 0.62, z: -1.01),
    ]
    /// Station wagon paint: taxi yellow (the model's own) or white.
    private static let wagonPaints: [UInt32] = [0xF5C400, 0xF2F2F2]

    /// A station wagon in a random paint, or always white without `taxi`.
    func makeStationWagon(direction: Float, taxi: Bool = true) -> SCNNode {
        let paint = taxi ? Int.random(in: 0..<Self.wagonPaints.count) : 1
        let (riders, key) = Self.riders(in: Self.wagonSeats)
        let colors = paint > 0 ? ["Recolorable_taxi_yellow_enamel": Self.wagonPaints[paint]] : [:]
        let n = node(named: "station_wagon", variant: "\(paint)-\(key)", riders: riders, colors: colors) {
            makeMototaxi(direction: 1)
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
    
    /// How many differently shaped trees are built; each tree picks one.
    private static let treeVariants = 8

    /// What stands on a blocked tile of a safe row in `kind`'s level.
    func makeScenery(_ kind: GameLevel.Scenery) -> SCNNode {
        if kind == .cloudForestTree { return makeTree() }
        let key = "scenery.\(kind)#\(Int.random(in: 0..<Self.treeVariants))"
        if let cached = templateCache[key] { return cached.clone() }
        let blocks = Blocks(material: { [unowned self] hex in material(hex: hex, roughness: 0.9) })
        switch kind {
        case .cloudForestTree: break
        case .jungleTree: Self.buildJungleTree(blocks)
        case .cactus: Self.buildCactus(blocks)
        case .reeds: Self.buildReeds(blocks)
        case .eucalyptus: Self.buildEucalyptus(blocks)
        }
        let node = blocks.root.flattenedClone()
        node.castsShadow = true
        templateCache[key] = node
        return node.clone()
    }

    /// Collects chamfered blocks into one node, sharing a material per color.
    private final class Blocks {
        let root = SCNNode()
        private let make: (UInt32) -> SCNMaterial
        private var made: [UInt32: SCNMaterial] = [:]

        init(material: @escaping (UInt32) -> SCNMaterial) { make = material }

        /// A w × h × l block centered on (x, z) whose bottom is at `y`.
        func add(_ w: Float, _ h: Float, _ l: Float, _ hex: UInt32, x: Float = 0, y: Float, z: Float = 0) {
            let box = SCNBox(width: CGFloat(w), height: CGFloat(h), length: CGFloat(l), chamferRadius: CGFloat(min(w, h, l) * 0.06))
            box.chamferSegmentCount = 1
            if made[hex] == nil { made[hex] = make(hex) }
            box.materials = [made[hex]!]
            let node = SCNNode(geometry: box)
            node.position = SCNVector3(x, y + h / 2, z)
            root.addChildNode(node)
        }
    }

    /// A tall rainforest tree: a long trunk with buttress roots, a wide dark canopy in two layers
    /// and a few vines hanging from its edges.
    private static func buildJungleTree(_ b: Blocks) {
        let trunk = Float.random(in: 0.6...0.85)
        b.add(0.2, trunk, 0.2, 0x5D4037, y: 0)
        for (dx, dz) in [(0.13, 0), (-0.13, 0), (0, 0.13), (0, -0.13)] where Bool.random() {
            b.add(0.1, 0.18, 0.1, 0x4E342E, x: Float(dx), y: 0, z: Float(dz))
        }
        let width = Float.random(in: 0.86...0.96)
        b.add(width - 0.04, 0.08, width - 0.04, 0x1B5E20, y: trunk)
        b.add(width, 0.26, width, 0x2E7D32, y: trunk + 0.08)
        let top = width * Float.random(in: 0.6...0.72)
        b.add(top, 0.22, top, 0x388E3C, x: Float.random(in: -0.06...0.06), y: trunk + 0.34, z: Float.random(in: -0.06...0.06))
        b.add(top * 0.6, 0.06, top * 0.6, 0x66BB6A, x: Float.random(in: -0.04...0.04), y: trunk + 0.56)
        for _ in 0..<Int.random(in: 2...4) {
            let side: Float = Bool.random() ? 1 : -1
            let along = Float.random(in: -0.35...0.35)
            let length = Float.random(in: 0.18...0.36)
            let (x, z) = Bool.random() ? (side * width * 0.46, along) : (along, side * width * 0.46)
            b.add(0.04, length, 0.04, 0x33691E, x: x, y: trunk - length + 0.02, z: z)
        }
    }

    /// A columnar coastal cactus with one or two arms, ribbed in a lighter green, sometimes in flower.
    private static func buildCactus(_ b: Blocks) {
        let height = Float.random(in: 0.62...0.95)
        b.add(0.28, height, 0.28, 0x5E8C31, y: 0)
        for (dx, dz) in [(0.0, 0.145), (0.0, -0.145), (0.145, 0.0), (-0.145, 0.0)] {
            b.add(dx == 0 ? 0.06 : 0.02, height - 0.06, dz == 0 ? 0.06 : 0.02, 0x7DA344, x: Float(dx), y: 0.03, z: Float(dz))
        }
        let sides: [Float] = Bool.random() ? [1, -1] : [Bool.random() ? 1 : -1]
        for side in sides {
            let at = Float.random(in: 0.22...(height * 0.55))
            let rise = Float.random(in: 0.18...0.3)
            b.add(0.16, 0.14, 0.14, 0x5E8C31, x: side * 0.2, y: at, z: 0)
            b.add(0.14, rise, 0.14, 0x5E8C31, x: side * 0.3, y: at, z: 0)
        }
        if Int.random(in: 0..<3) == 0 {
            b.add(0.12, 0.06, 0.12, 0xF06292, y: height)
        }
    }

    /// A clump of totora reeds: thin stalks of different heights, green at the root and straw at the tip.
    private static func buildReeds(_ b: Blocks) {
        for _ in 0..<Int.random(in: 7...10) {
            let x = Float.random(in: -0.3...0.3), z = Float.random(in: -0.3...0.3)
            let height = Float.random(in: 0.45...0.9)
            b.add(0.06, height * 0.7, 0.06, 0x8BA048, x: x, y: 0, z: z)
            b.add(0.06, height * 0.3, 0.06, 0xC9B66B, x: x, y: height * 0.7, z: z)
            if Bool.random() {
                b.add(0.08, 0.1, 0.08, 0x8D6E3F, x: x, y: height, z: z)
            }
        }
    }

    /// A slender eucalyptus, as planted round Cusco: a tall pale trunk under a narrow blue-green crown.
    private static func buildEucalyptus(_ b: Blocks) {
        let trunk = Float.random(in: 0.55...0.75)
        b.add(0.16, trunk, 0.16, 0xB8A99A, y: 0)
        b.add(0.17, 0.12, 0.17, 0x8D7B6A, y: Float.random(in: 0.1...(trunk - 0.2)))
        var y = trunk
        var width = Float.random(in: 0.5...0.58)
        for tier in 0..<3 {
            let h = Float.random(in: 0.26...0.34)
            b.add(width, h, width, tier == 1 ? 0x6E9F7F : 0x5E8C70, x: Float.random(in: -0.03...0.03), y: y, z: Float.random(in: -0.03...0.03))
            y += h
            width *= 0.78
        }
        b.add(width * 0.8, 0.06, width * 0.8, 0x9CC5A8, y: y)
    }

    func makeTree() -> SCNNode {
        let key = "tree#\(Int.random(in: 0..<Self.treeVariants))"
        if let cached = templateCache[key] { return cached.clone() }
        let tree = Self.buildTree(material: { [unowned self] hex in material(hex: hex, roughness: 0.9) })
        templateCache[key] = tree
        return tree.clone()
    }

    /// A simple blocky tree, built here rather than loaded: a square trunk under one to three stacked
    /// canopy blocks that get smaller toward the top, each with a darker band underneath, and a light
    /// cap. It stays within its tile.
    private static func buildTree(material make: (UInt32) -> SCNMaterial) -> SCNNode {
        var made: [UInt32: SCNMaterial] = [:]
        func material(_ hex: UInt32) -> SCNMaterial {
            if let m = made[hex] { return m }
            let m = make(hex)
            made[hex] = m
            return m
        }
        func block(_ w: Float, _ h: Float, _ l: Float, _ hex: UInt32, at x: Float, _ y: Float, _ z: Float) -> SCNNode {
            let box = SCNBox(width: CGFloat(w), height: CGFloat(h), length: CGFloat(l), chamferRadius: CGFloat(min(w, h, l) * 0.06))
            box.chamferSegmentCount = 1
            box.materials = [material(hex)]
            let node = SCNNode(geometry: box)
            node.position = SCNVector3(x, y, z)
            return node
        }
        let greens: [(main: UInt32, shade: UInt32, light: UInt32)] = [
            (0x4CAF50, 0x2E7D32, 0x81C784),
            (0x66BB3A, 0x3F8A22, 0x9CCC65),
            (0x388E3C, 0x1B5E20, 0x66BB6A),
        ]
        let green = greens.randomElement()!
        let root = SCNNode()

        let trunkHeight = Float.random(in: 0.38...0.52)
        root.addChildNode(block(0.22, trunkHeight, 0.22, 0x6D4C41, at: 0, trunkHeight / 2, 0))

        let tiers = [1, 2, 2, 3].randomElement()!
        var y = trunkHeight
        var width = Float.random(in: 0.72...0.82)
        for tier in 0..<tiers {
            let h = Float.random(in: 0.3...0.4) * (tier == 0 ? 1.1 : 1)
            // A darker band at the bottom of each block reads as the shadowed underside.
            let band = h * 0.22
            let dx = Float.random(in: -0.03...0.03), dz = Float.random(in: -0.03...0.03)
            root.addChildNode(block(width - 0.04, band, width - 0.04, green.shade, at: dx, y + band / 2, dz))
            root.addChildNode(block(width, h - band, width, green.main, at: dx, y + band + (h - band) / 2, dz))
            y += h
            width *= Float.random(in: 0.7...0.78)
        }
        // A small light cap, off center, catches the sun.
        let cap = width * 0.9
        root.addChildNode(block(cap, 0.08, cap, green.light,
                                at: Float.random(in: -0.04...0.04), y + 0.04, Float.random(in: -0.04...0.04)))

        let tree = root.flattenedClone()
        tree.castsShadow = true
        return tree
    }
    
    /// The boulder's granite and moss repainted as sun-baked sandstone with drifted sand, for the desert.
    private static let sandstone: [String: UInt32] = [
        "Weathered_charcoal_granite": 0x9C6B43, "Warm_silver_granite": 0xC89A64, "Fresh_fracture_silver": 0xD9B47E,
        "Pale_exposed_quartz_granite": 0xE6C894, "Oxidized_granite_pixels": 0xB07A4A, "Light_feldspar_pixels": 0xDDBB86,
        "Smoky_feldspar_pixels": 0xA8774C, "Sunlit_quartz_pixels": 0xEBD3A3, "Dense_moss_cushion": 0xD8BE8A,
        "Vivid_chartreuse_moss": 0xE2C997, "Young_lime_moss_tips": 0xEAD3A5, "Shadowed_moss_roots": 0xB8925E,
    ]

    /// A mossy granite boulder, or with `sandstone` a sandstone one for the desert.
    func makeBoulder(sandstone: Bool = false) -> SCNNode {
        return node(named: "boulder", variant: sandstone ? "sandstone" : "", colors: sandstone ? Self.sandstone : [:]) {
            let root = SCNNode()
            root.addChildNode(box(w: 0.82, h: 0.64, l: 0.82, hex: 0x757575, x: 0, y: 0.32, z: 0))
            root.addChildNode(box(w: 0.58, h: 0.24, l: 0.58, hex: 0x689F38, x: 0.04, y: 0.68, z: -0.04))
            return root
        }
    }
    
    /// How many differently laid wall tiles are built; each wall tile picks one.
    private static let stoneWallVariants = 6

    /// One tile of mossy Inca stone wall (the inca_wall model). Its ends are cut flat, so neighbouring
    /// tiles join into one wall. Without the model, a wall is built from blocks instead. With
    /// `sandstone` the wall is tinted the sandy tan of the desert boulders.
    func makeIncaWall(sandstone: Bool = false) -> SCNNode {
        let wall = node(named: "inca_wall") {
            let key = "stone_wall#\(Int.random(in: 0..<Self.stoneWallVariants))"
            if let cached = templateCache[key] { return cached.clone() }
            let wall = Self.buildStoneWall(material: { [unowned self] hex in material(hex: hex, roughness: 0.95) })
            templateCache[key] = wall
            return wall.clone()
        }
        guard sandstone else { return wall }
        if let cached = templateCache["inca_wall#sandstone"] { return cached.clone() }
        Self.tintSandstone(wall)
        templateCache["inca_wall#sandstone"] = wall
        return wall.clone()
    }

    /// Turns every surface under `root` into shades of sandstone by its brightness, so grey stone and
    /// green moss alike come out tan. Works on copies, so the untinted template keeps its look.
    private static func tintSandstone(_ root: SCNNode) {
        // Linear color of a mid stone; the wall texture's median brightness maps to about 0xC89A64.
        let modifier = """
        float l = dot(_surface.diffuse.rgb, float3(0.2126, 0.7152, 0.0722));
        _surface.diffuse.rgb = l * float3(3.1, 1.75, 0.72);
        """
        root.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry, let copy = geometry.copy() as? SCNGeometry else { return }
            copy.materials = geometry.materials.map { original in
                guard let tinted = original.copy() as? SCNMaterial else { return original }
                tinted.shaderModifiers = [.surface: modifier]
                return tinted
            }
            node.geometry = copy
        }
    }

    private static func buildStoneWall(material make: (UInt32) -> SCNMaterial) -> SCNNode {
        // One material per color, so the flattened wall draws in a few calls.
        var made: [UInt32: SCNMaterial] = [:]
        func material(_ hex: UInt32) -> SCNMaterial {
            if let m = made[hex] { return m }
            let m = make(hex)
            made[hex] = m
            return m
        }
        let stones: [UInt32] = [0xA9A59B, 0xB6B1A5, 0x9D988D, 0xBEB9AC, 0x928D83, 0xAFA99C]
        let depth: Float = 0.66, joint: Float = 0.018
        let root = SCNNode()
        let courses: [Float] = [Float.random(in: 0.24...0.3), Float.random(in: 0.2...0.26), Float.random(in: 0.17...0.22)]
        let height = courses.reduce(0, +)

        let core = SCNNode(geometry: SCNBox(width: 1.0, height: CGFloat(height - 0.03), length: CGFloat(depth - 0.1), chamferRadius: 0))
        core.geometry?.materials = [material(0x4A463F)]
        core.position = SCNVector3(0, (height - 0.03) / 2, 0)
        root.addChildNode(core)

        var y: Float = 0
        for (row, h) in courses.enumerated() {
            // Upper courses step in a little, the way Inca walls lean back.
            let d = depth - Float(row) * 0.05
            var x: Float = -0.5
            while x < 0.5 - 0.001 {
                var w = Float.random(in: 0.22...0.5)
                if 0.5 - (x + w) < 0.18 { w = 0.5 - x }  // no sliver at the tile edge
                let block = SCNBox(width: CGFloat(w - joint), height: CGFloat(h - joint),
                                   length: CGFloat(d - Float.random(in: 0...0.04)), chamferRadius: CGFloat(min(w, h) * 0.12))
                block.chamferSegmentCount = 2
                block.materials = [material(stones.randomElement()!)]
                let node = SCNNode(geometry: block)
                node.position = SCNVector3(x + w / 2, y + h / 2, Float.random(in: -0.012...0.012))
                root.addChildNode(node)
                x += w
            }
            y += h
        }

        // Moss tufts on the top and spilling over the front and back edges.
        let moss: [UInt32] = [0x6E9B3A, 0x86AE4A, 0x5C8A32]
        for _ in 0..<Int.random(in: 2...4) {
            let w = CGFloat.random(in: 0.12...0.26), l = CGFloat.random(in: 0.1...0.22)
            let tuft = SCNNode(geometry: SCNBox(width: w, height: 0.05, length: l, chamferRadius: 0.01))
            tuft.geometry?.materials = [material(moss.randomElement()!)]
            let edge = depth / 2 - 0.1 - Float(courses.count - 1) * 0.025
            tuft.position = SCNVector3(Float.random(in: -0.4...0.4), height + 0.02, Float.random(in: -edge...edge))
            root.addChildNode(tuft)
        }
        for _ in 0..<Int.random(in: 1...3) {
            let side: Float = Bool.random() ? 1 : -1
            let h = CGFloat.random(in: 0.08...0.2)
            let drip = SCNNode(geometry: SCNBox(width: CGFloat.random(in: 0.08...0.18), height: h, length: 0.04, chamferRadius: 0.01))
            drip.geometry?.materials = [material(moss.randomElement()!)]
            let face = (depth - Float(courses.count - 1) * 0.05) / 2
            drip.position = SCNVector3(Float.random(in: -0.42...0.42), height - Float(h) / 2, side * (face + 0.01))
            root.addChildNode(drip)
        }

        let wall = root.flattenedClone()
        wall.castsShadow = true
        return wall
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
        // Out to the ends of the row, like the ground under them.
        let half = LevelGenerator.worldHalfWidth
        for i in 0..<Int(2 * half / 0.6) {
            let n = SCNNode(geometry: sleeper)
            n.position = SCNVector3(-half + Float(i) * 0.6, 0.025, 0)
            root.addChildNode(n)
        }
        let rail = SCNBox(width: CGFloat(2 * half), height: 0.07, length: 0.07, chamferRadius: 0)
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
