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
    case humboldtPenguin = "humboldt_penguin"
    case anuje = "anuje"
    case cuy = "cuy"
    
    var id: String { rawValue }
    
    var displayName: String {
        switch self {
        case .tunkiMale: return "Tunki"
        case .tunkiFemale: return "Tunki Hen"
        case .spectacledBear: return "Spectacled Bear"
        case .capybara: return "Capybara"
        case .humboldtPenguin: return "Humboldt Penguin"
        case .anuje: return "Añuje"
        case .cuy: return "Guinea Pig"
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
    case jaguarPounce
    case seaLionBump
    case horseKick
    case boarCharge
    case sheepButt
    case vultureMob
    case parrotStrike
    case trainHit
    
    var title: String {
        switch self {
        case .trafficHit: return "SQUASHED BY TRAFFIC!"
        case .drowned: return "FELL IN THE STREAM!"
        case .driftedOffScreen: return "SWEPT AWAY!"
        case .condorSnatch: return "SNATCHED BY AN ANDEAN CONDOR!"
        case .llamaKick: return "KICKED BY A LLAMA!"
        case .jaguarPounce: return "POUNCED ON BY A JAGUAR!"
        case .seaLionBump: return "BOWLED OVER BY A SEA LION!"
        case .horseKick: return "TRAMPLED BY A PASO HORSE!"
        case .boarCharge: return "CHARGED BY A WILD BOAR!"
        case .sheepButt: return "BUTTED BY A SHEEP!"
        case .vultureMob: return "MOBBED BY A VULTURE!"
        case .parrotStrike: return "KNOCKED DOWN BY A PARROT!"
        case .trainHit: return "HIT BY THE TRAIN!"
        }
    }
}

/// The vehicles that drive the roads, in every level.
enum VehicleKind: CaseIterable {
    case mototaxi, combi, pickup, stationWagon

    /// Tiles of road the vehicle takes up, its slot in the traffic.
    var slot: Int { self == .mototaxi ? 2 : 3 }

    /// Bumper-to-bumper length in tiles, as the model is fitted.
    var length: Float {
        switch self {
        case .mototaxi: return 1.8
        case .combi: return 2.7
        case .pickup: return 2.6
        case .stationWagon: return 2.5
        }
    }

    /// How often each kind comes up, in percent.
    var share: Int {
        switch self {
        case .mototaxi: return 35
        case .combi: return 25
        case .pickup: return 20
        case .stationWagon: return 20
        }
    }

    /// One of the kinds in `shares`, each as often as its share of the total.
    static func random(from shares: [(kind: VehicleKind, share: Int)] = allCases.map { ($0, $0.share) }) -> VehicleKind {
        var roll = Int.random(in: 0..<shares.reduce(0) { $0 + $1.share })
        for (kind, share) in shares {
            if roll < share { return kind }
            roll -= share
        }
        return shares[0].kind
    }
}

struct VehicleSpawn {
    let startX: Float
    let kind: VehicleKind
}

/// A llama or another of the level's animals (see GameLevel.walkers) ambling across an open row;
/// touching it ends the run.
struct LlamaWalk {
    let walker: GameLevel.Walker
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
