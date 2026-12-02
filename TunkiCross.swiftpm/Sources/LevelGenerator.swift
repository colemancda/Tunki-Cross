import Foundation

struct LevelGenerator {
    static let halfWidth = 6 // Playable X range: -6...6
    /// Traffic and logs loop over -laneHalfSpan...laneHalfSpan, wide enough to wrap off-screen on wide displays.
    static let laneHalfSpan: Float = 18
    private var previousRiverDirection: Float = 1.0
    private var previousSafeOpenTiles: Set<Int> = Set(-6...6)
    
    mutating func reset() {
        previousRiverDirection = 1.0
        previousSafeOpenTiles = Set(-6...6)
    }
    
    mutating func generateRow(z: Int) -> LaneType {
        if DebugOptions.featureTest && (4...7).contains(z) {
            return z <= 5 ? makePasture(difficulty: 0) : makeIncaStone(z: z)
        }
        
        // Starting safe zone
        if z <= 3 {
            var trees = Set<Int>()
            if z == 0 {
                trees = [-6, -5, 5, 6]
            }
            previousSafeOpenTiles = Set(-6...6).subtracting(trees)
            return .safeGrass(trees: trees, coins: [])
        }
        
        let difficulty = min(Float(z) / 140.0, 1.0)
        let biomePhase = (z / 35) % 3 // 0 = Cloud Forest, 1 = Highway & River, 2 = Inca Ruins
        
        let roll = Int.random(in: 0..<100)
        
        switch biomePhase {
        case 0: // Cloud Forest Heavy
            if roll < 45 {
                return makeSafeGrass(z: z)
            } else if roll < 78 {
                return makeDirtRoad(difficulty: difficulty)
            } else {
                return makeMountainRiver(difficulty: difficulty)
            }
        case 1: // Highway & Mountain Streams
            if roll < 22 {
                return makeSafeGrass(z: z)
            } else if roll < 65 {
                return makeDirtRoad(difficulty: difficulty)
            } else {
                return makeMountainRiver(difficulty: difficulty)
            }
        default: // Inca Terraces
            if roll < 35 {
                return makeIncaStone(z: z)
            } else if roll < 75 {
                return makeDirtRoad(difficulty: difficulty)
            } else {
                return makeMountainRiver(difficulty: difficulty)
            }
        }
    }
    
    private mutating func makeSafeGrass(z: Int) -> LaneType {
        // Some grass rows past the opening are open pastures with a llama walking across.
        if z >= 8 && Int.random(in: 0..<100) < 22 {
            return makePasture(difficulty: min(Float(z) / 140.0, 1.0))
        }
        
        var trees = Set<Int>()
        var coins = Set<Int>()
        
        for x in -Self.halfWidth...Self.halfWidth {
            if Int.random(in: 0..<100) < 24 {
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
    
    private mutating func makePasture(difficulty: Float) -> LaneType {
        var coins = Set<Int>()
        for x in -Self.halfWidth...Self.halfWidth where Int.random(in: 0..<100) < 8 {
            coins.insert(x)
        }
        let llama = LlamaWalk(
            direction: Bool.random() ? 1.0 : -1.0,
            speed: Float.random(in: 1.3...2.0) + difficulty * 1.2,
            // Start inside the play area so the llama is on screen when the row appears.
            startX: Float.random(in: -5...5)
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
        
        previousSafeOpenTiles = Set(-Self.halfWidth...Self.halfWidth).subtracting(boulders)
        return .incaStone(boulders: boulders, coins: coins)
    }
    
    private func makeDirtRoad(difficulty: Float) -> LaneType {
        let dir: Float = Bool.random() ? 1.0 : -1.0
        let baseSpeed = Float.random(in: 2.4...4.2) + difficulty * 3.2
        let count = Int.random(in: 3...4)
        let spacing: Float = 2 * Self.laneHalfSpan / Float(count)
        let offset = Float.random(in: 0..<spacing)
        
        var vehicles: [VehicleSpawn] = []
        for i in 0..<count {
            let isCombi = Bool.random()
            vehicles.append(
                VehicleSpawn(
                    startX: -Self.laneHalfSpan + offset + Float(i) * spacing,
                    width: isCombi ? 3 : 2,
                    isCombi: isCombi
                )
            )
        }
        return .dirtRoad(direction: dir, speed: baseSpeed, vehicles: vehicles)
    }
    
    private mutating func makeMountainRiver(difficulty: Float) -> LaneType {
        // Alternate direction on consecutive river rows so player isn't swept away unfairly
        let dir = -previousRiverDirection
        previousRiverDirection = dir
        
        let speed = Float.random(in: 1.8...3.0) + difficulty * 2.0
        let count = Int.random(in: 5...6)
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
