# Play with Friends (cross-play over a Tether relay)

An iOS host opens a lobby, shares a link/QR, and a friend on **any device**
(Android, desktop, iPad…) joins from the browser at
`https://tether-relay.wemiller.workers.dev/zap.html?c=CODE` for a live Zap duel.
Game Center and iMessage play are separate and unchanged.

## Pieces
| File | Role |
|---|---|
| `Zap/UI/FriendsLobbyView.swift` | menu entry → create invite (TetherKit `Lobby`), QR + share link, category pick, Start Duel. `TetherConfig` holds the relay URL (Info.plist `ZapTetherRelayURL`) and invite-link builder. |
| `Zap/Multiplayer/RealtimeLink.swift` | `RealtimeLink` protocol, `ZapRelayMsg` wire envelope, `TetherRealtimeLink` (GameChannel ⇄ `RealtimeMessage`, peer filtering, reconnect/leave events). |
| `Zap/Multiplayer/RealtimeGameViewModel.swift` | the SAME duel view model as Game Center; it now takes either a `GKMatch` or a `RealtimeLink`. |
| `ZapTests/FriendsRelayTests.swift` | codec, link and relay-duel tests (fake transport, no network). |

## Wire format
Relay payload: `{"k":"zap","m":"<RealtimeMessage JSON text>"}`. The inner message is the
Swift `RealtimeMessage` Codable JSON (config/answer/flip/draw/rematch/hello), kept as a
string so u64 seeds stay exact in JS. Identical to `Tether/web/public/zap.js`.

## Rules
- **Host**: the relay-lobby host is the duel host. It picks category + seed, sends
  `config` immediately (no hello handshake), and re-sends it after a reconnect only
  while no answers exist (a repeat config restarts the web guest's game).
- **Opponent**: the lowest-id other peer (same pick as the web client). Messages from
  other peers, and other games' `k`, are ignored. A third browser can sit in the lobby.
- **Language**: each device shows questions in its own language. Translated packs share
  question ids, `correctIndex` and answer order with English (verified for all 27
  categories × 9 languages), so the same seed yields the same questions in the same
  order and the same correct slot for both players. The config carries no language.
  Rule: *host picks category + seed; every peer renders its own language; ids decide the rest.*
- **Scores**: each side recomputes pots from the shared seed (never trusts the wire pot).
- **Disconnects**: own drop → "Reconnecting…" banner, TetherKit retries with backoff; on
  return the current round's answer/draw is re-sent. Opponent gone → 10 s grace (they may
  rejoin under a new id), then "Opponent left". Host migration is irrelevant to a 1-v-1
  duel: if the iOS host leaves, the duel ends. Offline → clear message; Solo/Pass N' Play
  stay offline-capable.
- Cross-play duels are not submitted to Game Center leaderboards; achievements/stats still count.

## Verified (iOS Simulator host ⇄ built-in browser guest, live relay)
Same questions/answer order on both sides, race adjudicated identically, iOS bust and
bank synced to the web, web draw watched live on iOS, scores agreed (iOS 1 · web 3), and
closing the browser ended the duel on iOS.
