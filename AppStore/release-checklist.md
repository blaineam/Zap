# Zap — release checklist

## One-time setup (developer.apple.com + App Store Connect)
- [ ] Register App ID `com.blainemiller.zap` with Game Center + App Groups.
- [ ] Register App ID `com.blainemiller.zap.messages` (iMessage extension) with App Groups.
- [ ] Register App Group `group.com.blainemiller.zap`; add to both App IDs.
- [ ] Re-issue provisioning profiles so the App Group + Game Center entitlements sign.
- [ ] Create the app record in App Store Connect (bundle `com.blainemiller.zap`).
- [ ] Create the three leaderboards (see listing.md) with matching IDs.
- [ ] Create the 12 achievements (see listing.md table) with matching IDs.
- [ ] Enable the iMessage app for the extension bundle.
- [ ] Set up ASC API key (.p8) + `ASC_API_KEY_ID` / `ASC_API_ISSUER_ID` env for CI + screenshots.

## Content
- [ ] `node Tools/update_content.mjs` → pulls OpenTDB, merges, compiles packs + manifest + bundled snapshot (one command). Or hand-edit `content/<id>.json` and run `node Tools/build_content.mjs`.
- [ ] Host `content/manifest.json` + `*.pack.json` at the OTA base (wemiller.com/zap-content/).
- [ ] Confirm in-app "Check for new questions" fetches + verifies sha256.

## Build & CI
- [ ] `cd ZapCore && swift test` passes.
- [ ] `xcodegen generate && xcodebuild build -scheme Zap` clean (warnings-as-errors).
- [ ] Xcode Cloud workflow runs `ci_scripts/ci_post_clone.sh` (xcodegen) and archives.
- [ ] `../_shared/local-ci-archive.sh` produces a signed archive + uploads.

## Screenshots
- [ ] `../_shared/update-screenshots.sh --no-upload` → framed iPhone/iPad/iMessage sets.
- [ ] Review, then run without `--no-upload` to push to ASC.

## QA
- [ ] Solo: full match, scoring, bolt + reveal, timeout behaviour.
- [ ] Pass N' Play: handoff privacy screen, alternating turns, winner.
- [ ] Game Center: two accounts, matchmake, identical question order both sides, winner + leaderboard.
- [ ] iMessage: create challenge, take turn, send bubble, recipient takes turn, rematch, anti-tamper.
- [ ] Offline: airplane mode still plays from bundled content.

## Submit
- [ ] Metadata + screenshots from listing.md + screenshots/.
- [ ] App privacy answers (none/tracking; Game Center identifier).
- [ ] Submit for review.

## Launch
- [ ] Publish portfolio page (apps/zap on blaineam.github.io) + add to projects.json.
- [ ] Update CHANGELOG / README.
