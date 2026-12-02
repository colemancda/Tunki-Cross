import GameKit
import SwiftUI

/// The Game Center leaderboard and achievements set up in App Store Connect for this app.
/// Everything here is best effort: when the player is not signed in to Game Center, nothing is sent.
@MainActor
final class GameCenter: ObservableObject {
    static let shared = GameCenter()

    static let leaderboardID = "com.colemancda.tunkicross.highscore"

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

        var id: String { "com.colemancda.tunkicross." + rawValue }
    }

    /// Rows a single run has to reach for each distance achievement.
    static let rowMilestones: [(rows: Int, achievement: Achievement)] = [
        (10, .firstSteps), (50, .onTheRoad), (100, .andeanExplorer), (250, .summit)
    ]

    /// Coins collected over all runs for Inti Treasure.
    static let coinGoal = 100

    @Published private(set) var isAuthenticated = false

    /// Achievements already reported as complete, so each one is only sent once.
    private var completed: Set<String> = []
    private var started = false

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
        #if os(iOS)
        let dashboard = GKGameCenterViewController(state: .dashboard)
        dashboard.gameCenterDelegate = DashboardCloser.shared
        Self.present(dashboard)
        #else
        GKAccessPoint.shared.trigger(state: .dashboard) {}
        #endif
    }

    /// Opens the Game Center dashboard on the leaderboard.
    func showLeaderboard() {
        guard isAuthenticated else { return }
        #if os(iOS)
        let dashboard = GKGameCenterViewController(leaderboardID: Self.leaderboardID, playerScope: .global, timeScope: .allTime)
        dashboard.gameCenterDelegate = DashboardCloser.shared
        Self.present(dashboard)
        #else
        GKAccessPoint.shared.trigger(leaderboardID: Self.leaderboardID, playerScope: .global, timeScope: .allTime) {}
        #endif
    }

    /// Posts the rows crossed in a finished run to the leaderboard.
    func submit(score: Int) {
        guard isAuthenticated, score > 0 else { return }
        GKLeaderboard.submitScore(score, context: 0, player: GKLocalPlayer.local, leaderboardIDs: [Self.leaderboardID]) { error in
            if let error { print("Score not sent: \(error.localizedDescription)") }
        }
    }

    /// Unlocks every distance achievement up to `rows`.
    func reached(rows: Int) {
        for milestone in Self.rowMilestones where rows >= milestone.rows {
            unlock(milestone.achievement)
        }
    }

    /// Records progress toward Inti Treasure from the player's lifetime coin total.
    func collected(totalCoins: Int) {
        if totalCoins >= Self.coinGoal {
            unlock(.intiTreasure)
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
        #if os(iOS)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard var top = scenes.flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController else { return }
        while let presented = top.presentedViewController { top = presented }
        top.present(viewController, animated: true)
        #else
        NSApplication.shared.keyWindow?.contentViewController?.presentAsSheet(viewController)
        #endif
    }
}

#if os(iOS)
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
