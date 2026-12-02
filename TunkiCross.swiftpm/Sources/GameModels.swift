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
    
    var title: String {
        switch self {
        case .trafficHit: return "SQUASHED BY TRAFFIC!"
        case .drowned: return "FELL IN THE STREAM!"
        case .driftedOffScreen: return "SWEPT AWAY!"
        case .condorSnatch: return "SNATCHED BY AN ANDEAN CONDOR!"
        case .llamaKick: return "KICKED BY A LLAMA!"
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

enum LaneType {
    case safeGrass(trees: Set<Int>, coins: Set<Int>, llama: LlamaWalk? = nil)
    case incaStone(boulders: Set<Int>, coins: Set<Int>)
    case dirtRoad(direction: Float, speed: Float, vehicles: [VehicleSpawn])
    case mountainRiver(direction: Float, speed: Float, logs: [LogSpawn])
}
