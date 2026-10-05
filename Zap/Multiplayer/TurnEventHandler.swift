import Foundation
import GameKit
import ZapCore

/// The slice of a turn-based match the event handler needs. `GKTurnBasedMatch`
/// conforms below; tests pass a fake so the handler logic runs without Game
/// Center.
@MainActor
protocol TurnBasedMatchHandle: AnyObject {
    /// Game Center's match id — identical on both devices.
    var turnMatchID: String { get }
    /// The serialized `Match` Game Center holds for this match.
    var turnMatchData: Data? { get }
    /// Latest activity on the match (the newest participant turn date). Used
    /// to tell matches that finished before the processed-match ledger existed.
    var lastActivityDate: Date? { get }
    /// Resign the local player from the match (the player quit it from the
    /// Game Center UI).
    func quitMatch(localPlayerID: String) async throws
}

extension GKTurnBasedMatch: TurnBasedMatchHandle {
    var turnMatchID: String { matchID }
    var turnMatchData: Data? { matchData }
    var lastActivityDate: Date? { participants.compactMap(\.lastTurnDate).max() }

    func quitMatch(localPlayerID: String) async throws {
        guard status != .ended else { return }
        if currentParticipant?.player?.gamePlayerID == localPlayerID {
            let others = participants.filter { $0.player?.gamePlayerID != localPlayerID && $0.matchOutcome == .none }
            try await participantQuitInTurn(with: .quit, nextParticipants: others,
                                            turnTimeout: GKTurnTimeoutDefault, match: matchData ?? Data())
        } else {
            try await participantQuitOutOfTurn(with: .quit)
        }
    }
}

/// Turn-based Game Center events, as delivered by the local-player listener.
enum TurnEvent {
    /// A turn was taken (or the player tapped the match's notification:
    /// `didBecomeActive`).
    case turnReceived(any TurnBasedMatchHandle, didBecomeActive: Bool)
    case matchEnded(any TurnBasedMatchHandle)
    /// The local player quit / removed the match from the Game Center UI.
    case matchRemoved(any TurnBasedMatchHandle)
}

/// Persistent set of turn-based matches whose result has already been folded
/// into this device's stats + achievements. Keyed by local player + Game Center
/// match id so the device that finished a match and the listener path (and any
/// replay of the same event after a relaunch) can never count it twice.
@MainActor
final class ProcessedMatchLedger {
    private let defaults: UserDefaults
    private let key = "zap.turnBased.recordedMatches.v1"
    private let createdKey = "zap.turnBased.recordedMatches.createdAt.v1"
    /// Bound the stored list; the oldest entries fall off first.
    static let capacity = 500

    private var entries: [String]

    /// When this ledger first existed on this device. Before it, only the
    /// finishing device recorded results, so a match whose last activity
    /// predates it has (or never will have) been counted already.
    let createdAt: Date

    init(defaults: UserDefaults = .standard, now: Date = Date()) {
        self.defaults = defaults
        entries = defaults.stringArray(forKey: key) ?? []
        if let stamp = defaults.object(forKey: createdKey) as? Date {
            createdAt = stamp
        } else {
            createdAt = now
            defaults.set(now, forKey: createdKey)
        }
    }

    private static func entry(player: String, match: String) -> String { "\(player)|\(match)" }

    func contains(player: String, match: String) -> Bool {
        entries.contains(Self.entry(player: player, match: match))
    }

    /// Mark processed. Returns false when it already was (caller must not record).
    @discardableResult
    func insert(player: String, match: String) -> Bool {
        let e = Self.entry(player: player, match: match)
        guard !entries.contains(e) else { return false }
        entries.append(e)
        if entries.count > Self.capacity { entries.removeFirst(entries.count - Self.capacity) }
        defaults.set(entries, forKey: key)
        return true
    }
}

/// Handles turn-based Game Center events on this device: keeps an open match
/// screen up to date, records a finished match's result exactly once, and
/// cleans up when the player removes a match. Pure logic over
/// `TurnBasedMatchHandle` — no Game Center calls of its own beyond `quitMatch`.
@MainActor
final class TurnEventHandler: ObservableObject {

    /// The player tapped a turn notification — the lobby opens this match
    /// through its normal resolve → `OnlineGameViewModel` path.
    @Published var openMatchRequest: (any TurnBasedMatchHandle)?
    /// Fresh state for a match (opponent took their turn / match ended). The
    /// lobby forwards it to the open `OnlineGameViewModel` if ids match.
    @Published private(set) var latestUpdate: (handle: any TurnBasedMatchHandle, match: Match)?
    /// The id of a match the player removed — the lobby closes it if open.
    @Published private(set) var removedMatchID: String?

    private let ledger: ProcessedMatchLedger
    private let localPlayerID: () -> String?
    private let recordResult: (_ localSlot: PlayerSlot, _ match: Match) -> Void

    /// - Parameters:
    ///   - localPlayerID: the signed-in Game Center player (nil when signed out).
    ///   - recordResult: folds a completed match into stats/achievements and
    ///     leaderboards. Called at most once per match per player.
    init(ledger: ProcessedMatchLedger,
         localPlayerID: @escaping () -> String?,
         recordResult: @escaping (_ localSlot: PlayerSlot, _ match: Match) -> Void) {
        self.ledger = ledger
        self.localPlayerID = localPlayerID
        self.recordResult = recordResult
    }

    func handle(_ event: TurnEvent) async {
        switch event {
        case .turnReceived(let handle, let didBecomeActive):
            if let match = decode(handle) {
                latestUpdate = (handle, match)
                // A turn event can carry the final state; count it if so.
                recordCompletionIfNeeded(handle: handle, match: match)
            }
            if didBecomeActive { openMatchRequest = handle }
        case .matchEnded(let handle):
            guard let match = decode(handle) else { return }
            latestUpdate = (handle, match)
            recordCompletionIfNeeded(handle: handle, match: match)
        case .matchRemoved(let handle):
            let id = handle.turnMatchID
            if let local = localPlayerID() { try? await handle.quitMatch(localPlayerID: local) }
            if openMatchRequest?.turnMatchID == id { openMatchRequest = nil }
            if latestUpdate?.handle.turnMatchID == id { latestUpdate = nil }
            removedMatchID = id
        }
    }

    /// Record a completed match's result for the local player — exactly once.
    /// Shared by the finishing device (`OnlineGameViewModel`), the listener's
    /// match-ended / turn events, and opening a completed match.
    /// Returns true when this call recorded it.
    @discardableResult
    func recordCompletionIfNeeded(handle: any TurnBasedMatchHandle, match: Match) -> Bool {
        guard match.isComplete,
              let local = localPlayerID(),
              let slot = match.localPlayerSlot(matching: local),
              !ledger.contains(player: local, match: handle.turnMatchID) else { return false }
        ledger.insert(player: local, match: handle.turnMatchID)
        // Finished before this device kept a ledger: the finishing device
        // already counted it back then — mark it, don't count it again.
        if let last = handle.lastActivityDate, last < ledger.createdAt { return false }
        recordResult(slot, match)
        return true
    }

    private func decode(_ handle: any TurnBasedMatchHandle) -> Match? {
        guard let data = handle.turnMatchData, !data.isEmpty else { return nil }
        return try? JSONDecoder().decode(Match.self, from: data)
    }
}
