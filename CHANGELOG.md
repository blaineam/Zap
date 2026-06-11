# Changelog

All notable changes to Zap are documented here.

## [1.0.0] — Unreleased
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
