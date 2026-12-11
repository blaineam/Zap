import SwiftUI
import TetherKit
import ZapCore

/// Where the cross-play relay lives and how invite links are built. The base
/// URL is the Worker that also serves the web guest client (`/zap.html`).
enum TetherConfig {
    static let defaultRelay = "https://tether-relay.wemiller.workers.dev"

    static var relayURL: URL {
        let raw = Bundle.main.object(forInfoDictionaryKey: "ZapTetherRelayURL") as? String
        // The relay carries live duel traffic: a configured URL that is not
        // https falls back to the default rather than going out in cleartext.
        if let raw, !raw.isEmpty, let url = URL(string: raw), url.scheme?.lowercased() == "https", url.host?.isEmpty == false {
            return url
        }
        return URL(string: defaultRelay)!
    }

    /// `https://<relay>/zap.html?c=CODE` — opens the browser guest straight into the lobby.
    static func inviteURL(base: URL = relayURL, code: String) -> URL? {
        guard var c = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        c.path = "/zap.html"
        c.queryItems = [URLQueryItem(name: "c", value: code)]
        return c.url
    }
}

/// "Play with Friends": the iOS host opens a Tether lobby, shares a link/QR,
/// and a friend on ANY device joins from the browser for a live Zap duel.
/// Game Center and iMessage play are separate and untouched.
struct FriendsLobbyView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var sound: SoundManager

    @State private var lobby: Lobby?
    @State private var channel: GameChannel<ZapRelayMsg>?
    @State private var selectedCategory: String?
    @State private var packRequest: PackSheetRequest?
    private let packs = PackStore.shared
    @State private var creating = false
    @State private var failed = false
    @State private var vm: RealtimeGameViewModel?

    var body: some View {
        ZStack {
            if let vm {
                RealtimeGameView(vm: vm, category: model.bank.category(selectedCategory ?? "")) {
                    vm.leave(); self.vm = nil   // back to the lobby; the invite stays open
                }
            } else {
                content
            }
        }
        .onAppear { if selectedCategory == nil { selectedCategory = packs.defaultCategoryID(in: model.bank.categories) } }
        .packSheet($packRequest)
    }

    private var content: some View {
        VStack(spacing: 16) {
            header
            ScrollView {
                VStack(spacing: 18) {
                    Text("Friends on any phone or computer can join from a browser. No app needed.")
                        .font(.caption).foregroundStyle(ZapTheme.inkDim).multilineTextAlignment(.center)
                        .padding(.horizontal, 30)
                        .accessibilityIdentifier("friends.explainer")
                    if let lobby, lobby.code != nil, lobby.state != .idle { invitePanel(lobby) }
                    else { startPanel }
                    categoryGrid
                }
                .padding(.bottom, 24)
            }
        }
        .padding(.top, 8)
    }

    private var header: some View {
        ZStack {
            Text("Play with Friends")
                .font(.system(size: 22, weight: .heavy, design: .rounded)).foregroundStyle(ZapTheme.ink)
                .accessibilityIdentifier("friends.title")
            HStack {
                Button { sound.tap(); close() } label: {
                    Image(systemName: "chevron.left").font(.title3.weight(.bold)).foregroundStyle(ZapTheme.inkDim)
                }
                .accessibilityIdentifier("friends.back")
                Spacer()
            }.padding(.horizontal, 20)
        }
    }

    // MARK: Before the lobby exists

    private var startPanel: some View {
        VStack(spacing: 12) {
            if let lobby, lobby.code != nil {
                Label("Connection lost. Create a new invite to play again.", systemImage: "wifi.slash")
                    .font(.footnote.weight(.semibold)).foregroundStyle(ZapTheme.wrong)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("friends.lost")
            } else if failed {
                Label("No connection. Check your internet and try again. Solo and Pass N' Play still work offline.",
                      systemImage: "wifi.slash")
                    .font(.footnote.weight(.semibold)).foregroundStyle(ZapTheme.wrong)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("friends.offline")
            }
            if creating {
                ProgressView().tint(ZapTheme.voltBlue)
                Text("Creating invite…").font(.subheadline).foregroundStyle(ZapTheme.inkDim)
            } else {
                Button { sound.tap(); sound.play(.click); Task { await createInvite() } } label: {
                    Label("Create Invite", systemImage: "link")
                }
                .buttonStyle(ZapButtonStyle(tint: ZapTheme.voltPurple))
                .accessibilityIdentifier("friends.create")
            }
        }
        .padding(.horizontal, 36)
    }

    // MARK: Lobby open

    private func invitePanel(_ lobby: Lobby) -> some View {
        let url = lobby.code.flatMap { TetherConfig.inviteURL(code: $0) }
        let friend = lobby.peers.first { $0.id != lobby.myId }
        return VStack(spacing: 14) {
            if let url, let img = Lobby.qrImage(for: url.absoluteString) {
                Image(decorative: img, scale: 1).interpolation(.none).resizable().scaledToFit()
                    .padding(12).background(.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .frame(width: 190, height: 190)
                    .accessibilityLabel("Invite QR code")
            }
            if let code = lobby.code {
                Text(code).font(.system(size: 36, weight: .heavy, design: .monospaced)).kerning(6)
                    .foregroundStyle(ZapTheme.ink)
                    .accessibilityIdentifier("friends.code")
            }
            if let url {
                ShareLink(item: url, message: Text("Join my Zap duel!")) {
                    Label("Share Invite Link", systemImage: "square.and.arrow.up")
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .frame(maxWidth: .infinity).padding(.vertical, 13)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.08)))
                        .foregroundStyle(ZapTheme.ink)
                }
                .accessibilityIdentifier("friends.share")
            }
            VStack(spacing: 6) {
                if let friend {
                    Label("\(friend.name) joined", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.bold)).foregroundStyle(ZapTheme.correct)
                        .accessibilityIdentifier("friends.joined")
                    if lobby.peers.count > 2 {
                        Text("Duels are 1 vs 1. The first friend to join plays.")
                            .font(.caption).foregroundStyle(ZapTheme.inkDim)
                    }
                } else {
                    Label("Waiting for your friend…", systemImage: "hourglass")
                        .font(.subheadline).foregroundStyle(ZapTheme.inkDim)
                        .accessibilityIdentifier("friends.waiting")
                }
                if !lobby.isConnected {
                    Label("Reconnecting…", systemImage: "wifi.exclamationmark")
                        .font(.caption).foregroundStyle(ZapTheme.inkDim)
                }
            }
            let ready = friend != nil && lobby.isConnected && selectedCategory != nil
            Button { sound.tap(); sound.play(.click); startDuel(lobby) } label: {
                Label("Start Duel", systemImage: "bolt.fill")
            }
            .buttonStyle(ZapButtonStyle(tint: ZapTheme.voltBlue))
            .disabled(!ready).opacity(ready ? 1 : 0.5)
            .accessibilityIdentifier("friends.start")
        }
        .padding(.horizontal, 36)
    }

    private var categoryGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            ForEach(model.bank.categories) { cat in
                let selected = selectedCategory == cat.id
                let accent = Color(hex: cat.accentHex)
                let locked = !packs.isUnlocked(category: cat.id)
                Button {
                    sound.tap()
                    // The host picks the category; only the host needs the pack.
                    if locked { packRequest = PackSheetRequest(slug: packs.catalog.pack(containing: cat.id)?.slug) }
                    else { selectedCategory = cat.id }
                } label: {
                    HStack {
                        Image(systemName: cat.symbol).foregroundStyle(accent)
                        Text(cat.title).font(.footnote.weight(.bold)).foregroundStyle(ZapTheme.ink).lineLimit(1)
                        if locked { Image(systemName: "lock.fill").font(.caption2).foregroundStyle(ZapTheme.inkDim) }
                    }
                    .opacity(locked ? 0.55 : 1)
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                    .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(selected ? 0.14 : 0.05))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(accent.opacity(selected ? 0.9 : 0), lineWidth: 2)))
                }.buttonStyle(.plain)
                .accessibilityValue(locked ? Text("Locked") : Text(verbatim: ""))
                .accessibilityIdentifier("friends.category.\(cat.id)")
            }
        }.padding(.horizontal, 20)
    }

    // MARK: Actions

    private var hostName: String {
        model.gameCenter.localPlayer?.displayName ?? String(localized: "Zap Host")
    }

    private func createInvite() async {
        creating = true; failed = false
        if let old = lobby { await old.leave() }
        let l = Lobby(baseURL: TetherConfig.relayURL, displayName: hostName)
        // The channel exists before anyone starts, so a guest's early messages are kept.
        let ch: GameChannel<ZapRelayMsg> = l.channel()
        lobby = l; channel = ch
        if await l.createLobby() == nil { failed = true; lobby = nil; channel = nil }
        creating = false
    }

    private func startDuel(_ lobby: Lobby) {
        guard let channel, let category = selectedCategory else { return }
        let link = TetherRealtimeLink(lobby: lobby, channel: channel)
        vm = RealtimeGameViewModel(link: link, bank: model.bank,
                                   localPlayerId: "tether-host", category: category)
    }

    private func close() {
        let l = lobby
        lobby = nil; channel = nil
        Task { await l?.leave() }
        model.route = .menu
    }
}
