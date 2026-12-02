#if canImport(GameKit)
import Observation
import GameKit
import SwiftUI

/// The Game Center leaderboard and achievements set up in App Store Connect for this app.
/// Everything here is best effort: when the player is not signed in to Game Center, nothing is sent.
@Observable
@MainActor
final class GameCenter {
    static let shared = GameCenter()

    static let leaderboardID = "com.colemancda.tunkicross.highscore"
    /// Every Inti coin the player has collected, over all runs.
    static let coinsLeaderboardID = "com.colemancda.tunkicross.coins"

    enum Achievement: String, CaseIterable {
        case firstSteps = "first_steps"
        case onTheRoad = "on_the_road"
        case andeanExplorer = "andean_explorer"
        case summit = "summit"
        case allAboard = "all_aboard"
        case logRider = "log_rider"
        case intiTreasure = "inti_treasure"
        case llamaDrama = "llama_drama"
        case condorSnack = "condor_snack"
        case highlandHopper = "highland_hopper"
        case jungleTrek = "jungle_trek"
        case desertCrossing = "desert_crossing"
        case reedIslander = "reed_islander"
        case navelOfTheWorld = "navel_of_the_world"
        case worldTraveler = "world_traveler"
        case fullMenagerie = "full_menagerie"
        case incaGold = "inca_gold"
        case wrongSideOfTheTracks = "wrong_side_of_the_tracks"
        case jaguarBait = "jaguar_bait"

        var id: String { "com.colemancda.tunkicross." + rawValue }
    }

    /// Rows a single run has to reach for each distance achievement.
    static let rowMilestones: [(rows: Int, achievement: Achievement)] = [
        (10, .firstSteps), (50, .onTheRoad), (100, .andeanExplorer), (250, .summit)
    ]

    /// Rows one run has to reach in a level for that level's achievement.
    static let levelRowGoal = 50

    /// The achievement for crossing `levelRowGoal` rows in each level.
    static func achievement(for level: GameLevel) -> Achievement {
        switch level {
        case .andes: return .highlandHopper
        case .amazon: return .jungleTrek
        case .coastalDesert: return .desertCrossing
        case .titicaca: return .reedIslander
        case .cusco: return .navelOfTheWorld
        }
    }

    /// Lifetime coin totals for the coin achievements.
    static let coinGoals: [(coins: Int, achievement: Achievement)] = [(100, .intiTreasure), (500, .incaGold)]

    /// Where the levels and characters the player has started a run with are remembered, for World
    /// Traveler and Full Menagerie. Kept on the device even when not signed in, so progress counts later.
    private static let levelsPlayedKey = "tunki_levels_played"
    private static let charactersPlayedKey = "tunki_characters_played"

    private(set) var isAuthenticated = false

    /// Achievements already reported as complete, so each one is only sent once.
    @ObservationIgnored private var completed: Set<String> = []
    @ObservationIgnored private var started = false

    private init() {}

    /// Signs the player in to Game Center, showing Apple's sign-in screen if needed. `retry` asks
    /// again after the player turned the sign-in down.
    func authenticate(retry: Bool = false) {
        guard !started || (retry && !isAuthenticated) else { return }
        started = true
        GKLocalPlayer.local.authenticateHandler = { [weak self] viewController, error in
            Task { @MainActor in
                guard let self else { return }
                if let viewController {
                    Self.present(viewController)
                    return
                }
                self.isAuthenticated = GKLocalPlayer.local.isAuthenticated
                if self.isAuthenticated {
                    await self.loadCompleted()
                    self.reportCollections()
                    // Coins collected before signing in count too.
                    self.submit(coins: UserDefaults.standard.integer(forKey: "tunki_coins"))
                } else if let error {
                    print("Game Center unavailable: \(error.localizedDescription)")
                }
            }
        }
    }

    /// Opens the Game Center dashboard (achievements, leaderboard, friends), or asks the player to
    /// sign in if they have not.
    func showDashboard() {
        guard isAuthenticated else {
            authenticate(retry: true)
            return
        }
        #if os(iOS) || os(tvOS)
        let dashboard = GKGameCenterViewController(state: .dashboard)
        dashboard.gameCenterDelegate = DashboardCloser.shared
        Self.present(dashboard)
        #else
        GKAccessPoint.shared.trigger(state: .dashboard) {}
        #endif
    }

    /// Opens the Game Center dashboard on the list of leaderboards (high score and coins).
    func showLeaderboard() {
        guard isAuthenticated else { return }
        #if os(iOS) || os(tvOS)
        let dashboard = GKGameCenterViewController(state: .leaderboards)
        dashboard.gameCenterDelegate = DashboardCloser.shared
        Self.present(dashboard)
        #else
        GKAccessPoint.shared.trigger(state: .leaderboards) {}
        #endif
    }

    /// Posts the rows crossed in a finished run to the leaderboard.
    func submit(score: Int) {
        guard isAuthenticated, score > 0 else { return }
        GKLeaderboard.submitScore(score, context: 0, player: GKLocalPlayer.local, leaderboardIDs: [Self.leaderboardID]) { error in
            if let error { print("Score not sent: \(error.localizedDescription)") }
        }
    }

    /// Posts the player's lifetime coin total to the coins leaderboard.
    func submit(coins: Int) {
        guard isAuthenticated, coins > 0 else { return }
        GKLeaderboard.submitScore(coins, context: 0, player: GKLocalPlayer.local, leaderboardIDs: [Self.coinsLeaderboardID]) { error in
            if let error { print("Coins not sent: \(error.localizedDescription)") }
        }
    }

    /// Unlocks every distance achievement up to `rows`, and the level's own one at `levelRowGoal`.
    func reached(rows: Int, in level: GameLevel) {
        for milestone in Self.rowMilestones where rows >= milestone.rows {
            unlock(milestone.achievement)
        }
        if rows >= Self.levelRowGoal {
            unlock(Self.achievement(for: level))
        }
    }

    /// Unlocks the coin achievements the player's lifetime coin total has reached.
    func collected(totalCoins: Int) {
        for goal in Self.coinGoals where totalCoins >= goal.coins {
            unlock(goal.achievement)
        }
    }

    /// Remembers that a run started in `level` as `character`, and reports how far World Traveler
    /// and Full Menagerie have got.
    func started(level: GameLevel, character: PlayableCharacter) {
        let levelsAdded = Self.remember(level.rawValue, under: Self.levelsPlayedKey)
        let charactersAdded = Self.remember(character.rawValue, under: Self.charactersPlayedKey)
        if levelsAdded || charactersAdded {
            reportCollections()
        }
    }

    /// Adds `value` to the set stored under `key`; true if it was new.
    private static func remember(_ value: String, under key: String) -> Bool {
        var stored = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        guard stored.insert(value).inserted else { return false }
        UserDefaults.standard.set(stored.sorted(), forKey: key)
        return true
    }

    /// Sends World Traveler and Full Menagerie progress from what is stored on the device.
    private func reportCollections() {
        let levels = Set(UserDefaults.standard.stringArray(forKey: Self.levelsPlayedKey) ?? [])
        let characters = Set(UserDefaults.standard.stringArray(forKey: Self.charactersPlayedKey) ?? [])
        report(.worldTraveler, done: GameLevel.allCases.filter { levels.contains($0.rawValue) }.count,
               of: GameLevel.allCases.count)
        report(.fullMenagerie, done: PlayableCharacter.allCases.filter { characters.contains($0.rawValue) }.count,
               of: PlayableCharacter.allCases.count)
    }

    /// Reports `done` out of `total` steps toward `achievement`, unlocking it once all are done.
    private func report(_ achievement: Achievement, done: Int, of total: Int) {
        guard done < total else {
            unlock(achievement)
            return
        }
        guard isAuthenticated, done > 0, !completed.contains(achievement.id) else { return }
        let progress = GKAchievement(identifier: achievement.id)
        progress.percentComplete = Double(done) / Double(total) * 100
        progress.showsCompletionBanner = false
        GKAchievement.report([progress]) { error in
            if let error { print("Achievement \(achievement.rawValue) progress not sent: \(error.localizedDescription)") }
        }
    }

    func unlock(_ achievement: Achievement) {
        guard isAuthenticated, !completed.contains(achievement.id) else { return }
        completed.insert(achievement.id)
        SoundPlayer.shared.play(.achievement)
        let report = GKAchievement(identifier: achievement.id)
        report.percentComplete = 100
        report.showsCompletionBanner = true
        GKAchievement.report([report]) { [weak self] error in
            guard let error else { return }
            print("Achievement \(achievement.rawValue) not sent: \(error.localizedDescription)")
            Task { @MainActor in self?.completed.remove(achievement.id) }
        }
    }

    private func loadCompleted() async {
        guard let earned = try? await GKAchievement.loadAchievements() else { return }
        completed.formUnion(earned.filter(\.isCompleted).map(\.identifier))
    }

    private static func present(_ viewController: PlatformViewController) {
        #if os(iOS) || os(tvOS)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard var top = scenes.flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController else { return }
        while let presented = top.presentedViewController { top = presented }
        top.present(viewController, animated: true)
        #else
        NSApplication.shared.keyWindow?.contentViewController?.presentAsSheet(viewController)
        #endif
    }
}

#if os(iOS) || os(tvOS)
typealias PlatformViewController = UIViewController

/// Dismisses the Game Center dashboard when the player closes it.
private final class DashboardCloser: NSObject, GKGameCenterControllerDelegate {
    static let shared = DashboardCloser()

    func gameCenterViewControllerDidFinish(_ gameCenterViewController: GKGameCenterViewController) {
        gameCenterViewController.dismiss(animated: true)
    }
}
#else
typealias PlatformViewController = NSViewController
#endif
#endif
