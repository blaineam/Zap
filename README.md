# Zap — Electric Trivia ⚡

Fast, electric trivia duels for iPhone & iPad — freely resizable on iPadOS
(Split View, Stage Manager, windowing). Answer quickly to bank bigger
points, fire lightning on every correct answer, and challenge friends over
**Game Center** or right inside **iMessage**. 27 categories and 5,000+ questions,
updated over the air. The whole game — UI, iMessage app, and every trivia pack —
plays in nine languages (English plus German, Spanish, French, Italian, Japanese,
Korean, Brazilian Portuguese, and Simplified Chinese). A modern SwiftUI +
SpriteKit rebuild of a game first started in 2014.

## Play modes
- **Solo** — sharpen up across 27 categories (5,000+ questions).
- **Pass N' Play** — local two-player with a privacy handoff between turns.
- **Live** — real-time Game Center duels: both players answer the same question
  against a shared clock, in lockstep over `GKMatch`.
- **Play with Friends** — invite by link: a friend on any device (Android, desktop)
  joins from the browser for a live duel. See `docs/CROSSPLAY.md`.
- **Turn-Based** — async Game Center matches at your own pace.
- **iMessage** — one question per bubble, back and forth in the conversation.

Plus Game Center **leaderboards** (wins, best score, streak) and **12
achievements** (`AchievementEngine` in `ZapCore`, reported by `AchievementsManager`).

## Architecture
```
ZapCore/         Swift package — pure game logic (no UI)
  Models/        Question, Category, Match, Player, AnsweredQuestion, Scoring, SeededRNG
  Content/       QuestionBank, ContentStore (bundled + OTA), ContentManifest
  Game/          GameSession (shared turn driver)
Zap/             SwiftUI app
  UI/            Menu, CategoryPicker, Game, Results, Settings, GameCenterLobby
  Game/          ZapEffectsScene (procedural lightning), GameViewModel
  Audio/         SoundManager (original 2014 SFX + music)
  Multiplayer/   GameCenterManager, OnlineGameViewModel
ZapMessages/     iMessage app extension (in-bubble trivia turns)
Shared/          Theme, MatchPayloadCodec, IMessageMatchBridge, IMessageScreenshotStub
content/         Curated category packs (source of truth) + manifest
Tools/           Content pipeline + icon generation + screenshot capture
```

The project is generated from `project.yml` with **XcodeGen** (the `.xcodeproj`
is gitignored). Game state is a `Codable` `Match`; both clients derive the same
question order from a shared seed (`SeededRNG`), so online/iMessage duels are
fair without shipping questions across the wire.

## Layout

Phones and tall canvases use single-column stacks. On a wide landscape canvas
(`PlayLayout.isWide`, decided from the size a screen is given, not the size
class) the screens split in two: question and scores left, a 2x2 answer grid
(or the 3x3 card grid) right. The iPhone Duo reserves a trailing safe-area
column for the OS clock, so content never ignores the trailing safe area.

## Build & test
```sh
cd ZapCore && swift test          # pure-logic unit tests
xcodegen generate                 # produce Zap.xcodeproj
xcodebuild build -scheme Zap -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
xcodebuild test -scheme Zap -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -only-testing:ZapTests          # app + Shared/ iMessage logic unit tests
xcodebuild test -scheme ZapUITests \
  -destination 'platform=iOS Simulator,name=Zap UI iPhone 17 Pro Max'  # functional UI tests
node --test 'Tools/tests/*.test.mjs'  # content pipeline + committed content integrity
scripts/coverage-check.sh         # ZapCore line-coverage ratchet
```
All of these run as Soren suites (`soren.config.mjs`: core, core-coverage,
app-unit, ios, ui, ui-ipad, content-tools, content-tests). Soren keeps its build
output under `~/Library` (DerivedData `soren-zap`, SwiftPM
`~/Library/Caches/soren`), not `/tmp`, so incremental builds survive a reboot.

**UI tests** (`ZapUITests/`, scheme `ZapUITests`, iPhone + iPad) launch the app
with `-UITestMode YES`, a DEBUG-only mode compiled out of Release
(`Shared/UITestHooks.swift`, `Zap/Debug/UITestFixtures.swift`): a fixture bank
of 3 categories × 10 questions (the right answer is always "Right n"), no
network, a stub Game Center player (`-UITestGameCenter signedIn|signedOut`),
wiped defaults, audio and animations off, and a fixed match seed
(`-UITestSeed`, default `0xCAFE`) so the tests compute each card grid with
ZapCore. `-UITestRevealSeconds <s>` changes how long the answer reveal and the
Zap bust hold (longer to assert them, shorter to play whole matches quickly). Views carry `accessibilityIdentifier`s
(`menu.*`, `settings.*`, `category.*`, `game.*`, `draw.*`, `handoff.*`,
`results.*`, `lobby.*`). The online/realtime match screens, the GameKit sheets
and the iMessage extension UI need real Game Center matches or Messages.app,
so they are covered by unit tests rather than UI tests. `ZapScreenshotUITests`
remains a capture rig, not a gate. The suites run on dedicated simulators
("Zap UI iPhone 17 Pro Max", "Zap UI iPad Pro 13-inch (M5)", iOS 27) so another
project's UI run can't steal focus mid-test; `soren.config.mjs` has the
`simctl create` lines.

## Content (over-the-air)
**The simple path — one command** pulls fresh questions from the Open Trivia
Database and ships them:
```sh
node Tools/update_content.mjs            # pull from OpenTDB, merge, compile everything
```
That fetches questions per category, merges them into `content/<category>.json`
(de-duplicated, keeping anything already there), bumps changed pack versions,
then compiles packs + `manifest.json` + the bundled offline snapshot. Flags:
`--amount 50` (more per category), `--fresh` (replace instead of merge),
`--category music` (just one), `--base-url <url>` (OTA host).

**Want to hand-tweak instead?** `content/<category>.json` is a plain, editable
file (`{ "version", "questions": [{ "prompt", "answers", "correct", "difficulty" }] }`
— `correct` is the index *or* the answer text). Edit it and run:
```sh
node Tools/build_content.mjs             # compile only, no OpenTDB
```
Either way the compiler stamps deterministic UUIDs, computes sha256 per pack,
and refreshes the bundled snapshot in `ZapCore` + `Zap/Resources`. Host
`content/` at the OTA base (`wemiller.com/apps/zap/content/`); the app fetches newer
packs and verifies sha256. **Updating content needs no App Store release.**

### Local OpenTDB mirror (offline / disaster-proof)
`opentdb-mirror/` holds a **complete local copy of the Open Trivia Database** in
its native format (CC BY-SA 4.0 — see `opentdb-mirror/README.md`), so the whole
pipeline survives OpenTDB going away.
```sh
node Tools/mirror_opentdb.mjs               # refresh the full mirror (all categories)
node Tools/update_content.mjs --from-mirror # rebuild Zap's packs OFFLINE from the mirror
```
The full chain — **mirror → build packs → host at wemiller.com/apps/zap/content/ →
app OTA** — is entirely self-hostable.

## CI & screenshots
- **Xcode Cloud** — `ci_scripts/ci_post_clone.sh` installs XcodeGen + generates the project.
- **Local CI** — `../_shared/local-ci-archive.sh` (config in `.local-ci.conf`).
- **Screenshots** — `Tools/capture_screenshots.sh` captures every listing locale
  (en-US + the Big 8) on dedicated iPhone 18 Pro Max / iPad Pro 13" (M5)
  simulators, switching the simulator's system language per locale, for both the
  app and the iMessage extension (driven by the `Tools/iMessageHarness` UI-test
  harness + `IMessageScreenshotStub` modes). Then `../_shared/update-screenshots.sh`
  frames with Monkr and uploads each `screenshots/<device>/<locale>/` as that
  locale's complete set.

## App Store
See `AppStore/listing.md` (metadata) and `AppStore/release-checklist.md`.

## Credits & licensing
- **Branding** — Marty Buck.
- **Sound design & original inspiration** — Austin Buck (including the original
  2014 Zap sound effects, preserved in this rebuild).
- **Development & theme music** — Blaine Miller.
- A large portion of the trivia questions are from the **Open Trivia Database**
  (https://opentdb.com), licensed **CC BY-SA 4.0**. Attribution appears in-app
  (Settings → Credits) and on the app's web page. Because of ShareAlike, the
  question packs in `content/` are distributed under CC BY-SA 4.0 — see
  [`content/ATTRIBUTION.md`](content/ATTRIBUTION.md). This applies to the
  question content only, not the app source code.

## License

Zap is free software under the [GNU AGPL, version 3 or later](LICENSE). Copyright (C) Blaine Miller.
The name, icon and artwork are not part of that license: see [TRADEMARKS.md](TRADEMARKS.md).
Third-party parts keep their own licenses: see [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
Outside contributions need the [contributor agreement](CLA.md).
