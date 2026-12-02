import Observation
import SceneKit
import SwiftUI

private final class MovingEntity {
    let node: SCNNode
    var x: Float
    let width: Float
    /// Height above the row that the player stands at on it (a log's top, a boat's deck).
    let top: Float
    
    init(node: SCNNode, x: Float, width: Float, top: Float? = nil) {
        self.node = node
        self.x = x
        self.width = width
        self.top = top ?? Float(node.boundingBox.max.y)
    }
}

private final class RowRecord {
    let z: Int
    let lane: LaneType
    let rootNode: SCNNode
    var vehicles: [MovingEntity] = []
    var logs: [MovingEntity] = []
    var llama: MovingEntity?
    /// The animal's way along X (±1), which flips each time it turns round past the edge.
    var walkDirection: Float = 0
    /// Seconds left of the animal's turn round; it stands still while turning.
    var walkTurnLeft: Float = 0
    var coins: [Int: SCNNode] = [:]
    /// Railway rows: the train (hidden between crossings), the signal lights, and the row's own clock.
    var train: MovingEntity?
    var signalLamps: [SCNNode] = []
    var clock: Float = 0
    /// Whether the crossing bell has rung for the train now on its way.
    var bellRung = false
    /// Whether the horn has sounded for the train now crossing.
    var hornSounded = false
    
    init(z: Int, lane: LaneType, rootNode: SCNNode) {
        self.z = z
        self.lane = lane
        self.rootNode = rootNode
    }
}

@Observable
@MainActor
final class GameSceneController: NSObject, SCNSceneRendererDelegate {
    let scene = SCNScene()
    
    var score: Int = 0
    var coins: Int = UserDefaults.standard.integer(forKey: "tunki_coins")
    var gameState: GameState = .ready
    private(set) var character: PlayableCharacter =
        PlayableCharacter(rawValue: UserDefaults.standard.string(forKey: "tunki_character") ?? "") ?? .tunkiMale
    /// A different level at random each time the app opens (a `-tunki_level <name>` launch
    /// argument picks one, for testing).
    private(set) var level: GameLevel =
        GameLevel(rawValue: UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["tunki_level"] as? String ?? "")
        ?? GameLevel.allCases.randomElement() ?? .andes
    
    private let cameraNode = SCNNode()
    /// Carries the sun along with the camera.
    private let lightFollowNode = SCNNode()
    @ObservationIgnored private var tunkiNode = SCNNode()
    @ObservationIgnored private var levelGen = LevelGenerator()
    /// Floating pieces made so far on Amazon rivers; every fifth is a dugout canoe, one for every four logs.
    @ObservationIgnored private var amazonFloaters = 0
    @ObservationIgnored private var rows: [Int: RowRecord] = [:]
    
    // Grid & Player State
    @ObservationIgnored private var playerGridX: Int = 0
    @ObservationIgnored private var playerGridZ: Int = 0
    @ObservationIgnored private var playerWorldX: Float = 0.0
    @ObservationIgnored private var maxZReached: Int = 0
    @ObservationIgnored private var queuedHop: HopDirection?
    /// The log the player stands on and which of its tiles (0 at the log's left end).
    @ObservationIgnored private var ride: (log: MovingEntity, tile: Int)?
    /// Length of one hop, in seconds.
    private let hopDuration: TimeInterval = 0.13
    /// How high a hop lifts the player at its middle.
    private let hopHeight: Float = 0.52
    /// The hop under way: where it started and how far into it we are. stepSimulation moves the
    /// player along it every frame, toward the landing tile's live position, and sets the player
    /// exactly on that tile when it ends.
    @ObservationIgnored private var hop: (from: SIMD3<Float>, elapsed: Float)?
    private var isHopping: Bool { hop != nil }
    /// A hit that came while the player was in the air: the hop lands first, then this plays out.
    @ObservationIgnored private var pendingHit: (() -> Void)?

    /// A tile a hop can land on. Every row is a grid of one-unit tiles: ground rows have fixed
    /// columns (in a river, a column is open water), and each log carries its own tiles, one per
    /// unit of length, that move with it.
    private enum Tile {
        case column(Int)
        case log(MovingEntity, index: Int)
    }
    
    // Timing & the condor that takes players who fall behind
    @ObservationIgnored private var lastUpdateTime: TimeInterval?
    @ObservationIgnored private var condorAttacking: Bool = false
    /// The row the camera frames. It creeps forward on its own during a run and jumps ahead with the
    /// player's furthest row, so the player has to keep moving.
    @ObservationIgnored private var scrollZ: Float = 0
    /// Rows the player may fall behind the camera before the condor takes them.
    private static let condorReach: Float = 3
    /// The camera's own pace in rows a second: a player who stands still is taken after seven seconds.
    private static let scrollSpeed: Float = condorReach / 7
    
    // Rows kept alive around the player, enough that the screen never shows past the first or last
    // row, even in landscape; rows further ahead are hidden by fog anyway.
    private let rowsBehind = 10
    
    // Camera: fixed isometric offset from the point it looks at; the look point sits ahead of and
    // left of the player so the Tunki lands centred in the lower part of the screen.
    private static let cameraOffset = SIMD3<Float>(7.5, 11.5, 8.5)
    private static let lookAhead = (x: Float(-1.0), z: Float(-2.2))
    /// Half the screen width in world units: about eight tiles across, close in like Crossy Road.
    /// The camera follows the player sideways to keep the lane edges in view.
    private static let viewHalfWidth: CGFloat = 4.0
    /// Half the screen height in world units at least, so landscape screens still see the road ahead.
    private static let minViewHalfHeight: CGFloat = 4.0
    /// How much of the player's sideways move the camera follows.
    private static let followX: Float = 0.75
    private let rowsAhead = 22
    
    override init() {
        super.init()
        setupEnvironment()
        resetGame()
    }
    
    private func setupEnvironment() {
        scene.fogStartDistance = 20
        scene.fogEndDistance = 30
        
        // Orthographic Isometric Camera
        let camera = SCNCamera()
        camera.usesOrthographicProjection = true
        camera.projectionDirection = .horizontal
        camera.orthographicScale = Self.viewHalfWidth
        camera.zNear = 1
        camera.zFar = 60
        cameraNode.camera = camera
        cameraNode.position = Self.cameraPosition(lookingAtX: 0, z: 0)
        cameraNode.look(at: SCNVector3(Self.lookAhead.x, 0, Self.lookAhead.z))
        scene.rootNode.addChildNode(cameraNode)
        
        // Directional Key Light
        let sunLight = SCNLight()
        sunLight.type = .directional
        sunLight.intensity = 1150
        // No shadows: the blocky models read clearly without them, and the game runs lighter.
        sunLight.castsShadow = false
        let sunNode = SCNNode()
        sunNode.light = sunLight
        sunNode.eulerAngles = SCNVector3(-Float.pi / 3, Float.pi / 5, 0)
        lightFollowNode.addChildNode(sunNode)
        // Back the sun away from the focus point along its own direction.
        sunNode.simdPosition = -25 * sunNode.simdWorldFront
        scene.rootNode.addChildNode(lightFollowNode)
        
        // Ambient Fill
        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.intensity = 480
        ambient.color = PlatformColor(red: 0.72, green: 0.85, blue: 0.92, alpha: 1.0)
        let ambientNode = SCNNode()
        ambientNode.light = ambient
        scene.rootNode.addChildNode(ambientNode)
    }
    
    func resetGame() {
        rows.values.forEach { $0.rootNode.removeFromParentNode() }
        rows.removeAll()
        tunkiNode.removeFromParentNode()
        scene.rootNode.childNode(withName: "activeCondor", recursively: false)?.removeFromParentNode()
        
        levelGen.reset()
        SoundPlayer.shared.playMusic(level.music)
        levelGen.level = level
        let sky = Self.color(level.palette.sky)
        scene.background.contents = sky
        scene.fogColor = sky
        playerGridX = 0
        playerGridZ = 0
        playerWorldX = 0
        maxZReached = 0
        score = 0
        hop = nil
        queuedHop = nil
        pendingHit = nil
        ride = nil
        scrollZ = 0
        condorAttacking = false
        lastUpdateTime = nil
        gameState = .ready
        
        tunkiNode = VoxelAssetFactory.shared.makeCharacter(character)
        tunkiNode.position = SCNVector3(0, 0, 0)
        scene.rootNode.addChildNode(tunkiNode)
        
        cameraNode.position = Self.cameraPosition(lookingAtX: 0, z: 0)
        lightFollowNode.position = SCNVector3(Self.lookAhead.x, 0, Self.lookAhead.z)
        
        for z in -rowsBehind...rowsAhead {
            spawnRow(z: z)
        }
    }
    
    // MARK: - Level & Character Pickers
    
    /// Switches to another level and builds its world; only on the title screen.
    func selectLevel(_ next: GameLevel) {
        guard gameState == .ready, !condorAttacking, next != level else { return }
        level = next
        resetGame()
    }
    
    private static func color(_ hex: UInt32) -> PlatformColor {
        PlatformColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                      blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
    
    /// Switches the player model; only before a run starts or after it ends.
    func selectCharacter(_ next: PlayableCharacter) {
        guard gameState != .playing, !condorAttacking, next != character else { return }
        character = next
        UserDefaults.standard.set(next.rawValue, forKey: "tunki_character")
        if gameState == .ready {
            let replacement = VoxelAssetFactory.shared.makeCharacter(next)
            replacement.position = tunkiNode.position
            replacement.eulerAngles = tunkiNode.eulerAngles
            tunkiNode.removeFromParentNode()
            tunkiNode = replacement
            scene.rootNode.addChildNode(tunkiNode)
        }
    }
    
    // MARK: - Input & Hop Execution
    
    func handleHop(_ direction: HopDirection) {
        if case .gameOver = gameState { return }
        if condorAttacking || pendingHit != nil { return }
        
        if gameState == .ready {
            gameState = .playing
            GameCenter.shared.started(level: level, character: character)
        }
        
        if isHopping {
            queuedHop = direction
            return
        }
        
        executeHop(direction)
    }
    
    private func executeHop(_ direction: HopDirection) {
        var targetZ = playerGridZ
        var step = 0
        var yaw: Float = 0
        
        switch direction {
        case .forward:
            targetZ += 1
            yaw = 0
        case .backward:
            targetZ -= 1
            yaw = .pi
        case .left:
            step = -1
            yaw = .pi / 2
        case .right:
            step = 1
            yaw = -.pi / 2
        }
        
        // Where the hop lands: the nearest tile of the surface it reaches (see landingTile).
        let tile = landingTile(row: targetZ, step: step)
        if case .column(let column) = tile {
            // Invisible barrier: a hop that would leave the playable width is refused.
            guard abs(column) <= LevelGenerator.halfWidth else { return }
            // Trees and boulders fill their tiles.
            switch rows[targetZ]?.lane {
            case .safeGrass(let trees, _, _)?:
                if trees.contains(column) { return }
            case .incaStone(let boulders, _)?:
                if boulders.contains(column) { return }
            default:
                break
            }
        }
        
        // Hopping forward off the tracks onto the next row counts as crossing the railway.
        if targetZ == playerGridZ + 1, case .railway = rows[playerGridZ]?.lane {
            GameCenter.shared.unlock(.allAboard)
        }
        
        playerGridZ = targetZ
        switch tile {
        case .column(let column):
            playerGridX = column
            playerWorldX = Float(column)
            ride = nil
        case .log(let log, let index):
            let x = Self.tileX(index, of: log, after: hopDuration, in: rows[targetZ]?.lane)
            playerGridX = Int(x.rounded())
            playerWorldX = x
            ride = (log, index)
        }
        
        if targetZ > maxZReached {
            maxZReached = targetZ
            score = maxZReached
            GameCenter.shared.reached(rows: score, in: level)
        }
        
        // Ensure forward rows exist and prune old rows behind camera
        for z in (playerGridZ - rowsBehind)...(playerGridZ + rowsAhead) where rows[z] == nil {
            spawnRow(z: z)
        }
        for z in rows.keys where z < playerGridZ - rowsBehind - 2 {
            rows[z]?.rootNode.removeFromParentNode()
            rows.removeValue(forKey: z)
        }
        
        // The arc itself is moved by stepSimulation (advanceHop); the parts flap and tuck here.
        tunkiNode.simdEulerAngles.y = yaw
        PartAnimator.hop(tunkiNode, duration: hopDuration)
        let start = tunkiNode.position
        hop = (SIMD3(Float(start.x), Float(start.y), Float(start.z)), 0)
    }
    
    /// Where a hop `step` columns across into row `z` lands. Along the log the player stands on, it
    /// moves one tile; anywhere else it lands on the nearest log tile within reach in a river row,
    /// or else on the nearest column of the ground grid (open water in a river).
    private func landingTile(row z: Int, step: Int) -> Tile {
        if z == playerGridZ, let ride, (0..<Self.tileCount(of: ride.log)).contains(ride.tile + step) {
            return .log(ride.log, index: ride.tile + step)
        }
        // From a log the hop starts at the player's current x; from the ground, at the grid column.
        let x = (ride != nil ? playerWorldX : Float(playerGridX)) + Float(step)
        if let row = rows[z], case .mountainRiver = row.lane,
           let hit = Self.nearestTile(to: x, in: row, after: hopDuration, excluding: z == playerGridZ ? ride?.log : nil) {
            return .log(hit.log, index: hit.tile)
        }
        return .column(Int(x.rounded()))
    }
    
    /// `hex` mixed a third of the way toward `haze`, for ground outside the playable width.
    private static func faded(_ hex: UInt32, toward haze: UInt32) -> UInt32 {
        let t: Float = 0.35
        var out: UInt32 = 0
        for shift: UInt32 in [16, 8, 0] {
            let a = Float((hex >> shift) & 0xFF), b = Float((haze >> shift) & 0xFF)
            out |= UInt32((a + (b - a) * t).rounded()) << shift
        }
        return out
    }

    /// Top of each lane's ground strip.
    private static func groundTop(of lane: LaneType) -> Float {
        switch lane {
        case .safeGrass, .incaStone, .railway: return 0
        case .dirtRoad: return -0.03
        case .mountainRiver: return -0.17
        }
    }
    
    /// Top of the rail sleepers (VoxelAssetFactory.makeRailTracks), which the player stands on.
    private static let sleeperTop: Float = 0.05
    
    /// The height the player stands at in row `z` off any log: on the ground, or on the sleepers of
    /// a railway. Open water is the only surface the player goes into; it lands level with the
    /// banks and sinkPlayer takes it under.
    private func standingHeight(inRow z: Int) -> Float {
        switch rows[z]?.lane {
        case .railway?: return Self.sleeperTop
        case .mountainRiver?, nil: return 0
        case let lane?: return Self.groundTop(of: lane)
        }
    }
    
    /// Where the player stands between hops: the center of its tile, on top of its surface.
    private var restingPosition: SIMD3<Float> {
        if let ride {
            return SIMD3(Self.tileX(ride.tile, of: ride.log, after: 0, in: nil), ride.log.top, Float(-playerGridZ))
        }
        return SIMD3(Float(playerGridX), standingHeight(inRow: playerGridZ), Float(-playerGridZ))
    }
    
    /// Moves the player `dt` seconds further through the hop: straight toward the landing tile
    /// (following it if it is on a moving log) in an arc, ending exactly on the tile's surface.
    private func advanceHop(by dt: Float) {
        guard let current = hop else { return }
        let elapsed = current.elapsed + dt
        let t = min(1, elapsed / Float(hopDuration))
        let end = restingPosition
        var position = current.from + (end - current.from) * t
        position.y += 4 * hopHeight * t * (1 - t)
        if t >= 1 {
            hop = nil
            position = end
        } else {
            hop = (current.from, elapsed)
        }
        tunkiNode.position = SCNVector3(position.x, position.y, position.z)
        if ride != nil { playerWorldX = position.x }
        if hop == nil {
            if let pendingHit {
                self.pendingHit = nil
                pendingHit()
            } else {
                landed()
            }
        }
    }
    
    private func landed() {
        if ride != nil {
            SoundPlayer.shared.play(.log)
        } else if case .mountainRiver? = rows[playerGridZ]?.lane {
            // Into the water: the splash plays instead.
        } else {
            SoundPlayer.shared.play(.hop)
        }
        collectCoinIfPresent()
        if let next = queuedHop {
            queuedHop = nil
            executeHop(next)
        }
    }
    
    // MARK: - Row Spawning
    
    private func spawnRow(z: Int) {
        let lane: LaneType
        if z == -1 {
            // A full tree line stops the player walking back past the start.
            lane = .safeGrass(trees: Set(-LevelGenerator.halfWidth...LevelGenerator.halfWidth), coins: [])
        } else if z < -1 {
            // Rows behind it are only scenery, so a few trees are enough.
            let half = LevelGenerator.halfWidth
            lane = .safeGrass(trees: Set(stride(from: -half + (z & 1) * 2, through: half, by: 4)), coins: [])
        } else {
            lane = levelGen.generateRow(z: z)
        }
        let rowNode = SCNNode()
        rowNode.position = SCNVector3(0, 0, Float(-z))
        let record = RowRecord(z: z, lane: lane, rootNode: rowNode)
        
        let factory = VoxelAssetFactory.shared
        
        // Ground strip across the playable width, then on out to the ends of the row a little faded
        // toward the sky, so the out-of-bounds sides read as out of reach.
        let groundHex: UInt32
        let palette = level.palette
        switch lane {
        case .safeGrass:
            groundHex = (z % 2 == 0) ? palette.ground.0 : palette.ground.1
        case .incaStone:
            groundHex = (z % 2 == 0) ? palette.stone.0 : palette.stone.1
        case .dirtRoad:
            groundHex = palette.road
        case .mountainRiver:
            groundHex = palette.water
        case .railway:
            groundHex = palette.railway
        }
        
        let playHalf = Float(LevelGenerator.halfWidth) + 0.5
        let sideWidth = LevelGenerator.worldHalfWidth - playHalf
        let stripY = Self.groundTop(of: lane) - 0.15
        let stripGeom = SCNBox(width: CGFloat(2 * playHalf), height: 0.3, length: 1.0, chamferRadius: 0)
        stripGeom.materials = [factory.material(hex: groundHex)]
        let stripNode = SCNNode(geometry: stripGeom)
        stripNode.position = SCNVector3(0, stripY, 0)
        rowNode.addChildNode(stripNode)
        let sideGeom = SCNBox(width: CGFloat(sideWidth), height: 0.3, length: 1.0, chamferRadius: 0)
        sideGeom.materials = [factory.material(hex: Self.faded(groundHex, toward: palette.sky))]
        for side: Float in [-1, 1] {
            let sideNode = SCNNode(geometry: sideGeom)
            sideNode.position = SCNVector3(side * (playHalf + sideWidth / 2), stripY, 0)
            rowNode.addChildNode(sideNode)
        }
        
        switch lane {
        case .safeGrass(let trees, let coinXs, let walk):
            // Trees in neighbouring tiles grow together into one big tree across both; a lone tree
            // gets a random height. Other scenery (cactus, reeds) stands one to a tile. Every tile
            // under scenery still blocks on its own.
            let scenery = level.scenery
            let clumps = scenery.mergesNeighbours ? Self.treeClumps(trees) : trees.sorted().map { ($0, 1) }
            for (x, tiles) in clumps {
                let tree = factory.makeScenery(scenery)
                if tiles == 2 {
                    tree.position = SCNVector3(Float(x) + 0.5, 0, 0)
                    // Short enough that a player one row behind it stays in view.
                    tree.scale = SCNVector3(1.85, scenery == .cloudForestTree ? 1.6 : 1.25, 1.1)
                } else {
                    tree.position = SCNVector3(Float(x), 0, 0)
                    tree.scale = SCNVector3(1, scenery == .cloudForestTree ? Float.random(in: 1.15...1.6) : Float.random(in: 0.9...1.15), 1)
                }
                tree.eulerAngles.y = Bool.random() ? 0 : .pi
                rowNode.addChildNode(tree)
            }
            addCoins(coinXs, to: record)
            if let walk {
                let llama = SCNNode()
                let body: SCNNode
                switch walk.walker {
                case .llama: body = factory.makeLlama()
                case .sheep: body = factory.makeSheep()
                case .vulture: body = factory.makeVulture()
                case .parrot: body = factory.makeParrot()
                case .jaguar: body = factory.makeJaguar()
                case .wildBoar: body = factory.makeWildBoar()
                case .seaLion: body = factory.makeSeaLion()
                case .horse: body = factory.makeHorse()
                }
                llama.addChildNode(body)
                llama.position = SCNVector3(walk.startX, 0, 0)
                llama.eulerAngles.y = walk.direction > 0 ? -.pi / 2 : .pi / 2
                // About two thirds of a tile per stride, so faster animals step faster.
                let stride = TimeInterval(min(max(0.65 / walk.speed, 0.4), 1.0))
                switch walk.walker {
                case .seaLion:
                    PartAnimator.flipperGallop(body, stride: stride)
                case .parrot:
                    // Flies low, about the player's height, so it still knocks the player down.
                    body.position.y = 0.45
                    PartAnimator.flap(body, beat: 0.28, lift: 0.7, flying: true)
                case .vulture:
                    PartAnimator.walk(body, stride: stride)
                    PartAnimator.flap(body, beat: 0.6, lift: 0.3)
                default:
                    PartAnimator.walk(body, stride: stride)
                }
                rowNode.addChildNode(llama)
                record.llama = MovingEntity(node: llama, x: walk.startX, width: walk.walker.reach)
                record.walkDirection = walk.direction
            }
            
        case .incaStone(let boulders, let coinXs):
            for bx in boulders {
                // Runs of two or more blocked tiles become Inca wall; a lone blocked tile stays a boulder.
                let inRun = boulders.contains(bx - 1) || boulders.contains(bx + 1)
                let obstacle = inRun ? factory.makeIncaWall(sandstone: level == .coastalDesert) : factory.makeBoulder(sandstone: level == .coastalDesert)
                obstacle.position = SCNVector3(Float(bx), 0, 0)
                rowNode.addChildNode(obstacle)
            }
            addCoins(coinXs, to: record)
            
        case .dirtRoad(let dir, let speed, let spawns):
            // Dashed line between two road rows so each lane reads on its own.
            if case .dirtRoad = rows[z - 1]?.lane {
                rowNode.addChildNode(factory.makeLaneDashes())
            }
            for spawn in spawns {
                let vNode = factory.makeVehicle(spawn.kind, direction: dir, taxiWagons: level.taxiWagons)
                vNode.position = SCNVector3(spawn.startX, 0, 0)
                PartAnimator.spinWheels(of: vNode, speed: speed)
                rowNode.addChildNode(vNode)
                record.vehicles.append(MovingEntity(node: vNode, x: spawn.startX, width: spawn.kind.length))
            }
            
        case .mountainRiver(let dir, _, let spawns):
            // Lake Titicaca is crossed on totora reed boats, sailing bow first; the Amazon on logs with
            // the odd dugout canoe among them; elsewhere on logs.
            for spawn in spawns {
                let lNode: SCNNode
                var top = VoxelAssetFactory.floatingDeck
                switch level {
                case .titicaca:
                    lNode = factory.makeReedBoat(length: spawn.length, direction: dir)
                case .amazon:
                    amazonFloaters += 1
                    if amazonFloaters % 5 == 0 {
                        lNode = factory.makeDugoutCanoe(length: spawn.length, direction: dir)
                        top = VoxelAssetFactory.canoeFloor
                    } else {
                        lNode = factory.makeLog(length: spawn.length)
                    }
                default:
                    lNode = factory.makeLog(length: spawn.length)
                }
                lNode.position = SCNVector3(spawn.startX, 0, 0)
                rowNode.addChildNode(lNode)
                record.logs.append(MovingEntity(node: lNode, x: spawn.startX, width: Float(spawn.length), top: top))
            }
            
        case .railway(let schedule):
            rowNode.addChildNode(factory.makeRailTracks())
            // A signal just past each edge of the play area, on the near side of the tracks.
            for side: Float in [-1, 1] {
                let signal = factory.makeRailSignal()
                signal.position = SCNVector3(side * (Float(LevelGenerator.halfWidth) + 0.6), 0, 0.42)
                rowNode.addChildNode(signal)
                if let lamp = signal.childNode(withName: "lamp", recursively: true), let geometry = lamp.geometry?.copy() as? SCNGeometry {
                    // Each light gets its own material so rows flash on their own.
                    geometry.materials = geometry.materials.map { $0.copy() as! SCNMaterial }
                    lamp.geometry = geometry
                    record.signalLamps.append(lamp)
                }
            }
            let trainNode = factory.makeTrain(direction: schedule.direction)
            trainNode.isHidden = true
            rowNode.addChildNode(trainNode)
            record.train = MovingEntity(node: trainNode, x: 0, width: TrainSchedule.length)
            record.clock = schedule.phase
            updateRailway(record, schedule)
        }
        
        scene.rootNode.addChildNode(rowNode)
        rows[z] = record
    }
    
    /// Splits a row's tree tiles into trees: each pair of neighbouring tiles from the left is one
    /// two-tile tree, and what is left over stands alone. Returns each tree's leftmost tile and width.
    private static func treeClumps(_ tiles: Set<Int>) -> [(x: Int, tiles: Int)] {
        var clumps: [(x: Int, tiles: Int)] = []
        var x = tiles.min() ?? 0
        while let next = tiles.filter({ $0 >= x }).min() {
            let pair = tiles.contains(next + 1)
            clumps.append((next, pair ? 2 : 1))
            x = next + (pair ? 2 : 1)
        }
        return clumps
    }
    
    private func addCoins(_ coinXs: Set<Int>, to record: RowRecord) {
        for cx in coinXs {
            let coin = VoxelAssetFactory.shared.makeCoin()
            coin.position = SCNVector3(Float(cx), 0, 0)
            coin.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 2.0)))
            record.rootNode.addChildNode(coin)
            record.coins[cx] = coin
        }
    }
    
    private func collectCoinIfPresent() {
        guard let row = rows[playerGridZ], let coinNode = row.coins[playerGridX] else { return }
        coinNode.removeFromParentNode()
        row.coins.removeValue(forKey: playerGridX)
        coins += 1
        SoundPlayer.shared.play(.coin)
        UserDefaults.standard.set(coins, forKey: "tunki_coins")
        GameCenter.shared.collected(totalCoins: coins)
    }
    
    // MARK: - Per-Frame Update Loop
    
    nonisolated func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let viewport = renderer.currentViewport.size
        Task { @MainActor in
            self.fitCamera(to: viewport)
            self.stepSimulation(time: time)
        }
    }
    
    /// Zooms to `viewHalfWidth`, or wider on screens too wide for that to show `minViewHalfHeight`.
    private func fitCamera(to size: CGSize) {
        guard size.width > 0, size.height > 0, let camera = cameraNode.camera else { return }
        let scale = max(Self.viewHalfWidth, Self.minViewHalfHeight * size.width / size.height)
        if camera.orthographicScale != scale { camera.orthographicScale = scale }
    }
    
    /// Where the row is in its train cycle: the signal flashes for `TrainSchedule.warning` seconds,
    /// then the train runs the length of the lane loop and hides until the next cycle.
    private func updateRailway(_ record: RowRecord, _ schedule: TrainSchedule) {
        guard let train = record.train else { return }
        let cycle = record.clock.truncatingRemainder(dividingBy: schedule.period)
        let running = cycle - TrainSchedule.warning
        let travel = 2 * LevelGenerator.laneHalfSpan + TrainSchedule.length
        let crossing = running >= 0 && running * TrainSchedule.speed <= travel
        if crossing {
            train.x = schedule.direction * (running * TrainSchedule.speed - travel / 2)
            train.node.simdPosition.x = train.x
        }
        train.node.isHidden = !crossing
        // The crossing bell rings once as the signals start, if the player is close enough to hear it.
        let nearby = gameState == .playing && abs(record.z - playerGridZ) <= 3
        if running < 0 {
            if !record.bellRung, nearby {
                SoundPlayer.shared.play(.bell)
            }
            record.bellRung = true
            record.hornSounded = false
        } else {
            record.bellRung = false
            // The train sounds its horn and rumbles past as it comes into the crossing.
            if crossing, !record.hornSounded, nearby {
                SoundPlayer.shared.play(.trainHorn)
                SoundPlayer.shared.play(.trainPass)
            }
            record.hornSounded = true
        }
        let lit = (running < 0 || crossing) && Int(record.clock * 6) % 2 == 0
        for lamp in record.signalLamps {
            lamp.geometry?.firstMaterial?.emission.contents = lit ? PlatformColor.red : PlatformColor.black
        }
    }
    
    /// Camera position that frames a player standing at (x, z).
    private static func cameraPosition(lookingAtX x: Float, z: Float) -> SCNVector3 {
        SCNVector3(x + lookAhead.x + cameraOffset.x, cameraOffset.y, z + lookAhead.z + cameraOffset.z)
    }
    
    /// Keeps a lane position inside the loop so spacing between vehicles and logs never changes.
    /// Tiles a log has to stand on: one per unit of length (two on the short log, three on the long one).
    private static func tileCount(of log: MovingEntity) -> Int {
        max(1, Int(log.width.rounded()))
    }
    
    /// The x of a log's tile `seconds` from now, as the river carries it along.
    private static func tileX(_ tile: Int, of log: MovingEntity, after seconds: TimeInterval, in lane: LaneType?) -> Float {
        var drift: Float = 0
        if case .mountainRiver(let dir, let speed, _)? = lane {
            drift = dir * speed * Float(seconds)
        }
        return log.x + drift + Float(tile) - Float(tileCount(of: log) - 1) / 2
    }
    
    /// The log tile in `row` closest to `x` once a hop lands, if one is within half a tile (plus a little give).
    /// `excluded` is the log the player is hopping off the end of, so the hop cannot land back on it.
    private static func nearestTile(to x: Float, in row: RowRecord, after seconds: TimeInterval, excluding excluded: MovingEntity? = nil) -> (log: MovingEntity, tile: Int, x: Float)? {
        var best: (log: MovingEntity, tile: Int, x: Float)?
        for log in row.logs where log !== excluded {
            for tile in 0..<tileCount(of: log) {
                let tx = tileX(tile, of: log, after: seconds, in: row.lane)
                if abs(tx - x) <= 0.65, abs(tx - x) < abs((best?.x ?? .infinity) - x) {
                    best = (log, tile, tx)
                }
            }
        }
        return best
    }
    
    private static func wrapped(_ x: Float) -> Float {
        let span = 2 * LevelGenerator.laneHalfSpan
        var v = (x + LevelGenerator.laneHalfSpan).truncatingRemainder(dividingBy: span)
        if v < 0 { v += span }
        return v - LevelGenerator.laneHalfSpan
    }
    
    /// How long an animal takes to turn round at the end of its path.
    private static let walkTurnTime: Float = 0.5

    /// Walks an animal along its row until it is wholly in the out-of-bounds strip past the edge of
    /// the play area, then turns it half round, through facing the camera, and walks it back.
    private func walkAndTurn(_ walker: MovingEntity, speed: Float, in record: RowRecord, dt: Float) {
        if record.walkTurnLeft > 0 {
            let step = min(dt, record.walkTurnLeft)
            record.walkTurnLeft -= step
            // The new direction is already set: a walker now heading -X turns from facing +X with a
            // negative spin, which swings its head toward the camera (+Z) on the way round.
            walker.node.eulerAngles.y += .init(record.walkDirection * .pi * step / Self.walkTurnTime)
            if record.walkTurnLeft <= 0 {
                walker.node.eulerAngles.y = .init(record.walkDirection > 0 ? -Float.pi / 2 : Float.pi / 2)
            }
            return
        }
        let end = Float(LevelGenerator.halfWidth) + 0.5 + walker.width / 2 + 0.3
        walker.x += record.walkDirection * speed * dt
        if abs(walker.x) >= end {
            walker.x = walker.x > 0 ? end : -end
            record.walkDirection = -record.walkDirection
            record.walkTurnLeft = Self.walkTurnTime
        }
        walker.node.simdPosition.x = walker.x
    }

    private func stepSimulation(time: TimeInterval) {
        let dt: Float
        if let last = lastUpdateTime {
            dt = min(Float(time - last), 0.05)
        } else {
            dt = 0.016
        }
        lastUpdateTime = time
        
        // Update moving traffic & logs
        for record in rows.values {
            switch record.lane {
            case .dirtRoad(let dir, let speed, _):
                for v in record.vehicles {
                    v.x = Self.wrapped(v.x + dir * speed * dt)
                    v.node.simdPosition.x = v.x
                }
            case .mountainRiver(let dir, let speed, _):
                for l in record.logs {
                    l.x = Self.wrapped(l.x + dir * speed * dt)
                    l.node.simdPosition.x = l.x
                }
            case .railway(let schedule):
                record.clock += dt
                updateRailway(record, schedule)
            case .safeGrass(_, _, let walk?):
                if let llama = record.llama {
                    walkAndTurn(llama, speed: walk.speed, in: record, dt: dt)
                }
            default:
                break
            }
        }
        
        guard gameState == .playing, !condorAttacking else { return }
        
        advanceHop(by: dt)
        // A hit held for the landing may just have ended the run.
        guard gameState == .playing else { return }
        
        // The camera creeps forward, and never frames a row behind the player's best.
        if !DebugOptions.disablesIdleCondor {
            scrollZ += Self.scrollSpeed * dt
        }
        scrollZ = max(scrollZ, Float(maxZReached))
        // Falling too far behind it, by standing still or hopping back, brings the Andean Condor.
        if Float(playerGridZ) < scrollZ - Self.condorReach {
            triggerCondorAttack()
            return
        }
        
        // Smooth camera follow
        let target = Self.cameraPosition(lookingAtX: playerWorldX * Self.followX, z: -scrollZ)
        let targetCamZ = Float(target.z)
        let targetCamX = Float(target.x)
        let camera = cameraNode.simdPosition
        cameraNode.simdPosition.z += (targetCamZ - camera.z) * min(1.0, dt * 6.0)
        cameraNode.simdPosition.x += (targetCamX - camera.x) * min(1.0, dt * 5.0)
        lightFollowNode.simdPosition = SIMD3(cameraNode.simdPosition.x - Self.cameraOffset.x, 0, cameraNode.simdPosition.z - Self.cameraOffset.z)
        
        // Check current row collisions & river physics
        guard pendingHit == nil, let currentRow = rows[playerGridZ] else { return }
        
        switch currentRow.lane {
        case .dirtRoad(let dir, _, _):
            for v in currentRow.vehicles {
                // A vehicle's width is its length in tiles (VehicleKind.length); 0.25 is the Tunki's half-width.
                let halfSpan = v.width * 0.5 + 0.25
                if abs(playerWorldX - v.x) < halfSpan {
                    hit { [self] in
                        flattenPlayer(alongX: dir)
                        triggerGameOver(.trafficHit)
                    }
                    return
                }
            }
            
        case .safeGrass:
            if let llama = currentRow.llama, abs(playerWorldX - llama.x) < llama.width * 0.5 + 0.25 {
                // Hit on the side the llama came from, so the player falls over toward the other side.
                let side: Float = llama.x < playerWorldX ? 1 : -1
                var reason = LossReason.llamaKick
                if case .safeGrass(_, _, let walk?) = currentRow.lane { reason = walk.walker.lossReason }
                hit { [self] in
                    knockOver(toward: side)
                    triggerGameOver(reason)
                }
                return
            }
            
        case .mountainRiver:
            if !isHopping {
                if let ride {
                    // Carried along, fixed to the log's tile.
                    GameCenter.shared.unlock(.logRider)
                    let rest = restingPosition
                    playerWorldX = rest.x
                    tunkiNode.position = SCNVector3(rest.x, rest.y, rest.z)
                    if abs(playerWorldX) > Float(LevelGenerator.halfWidth) + 0.4 {
                        triggerGameOver(.driftedOffScreen)
                    }
                } else {
                    sinkPlayer()
                    triggerGameOver(.drowned)
                }
            }

        case .railway(let schedule):
            if let train = currentRow.train, !train.node.isHidden,
               abs(playerWorldX - train.x) < train.width * 0.5 + 0.25 {
                hit { [self] in
                    flattenPlayer(alongX: schedule.direction)
                    triggerGameOver(.trainHit)
                }
                return
            }

        default:
            break
        }
    }

    /// Ends the run with `effect` (the knock-down and game over) now, or once the hop under way
    /// lands, so a hop the player started always finishes.
    private func hit(_ effect: @escaping () -> Void) {
        guard gameState == .playing else { return }
        if isHopping {
            pendingHit = effect
            queuedHop = nil
        } else {
            effect()
        }
    }

    // MARK: - Andean Condor, for players left behind
    
    private func triggerCondorAttack() {
        guard !condorAttacking else { return }
        condorAttacking = true
        SoundPlayer.shared.play(.swoop)
        
        let condor = VoxelAssetFactory.shared.makeAndeanCondor()
        condor.name = "activeCondor"
        let targetPos = tunkiNode.position
        condor.position = SCNVector3(targetPos.x + 8.0, 9.5, targetPos.z - 8.0)
        condor.eulerAngles.y = -.pi / 4
        scene.rootNode.addChildNode(condor)
        
        // Slow, heavy wing beats
        if let lw = condor.childNode(withName: "leftWing", recursively: true),
           let rw = condor.childNode(withName: "rightWing", recursively: true) {
            let flapL = SCNAction.repeatForever(.sequence([
                .rotateTo(x: 0, y: 0, z: 0.45, duration: 0.26),
                .rotateTo(x: 0, y: 0, z: -0.35, duration: 0.26)
            ]))
            let flapR = SCNAction.repeatForever(.sequence([
                .rotateTo(x: 0, y: 0, z: -0.45, duration: 0.26),
                .rotateTo(x: 0, y: 0, z: 0.35, duration: 0.26)
            ]))
            lw.runAction(flapL)
            rw.runAction(flapR)
        }
        
        let swoopIn = SCNAction.move(to: SCNVector3(targetPos.x, 0.55, targetPos.z), duration: 0.85)
        swoopIn.timingMode = .easeIn
        let flyAway = SCNAction.move(to: SCNVector3(targetPos.x - 9.0, 10.0, targetPos.z + 9.0), duration: 1.1)
        flyAway.timingMode = .easeIn
        
        condor.runAction(swoopIn) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                // Grab Tunki in talons and carry off
                SoundPlayer.shared.play(.screech)
                self.tunkiNode.removeFromParentNode()
                self.tunkiNode.position = SCNVector3(0, -0.35, 0)
                condor.addChildNode(self.tunkiNode)
                
                condor.runAction(flyAway) {
                    Task { @MainActor in
                        condor.removeFromParentNode()
                        self.triggerGameOver(.condorSnatch)
                    }
                }
            }
        }
    }
    
    /// Run over: swaps the player for a flattened copy of itself (one merged mesh, so wings and legs
    /// stop moving) and presses it into the road, with the sides spreading out and the body smeared
    /// a little the way the vehicle was going. `direction` is the vehicle's travel along X, ±1.
    private func flattenPlayer(alongX direction: Float) {
        // The model values: the player is placed by hand each frame, and its presentation node
        // lags a frame behind the landing.
        let live = tunkiNode
        let flat = tunkiNode.flattenedClone()
        let ground = standingHeight(inRow: playerGridZ)
        flat.eulerAngles = live.eulerAngles
        flat.position = SCNVector3(0, Float(live.position.y) - ground, 0)  // mid-hop height; dropped to the road below
        // The squash happens in world axes (X along the road, Z across it), not the character's
        // own, so the turned model sits in a holder and the holder is scaled.
        let holder = SCNNode()
        holder.position = SCNVector3(Float(live.position.x), ground, Float(live.position.z))
        holder.addChildNode(flat)
        tunkiNode.removeFromParentNode()
        tunkiNode = holder
        scene.rootNode.addChildNode(holder)
        
        func press(to height: CGFloat, spread: CGFloat, smear: CGFloat, over duration: TimeInterval) -> SCNAction {
            let start = holder.simdScale
            let end = SIMD3(Float(spread + smear), Float(height), Float(spread))
            let action = SCNAction.customAction(duration: duration) { node, elapsed in
                let t = Float(elapsed / CGFloat(duration))
                node.simdScale = start + (end - start) * t
            }
            return action
        }
        let crush = press(to: 0.06, spread: 1.45, smear: 0.35, over: 0.09)
        crush.timingMode = .easeIn
        let rebound = press(to: 0.16, spread: 1.3, smear: 0.25, over: 0.08)
        rebound.timingMode = .easeOut
        let settle = press(to: 0.1, spread: 1.38, smear: 0.3, over: 0.12)
        settle.timingMode = .easeInEaseOut
        let drop = SCNAction.move(to: SCNVector3(0, 0, 0), duration: 0.09)
        drop.timingMode = .easeIn
        flat.runAction(drop)
        holder.runAction(.group([
            .sequence([crush, rebound, settle]),
            .moveBy(x: CGFloat(direction) * 0.18, y: 0, z: 0, duration: 0.09),
        ]))
    }
    
    /// Knocked down: the player tips over sideways onto the grass, turning about the bottom edge on
    /// the side it falls to, slides a little with the push and bounces once as it lands.
    /// `side` is the way it falls along X, ±1.
    private func knockOver(toward side: Float) {
        // The model position, as in flattenPlayer.
        let live = tunkiNode.simdPosition
        let halfWidth: Float = 0.28
        tunkiNode.removeAllActions()
        tunkiNode.removeFromParentNode()
        tunkiNode.position = SCNVector3(-side * halfWidth, live.y, 0)
        // The turn happens in world axes, so the turned character sits in a holder at the pivot.
        let holder = SCNNode()
        holder.position = SCNVector3(live.x + side * halfWidth, 0, live.z)
        holder.addChildNode(tunkiNode)
        scene.rootNode.addChildNode(holder)
        let character = tunkiNode
        tunkiNode = holder

        let land = SCNAction.move(to: SCNVector3(-side * halfWidth, 0, 0), duration: 0.1)
        land.timingMode = .easeIn
        character.runAction(land)
        let down = CGFloat(-side) * .pi / 2
        let tip = SCNAction.rotateTo(x: 0, y: 0, z: down, duration: 0.3, usesShortestUnitArc: true)
        tip.timingMode = .easeIn
        let bounce = SCNAction.rotateTo(x: 0, y: 0, z: down * 0.88, duration: 0.07, usesShortestUnitArc: true)
        bounce.timingMode = .easeOut
        let rest = SCNAction.rotateTo(x: 0, y: 0, z: down, duration: 0.1, usesShortestUnitArc: true)
        rest.timingMode = .easeIn
        let push = SCNAction.moveBy(x: CGFloat(side) * 0.35, y: 0, z: 0, duration: 0.3)
        push.timingMode = .easeOut
        holder.runAction(.group([.sequence([tip, bounce, rest]), push]))
    }

    /// Fell in the water: the player drops in up to its middle and bobs there, while drops fly out
    /// around it and two ripples spread on the surface.
    private func sinkPlayer() {
        let at = tunkiNode.presentation.simdPosition
        let surface: Float = -0.17  // top of the river strip
        let plunge = SCNAction.move(to: SCNVector3(at.x, -0.5, at.z), duration: 0.22)
        plunge.timingMode = .easeIn
        let rise = SCNAction.moveBy(x: 0, y: 0.08, z: 0, duration: 0.18)
        rise.timingMode = .easeOut
        let bob = SCNAction.sequence([.moveBy(x: 0, y: -0.05, z: 0, duration: 0.5), .moveBy(x: 0, y: 0.05, z: 0, duration: 0.5)])
        bob.timingMode = .easeInEaseOut
        tunkiNode.runAction(.sequence([plunge, rise, .repeatForever(bob)]))
        tunkiNode.runAction(.rotateBy(x: 0.18, y: 0, z: 0.12, duration: 0.3))

        splash(at: SIMD3(at.x, surface, at.z), drops: 22, speed: 1.0)
        scene.rootNode.runAction(.sequence([.wait(duration: 0.16), .run { [weak self] _ in
            Task { @MainActor in self?.splash(at: SIMD3(at.x, surface, at.z), drops: 10, speed: 0.6) }
        }]))
        for (delay, size) in [(0.0, 1.5), (0.22, 1.1)] {
            let ring = SCNNode(geometry: SCNTube(innerRadius: 0.36, outerRadius: 0.44, height: 0.02))
            ring.geometry?.materials = [VoxelAssetFactory.shared.material(hex: 0xE1F5FE)]
            ring.simdPosition = SIMD3(at.x, surface + 0.01, at.z)
            ring.scale = SCNVector3(0.4, 1, 0.4)
            ring.opacity = 0
            scene.rootNode.addChildNode(ring)
            let spread = SCNAction.scale(to: CGFloat(size) * 1.6, duration: 0.7)
            spread.timingMode = .easeOut
            ring.runAction(.sequence([
                .wait(duration: delay),
                .fadeOpacity(to: 0.9, duration: 0.02),
                .group([spread, .sequence([.wait(duration: 0.25), .fadeOut(duration: 0.45)])]),
                .removeFromParentNode(),
            ]))
        }
    }

    /// Water drops thrown up from `origin` that fall back and vanish at the surface.
    private func splash(at origin: SIMD3<Float>, drops: Int, speed: Float) {
        let colors: [UInt32] = [0xFFFFFF, 0xB3E5FC, 0x81D4FA, 0x4FC3F7]
        let gravity: Float = 9.8
        for _ in 0..<drops {
            let size = CGFloat.random(in: 0.05...0.11)
            let drop = SCNNode(geometry: SCNBox(width: size, height: size, length: size, chamferRadius: 0))
            drop.geometry?.materials = [VoxelAssetFactory.shared.material(hex: colors.randomElement()!)]
            let angle = Float.random(in: 0..<(2 * .pi))
            let out = Float.random(in: 0.5...1.6) * speed
            let up = Float.random(in: 2.2...3.6) * speed
            let start = SIMD3(origin.x + cos(angle) * 0.18, origin.y, origin.z + sin(angle) * 0.18)
            let flight = TimeInterval(2 * up / gravity)
            drop.simdPosition = start
            drop.eulerAngles = SCNVector3(Float.random(in: 0...1), Float.random(in: 0...1), 0)
            scene.rootNode.addChildNode(drop)
            let arc = SCNAction.customAction(duration: flight) { node, elapsed in
                let t = Float(elapsed)
                node.simdPosition = SIMD3(start.x + cos(angle) * out * t,
                                           start.y + up * t - gravity * t * t / 2,
                                           start.z + sin(angle) * out * t)
            }
            drop.runAction(.sequence([arc, .removeFromParentNode()]))
        }
    }

    private func triggerGameOver(_ reason: LossReason) {
        if case .gameOver = gameState { return }
        gameState = .gameOver(reason: reason)
        hop = nil
        queuedHop = nil
        switch reason {
        case .trafficHit, .trainHit, .seaLionBump, .boarCharge, .vultureMob, .parrotStrike: SoundPlayer.shared.play(.hit)
        case .jaguarPounce: SoundPlayer.shared.play(.jaguar)
        case .llamaKick, .horseKick, .sheepButt: SoundPlayer.shared.play(.kick)
        case .drowned, .driftedOffScreen: SoundPlayer.shared.play(.splash)
        case .condorSnatch: break // the screech already played as it grabbed the player
        }
        // The game-over tune follows once the hit has landed, unless a new run has started.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
            guard let self, case .gameOver = self.gameState else { return }
            SoundPlayer.shared.play(.gameOver)
        }
        GameCenter.shared.submit(score: score)
        GameCenter.shared.submit(coins: coins)
        switch reason {
        case .llamaKick: GameCenter.shared.unlock(.llamaDrama)
        case .condorSnatch: GameCenter.shared.unlock(.condorSnack)
        case .trainHit: GameCenter.shared.unlock(.wrongSideOfTheTracks)
        case .jaguarPounce: GameCenter.shared.unlock(.jaguarBait)
        default: break
        }
    }
}
