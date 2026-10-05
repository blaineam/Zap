// Repo integrity over the COMMITTED content: the hosted manifest must
// describe the hosted packs byte-for-byte (otherwise every OTA client rejects
// the download on sha256), and both offline snapshots must match the hosted
// packs. Read-only; no network.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync, existsSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { sha256Hex, buildPack, buildLocalizedPack, stableStringify, LOCALES } from "../build_content.mjs";
import { CATEGORIES } from "../categories.mjs";

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "../..");
const CONTENT = join(ROOT, "content");
const CORE_BUNDLED = join(ROOT, "ZapCore/Sources/ZapCore/Content/bundled");
const APP_BUNDLED = join(ROOT, "Zap/Resources/content");
const manifest = JSON.parse(readFileSync(join(CONTENT, "manifest.json"), "utf8"));
const read = (p) => readFileSync(p, "utf8");

/** Every hosted pack: { file, categoryID, language|null, ref } */
function hostedPacks() {
  const out = [];
  for (const ref of manifest.packs) {
    out.push({ file: ref.url, categoryID: ref.categoryID, language: null, ref });
    for (const [lang, loc] of Object.entries(ref.localizations ?? {})) {
      out.push({ file: loc.url, categoryID: ref.categoryID, language: lang, ref: loc, base: ref });
    }
  }
  return out;
}

test("manifest is well-formed and lists every shipped category once", () => {
  assert.ok(Number.isInteger(manifest.version) && manifest.version >= 1);
  const ids = manifest.packs.map((p) => p.categoryID);
  assert.equal(new Set(ids).size, ids.length, "duplicate categoryID in manifest");
  const known = new Set(CATEGORIES.map((c) => c.id));
  for (const id of ids) assert.ok(known.has(id), `manifest category ${id} is not in Tools/categories.mjs`);
  assert.ok(ids.length >= 20);
});

test("every manifest URL exists and its sha256 + questionCount match the bytes", () => {
  for (const p of hostedPacks()) {
    const path = join(CONTENT, p.file);
    assert.ok(existsSync(path), `${p.file} referenced by the manifest is missing`);
    const bytes = read(path);
    assert.equal(sha256Hex(bytes), p.ref.sha256, `${p.file}: sha256 does not match manifest (OTA clients would reject it)`);
    const pack = JSON.parse(bytes);
    assert.equal(pack.questions.length, p.ref.questionCount, `${p.file}: questionCount mismatch`);
    assert.equal(pack.category.id, p.categoryID, `${p.file}: category mismatch`);
    assert.equal(pack.language ?? null, p.language, `${p.file}: language mismatch`);
    if (p.base) {
      assert.equal(pack.version, p.base.version, `${p.file}: localized version must equal base`);
      assert.ok(p.ref.translatedCount <= p.ref.questionCount);
      assert.ok(LOCALES.includes(p.language), `${p.file}: unknown locale ${p.language}`);
    } else {
      assert.equal(pack.version, p.ref.version, `${p.file}: version mismatch`);
    }
  }
});

test("no orphaned compiled packs outside the manifest", () => {
  const listed = new Set(hostedPacks().map((p) => p.file));
  const compiled = readdirSync(CONTENT).filter((f) => f.endsWith(".pack.json"));
  for (const f of compiled) assert.ok(listed.has(f), `${f} is compiled but not in manifest.json`);
});

test("ZapCore and app-bundle snapshots are byte-identical to the hosted packs", () => {
  const core = readdirSync(CORE_BUNDLED).filter((f) => f.endsWith(".json")).sort();
  const app = readdirSync(APP_BUNDLED).filter((f) => f.endsWith(".json")).sort();
  assert.deepEqual(app, core, "the two offline snapshots ship different file sets");
  const expected = hostedPacks().map((p) => p.file.replace(/\.pack\.json$/, ".json")).sort();
  assert.deepEqual(core, expected, "offline snapshot does not cover exactly the manifest's packs");
  for (const p of hostedPacks()) {
    const name = p.file.replace(/\.pack\.json$/, ".json");
    const hosted = read(join(CONTENT, p.file));
    assert.equal(read(join(CORE_BUNDLED, name)), hosted, `ZapCore bundled ${name} differs from hosted`);
    assert.equal(read(join(APP_BUNDLED, name)), hosted, `app bundled ${name} differs from hosted`);
  }
});

test("compiled packs are reproducible from content/ sources + i18n sidecars", () => {
  for (const ref of manifest.packs) {
    const built = buildPack(ref.categoryID, CONTENT);
    assert.ok(built, `content/${ref.categoryID}.json missing`);
    assert.equal(stableStringify(built.pack), read(join(CONTENT, ref.url)),
      `${ref.url} is stale — re-run node Tools/build_content.mjs`);
    for (const [lang, loc] of Object.entries(ref.localizations ?? {})) {
      const l = buildLocalizedPack(built.pack, lang, join(CONTENT, "i18n"));
      assert.ok(l, `${loc.url}: sidecar missing`);
      assert.equal(stableStringify(l.pack), read(join(CONTENT, loc.url)), `${loc.url} is stale`);
      assert.equal(l.translated, loc.translatedCount, `${loc.url}: translatedCount drifted`);
    }
  }
});
