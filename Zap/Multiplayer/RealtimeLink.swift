import Foundation
import Observation
import TetherKit
import ZapCore

/// What the real-time duel needs from "the other player's connection". Game
/// Center's `GKMatch` is wired straight into `RealtimeGameViewModel`; this
/// protocol is the second way in: a Tether relay lobby, which lets a friend on
/// ANY device (Android, desktop) join from the browser.
@MainActor
protocol RealtimeLink: AnyObject {
    /// The relay lobby host hosts the duel: it picks the category + seed.
    var isHost: Bool { get }
    var localName: String { get }
    var opponentName: String { get }
    var opponentID: String { get }
    var onMessage: ((RealtimeMessage) -> Void)? { get set }
    var onEvent: ((RealtimeLinkEvent) -> Void)? { get set }
    /// Start delivering messages/events (anything sent while no duel was
    /// running is delivered first, in order).
    func begin()
    func send(_ message: RealtimeMessage)
    /// Stop delivering; the lobby itself stays open.
    func disconnect()
}

enum RealtimeLinkEvent: Equatable {
    /// Our own connection dropped; the relay client is retrying.
    case connectionLost
    /// Back online (messages sent meanwhile were lost — the duel re-sends).
    case connectionRestored
    /// The opponent is gone for good (left, or our reconnect gave up).
    case opponentLeft
}

// MARK: - Wire format

/// The relay payload for one `RealtimeMessage`: `{"k":"zap","m":"<RealtimeMessage JSON text>"}`.
/// The inner message stays TEXT so u64 seeds never pass through a JSON number
/// parser that rounds to a double (the web client's JS does exactly this).
struct ZapRelayMsg: GameMessage, Equatable {
    static let kind = "zap"
    let m: String

    private enum CodingKeys: String, CodingKey { case k, m }

    init(m: String) { self.m = m }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard try c.decode(String.self, forKey: .k) == Self.kind else {
            throw DecodingError.dataCorruptedError(forKey: .k, in: c, debugDescription: "not a zap message")
        }
        m = try c.decode(String.self, forKey: .m)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Self.kind, forKey: .k)
        try c.encode(m, forKey: .m)
    }

    init(_ message: RealtimeMessage) {
        self.m = String(decoding: message.encoded(), as: UTF8.self)
    }

    var message: RealtimeMessage? { RealtimeMessage.decode(Data(m.utf8)) }
}

// MARK: - Relay link

@MainActor
final class TetherRealtimeLink: RealtimeLink {
    /// How long a vanished opponent may take to reappear (their reconnect) before the duel ends.
    static let opponentGrace: Duration = .seconds(10)

    private let lobby: Lobby
    private let channel: GameChannel<ZapRelayMsg>
    private var opponentPeerID: Int?
    private var pump: Task<Void, Never>?
    private var graceTask: Task<Void, Never>?
    private var started = false
    private var lost = false
    private var ended = false

    var onMessage: ((RealtimeMessage) -> Void)?
    var onEvent: ((RealtimeLinkEvent) -> Void)?

    init(lobby: Lobby, channel: GameChannel<ZapRelayMsg>) {
        self.lobby = lobby
        self.channel = channel
    }

    var isHost: Bool { lobby.isHost }
    var localName: String { lobby.me?.name ?? lobby.displayName }
    var opponentName: String { opponent?.name ?? "" }
    var opponentID: String { "tether-\(opponentPeerID ?? -1)" }
    private var opponent: Peer? { lobby.peers.first { $0.id == opponentPeerID } }

    /// The duel partner: the lowest-id other peer (the web client picks the same one).
    static func opponentPeer(in peers: [Peer], me: Int?) -> Int? {
        peers.filter { $0.id != me }.map(\.id).min()
    }

    func begin() {
        guard !started else { return }
        started = true; ended = false
        opponentPeerID = Self.opponentPeer(in: lobby.peers, me: lobby.myId)
        let incoming = channel.incoming
        pump = Task { @MainActor [weak self] in
            for await item in incoming {
                guard let self, !Task.isCancelled else { return }
                // Only the duel partner's messages count (a 3rd browser may be in the lobby).
                guard item.from == self.opponentPeerID, let m = item.message.message else { continue }
                self.onMessage?(m)
            }
        }
        track()
    }

    func send(_ message: RealtimeMessage) {
        let ch = channel
        let payload = ZapRelayMsg(message)
        let to = opponentPeerID
        Task { try? await ch.send(payload, to: to) }
    }

    func disconnect() {
        started = false; ended = true
        pump?.cancel(); pump = nil
        graceTask?.cancel(); graceTask = nil
        onMessage = nil; onEvent = nil
    }

    // MARK: lobby observation

    private func track() {
        guard started else { return }
        withObservationTracking {
            _ = lobby.peers; _ = lobby.state; _ = lobby.myId
        } onChange: { [weak self] in
            Task { @MainActor in self?.lobbyChanged(); self?.track() }
        }
    }

    private func lobbyChanged() {
        guard started, !ended else { return }
        switch lobby.state {
        case .reconnecting:
            if !lost { lost = true; onEvent?(.connectionLost) }
            return
        case .idle:
            // Reconnect gave up (or the lobby was left).
            finish(); return
        case .connecting: return
        case .connected:
            if lost { lost = false; onEvent?(.connectionRestored) }
        }
        if let id = opponentPeerID, lobby.peers.contains(where: { $0.id == id }) {
            graceTask?.cancel(); graceTask = nil
            return
        }
        // Opponent missing: give them a moment to come back (possibly as a new peer id).
        if let other = Self.opponentPeer(in: lobby.peers, me: lobby.myId) {
            opponentPeerID = other
            graceTask?.cancel(); graceTask = nil
            onEvent?(.connectionRestored)
        } else if graceTask == nil {
            graceTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: Self.opponentGrace)
                guard !Task.isCancelled, let self else { return }
                self.graceTask = nil
                if Self.opponentPeer(in: self.lobby.peers, me: self.lobby.myId) == nil { self.finish() }
            }
        }
    }

    private func finish() {
        guard !ended else { return }
        ended = true
        onEvent?(.opponentLeft)
    }
}
