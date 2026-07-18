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
    //    QuestionBank OTA layer with its bundled offline snapshot. 35 XCTest
    //    cases, no UI, no simulator, and no network (the bundled pack resource
    //    lets the content tests resolve a bank offline).
    //    Soren has no `swift` runner type, so this rides `cmd`; `swift test`
    //    exits non-zero on failure, which is the signal `cmd` reads.
    core: {
      type: 'cmd',
      cmd: 'swift',
      args: ['test'],
      cwd: 'ZapCore',
      description: 'ZapCore package tests (scoring, seeded RNG, session, content store, achievements)',
      tags: ['regression'],
    },

    // ── iOS: a BUILD gate, deliberately not a test gate.
    //
    //    The `Zap` scheme's test action contains exactly one target —
    //    ZapScreenshotUITests — and that target is an App Store SCREENSHOT
    //    CAPTURE RIG: `testCaptureScene` launches the app into a scene picked
    //    by a launch argument, saves an XCTAttachment, and asserts nothing.
    //    Gating a release on it would report green/red for reasons unrelated to
    //    correctness, so this leg compiles instead — the same pattern Haven
    //    uses for its test-target-less HavenMac scheme. Correctness lives in
    //    `core`; this proves the SwiftUI/SpriteKit app and the ZapMessages
    //    extension still build against it.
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

    // NOTE: ZapScreenshotUITests is intentionally NOT declared as a suite.
    // Soren's `run <project>` with no suite names runs EVERY declared suite —
    // there is no "declared but off by default" state — so leaving a capture
    // rig undeclared is the only way to keep it out of the release gate.
    // Capture with scripts/ instead.
  },

  release: { requireGreen: ['core', 'ios', 'content-tools'] },
};
