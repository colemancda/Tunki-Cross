#if os(Linux)
import Observation

/// Game Center on Linux, where there is none: the game's calls do nothing, the player is never signed in, and so
/// the HUD hides the leaderboard. The API is the Apple one's, in GameCenter.swift.
@Observable
@MainActor
final class GameCenter {
    static let shared = GameCenter()

    enum Achievement: String, CaseIterable {
        case firstSteps, onTheRoad, andeanExplorer, summit, allAboard, logRider, intiTreasure, llamaDrama
        case condorSnack, highlandHopper, jungleTrek, desertCrossing, reedIslander, navelOfTheWorld
        case worldTraveler, fullMenagerie, incaGold, wrongSideOfTheTracks, jaguarBait
    }

    private(set) var isAuthenticated = false

    private init() {}

    func authenticate(retry: Bool = false) {}

    func showDashboard() {}

    func showLeaderboard() {}

    func submit(score: Int) {}

    func submit(coins: Int) {}

    func reached(rows: Int, in level: GameLevel) {}

    func collected(totalCoins: Int) {}

    func started(level: GameLevel, character: PlayableCharacter) {}

    func unlock(_ achievement: Achievement) {}
}
#endif
