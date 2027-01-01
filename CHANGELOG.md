# Changelog

All notable changes to Zap are documented here.

## Unreleased

### Security
- The app ships Apple's privacy manifest.
- Refunded plans and packs are recognised, and purchases are checked more strictly.

### Changed
- The pictures on the plans screen are no longer cut off at the edges.
- The gem that opens plans and packs now shows on every screen, and the note about optional paid features is translated again.
- **Packs and plans is one tap from the main screen.** Once you own something it becomes a small quiet icon in the same place.
- **The plans screen no longer waits forever** when the App Store does not answer: after a moment it says so and offers **Try again**, Restore stays usable, and prices are asked for before anything else.
- **A new screen for packs and plans**, drawn with the game's own pictures: the packs, the free pick, and Player Won or Ultimate with the price, terms, Restore and legal links always in view. The plans are offered by themselves after the first finished game, never over a result.
- **A Player Won or Ultimate plan bought in another of the apps now follows you** to your other devices through your own iCloud.

### Fixed
- Settings has a Feedback & Support row for reporting a problem, separate from the rating row.
- Paywall support note no longer says "in his spare time" (matches the shared wording).

One Icon Composer file is now the app icon, so the icon is rounded and layered on iPhone and in dark mode. People who bought nothing now see the optional plans after they have played a lot; the Ultimate Lifetime card sits on its own.

Ultimate Lifetime and offer codes in the Player Won sheet: when the store returns the one-time Ultimate Lifetime product, a card offers it (one payment, no subscription, unlocks every app and game in the Miller Suite and Player Won), and a Redeem offer code button opens Apple's own sheet so a gifted code can be claimed. Nothing changes for anyone who does not use them; the lifetime card stays hidden until the product exists in the store.

App Review screenshot of the Ultimate Lifetime purchase is captured by a Soren suite (`review-shot`) from a StoreKit configuration or the DEBUG capture scene, and attached to the product in App Store Connect.

## 1.3.3 — 2026-10-05

Game Center: the app now handles turn-based listener events, so incoming turns, opponent moves and match endings are processed as they arrive. Match results are recorded once per match, which prevents duplicate wins, losses or achievement progress.

Testing: added hosted unit tests for the app and the shared iMessage logic, plus core tests covering content refresh, content integrity, legacy save decoding, deterministic gameplay and achievements.

Content pipeline: added a test suite for the content build and update helpers and an integrity check for committed content. The import side-effect check now correctly detects an unintended run of the main entry point.

Release process: added core-coverage, app-unit and content-test suites, and releases are now gated on all six test suites passing.

Documentation: corrected the README to point to the current downloadable content host.

## [1.4.0] - 2026-12-12

### Added
- **Optional category packs.** The core stays free: nine categories (General Knowledge,
  Science & Nature, History, Geography, Music, Film & TV, Animals, Books, Mathematics),
  every mode, every score and every leaderboard. The other 18 categories come in five
  themed packs (Team Sports, Sports & Wheels, Pop Culture, Games & Tech, Legends & Lore),
  each a one-time $1.99 purchase, no consumables, no timers, no ads. Every player also
  picks ONE pack free, once (kept in the keychain and iCloud, so it survives reinstall).
- **Player Won** (subscription, no lifetime) unlocks every pack while subscribed, shared
  with the other Player Won games through the MillerSuite package.
- Paid packs are checked only when a game is created: whoever picks the category needs the
  pack; an invited player (Game Center, Play with Friends, iMessage reply) always joins free.
- Zap is a free app, so nothing is grandfathered. Tiles for locked packs show a lock and open
  the pack sheet; the iMessage extension points to the app. Support note in nine languages.

## [1.3.7] - 2026-12-09

### Security
- Hardened handling of data from other people and from the content host (audit 2026-12): realtime/relay duel frames are range-checked (round count, rounds, card slots, pot, timings) so a hostile opponent can no longer crash the app; iMessage / Game Center match payloads that declare absurd round counts, scores or slot lists are rejected; over-the-air content downloads are HTTPS-only, size-capped, and category/language ids are restricted so a hostile manifest cannot write outside the cache folder; the cross-play relay URL must be HTTPS.

### Added
- **Play with Friends**: invite by link. Create a lobby, share the link or QR, and a
  friend on any device (including Android) joins from the browser for a live Zap duel,
  built on the TetherKit relay client. Reconnect handling, offline message, 9 languages.
  Game Center and iMessage play are unchanged. See `docs/CROSSPLAY.md`.

## [1.3.5] - 2026-10-15

Optimized for iPhone Duo.

### Changed
- Refreshed App Store product page artwork (header and search banners, with
  device bezels) in all nine listing languages. No app code changes.

## [1.3.4] - 2026-10-14

Optimized for iPhone Duo.

### Added
- **Optimized for iPhone Duo.** Wide-canvas layouts for the opened Duo and iPad
  landscape, plus iPhone Duo App Store screenshots in all nine listing
  languages.
- **Wide-canvas layouts** (iPhone Duo unfolded, iPad landscape, phones on
  their side). On a wide screen the trivia question sits in a left column with
  the scores and the four answers become a 2x2 grid of larger buttons on the
  right; the Press-your-luck screen puts the scoreboard, headline, round pot
  and Lock on the left and a taller 3x3 card grid on the right; the main menu
  puts the logo beside the buttons; the category list fills the width with an
  adaptive grid; live matches get the same question/answers split. Decided from
  the size the screen is given (`PlayLayout.isWide`, unit-tested on real device
  sizes), not the size class. Portrait and tall layouts are unchanged.
- **Functional UI tests** (`ZapUITests`, Soren suites `ui` + `ui-ipad`, both
  release gates): XCUITest coverage of the menu, Settings, category picker,
  solo playfield (answer reveal, card draw, Zap bust, skip, quit), full solo
  and Pass N' Play matches through the handoff and results, the answer
  timeout, the Play Online lobby (stub Game Center, signed in and out) and
  the `-zapScene` demo routes, on iPhone and iPad. The app gains a DEBUG-only
  UI-test mode (`-UITestMode YES`: fixture questions, no network, stub Game
  Center, fixed seed) and accessibility identifiers; Release builds are
  unchanged.

### Changed
- Soren build output moved out of `/tmp` (wiped at every reboot) to
  `~/Library/Developer/Xcode/DerivedData/soren-zap` and
  `~/Library/Caches/soren`, so builds and the coverage ratchet stay
  incremental across restarts.
- **Category Master now requires all 27 categories.** It used to unlock after
  any 21 (a leftover from when Zap shipped 21), even though 27 categories
  ship. The required set is now derived from the bundled content snapshot
  (a test pins it at 27, so adding a category is a deliberate change), only
  real shipped categories count, and Game Center gets progress toward it
  (categories played ÷ 27) instead of an all-or-nothing report. Anyone who
  already earned it keeps it. The description reads "Play all 27
  categories." in the catalogue, `AppStore/gamecenter.json`,
  `AppStore/listing.md` and App Store Connect (en-US, its only locale).

### Fixed
- **Turn-based Game Center matches now update the other player's device.**
  The turn-event listener was never hooked up, so a turn taken, a match ended,
  or a match removed on the opponent's side went unhandled: only the device
  that finished a match recorded its stats, achievements and Most Wins entry.
  The listener's events are now routed once Game Center sign-in succeeds
  (registered once, however often Game Center re-authenticates): an open
  match refreshes when the opponent plays, tapping a turn notification opens
  that match, a finished match is recorded on BOTH devices, and a match
  removed from the Game Center UI resigns the player and closes it.
  Each result is recorded exactly once per match per player — a persistent
  ledger of processed match IDs is shared by the finishing device, the
  listener, re-opening a finished match, and events Game Center replays after
  a relaunch (matches that finished before this update aren't re-counted).

## [1.3.2] — 2026-09-24

### Fixed
- **English left in translated builds**: a set of labels reached the screen as
  plain `String`s, so they never went through the String Catalog and stayed
  English in every language — the main-menu buttons (Solo Play, Pass N' Play,
  Play Online), the "Press your luck" card headline and "ZAPPED!", the results
  titles ("Riley Wins!", "It's a Tie!", "Game Over"), the Live / Turn-Based
  picker, the built-in player names ("You", "Challenger", "Opponent"), the
  Settings credits and content-refresh notes, Game Center error text, and the
  iMessage bubble's captions and scorecard image. All now translate in the
  eight supported languages.
- The "waiting for your opponent" line in turn-based matches was never
  translated (its catalog entry had a mangled line break).
- "%@ is drawing…" read as *sketching* in several languages; it now means
  drawing cards.

### Changed
- App Store screenshots re-captured in every listing language, now including
  the iMessage app (it previously showed English in all nine listings). The
  capture rig switches the simulator's system language per locale and drives
  Messages through a standalone UI-test harness; two new iMessage screenshot
  stub modes (`expanded-question`, `expanded-draw`) render the in-bubble turn.

## [1.3.1] — 2026-09-18

### Changed
- App Store name is now "Zap! Electric Trivia" (no stray dash). No app changes.

## [1.3.0] — 2026-09-01

The localization release: the in-app Big-8 localization below ships, and the
App Store listing — screenshots included — now matches in every language.

### Added
- **In-app localization (big-8)**: the entire UI (menus, game screens, online
  lobby, results, settings, iMessage app) is now localized into German,
  Spanish, French, Italian, Japanese, Korean, Brazilian Portuguese, and
  Simplified Chinese via a shared String Catalog (`Shared/Localizable.xcstrings`,
  machine-translated with placeholder + glossary validation; Zap / Game Center /
  iMessage stay untranslated).
- **Localized trivia packs**: question packs can now ship per-language variants
  (`<category>.<lang>.pack.json`) that keep the exact question ids, answer
  order, and correct-answer index of the English pack, so seeded multiplayer
  matches stay fair across mixed-language devices. The loader picks the device
  language per category and falls back to English per category *and*
  per question; the OTA manifest carries a backward-compatible
  `localizations` map (old clients ignore it). Pilot: the Celebrities pack is
  fully translated into all 8 languages; `scripts/translate-pack.mjs` +
  `Tools/build_content.mjs` translate and validate the rest
  (see docs/TRIVIA-LOCALIZATION.md).

## [1.1.3]
### Changed
- **Refreshed App Store screenshots**: the previous iPad hero shipped with a
  stray "◀ Messages" back-to-app breadcrumb inherited from another app on the
  shared capture simulator. Regenerated the full iPhone + iPad set on the
  status-bar-guarded capture rig; no app-facing changes.

## [1.1.2]
### Added
- **Six new sport trivia categories**: American Football, Soccer, Baseball,
  Basketball, Hockey, and Olympics, each with 60+ questions. Sport-specific
  questions were split out of the general Sports pack (which now covers tennis,
  golf, F1, boxing, wrestling, and other mixed sports). Delivered over-the-air
  via the content manifest and bundled as offline fallback.

### Changed
- **Less repetition**: question randomization now tracks recently-seen
  questions across sessions, so packs feel fresher and repeat far less often.

## [1.1.1]
### Fixed
- **Game Center badge artwork**: every asymmetric badge glyph (the Most Wins
  trophy, crown, hare, flame, …) rendered upside down because
  `Tools/generate_gc_image.swift` flipped the bitmap context an extra time
  before drawing the SF Symbol. Removed the flip and regenerated all 16 badges
  (4 leaderboards + 12 achievements) upright via a reproducible driver
  (`Tools/generate_gc_images.sh`); re-uploaded to App Store Connect with
  `scripts/upload-gc-art.py`.

## [1.1.0]
OS 26 adoption pass.

### Added
- **Code-coverage gate**: `scripts/coverage-check.sh` runs the hermetic
  ZapCore suite (`swift test --enable-code-coverage`) and fails CI if
  Sources line coverage drops below 76% (measured 76.9%; ratchet — raise
  as coverage grows, never lower). Wired into `.local-ci.conf`
  (`PREBUILD_CMD`, after xcodegen) and Xcode Cloud
  (`ci_scripts/ci_pre_xcodebuild.sh`). The SwiftUI app shell and
  ZapMessages chrome are excluded by construction (all game logic lives
  in ZapCore); ContentStore's network/cache paths are a known counted gap.
- **GameSession tests**: 6 hermetic tests for the shared match driver
  (deterministic question derivation, resume init, scoring hand-off,
  timeout submissions, full alternating playthrough to completion, and a
  ContentManifest public-init Codable roundtrip) — GameSession was 0%
  covered, now 100% (package: 68.3% → 76.9%).

### Changed
- **Menu ambiance follows window resizes.** The main-menu spark field was
  spanned for the window size it launched at; it now re-spans on every scene
  resize (Split View / Stage Manager / iPadOS windowing), matching the rest
  of the app's free-resize behavior shipped in 1.0.0.

### Notes
- **PermissionKit not needed: no custom communication surface.** All
  matchmaking goes through system GameKit UI (`GKMatchmakerViewController`,
  `GKTurnBasedMatchmakerViewController`, `GKMatchmaker` auto-match) and the
  iMessage extension only rides existing conversations — Apple's
  parental-controls flows cover those surfaces; there is no in-app chat or
  custom invite UI to gate.
- **Liquid Glass**: the app has never set `UIDesignRequiresCompatibility`,
  so it adopts the system appearance as-is when built with the 26 SDK.
- **Age rating**: content audit found no age-sensitive modes (trivia packs
  are general-knowledge categories; no hunting/violence/gambling content) —
  no Declared Age Range gate required.

## [1.0.0] — Submitted to App Review 2026-06-10
First spark. Complete modern rebuild of the 2014 trivia game.

### Added (latest)
- **iPad free resizing + all orientations** (build 24). Dropped
  `UIRequiresFullScreen` and unlocked all four iPad orientations, so the app
  resizes freely in Split View / Stage Manager / iPadOS 26 windowing.
  iPhone remains portrait-only.
- **Main menu scrolls in short windows.** Small resizable windows can be
  shorter than the menu's fixed content — it now falls back to scrolling
  (`ViewThatFits`) instead of clipping.
- **Real-time multiplayer** ("Live"): GKMatch duels where both players answer
  the same seeded question against a shared clock, in lockstep, with live scores.
- **12 Game Center achievements** (`AchievementEngine` + `AchievementsManager`),
  persisted lifetime stats, and an in-app Game Center dashboard button.

### Added
- **Gameplay**: speed-scored trivia across 8 categories (General, Science,
  History, Geography, Film & TV, Music, Sports, Video Games).
- **Modes**: Solo, Pass N' Play (with privacy handoff), Game Center turn-based
  online, and an iMessage extension with full in-bubble turns.
- **Juice**: procedural SpriteKit lightning effects, haptics, and the original
  2014 Zap sound effects (preserved verbatim).
- **Fairness**: deterministic seeded question order shared by both clients;
  anti-tamper resolver for iMessage matches.
- **Content pipeline**: OpenTDB seeding → curated packs → over-the-air delivery
  with a bundled offline fallback and sha256 verification.
- **Infra**: XcodeGen project, Xcode Cloud + local CI, automated screenshot
  capture, full App Store Connect listing kit, and a portfolio landing page.
- **Core**: `ZapCore` Swift package with a full unit-test suite (15 tests).
- Second audit pass (2026-12): downloaded content packs must now match the version the manifest advertised (and contain a playable question), so a hostile host cannot plant a pack that outranks every future update; a refresh downloads at most 64 MB; iMessage payloads over 128 KB and realtime frames over 4 KB are dropped before parsing; opponent names are length-bounded. Fixed the security regression-test fixtures, which used an undecodable match shape.
