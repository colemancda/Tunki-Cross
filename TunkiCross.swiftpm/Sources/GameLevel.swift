import Foundation

/// The worlds the player picks from on the title screen. Each sets which rows come up and how
/// often, the colors of the ground, water and sky, and what grows on the safe rows.
enum GameLevel: String, CaseIterable, Identifiable {
    case andes
    case amazon
    case coastalDesert = "coastal_desert"
    case titicaca
    case cusco

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .andes: return "The Andes"
        case .amazon: return "Amazon Rainforest"
        case .coastalDesert: return "Coastal Desert"
        case .titicaca: return "Lake Titicaca"
        case .cusco: return "Cusco"
        }
    }

    /// The next or previous level in the picker, wrapping around.
    func cycled(by step: Int) -> GameLevel {
        let all = Self.allCases
        let i = all.firstIndex(of: self)!
        return all[(i + step % all.count + all.count) % all.count]
    }

    /// What stands on the blocked tiles of a safe row.
    enum Scenery {
        case cloudForestTree, jungleTree, cactus, reeds, eucalyptus

        /// Trees in neighbouring tiles grow together into one wide tree; other scenery stays one per tile.
        var mergesNeighbours: Bool { self == .cloudForestTree || self == .jungleTree }
    }

    /// The vehicles on the level's roads and how often each comes up: in the Andes no combis and fewer
    /// mototaxis than cars, in the
    /// jungle no combis and three mototaxis for every other vehicle, and in Cusco only one vehicle in
    /// ten is a mototaxi.
    var vehicleShares: [(kind: VehicleKind, share: Int)] {
        let usual = VehicleKind.allCases.map { (kind: $0, share: $0.share) }
        switch self {
        case .amazon:
            let others = usual.filter { $0.kind != .combi && $0.kind != .mototaxi }
            return [(kind: .mototaxi, share: 3 * others.reduce(0) { $0 + $1.share })] + others
        case .cusco: return usual.map { $0.kind == .mototaxi ? (kind: .mototaxi, share: 7) : $0 }
        case .andes:
            return usual.filter { $0.kind != .combi }.map { $0.kind == .mototaxi ? (kind: .mototaxi, share: 15) : $0 }
        case .coastalDesert, .titicaca: return usual
        }
    }

    /// The soundtrack looping while the level is picked or played, a file in Resources/Sounds.
    var music: String? {
        switch self {
        case .andes: return "music_andes"
        case .coastalDesert: return "music_desert"
        case .cusco: return "music_cusco"
        case .amazon: return "music_amazon"
        case .titicaca: return "music_titicaca"
        }
    }

    /// The animals that cross the open rows.
    enum Walker {
        case llama, sheep, jaguar, wildBoar, parrot, seaLion, horse, vulture

        /// Walking speeds in tiles a second, before the run's difficulty adds to them. Sea lions
        /// lumber along slower than llamas; Paso horses step out faster.
        var speeds: ClosedRange<Float> {
            switch self {
            case .seaLion: return 0.7...1.1
            case .horse: return 1.6...2.3
            case .parrot: return 2.0...2.8
            case .sheep, .vulture: return 1.0...1.6
            case .llama, .jaguar, .wildBoar: return 1.3...2.0
            }
        }

        /// Tiles a second added to the speed by the end of the difficulty ramp.
        var speedUp: Float { self == .seaLion ? 0.6 : 1.2 }

        /// How much of the row the animal blocks, in tiles.
        var reach: Float {
            switch self {
            case .llama, .sheep: return 0.9
            case .vulture, .parrot: return 1.0
            case .jaguar: return 1.4
            case .wildBoar: return 1.1
            case .seaLion: return 1.2
            case .horse: return 1.7
            }
        }

        var lossReason: LossReason {
            switch self {
            case .llama: return .llamaKick
            case .sheep: return .sheepButt
            case .vulture: return .vultureMob
            case .parrot: return .parrotStrike
            case .jaguar: return .jaguarPounce
            case .wildBoar: return .boarCharge
            case .seaLion: return .seaLionBump
            case .horse: return .horseKick
            }
        }
    }

    /// The animals that cross the open rows, one picked at random for each: jaguars, wild boars and
    /// low-flying parrots in the Amazon, sea lions and Paso horses on the desert coast, llamas and
    /// sheep in the Andes and Cusco, and llamas and black vultures by Lake Titicaca.
    var walkers: [Walker] {
        switch self {
        case .amazon: return [.jaguar, .wildBoar, .parrot]
        case .coastalDesert: return [.seaLion, .horse]
        case .andes, .cusco: return [.llama, .sheep]
        case .titicaca: return [.llama, .vulture]
        }
    }

    /// Whether station wagons may come in taxi yellow; in the jungle they are all white.
    var taxiWagons: Bool { self != .amazon }

    var scenery: Scenery {
        switch self {
        case .andes: return .cloudForestTree
        case .amazon: return .jungleTree
        case .coastalDesert: return .cactus
        case .titicaca: return .reeds
        case .cusco: return .eucalyptus
        }
    }

    /// How a stretch of rows is mixed. Shares are in percent.
    struct RowMix {
        /// Safe rows; early in a run up to 18 more, which hazards take over as it goes on.
        let safe: Int
        /// Of the safe rows, the part that are Inca stone instead of grass.
        let stone: Int
        /// Of the grass rows (past the opening), the part that are open pasture with a llama.
        let pasture: Int
        /// Of each grass row's tiles, the part with scenery on it.
        let scenery: Int
        /// How common railways are, relative to the Andes (0 for none).
        let rail: Float
        /// Of the rows left over, the part that are road; the rest are river.
        let road: Float
    }

    /// The level's stretches of 35 rows each, in order, repeating.
    var stretches: [RowMix] {
        switch self {
        case .andes:
            return [
                RowMix(safe: 45, stone: 0, pasture: 22, scenery: 24, rail: 1, road: 0.6),   // cloud forest
                RowMix(safe: 22, stone: 0, pasture: 22, scenery: 24, rail: 1, road: 0.55),  // highway and river
                RowMix(safe: 35, stone: 100, pasture: 0, scenery: 24, rail: 1, road: 0.62), // Inca ruins
            ]
        case .amazon:
            // Rivers everywhere, thick jungle between them with jaguars prowling the clearings, and
            // only the odd dirt track.
            return [
                RowMix(safe: 34, stone: 0, pasture: 14, scenery: 34, rail: 0, road: 0.25),
                RowMix(safe: 26, stone: 0, pasture: 12, scenery: 30, rail: 0, road: 0.2),
            ]
        case .coastalDesert:
            // Sand and cactus with sea lions lumbering across the beaches, the busy Panamericana, and only a
            // rare irrigation canal.
            return [
                RowMix(safe: 36, stone: 15, pasture: 14, scenery: 16, rail: 0.8, road: 0.95),
                RowMix(safe: 28, stone: 10, pasture: 12, scenery: 14, rail: 1, road: 0.96),
            ]
        case .titicaca:
            // Stretches of lake to cross on floating reeds, between grassy shores with llamas and lakeside roads.
            return [
                RowMix(safe: 32, stone: 10, pasture: 30, scenery: 18, rail: 0.6, road: 0.55),
                RowMix(safe: 26, stone: 0, pasture: 25, scenery: 18, rail: 0.6, road: 0.5),
            ]
        case .cusco:
            // Stone-walled streets full of traffic, small plazas, and the train to Machu Picchu.
            return [
                RowMix(safe: 34, stone: 60, pasture: 10, scenery: 18, rail: 1.4, road: 0.85),
                RowMix(safe: 30, stone: 70, pasture: 0, scenery: 16, rail: 1.6, road: 0.9),
            ]
        }
    }

    /// Colors as 0xRRGGBB.
    struct Palette {
        /// Grass (or sand) rows, alternating.
        let ground: (UInt32, UInt32)
        /// Stone rows, alternating.
        let stone: (UInt32, UInt32)
        let road: UInt32
        let water: UInt32
        let railway: UInt32
        /// Sky and fog.
        let sky: UInt32
    }

    var palette: Palette {
        switch self {
        case .andes:
            return Palette(ground: (0x7CB342, 0x689F38), stone: (0x9E9E9E, 0x8D8D8D), road: 0x8D6E63,
                           water: 0x29B6F6, railway: 0x6D6259, sky: 0x9ED6F0)
        case .amazon:
            return Palette(ground: (0x43A047, 0x388E3C), stone: (0x8D8A6E, 0x7E7B60), road: 0xB5653A,
                           water: 0x29B6F6, railway: 0x6D6259, sky: 0xB7DCCB)
        case .coastalDesert:
            return Palette(ground: (0xE9D29C, 0xDFC68B), stone: (0xCDB892, 0xC2AC85), road: 0x5E5E62,
                           water: 0x2FA7B8, railway: 0x8A7A66, sky: 0xCFE8F3)
        case .titicaca:
            return Palette(ground: (0xB3B86A, 0xA4AA5C), stone: (0xA09A90, 0x938D84), road: 0x8D6E63,
                           water: 0x1F5FAF, railway: 0x6D6259, sky: 0x7FC3F0)
        case .cusco:
            return Palette(ground: (0x7CB342, 0x689F38), stone: (0xB0A595, 0xA39886), road: 0x7B6F66,
                           water: 0x4FC3F7, railway: 0x6D6259, sky: 0xA8D8F0)
        }
    }
}
