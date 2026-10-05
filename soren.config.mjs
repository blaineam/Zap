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
export default {
  name: 'Zap',
  suites: {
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
      args: ['test', '--build-path', '/tmp/soren-zapcore-build'],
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
    'app-unit': {
      type: 'xcodebuild-test',
      project: 'Zap.xcodeproj',
      scheme: 'Zap',
      destination: 'platform=iOS Simulator,name=iPhone 17 Pro',
      platform: 'ios',
      xcodegen: true,
      extraArgs: ['-only-testing:ZapTests'],
      description: 'App + Shared/ iMessage logic unit tests (ZapTests on iPhone 17 Pro sim)',
      tags: ['regression'],
    },

    // ── iOS: a BUILD gate, deliberately not a test gate.
    //
    //    Kept alongside `app-unit` because it builds the whole scheme,
    //    including the ZapMessages iMessage EXTENSION target, which no test
    //    target hosts. (ZapScreenshotUITests is an App Store screenshot capture
    //    rig that asserts nothing, so it is never run as a gate.)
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
      description: 'iOS build gate (Zap scheme — app + iMessage extension)',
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

  release: { requireGreen: ['core', 'core-coverage', 'app-unit', 'ios', 'content-tools', 'content-tests'] },
};
