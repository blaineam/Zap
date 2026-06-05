import Foundation

/// Persisted lifetime stats for the local player, used to drive Game Center
/// achievements. Pure value type — the app owns persistence (UserDefaults).
public struct StatsSnapshot: Codable, Sendable, Equatable {
    public var matchesPlayed: Int = 0
    public var wins: Int = 0               // versus wins only (online / realtime / pass)
    public var bestStreak: Int = 0         // longest consecutive-correct run, any match
    public var totalCorrect: Int = 0
    public var fastAnswers: Int = 0        // correct answers under 3s
    public var perfectGames: Int = 0       // all answers correct in a match
    public var bestMatchScore: Int = 0
    public var categoriesPlayed: Set<String> = []

    public init() {}
}

/// One achievement's metadata. Mirror these IDs in App Store Connect.
public struct Achievement: Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let detail: String
    public let isIncremental: Bool
    public let target: Int   // 1 for one-shot achievements

    public init(id: String, title: String, detail: String, isIncremental: Bool, target: Int) {
        self.id = id; self.title = title; self.detail = detail
        self.isIncremental = isIncremental; self.target = target
    }
}

/// A single report to send to Game Center: an achievement id + 0...100 percent.
public struct AchievementReport: Sendable, Equatable, Identifiable {
    public let id: String
    public let percentComplete: Double
    public init(id: String, percentComplete: Double) {
        self.id = id; self.percentComplete = percentComplete
    }
}

public enum AchievementEngine {

    // MARK: - IDs (must match App Store Connect)
    public enum ID {
        public static let firstWin   = "zap.ach.firstWin"
        public static let win10      = "zap.ach.win10"
        public static let win25      = "zap.ach.win25"
        public static let perfect    = "zap.ach.perfectGame"
        public static let streak5    = "zap.ach.streak5"
        public static let streak10   = "zap.ach.streak10"
        public static let speedster  = "zap.ach.speedster"
        public static let highScorer = "zap.ach.highScorer"
        public static let explorer   = "zap.ach.explorer"
        public static let master     = "zap.ach.categoryMaster"
        public static let dedicated  = "zap.ach.dedicated"
        public static let brainiac   = "zap.ach.brainiac"
    }

    /// Full catalogue — also the source for the ASC setup list.
    public static let catalogue: [Achievement] = [
        .init(id: ID.firstWin,   title: "First Spark",       detail: "Win your first match.", isIncremental: false, target: 1),
        .init(id: ID.win10,      title: "Charged Up",        detail: "Win 10 matches.", isIncremental: true, target: 10),
        .init(id: ID.win25,      title: "Overloaded",        detail: "Win 25 matches.", isIncremental: true, target: 25),
        .init(id: ID.perfect,    title: "Flawless",          detail: "Answer every question correctly in a match.", isIncremental: false, target: 1),
        .init(id: ID.streak5,    title: "On a Roll",         detail: "Get 5 correct answers in a row.", isIncremental: false, target: 1),
        .init(id: ID.streak10,   title: "Unstoppable",       detail: "Get 10 correct answers in a row.", isIncremental: false, target: 1),
        .init(id: ID.speedster,  title: "Quick Draw",        detail: "Answer 25 questions correctly in under 3 seconds.", isIncremental: true, target: 25),
        .init(id: ID.highScorer, title: "High Voltage",      detail: "Score 1,200+ in a single match.", isIncremental: false, target: 1),
        .init(id: ID.explorer,   title: "Explorer",          detail: "Play 10 different categories.", isIncremental: true, target: 10),
        .init(id: ID.master,     title: "Category Master",   detail: "Play all 19 categories.", isIncremental: false, target: 1),
        .init(id: ID.dedicated,  title: "Dedicated",         detail: "Play 50 matches.", isIncremental: true, target: 50),
        .init(id: ID.brainiac,   title: "Brainiac",          detail: "Answer 500 questions correctly.", isIncremental: true, target: 500),
    ]

    // MARK: - Evaluation

    /// Fold a finished match into `stats` (mutated in place) and return the
    /// achievement reports to send to Game Center. `isVersus` is true for
    /// online / realtime / pass-and-play (so only those count toward wins).
    public static func evaluate(localSlot: PlayerSlot, match: Match, isVersus: Bool, stats: inout StatsSnapshot) -> [AchievementReport] {
        let answers = match.answersByPlayer[localSlot] ?? []
        let correct = answers.filter(\.correct).count
        let fast = answers.filter { $0.correct && $0.secondsTaken < 3 }.count
        let streak = longestStreak(answers)
        let score = match.score(for: localSlot)
        let won = (match.outcome == .player1Won && localSlot == .one)
               || (match.outcome == .player2Won && localSlot == .two)
        let perfect = !answers.isEmpty && correct == answers.count && answers.count >= match.totalRounds

        stats.matchesPlayed += 1
        stats.totalCorrect += correct
        stats.fastAnswers += fast
        stats.bestStreak = max(stats.bestStreak, streak)
        stats.bestMatchScore = max(stats.bestMatchScore, score)
        stats.categoriesPlayed.insert(match.categoryID)
        if perfect { stats.perfectGames += 1 }
        if isVersus && won { stats.wins += 1 }

        return reports(for: stats)
    }

    /// Map a stats snapshot to the current percent-complete of every achievement
    /// (only those with progress > 0 are returned). Reporting the same or a
    /// lower percent later is harmless — Game Center keeps the max.
    public static func reports(for s: StatsSnapshot) -> [AchievementReport] {
        func pct(_ v: Int, _ target: Int) -> Double { min(100, Double(v) / Double(target) * 100) }
        var out: [AchievementReport] = []
        func add(_ id: String, _ p: Double) { if p > 0 { out.append(.init(id: id, percentComplete: p)) } }
        add(ID.firstWin,   s.wins >= 1 ? 100 : 0)
        add(ID.win10,      pct(s.wins, 10))
        add(ID.win25,      pct(s.wins, 25))
        add(ID.perfect,    s.perfectGames >= 1 ? 100 : 0)
        add(ID.streak5,    s.bestStreak >= 5 ? 100 : 0)
        add(ID.streak10,   s.bestStreak >= 10 ? 100 : 0)
        add(ID.speedster,  pct(s.fastAnswers, 25))
        add(ID.highScorer, s.bestMatchScore >= 1200 ? 100 : 0)
        add(ID.explorer,   pct(s.categoriesPlayed.count, 10))
        add(ID.master,     s.categoriesPlayed.count >= 19 ? 100 : 0)
        add(ID.dedicated,  pct(s.matchesPlayed, 50))
        add(ID.brainiac,   pct(s.totalCorrect, 500))
        return out
    }

    static func longestStreak(_ answers: [AnsweredQuestion]) -> Int {
        var best = 0, cur = 0
        for a in answers {
            if a.correct { cur += 1; best = max(best, cur) } else { cur = 0 }
        }
        return best
    }
}
