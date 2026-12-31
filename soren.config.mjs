// soren.config.mjs — QA suites for Zap (Electric Trivia).
//
// Run locally:   node ../_shared/soren/soren.mjs run Zap
//                node ../_shared/soren/soren.mjs run Zap core
//                node ../_shared/soren/soren.mjs doctor Zap
//
// Soren (🦉, the QA counterpart to Rocket) lives in _shared/soren and is
// pluggable per project via this file. See _shared/soren/docs/config.md.
//
// `root` defaults to this file's directory (the Zap repo).
//
// Build output lives under ~/Library — persistent across reboots (unlike /tmp,
// which macOS wipes at boot and which Soren otherwise defaults to) and outside
// the iCloud-synced tree (whose xattrs make codesign refuse build products).
// The xcodebuild suites share ONE DerivedData so `ui` / `ui-ipad` reuse the
// app build `app-unit` / `ios` already made.
import { homedir } from 'node:os';
import { join } from 'node:path';

const DERIVED_DATA = join(homedir(), 'Library/Developer/Xcode/DerivedData/soren-zap');
const SPM_BUILD = join(homedir(), 'Library/Caches/soren/zapcore-build');
// xcodebuild otherwise runs `simctl diagnose` after every test run; on a
// loaded host that times out at 600 s, so each test suite paid ten idle
// minutes after the tests had already finished. Nothing reads those bundles.
const NO_DIAGNOSTICS = ['-collect-test-diagnostics', 'never'];

export default {
  name: 'Zap',
  github: { repo: 'blaineam/Zap', workflow: 'pipeline.yml' },
  suites: {
    'wave-upgrade': { type: 'cmd', cmd: 'scripts/upgrade-check.sh', description: 'Opens over the data of the build before this change' },
    // Store screenshots through Hank (iPhone, English): Hank boots/queues the simulator, pins the status bar, and rejects
    // leaked status bars, unsettled frames and blank frames. Any failed frame fails the suite.
    screenshots: { type: 'cmd', cmd: 'Tools/capture_screenshots_hank.sh', env: { ONLY_LOCALES: 'en-US', CAP_DEVICES: 'iphone-6.9', CAP_LOCALES: '', HANK_SHOTS_OUT: 'soren-artifacts/hank-shots', KERN_SHOTS_OUT: 'soren-artifacts/hank-shots', SHOTS_DIR: 'soren-artifacts/hank-shots' }, description: 'Hank-driven iPhone store screenshots with capture guards', tags: ['screenshots'] },
    'screenshots-duo': { type: 'cmd', cmd: 'Tools/capture_duo_hank.sh', env: { CAP_LOCALES: '', HANK_SHOTS_OUT: 'soren-artifacts/hank-shots-duo', KERN_SHOTS_OUT: 'soren-artifacts/hank-shots-duo', HANK_DUO_OUT: 'soren-artifacts/hank-shots-duo' }, description: 'iPhone Duo cover + inner panels; Hank folds and unfolds the simulator', tags: ['duo'] },
    // ── THE primary gate. ZapCore is the pure-logic package: Question/Category/
    //    Match models, Scoring, SeededRNG (both clients derive the same question
    //    order from a shared seed — this is what makes online + iMessage duels
    //    fair), GameSession, the AchievementEngine, and the ContentStore/
    //    QuestionBank OTA layer with its bundled offline snapshot. ~100 XCTest
    //    cases, no UI, no simulator, and no network: ContentStore.refresh() is
    //    driven through a URLProtocol stub session, and the bundled pack
    //    resource lets the content tests resolve a bank offline. Also pins the
    //    SeededRNG / gridSeed / CardGrid streams (a change desyncs in-flight
    //    matches) and checks cross-language pack parity.
    //    Soren has no `swift` runner type, so this rides `cmd`; `swift test`
    //    exits non-zero on failure, which is the signal `cmd` reads. The build
    //    path keeps SwiftPM's .build out of the iCloud-synced tree.
    core: {
      type: 'cmd',
      cmd: 'swift',
      args: ['test', '--build-path', SPM_BUILD],
      cwd: 'ZapCore',
      description: 'ZapCore package tests (scoring, seeded RNG, session, content store, achievements)',
      tags: ['regression'],
    },

    // ── ZapCore line-coverage ratchet (scripts/coverage-check.sh). Re-runs the
    //    core suite with coverage and fails if Sources coverage drops below
    //    MIN_COVERAGE (only ever raised).
    'core-coverage': {
      type: 'cmd',
      cmd: 'scripts/coverage-check.sh',
      description: 'ZapCore line-coverage ratchet (MIN_COVERAGE in scripts/coverage-check.sh)',
      tags: ['regression'],
    },

    // ── iOS / iPadOS app-target unit tests (ZapTests, hosted by Zap). Covers
    //    the logic that lives in the app rather than ZapCore: solo + Pass N'
    //    Play GameViewModel flow, realtime race adjudication / category
    //    agreement / result match, turn-based slot + outcome mapping,
    //    QuestionHistory, AchievementsManager persistence, AppModel bootstrap +
    //    launch scenes, String Catalog completeness — and the Shared/ iMessage
    //    code (payload codec, anti-tamper bridge, landing state machine),
    //    which is compiled into the app target too. iPadOS runs the same
    //    binary and logic, so one iPhone destination covers both.
    //    `-only-testing:ZapTests` keeps the ZapScreenshotUITests capture rig
    //    (also in the scheme's test action) out of the gate.
    // Run before app-unit: a new simulator's first StoreKit test process cannot buy. Its own build folder, so the unit
    // suite's coverage report is not changed by it.
    'storekit-prime': {
      type: 'xcodebuild-test', project: 'Zap.xcodeproj', scheme: 'Zap',
      destination: 'platform=iOS Simulator,name=iPhone 17 Pro', xcodegen: true,
      derivedDataPath: `${process.env.HOME}/Library/Developer/Xcode/DerivedData/soren-zap-prime`,
      extraArgs: ['-only-testing:ZapTests/StoreKitPrimeTests', '-collect-test-diagnostics', 'never'],
      description: 'Opens the local StoreKit store once on a new simulator',
    },

    'app-unit': {
      coverageExclude: ['MillerSuite'], // the shared Player Won package: its own repo tests it (_shared/MillerSuite/Tests)
      coverageFloor: 78, // lowered 2026-12-11 (measured 78.9%): pack purchase UI and the Player Won buy path need a real App Store; pack rules, store, free pick and Suite verification are unit-tested
      type: 'xcodebuild-test',
      project: 'Zap.xcodeproj',
      scheme: 'Zap',
      destination: 'platform=iOS Simulator,name=iPhone 17 Pro',
      platform: 'ios',
      xcodegen: true,
      derivedDataPath: DERIVED_DATA,
      extraArgs: ['-only-testing:ZapTests', ...NO_DIAGNOSTICS],
      description: 'App + Shared/ iMessage logic unit tests (ZapTests on iPhone 17 Pro sim)',
      tags: ['regression'],
    },

    // ── Ultimate Lifetime + Redeem offer code: the ids that must match App Store Connect, the Ultimate-only rule, the card
    //    staying hidden until the store returns the product, and the nine-language copy. Fast; also part of `app-unit`.
    lifetime: {
      type: 'xcodebuild-test',
      project: 'Zap.xcodeproj',
      scheme: 'Zap',
      destination: 'platform=iOS Simulator,name=iPhone 17 Pro',
      platform: 'ios',
      xcodegen: true,
      derivedDataPath: DERIVED_DATA,
      extraArgs: ['-only-testing:ZapTests/LifetimeUnlockTests', '-collect-test-diagnostics', 'never'],
      description: 'Ultimate Lifetime card + offer-code plumbing (LifetimeUnlockTests)',
      tags: ['regression'],
    },

    // ── iOS: a BUILD gate, deliberately not a test gate.
    //
    //    Kept alongside `app-unit` because it builds the whole scheme,
    //    including the ZapMessages iMessage EXTENSION target, which no test
    //    target hosts. (ZapScreenshotUITests is an App Store screenshot capture
    //    rig that asserts nothing, so it is never run as a gate — the
    //    functional UI tests are the separate ZapUITests target, `ui` below.)
    //
    //    The .xcodeproj is gitignored (XcodeGen from project.yml), so
    //    `xcodegen: true` regenerates it when missing.
    ios: {
      type: 'xcodebuild-test',
      action: 'build',
      project: 'Zap.xcodeproj',
      scheme: 'Zap',
      destination: 'platform=iOS Simulator,name=iPhone 17 Pro',
      xcodegen: true,
      derivedDataPath: DERIVED_DATA,
      description: 'iOS build gate (Zap scheme — app + iMessage extension)',
    },

    // ── Functional UI tests (XCUITest, scheme ZapUITests) on iPhone. Drives
    //    every local screen + flow: menu (counts, Game Center trophy/name),
    //    Settings (audio toggles, offline refresh, GC status, version),
    //    category picker, the solo playfield (reveal, card draw: safe flip +
    //    lock, Zap bust, skip, quit), a full solo match → results → Play
    //    Again, Pass N' Play through the handoff to a winner, the answer
    //    timeout, the Play Online lobby (stub player signed in/out — never
    //    taps the GameKit buttons) and the `-zapScene` demo routes the
    //    screenshot rig relies on. The app runs in DEBUG-only UI-test mode
    //    (`-UITestMode YES`: fixture bank, no network, stub Game Center,
    //    wiped defaults, fixed seed — Shared/UITestHooks.swift +
    //    Zap/Debug/UITestFixtures.swift), so nothing here touches real
    //    accounts. Not covered (need real GameKit matches / Messages.app):
    //    the online/realtime game screens, GameKit sheets, the iMessage
    //    extension UI — their logic is unit-tested in app-unit.
    //    Runs on a DEDICATED simulator: the stock "iPhone 17 Pro Max" is
    //    shared by other projects' UI lanes, and another app's test runner
    //    activating on the same device steals focus mid-tap (lost taps,
    //    flaky failures). Create once with:
    //      xcrun simctl create "Zap UI iPhone 17 Pro Max" \
    //        com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max \
    //        com.apple.CoreSimulator.SimRuntime.iOS-27-0
    ui: {
      coverageExclude: ['TetherKit'], // the vendored cross-play package: its own repo tests it
      coverageFloor: 48, // lowered 2026-12-09 (measured 48.6%): online and realtime screens have no UI-test fixture; their logic is unit-tested in app-unit
      type: 'xcodebuild-test',
      project: 'Zap.xcodeproj',
      scheme: 'ZapUITests',
      destination: 'platform=iOS Simulator,name=Zap UI iPhone 17 Pro Max',
      platform: 'ios',
      xcodegen: true,
      derivedDataPath: DERIVED_DATA,
      extraArgs: NO_DIAGNOSTICS,
      description: 'Functional UI tests (ZapUITests on the Zap UI iPhone 17 Pro Max sim)',
      tags: ['regression'],
    },

    // ── The same UI suite on iPad (universal binary, TARGETED_DEVICE_FAMILY
    //    1,2): the menu's ViewThatFits layout, the 2-column grids and the
    //    Settings form sheet. Dedicated simulator for the same reason as
    //    `ui` (and never the "Zap Shots iPad…" capture-rig device):
    //      xcrun simctl create "Zap UI iPad Pro 13-inch (M5)" \
    //        com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB \
    //        com.apple.CoreSimulator.SimRuntime.iOS-27-0
    'review-shot': {
      type: 'xcodebuild-test',
      project: 'Zap.xcodeproj',
      scheme: 'ZapReview',
      destination: 'platform=iOS Simulator,name=Zap UI iPhone 17 Pro Max',
      platform: 'ios',
      xcodegen: true,
      description: 'App Review screenshot of the Ultimate Lifetime purchase, from the StoreKit configuration',
      extraArgs: ['-collect-test-diagnostics', 'never', '-only-testing:ZapUITests/ReviewShotUITests'],
    },
    'ui-ipad': {
      coverageExclude: ['TetherKit'], // the vendored cross-play package: its own repo tests it
      coverageFloor: 48, // lowered 2026-12-09 (measured 48.6%): online and realtime screens have no UI-test fixture; their logic is unit-tested in app-unit
      type: 'xcodebuild-test',
      project: 'Zap.xcodeproj',
      scheme: 'ZapUITests',
      destination: 'platform=iOS Simulator,name=Zap UI iPad Pro 13-inch (M5)',
      platform: 'ios',
      xcodegen: true,
      derivedDataPath: DERIVED_DATA,
      extraArgs: NO_DIAGNOSTICS,
      description: 'Functional UI tests (ZapUITests on the Zap UI iPad Pro 13-inch (M5) sim)',
      tags: ['regression'],
    },

    // ── The OTA content pipeline is plain Node. A syntax gate is cheap and
    //    catches the most common way this breaks (a bad edit to the merge /
    //    compile script shipping malformed packs or a bad manifest).
    'content-tools': {
      type: 'node-check',
      files: ['Tools/'],
      description: 'OTA content pipeline syntax check (Tools/*.mjs)',
    },

    // ── Behavioural tests for the content pipeline (node --test): UUIDv5 ids,
    //    question normalization, dedupe, localized-pack id/correctIndex parity,
    //    merge, canonical JSON — plus repo integrity over the committed
    //    content/: manifest sha256 + questionCount match every hosted pack,
    //    both offline snapshots are byte-identical to the hosted packs, and the
    //    compiled packs are reproducible from their sources. No network.
    'content-tests': {
      type: 'cmd',
      cmd: 'node',
      args: ['--test', 'Tools/tests/*.test.mjs'],
      description: 'Content pipeline + committed content integrity (node --test)',
      tags: ['regression'],
    },

    // NOTE: ZapScreenshotUITests is intentionally NOT declared as a suite.
    // Soren's `run <project>` with no suite names runs EVERY declared suite —
    // there is no "declared but off by default" state — so leaving a capture
    // rig undeclared is the only way to keep it out of the release gate.
    // Capture with scripts/ instead.
  },

  release: { requireGreen: ['core', 'core-coverage', 'app-unit', 'lifetime', 'ios', 'ui', 'ui-ipad', 'content-tools', 'content-tests'] },
};
