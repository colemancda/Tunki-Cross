import Foundation

struct LevelGenerator {
    static let halfWidth = 12 // Playable X range: -12...12
    /// Traffic and logs loop over -laneHalfSpan...laneHalfSpan, wide enough to wrap off-screen on wide displays.
    static let laneHalfSpan: Float = 30
    /// Rows are drawn out to here either side, past the loop, so the ground never ends on screen.
    static let worldHalfWidth: Float = 40
    /// The level being played; it decides the mix of rows.
    var level: GameLevel = .andes
    private var previousRiverDirection: Float = 1.0
    private var previousSafeOpenTiles: Set<Int> = Set(-Self.halfWidth...Self.halfWidth)
    
    mutating func reset() {
        previousRiverDirection = 1.0
        previousSafeOpenTiles = Set(-Self.halfWidth...Self.halfWidth)
    }
    
    mutating func generateRow(z: Int) -> LaneType {
        if DebugOptions.featureTest && (4...8).contains(z) {
            switch z {
            case 4: return makePasture(difficulty: 0, startX: -1)
            case 5: return makeMountainRiver(difficulty: 0)
            // No Inca stone in the jungle; a grass row stands in for it.
            case 6: return level == .amazon ? makeSafeGrass(z: z, mix: level.stretches[0]) : makeIncaStone(z: z)
            case 7: return makeDirtRoad(difficulty: 1)
            default: return makeRailway(difficulty: 0)
            }
        }
        
        // Starting safe zone
        if z <= 3 {
            var trees = Set<Int>()
            if z == 0 {
                trees = [-6, -5, 5, 6]
            }
            previousSafeOpenTiles = Set(-Self.halfWidth...Self.halfWidth).subtracting(trees)
            return .safeGrass(trees: trees, coins: [])
        }
        
        let difficulty = min(Float(z) / 140.0, 1.0)
        // The level's stretches take turns, 35 rows each (in the Andes: cloud forest, highway and
        // river, Inca ruins).
        let stretches = level.stretches
        let mix = stretches[(z / 35) % stretches.count]
        
        // Shares in percent. Early rows lean safe; the safe share shrinks as the run goes on and
        // hazards take its place. Railways start a little way in and grow more common.
        let safeShare = mix.safe + Int((1 - difficulty) * 18)
        let railShare = z < 12 ? 0 : Int((Float(6) + difficulty * 8) * mix.rail)
        let roadShare = Int(Float(100 - safeShare - railShare) * mix.road)
        
        let roll = Int.random(in: 0..<100)
        if roll < safeShare {
            return Int.random(in: 0..<100) < mix.stone ? makeIncaStone(z: z) : makeSafeGrass(z: z, mix: mix)
        } else if roll < safeShare + railShare {
            return makeRailway(difficulty: difficulty)
        } else if roll < safeShare + railShare + roadShare {
            return makeDirtRoad(difficulty: difficulty)
        } else {
            return makeMountainRiver(difficulty: difficulty)
        }
    }
    
    private mutating func makeSafeGrass(z: Int, mix: GameLevel.RowMix) -> LaneType {
        // Some grass rows past the opening are open pastures with a llama walking across.
        if z >= 8 && Int.random(in: 0..<100) < mix.pasture {
            return makePasture(difficulty: min(Float(z) / 140.0, 1.0))
        }
        
        var trees = Set<Int>()
        var coins = Set<Int>()
        
        for x in -Self.halfWidth...Self.halfWidth {
            if Int.random(in: 0..<100) < mix.scenery {
                trees.insert(x)
            } else if Int.random(in: 0..<100) < 10 {
                coins.insert(x)
            }
        }
        
        // Solvability guarantee: keep at least 4 open tiles overlapping previous reachable tiles
        let candidateOpen = Set(-Self.halfWidth...Self.halfWidth).subtracting(trees)
        let overlap = candidateOpen.intersection(previousSafeOpenTiles)
        if overlap.count < 4 {
            for forcedX in previousSafeOpenTiles.shuffled().prefix(4) {
                trees.remove(forcedX)
            }
        }
        
        previousSafeOpenTiles = Set(-Self.halfWidth...Self.halfWidth).subtracting(trees)
        return .safeGrass(trees: trees, coins: coins)
    }
    
    /// An open row with the level's animal walking across it, from `startX` or a random place on screen.
    private mutating func makePasture(difficulty: Float, startX: Float? = nil) -> LaneType {
        var coins = Set<Int>()
        for x in -Self.halfWidth...Self.halfWidth where Int.random(in: 0..<100) < 8 {
            coins.insert(x)
        }
        let walker = level.walkers.randomElement() ?? .llama
        let llama = LlamaWalk(
            walker: walker,
            direction: Bool.random() ? 1.0 : -1.0,
            speed: Float.random(in: walker.speeds) + difficulty * walker.speedUp,
            // Start inside the play area so the llama is on screen when the row appears.
            startX: startX ?? Float.random(in: -Float(Self.halfWidth - 1)...Float(Self.halfWidth - 1))
        )
        previousSafeOpenTiles = Set(-Self.halfWidth...Self.halfWidth)
        return .safeGrass(trees: [], coins: coins, llama: llama)
    }
    
    private mutating func makeIncaStone(z: Int) -> LaneType {
        var boulders = Set<Int>()
        var coins = Set<Int>()
        
        for x in -Self.halfWidth...Self.halfWidth {
            if Int.random(in: 0..<100) < 26 {
                boulders.insert(x)
            } else if Int.random(in: 0..<100) < 14 {
                coins.insert(x)
            }
        }
        
        let candidateOpen = Set(-Self.halfWidth...Self.halfWidth).subtracting(boulders)
        if candidateOpen.intersection(previousSafeOpenTiles).count < 4 {
            for forcedX in previousSafeOpenTiles.shuffled().prefix(4) {
                boulders.remove(forcedX)
            }
        }
        
        // Cusco's stone rows have walls but no lone boulders.
        if level == .cusco {
            boulders = boulders.filter { boulders.contains($0 - 1) || boulders.contains($0 + 1) }
        }
        
        previousSafeOpenTiles = Set(-Self.halfWidth...Self.halfWidth).subtracting(boulders)
        return .incaStone(boulders: boulders, coins: coins)
    }
    
    /// One travel direction and one speed for the whole lane, so vehicles never meet. Traffic comes
    /// in cycles round the loop: a group of 1–4 vehicles close together, then a wider gap. Groups
    /// grow and gaps shrink as the run goes on.
    private func makeDirtRoad(difficulty: Float) -> LaneType {
        let dir: Float = Bool.random() ? 1.0 : -1.0
        let baseSpeed = Float.random(in: 2.4...4.2) + difficulty * 3.2
        let span = 2 * Self.laneHalfSpan
        let largestGroup = 2 + Int((difficulty * 2).rounded())
        
        var vehicles: [VehicleSpawn] = []
        var x: Float = 0
        while x < span {
            var group: [VehicleSpawn] = []
            var end = x
            for _ in 0..<Int.random(in: 1...largestGroup) {
                let kind = VehicleKind.random(from: level.vehicleShares)
                let slot = Float(kind.slot)
                group.append(VehicleSpawn(startX: end + slot / 2, kind: kind))
                end += slot + Float.random(in: 0.6...1.6)
            }
            let gap = Float.random(in: 5...9) - difficulty * 2
            // The last group must leave a full gap before the loop wraps round to the first.
            if !vehicles.isEmpty && end + gap > span { break }
            vehicles += group
            x = end + gap
        }
        let offset = Float.random(in: 0..<span)
        vehicles = vehicles.map {
            VehicleSpawn(startX: Self.wrapped($0.startX + offset), kind: $0.kind)
        }
        return .dirtRoad(direction: dir, speed: baseSpeed, vehicles: vehicles)
    }
    
    /// Trains come round more often as the run goes on.
    private func makeRailway(difficulty: Float) -> LaneType {
        let period = Float.random(in: 6...8.5) - difficulty * 2
        return .railway(TrainSchedule(direction: Bool.random() ? 1 : -1, period: period, phase: Float.random(in: 0..<period)))
    }
    
    /// A position on the lane loop, -laneHalfSpan..<laneHalfSpan.
    private static func wrapped(_ x: Float) -> Float {
        let span = 2 * laneHalfSpan
        var v = x.truncatingRemainder(dividingBy: span)
        if v < 0 { v += span }
        return v - laneHalfSpan
    }
    
    private mutating func makeMountainRiver(difficulty: Float) -> LaneType {
        // Alternate direction on consecutive river rows so player isn't swept away unfairly
        let dir = -previousRiverDirection
        previousRiverDirection = dir
        
        let speed = Float.random(in: 1.8...3.0) + difficulty * 2.0
        // Five or six floating pieces for every 36 tiles of loop.
        let count = Int.random(in: 5...6) * Int(2 * Self.laneHalfSpan) / 36
        let spacing: Float = 2 * Self.laneHalfSpan / Float(count)
        let offset = Float.random(in: 0..<spacing)
        
        var logs: [LogSpawn] = []
        for i in 0..<count {
            logs.append(
                LogSpawn(
                    startX: -Self.laneHalfSpan + offset + Float(i) * spacing,
                    length: Bool.random() ? 3 : 2
                )
            )
        }
        return .mountainRiver(direction: dir, speed: speed, logs: logs)
    }
}
