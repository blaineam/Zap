// Knox 🦊 audit config for Zap (Electric Trivia) — a SwiftUI + SpriteKit trivia
// duel game for iPhone/iPad. Resolved by `knox audit Zap`. This file lives WITH
// the repo so the audit surface travels with the code.
//
// Zap has no accounts, no credentials, and no payment. But unlike Pinline and
// Tri-Add it is NOT purely local: it has three distinct untrusted inputs, and
// they are the whole reason this config exists.
//
//   1. OTA CONTENT. The app fetches a JSON manifest over HTTPS and downloads
//      question packs from it, verifying each pack's sha256 against the
//      manifest — but the MANIFEST ITSELF is unsigned, so its integrity rests
//      entirely on TLS to a static host. Downloaded packs are cached in
//      Application Support and decoded into the live question bank. Whoever
//      controls that host controls content rendered in the app.
//   2. THE iMESSAGE EXTENSION. A match payload authored by another user is
//      base64 → LZFSE-decompressed → JSONDecoded before the user acts.
//   3. THE REAL-TIME GKMatch PROTOCOL. `RealtimeMessage` carries peer-reported
//      results (`.answer(correct:points:seconds:)`, `.draw(pot:)`) and a host-
//      chosen `.config(seed:totalRounds:)` — i.e. the opponent tells your
//      client both the rules and their own score.

export default {
  project: 'Zap',
  root: '.',

  scope: [
    // ── OTA content: manifest fetch, pack download, sha256 verification, cache
    //    write, and the decode path that turns cached JSON into playable
    //    questions. Note decodePacks() reads whatever JSON sits in the cache
    //    directory — the integrity check happens at download time, not at load.
    'ZapCore/Sources/ZapCore/Content/ContentStore.swift',
    'ZapCore/Sources/ZapCore/Content/ContentManifest.swift',
    'ZapCore/Sources/ZapCore/Content/QuestionBank.swift',

    // ── Peer-authored iMessage payload → match model.
    'Shared/MatchPayloadCodec.swift',
    'Shared/IMessageMatchBridge.swift',
    'ZapMessages',                     // the extension process itself

    // ── The real-time / turn-based protocol and the models a peer can drive:
    //    seed, round index, self-reported correctness and points.
    'ZapCore/Sources/ZapCore/Game/RealtimeProtocol.swift',
    'ZapCore/Sources/ZapCore/Game/GameSession.swift',
    'ZapCore/Sources/ZapCore/Models/Match.swift',
    'ZapCore/Sources/ZapCore/Models/Scoring.swift',
    'ZapCore/Sources/ZapCore/Models/SeededRNG.swift',
    'ZapCore/Sources/ZapCore/Models/Achievements.swift',
    'Zap/Multiplayer',

    // ── The content pipeline that PRODUCES what the app trusts. A bug here
    //    (or a compromised OpenTDB mirror) ships bad content to every user.
    'Tools/build_content.mjs',
    'Tools/update_content.mjs',
    'Tools/mirror_opentdb.mjs',
    'Tools/publish_content.sh',

    // ── Entitlements (App Group between app and Messages extension).
    'Zap/Zap.entitlements',
    'ZapMessages/ZapMessages.entitlements',
  ],

  focusAreas: [
    'input-validation',   // manifest/pack JSON, peer payloads, realtime frames
    'deserialization',
    'data-in-transit',    // OTA fetch: TLS reliance, unsigned manifest, http:// URLs
    'supply-chain',       // the OpenTDB → pack → manifest pipeline
    'business-logic',     // peer-reported scores, host-chosen seed
    'platform',           // App Group, extension sandbox, cache directory
    'privacy',            // no telemetry, no PII — verify that holds
  ],

  threatModel: `
    Zap has no user accounts, no credentials, no keys, and no payment data. It
    does have a real network dependency — an over-the-air question-content
    channel — and two peer-to-peer channels. Those are the audit.

    Attacker capabilities:
      - AN ATTACKER WHO CONTROLS THE CONTENT HOST (compromised static host,
        hijacked DNS, an attacker-supplied --base-url baked into a build, or a
        TLS-terminating middlebox on a device with an attacker-installed root).
        The manifest is fetched over HTTPS and is NOT signed; per-pack sha256
        digests are taken FROM that manifest, so a controlled manifest can
        legitimise any pack it likes. Questions that matter: can a hostile pack
        cause anything worse than bad trivia — unbounded download size, a
        pack whose fields (huge answer arrays, enormous strings, out-of-range
        correct-answer indices, duplicate/absent category ids) crash the bank
        builder or a SwiftUI view; can a pack write outside the intended cache
        directory via an attacker-influenced filename or category id (path
        traversal into Application Support); does resolvePackURL accepting an
        absolute "http://" pack URL let a manifest downgrade an individual pack
        fetch to cleartext; and is the sha256 re-checked when packs are LOADED
        from cache, or only at download (i.e. is a tampered cache file trusted).
      - A MALICIOUS iMESSAGE CORRESPONDENT. An extension parses a payload
        authored entirely by another person before the user acts. The attacker
        controls the MSMessage URL: non-base64, base64 of garbage, an LZFSE
        stream that expands enormously (decompression bomb → memory exhaustion /
        extension jetsam), or JSON decoding to a Match with hostile values
        (negative/huge round counts, out-of-range question or slot indices,
        absurd strings). Is decompressed size bounded before allocation, are
        decoded indices validated before subscripting, does a failed decode fail
        CLOSED.
      - A MALICIOUS GAME CENTER OPPONENT on the real-time channel. RealtimeMessage
        is explicitly self-reporting: the peer sends .answer(correct:points:)
        and .draw(slots:busted:pot:) about their OWN turn, and the "host"
        (lexically-smaller game id) unilaterally sends .config(categoryID:
        seed:totalRounds:). So a peer can claim arbitrary points, claim a
        never-busted draw, choose an absurd totalRounds or a category id that
        does not exist in the local bank, or send frames out of order / for a
        round that is not in progress. What matters is not that they can inflate
        their own displayed score (accepted below) but whether those frames can
        crash the local client, drive it into an unrecoverable state, or land in
        a Game Center leaderboard / achievement submission.
      - A LOCAL TAMPERER editing the Application Support cache or App Group
        defaults on their own device.
      - NOT in scope: a Zap application server (there is none — the content host
        is a static file host), Apple's Game Center / iMessage infrastructure,
        and the accuracy of third-party trivia content itself.

    Trust boundaries:
      - The app ↔ the content host. TLS is the only integrity control on the
        manifest; the per-pack sha256 chains from it, not to a signing key.
      - The app ↔ the OTA cache directory in Application Support (content that
        was verified once, then re-read later).
      - The Messages extension process ↔ the sender's payload.
      - The app ↔ a Game Center peer over GKMatch / GKTurnBasedMatch.

    Crown jewels (modest, and stated honestly):
      - Availability + memory safety of the app and the Messages extension when
        parsing hostile content — remotely triggerable by anyone who can message
        the user or who controls the content host.
      - Integrity of the OTA content channel: an attacker should not be able to
        put arbitrary text in front of the user's eyes, and definitely should
        not be able to write outside the cache directory.
      - Integrity of the seeded-determinism contract (both clients derive the
        same question order from a shared seed) and of anything submitted to
        Game Center leaderboards and the 12 achievements.
      - The absence of data exfiltration: outbound traffic should be the content
        fetch and nothing else.
  `,

  acceptedRisks: [
    { id: 'accepted.no-payload-encryption', note: 'iMessage match payloads ride in the MSMessage URL as plain base64/LZFSE with no encryption or signature. By design: iMessage encrypts the transport, the content is trivia state, and there is no key infrastructure. Do NOT flag "match state is unauthenticated" alone — flag where a crafted payload can crash, exhaust memory, corrupt the cache/shared state, or escalate beyond the current match.' },
    { id: 'accepted.opponent-reports-own-score', note: 'The real-time protocol is self-reporting by design (no authoritative server); a peer can lie about their own answer being correct. Accepted for their OWN displayed score. NOT accepted, and worth flagging, if a peer-supplied value reaches the local player\'s score, a Game Center leaderboard/achievement submission, an array subscript, or an allocation size.' },
    { id: 'accepted.questions-not-secret', note: 'The bundled + OTA question packs are shipped in the app bundle and cached in cleartext; a determined player can read the answers off their own device. Deliberate — questions are public trivia and both clients derive question order from a shared seed precisely so questions never need to cross the wire. Do not flag "answers stored in plaintext".' },
    { id: 'accepted.static-content-host', note: 'Content is served from a plain static host with no auth and no signing key; the integrity story is HTTPS + the per-pack sha256 listed in the manifest. Introducing a signing key is a known, deliberate non-goal for a $-free static pipeline. Flag the CONSEQUENCES of a hostile manifest (parser crashes, path traversal, cleartext downgrade, unbounded download, unverified cache reload) rather than restating that the manifest is unsigned.' },
    { id: 'accepted.local-cache-tamperable', note: 'The Application Support pack cache is readable and writable by the device owner. Self-cheating locally is accepted; a tampered cache reaching a leaderboard submission, or a cache write escaping its directory, is not.' },
    { id: 'accepted.no-backend-no-accounts', note: 'Zap ships no application server, no accounts, and no telemetry. Findings presupposing auth, sessions, or a backend do not apply. If you find code sending data off-device beyond the content fetch and Game Center/iMessage, flag it loudly.' },
  ],

  contextDocs: ['README.md'],
};
