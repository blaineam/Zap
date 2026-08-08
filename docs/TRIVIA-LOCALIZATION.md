# Trivia content localization

Zap's trivia packs ship in English plus machine-translated packs for the big-8
locales: `de`, `es`, `fr`, `it`, `ja`, `ko`, `pt-BR`, `zh-Hans`. The app picks
the pack matching the device language per category and **falls back to English**
for any category (or any single question) that has no translation.

## How a localized pack stays fair in multiplayer

Question ids are UUIDv5 hashes of the **English** prompt, and both the seeded
match order and the per-question answer shuffle are derived from those ids.
Therefore a localized pack must be structurally identical to its base pack:

* same question ids, in the same order
* same `correctIndex` and the answers array in the same order
  (`answers[i]` is the translation of English `answers[i]`)
* same `version` as the base pack

`Tools/build_content.mjs` **fails the build** if any localized pack violates
this (see `validateLocalizedOutputs`). Two devices playing the same seed in
different languages therefore see the same questions in the same order with the
correct answer in the same slot.

## Pipeline

```
content/<cat>.json                 curated English source (authoring format)
        │  node Tools/build_content.mjs
        ▼
content/<cat>.pack.json            compiled base pack (ids stamped)
        │  node scripts/translate-pack.mjs <cat>        ← AI translation
        ▼
content/i18n/<cat>.<lang>.json     translation sidecar (translation memory,
        │                          keyed by question id; committed)
        │  node Tools/build_content.mjs                 ← merge + validate
        ▼
content/<cat>.<lang>.pack.json     localized pack (hosted for OTA)
ZapCore/Sources/ZapCore/Content/bundled/<cat>.<lang>.json   (offline fallback)
Zap/Resources/content/<cat>.<lang>.json                     (offline fallback)
content/manifest.json              per-pack "localizations" { lang → url/sha }
```

### Translating a category

```sh
node Tools/build_content.mjs                 # make sure base packs are current
node scripts/translate-pack.mjs celebrities  # all 8 languages
node scripts/translate-pack.mjs music --langs de,ja   # subset
node Tools/build_content.mjs                 # compile localized packs + manifest
```

Notes:

* The sidecar is incremental: already-translated ids are skipped, so after a
  content update only new/edited questions cost AI calls. `--force` retranslates.
* Editing an English prompt changes its id → the old sidecar entry is dropped
  and the question is retranslated on the next run. Until then it plays in
  English for that locale (per-question fallback, never a broken pack).
* Translation uses `rocket ai … --provider claude`; the AI is never told which
  answer is correct and is instructed (and validated) to keep the answers
  array length/order. Invalid entries are retried once, then left in English.
* Glossary (never translated): Zap, Game Center, iMessage.
* Category titles are translated once per sidecar (`categoryTitle`).

### Remaining categories

The **celebrities** pack (smallest) is fully translated into all 8 languages as
the pilot. To finish the rest:

```sh
node Tools/build_content.mjs
for c in animals anime baseball basketball bible boardgames books cartoons \
         comics computers entertainment football general geography history \
         hockey math music mythology olympics science soccer sports \
         television vehicles videogames; do
  node scripts/translate-pack.mjs "$c"
done
node Tools/build_content.mjs
./Tools/publish_content.sh   # when ready to ship OTA
```

(Large packs go in batches of 40 questions per AI call; `videogames` (~1200
questions) × 8 languages is the long pole — run it overnight.)

## Runtime behavior (ZapCore)

* `QuestionPack.language` (`nil` = English base pack) + `ContentLanguage`
  normalization: `de-DE → de`, `zh-CN → zh-hans`, `zh-TW → zh-hant`,
  `pt`/`pt-BR → pt-br`, `pt-PT → pt-pt`.
* `ContentStore.offlineBank` groups bundled+cached packs by
  (category, language) and picks the first match in
  `Locale.preferredLanguages` order, ending with English.
* `ContentStore.refresh()` still downloads base packs as before, and
  additionally downloads the best-matching `localizations` variant from the
  manifest (sha256-verified), cached as `<cat>.<lang>.json`. Old app versions
  ignore the new manifest key entirely — the manifest stays
  backward-compatible.

## Portfolio (wemiller.com) side — what must change

The OTA host is the portfolio repo (`~/Documents/scripts/blaineam.github.io`),
serving `apps/zap/content/` at `https://wemiller.com/apps/zap/content/`. It is
plain static hosting; **no structural change is needed**, only new files:

1. Run `./Tools/publish_content.sh` from the Zap repo. Its existing
   `cp content/*.pack.json` glob already picks up the new
   `<cat>.<lang>.pack.json` files, and it copies the updated `manifest.json`
   (whose pack entries now carry the `localizations` map). It auto-bumps the
   manifest version — required for clients to notice.
2. Commit + push the portfolio repo (`git add apps/zap/content …`). GitHub
   Pages (`deploy-pages.yml`) publishes it; no workflow touches `apps/zap`
   (the mirror workflow only syncs blip/glint/haven), so nothing will
   overwrite or delete the localized packs.
3. Cleanup (recommended): `apps/zap/content/` contains iCloud duplicate files
   (`*.pack 2.json`, `manifest 2.json`). They were verified byte-identical to
   their originals and are dead weight being deployed — delete them in the
   portfolio repo. (The Zap repo's bundled copies were already cleaned; the
   build script regenerates those directories from scratch.)
4. Bandwidth/size: each localized pack is roughly the size of its base pack,
   so full 8-language coverage multiplies hosted content ~9×. Still static
   JSON on Pages — fine — but clients only download the one language they use.
