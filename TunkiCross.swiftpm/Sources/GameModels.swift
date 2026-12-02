import Foundation

enum HopDirection {
    case forward
    case backward
    case left
    case right
}

/// The animals the player can hop as; raw values are the model file names.
enum PlayableCharacter: String, CaseIterable, Identifiable {
    case tunkiMale = "tunki_male"
    case tunkiFemale = "tunki_female"
    case spectacledBear = "spectacled_bear"
    case capybara = "capybara"
    
    var id: String { rawValue }
    
    var displayName: String {
        switch self {
        case .tunkiMale: return "Tunki"
        case .tunkiFemale: return "Tunki Hen"
        case .spectacledBear: return "Spectacled Bear"
        case .capybara: return "Capybara"
        }
    }
    
    /// The next or previous character in the picker, wrapping around.
    func cycled(by step: Int) -> PlayableCharacter {
        let all = Self.allCases
        let i = all.firstIndex(of: self)!
        return all[(i + step % all.count + all.count) % all.count]
    }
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
    case llamaKick
    case trainHit
    
    var title: String {
        switch self {
        case .trafficHit: return "SQUASHED BY TRAFFIC!"
        case .drowned: return "FELL IN THE STREAM!"
        case .driftedOffScreen: return "SWEPT AWAY!"
        case .condorSnatch: return "SNATCHED BY AN ANDEAN CONDOR!"
        case .llamaKick: return "KICKED BY A LLAMA!"
        case .trainHit: return "HIT BY THE TRAIN!"
        }
    }
}

struct VehicleSpawn {
    let startX: Float
    let width: Int
    let isCombi: Bool
}

/// A llama ambling across an open grass row; touching it ends the run.
struct LlamaWalk {
    let direction: Float
    let speed: Float
    let startX: Float
}

struct LogSpawn {
    let startX: Float
    let length: Int
}

/// A railway row: every `period` seconds the signal flashes for `warning` seconds, then a train
/// crosses the whole lane at `speed`. `phase` is how far into its cycle the row starts.
struct TrainSchedule {
    let direction: Float
    let period: Float
    let phase: Float
    static let speed: Float = 22
    static let warning: Float = 1.4
    /// Locomotive and two carriages, in tiles.
    static let length: Float = 9
}

enum LaneType {
    case safeGrass(trees: Set<Int>, coins: Set<Int>, llama: LlamaWalk? = nil)
    case incaStone(boulders: Set<Int>, coins: Set<Int>)
    case dirtRoad(direction: Float, speed: Float, vehicles: [VehicleSpawn])
    case mountainRiver(direction: Float, speed: Float, logs: [LogSpawn])
    case railway(TrainSchedule)
}
