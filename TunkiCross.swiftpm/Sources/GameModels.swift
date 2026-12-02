import Foundation

enum HopDirection {
    case forward
    case backward
    case left
    case right
}

enum GameState: Equatable {
    case ready
    case playing
    case gameOver(reason: LossReason)
}

enum LossReason: Equatable {
    case trafficHit
    case drowned
    case driftedOffScreen
    case condorSnatch
    
    var title: String {
        switch self {
        case .trafficHit: return "SQUASHED BY TRAFFIC!"
        case .drowned: return "FELL IN THE STREAM!"
        case .driftedOffScreen: return "SWEPT AWAY!"
        case .condorSnatch: return "SNATCHED BY AN ANDEAN CONDOR!"
        }
    }
}

struct VehicleSpawn {
    let startX: Float
    let width: Int
    let isCombi: Bool
}

struct LogSpawn {
    let startX: Float
    let length: Int
}

enum LaneType {
    case safeGrass(trees: Set<Int>, coins: Set<Int>)
    case incaStone(boulders: Set<Int>, coins: Set<Int>)
    case dirtRoad(direction: Float, speed: Float, vehicles: [VehicleSpawn])
    case mountainRiver(direction: Float, speed: Float, logs: [LogSpawn])
}
