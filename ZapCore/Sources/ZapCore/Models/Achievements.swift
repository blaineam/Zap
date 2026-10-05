import Foundation

/// Persisted lifetime stats for the local player, used to drive Game Center
/// achievements + leaderboards. Pure value type — the app owns persistence
/// (UserDefaults). Tolerant Codable so new fields can be added without wiping
/// a player's saved stats.
///
/// Zap is "press-your-luck trivia": win the trivia race, then flip cards from a
/// shared 3×3 grid (1/2/3 points, 2 Zaps) — keep flipping to grow your round
/// pot or lock it in; a Zap busts the round. Several stats below are produced by
/// that card phase (`biggestRound`, `longestLuckyStreak`, `everZapped`, …) and
/// are fed in by the game engine via `recordPlay`.
public struct StatsSnapshot: Codable, Sendable, Equatable {
    public var matchesPlayed: Int = 0
    public var wins: Int = 0               // versus wins only (online / realtime / pass)
    public var totalCorrect: Int = 0
    public var categoriesPlayed: Set<String> = []
    public var raceWins: Int = 0           // versus rounds where you answered correct + faster
    public var soloHighScore: Int = 0      // best single solo game total
    public var biggestRound: Int = 0       // most points banked in one round (press-your-luck)
    public var longestLuckyStreak: Int = 0 // most cards flipped in a round without a Zap
    public var everZapped: Bool = false    // have you ever been Zapped
    public var clearedBoard: Bool = false  // flipped every safe card before a reshuffle
    public var comebackWin: Bool = false   // won a match after being Zapped in it
    public var untouchableWin: Bool = false// won a match without ever being Zapped

    public init() {}

    // Tolerant decode: every field defaults, so older/newer saves still load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func i(_ k: CodingKeys) -> Int { (try? c.decodeIfPresent(Int.self, forKey: k)) ?? 0 }
        func b(_ k: CodingKeys) -> Bool { (try? c.decodeIfPresent(Bool.self, forKey: k)) ?? false }
        matchesPlayed = i(.matchesPlayed)
        wins = i(.wins)
        totalCorrect = i(.totalCorrect)
        categoriesPlayed = (try? c.decodeIfPresent(Set<String>.self, forKey: .categoriesPlayed)) ?? []
        raceWins = i(.raceWins)
        soloHighScore = i(.soloHighScore)
        biggestRound = i(.biggestRound)
        longestLuckyStreak = i(.longestLuckyStreak)
        everZapped = b(.everZapped)
        clearedBoard = b(.clearedBoard)
        comebackWin = b(.comebackWin)
        untouchableWin = b(.untouchableWin)
    }
}

/// Per-match summary produced by the press-your-luck card phase, folded into the
/// lifetime stats by `AchievementEngine.recordPlay`. The trivia `Match` itself
/// only carries banked points (in `pointsAwarded`); these richer card details
/// live here so achievements can read them without bloating the bubble payload.
public struct MatchPlayResult: Sendable, Equatable {
    public var biggestRound: Int = 0
    public var longestLuckyStreak: Int = 0
    public var wasZapped: Bool = false
    public var clearedBoard: Bool = false
    public init(biggestRound: Int = 0, longestLuckyStreak: Int = 0, wasZapped: Bool = false, clearedBoard: Bool = false) {
        self.biggestRound = biggestRound
        self.longestLuckyStreak = longestLuckyStreak
        self.wasZapped = wasZapped
        self.clearedBoard = clearedBoard
    }

    /// Combine two summaries (max the tallies, OR the flags).
    public func merged(with other: MatchPlayResult) -> MatchPlayResult {
        MatchPlayResult(
            biggestRound: max(biggestRound, other.biggestRound),
            longestLuckyStreak: max(longestLuckyStreak, other.longestLuckyStreak),
            wasZapped: wasZapped || other.wasZapped,
            clearedBoard: clearedBoard || other.clearedBoard
        )
    }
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
        public static let firstWin    = "zap.ach.firstWin"
        public static let win10       = "zap.ach.win10"
        public static let win25       = "zap.ach.win25"
        public static let quickDraw   = "zap.ach.quickDraw"     // win the trivia race 25×
        public static let highRoller  = "zap.ach.highRoller"    // bank 9+ in one round
        public static let liveWire    = "zap.ach.liveWire"      // flip 5 cards, no Zap
        public static let cleanBoard  = "zap.ach.cleanBoard"    // clear every safe card
        public static let zapped      = "zap.ach.zapped"        // get Zapped
        public static let comeback    = "zap.ach.comeback"      // win after being Zapped
        public static let untouchable = "zap.ach.untouchable"   // win with zero Zaps
        public static let master      = "zap.ach.categoryMaster"
        public static let brainiac    = "zap.ach.brainiac"
    }

    /// Leaderboard IDs (must match App Store Connect). Kept here so ZapCore is the
    /// single source of truth; the app layer submits scores with these.
    public enum Leaderboard {
        public static let wins        = "zap.lb.wins"
        public static let soloHigh    = "zap.lb.soloHigh"
        public static let bigRound    = "zap.lb.bigRound"
        public static let luckyStreak = "zap.lb.luckyStreak"
    }

    /// Full catalogue — also a handy source for any in-app achievements list.
    public static let catalogue: [Achievement] = [
        .init(id: ID.firstWin,    title: "First Spark",     detail: "Win your first match.", isIncremental: false, target: 1),
        .init(id: ID.win10,       title: "Charged Up",      detail: "Win 10 matches.", isIncremental: true, target: 10),
        .init(id: ID.win25,       title: "Overloaded",      detail: "Win 25 matches.", isIncremental: true, target: 25),
        .init(id: ID.quickDraw,   title: "Quick Draw",      detail: "Win the trivia race 25 times.", isIncremental: true, target: 25),
        .init(id: ID.highRoller,  title: "High Roller",     detail: "Bank 9+ points in a single round.", isIncremental: false, target: 1),
        .init(id: ID.liveWire,    title: "Live Wire",       detail: "Flip 5 cards in one round without getting Zapped.", isIncremental: false, target: 1),
        .init(id: ID.cleanBoard,  title: "Clear the Board", detail: "Flip every safe card before the grid reshuffles.", isIncremental: false, target: 1),
        .init(id: ID.zapped,      title: "Zapped!",         detail: "Get Zapped. It happens to everyone.", isIncremental: false, target: 1),
        .init(id: ID.comeback,    title: "Comeback Kid",    detail: "Win a match after getting Zapped during it.", isIncremental: false, target: 1),
        .init(id: ID.untouchable, title: "Untouchable",     detail: "Win a match without ever getting Zapped.", isIncremental: false, target: 1),
        .init(id: ID.master,      title: "Category Master", detail: "Play all 27 categories.", isIncremental: true, target: totalCategories),
        .init(id: ID.brainiac,    title: "Brainiac",        detail: "Answer 500 questions correctly.", isIncremental: true, target: 500),
    ]

    /// The categories Category Master requires: every category in the bundled
    /// content snapshot that ships with the app (27). Derived from the snapshot
    /// so the achievement can't drift from the content; a test pins the count,
    /// so adding a category is a deliberate change — update the "Play all N
    /// categories." copy here, in AppStore/gamecenter.json and in App Store
    /// Connect at the same time. OTA-only categories don't move the target.
    public static let masterCategoryIDs: Set<String> = bundledCategoryIDs()

    /// Number of categories Category Master requires (`masterCategoryIDs.count`).
    public static var totalCategories: Int { masterCategoryIDs.count }

    /// Category ids of the base (English) packs in the bundled snapshot.
    /// Localized variants (`<id>.<lang>.json`) share their base pack's id.
    static func bundledCategoryIDs(in directory: URL? = Bundle.module.url(forResource: "bundled", withExtension: nil)) -> Set<String> {
        struct Header: Decodable { struct Category: Decodable { let id: String }; let category: Category }
        guard let directory,
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        else { return [] }
        var ids: Set<String> = []
        for url in files where url.pathExtension == "json" && !url.deletingPathExtension().lastPathComponent.contains(".") {
            if let data = try? Data(contentsOf: url),
               let header = try? JSONDecoder().decode(Header.self, from: data) {
                ids.insert(header.category.id)
            }
        }
        return ids
    }

    /// Category Master progress, 0...100: share of the required categories
    /// played. Legacy/unknown ids in the saved stats don't count.
    static func categoryMasterPercent(_ played: Set<String>) -> Double {
        let required = masterCategoryIDs
        guard !required.isEmpty else { return 0 }
        let done = played.intersection(required).count
        return Double(done) / Double(required.count) * 100
    }

    // MARK: - Evaluation

    /// Fold a finished match into `stats` (mutated in place) and return the
    /// achievement reports to send to Game Center. `isVersus` is true for
    /// online / realtime / pass-and-play (so only those count toward wins +
    /// race wins). `play` carries the press-your-luck card details for this
    /// match (defaults to empty — pass a real one once the card engine runs).
    @discardableResult
    public static func evaluate(localSlot: PlayerSlot, match: Match, isVersus: Bool,
                                play: MatchPlayResult = MatchPlayResult(),
                                stats: inout StatsSnapshot) -> [AchievementReport] {
        let mine = match.answersByPlayer[localSlot] ?? []
        let correct = mine.filter(\.correct).count
        let score = match.score(for: localSlot)
        let won = (match.outcome == .player1Won && localSlot == .one)
               || (match.outcome == .player2Won && localSlot == .two)

        stats.matchesPlayed += 1
        stats.totalCorrect += correct
        stats.categoriesPlayed.insert(match.categoryID)
        if isVersus {
            if won { stats.wins += 1 }
            stats.raceWins += raceWins(localSlot: localSlot, match: match)
        } else {
            stats.soloHighScore = max(stats.soloHighScore, score)
        }

        // Press-your-luck card details: read from the stored draws and merge
        // with any explicitly-passed result (e.g. a live realtime summary).
        let card = playResult(answers: mine).merged(with: play)
        stats.biggestRound = max(stats.biggestRound, card.biggestRound)
        stats.longestLuckyStreak = max(stats.longestLuckyStreak, card.longestLuckyStreak)
        if card.wasZapped { stats.everZapped = true }
        if card.clearedBoard { stats.clearedBoard = true }
        if isVersus && won {
            if card.wasZapped { stats.comebackWin = true } else { stats.untouchableWin = true }
        }

        return reports(for: stats)
    }

    /// Fold a player's answered rounds into a press-your-luck summary by
    /// replaying each stored draw (seed + flipped slots) deterministically.
    public static func playResult(answers: [AnsweredQuestion]) -> MatchPlayResult {
        var r = MatchPlayResult()
        for a in answers {
            guard let o = a.drawOutcome else { continue }
            r.biggestRound = max(r.biggestRound, o.pot)
            r.longestLuckyStreak = max(r.longestLuckyStreak, o.streak)
            if o.busted { r.wasZapped = true }
            if o.cleared { r.clearedBoard = true }
        }
        return r
    }

    /// Rounds the local player won the trivia race: answered correctly and either
    /// the opponent missed it or the local player was faster. Versus-only.
    static func raceWins(localSlot: PlayerSlot, match: Match) -> Int {
        let mine = match.answersByPlayer[localSlot] ?? []
        let theirs = match.answersByPlayer[localSlot.opponent] ?? []
        var n = 0
        for (i, a) in mine.enumerated() where a.correct {
            if i < theirs.count {
                let opp = theirs[i]
                if !opp.correct || a.secondsTaken < opp.secondsTaken { n += 1 }
            } else {
                n += 1
            }
        }
        return n
    }

    /// Map a stats snapshot to the current percent-complete of every achievement
    /// (only those with progress > 0 are returned). Reporting the same or a
    /// lower percent later is harmless — Game Center keeps the max.
    public static func reports(for s: StatsSnapshot) -> [AchievementReport] {
        func pct(_ v: Int, _ target: Int) -> Double { min(100, Double(v) / Double(target) * 100) }
        var out: [AchievementReport] = []
        func add(_ id: String, _ p: Double) { if p > 0 { out.append(.init(id: id, percentComplete: p)) } }
        add(ID.firstWin,    s.wins >= 1 ? 100 : 0)
        add(ID.win10,       pct(s.wins, 10))
        add(ID.win25,       pct(s.wins, 25))
        add(ID.quickDraw,   pct(s.raceWins, 25))
        add(ID.highRoller,  s.biggestRound >= 9 ? 100 : 0)
        add(ID.liveWire,    s.longestLuckyStreak >= 5 ? 100 : 0)
        add(ID.cleanBoard,  s.clearedBoard ? 100 : 0)
        add(ID.zapped,      s.everZapped ? 100 : 0)
        add(ID.comeback,    s.comebackWin ? 100 : 0)
        add(ID.untouchable, s.untouchableWin ? 100 : 0)
        add(ID.master,      categoryMasterPercent(s.categoriesPlayed))
        add(ID.brainiac,    pct(s.totalCorrect, 500))
        return out
    }
}
