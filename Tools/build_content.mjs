#!/usr/bin/env node
// Build the Zap question packs + manifest from the curated source files.
//
// Source of truth: content/<categoryID>.json — a human-friendly authoring
// format. Each question may omit `id`/`categoryID`; this tool stamps a
// DETERMINISTIC UUIDv5 from the prompt so editing content never reshuffles
// existing ids (which would break a deterministic match order mid-update).
//
// Authoring format (content/<id>.json):
//   {
//     "version": 1,
//     "questions": [
//       { "prompt": "...", "answers": ["a","b","c","d"], "correct": 0, "difficulty": "easy" },
//       { "prompt": "...", "answers": ["True","False"], "correct": "True" }
//     ]
//   }
//
// Outputs (full QuestionPack shape that ZapCore decodes):
//   * content/<id>.pack.json          (compiled pack — committed, hosted for OTA)
//   * content/manifest.json           (ContentManifest — committed, hosted for OTA)
//   * ZapCore/Sources/ZapCore/Content/bundled/<id>.json   (offline fallback)
//   * Zap/Resources/content/<id>.json (app-bundle offline fallback)
//
// Usage:  node Tools/build_content.mjs [--manifest-version N] [--base-url URL]
import { createHash } from "node:crypto";
import { readFileSync, writeFileSync, mkdirSync, readdirSync, existsSync, rmSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { CATEGORIES, categoryById } from "./categories.mjs";

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const CONTENT = join(ROOT, "content");
const BUNDLED = join(ROOT, "ZapCore/Sources/ZapCore/Content/bundled");
const APP_BUNDLED = join(ROOT, "Zap/Resources/content");

const args = process.argv.slice(2);
const manifestVersion = Number(getArg("--manifest-version", "1"));
// Default OTA base: hosted under the Zap app's own dir on the portfolio (kept
// off the site root). Override with --base-url for GitHub raw.
const baseURL = getArg("--base-url", "https://wemiller.com/apps/zap/content/");

function getArg(flag, dflt) {
  const i = args.indexOf(flag);
  return i >= 0 && args[i + 1] ? args[i + 1] : dflt;
}

// Deterministic UUIDv5 (RFC 4122) — namespace + name(prompt) → stable id.
const NAMESPACE = "1b671a64-40d5-491e-99b0-da01ff1f3341"; // arbitrary fixed namespace
export function uuidv5(name) {
  const nsBytes = uuidToBytes(NAMESPACE);
  const nameBytes = Buffer.from(name, "utf8");
  const hash = createHash("sha1").update(Buffer.concat([nsBytes, nameBytes])).digest();
  const bytes = hash.subarray(0, 16);
  bytes[6] = (bytes[6] & 0x0f) | 0x50; // version 5
  bytes[8] = (bytes[8] & 0x3f) | 0x80; // RFC 4122 variant
  return bytesToUuid(bytes).toUpperCase();
}
function uuidToBytes(uuid) {
  const hex = uuid.replace(/-/g, "");
  const b = Buffer.alloc(16);
  for (let i = 0; i < 16; i++) b[i] = parseInt(hex.substr(i * 2, 2), 16);
  return b;
}
function bytesToUuid(b) {
  const h = [...b].map((x) => x.toString(16).padStart(2, "0"));
  return `${h.slice(0, 4).join("")}-${h.slice(4, 6).join("")}-${h.slice(6, 8).join("")}-${h
    .slice(8, 10)
    .join("")}-${h.slice(10, 16).join("")}`;
}

export function sha256Hex(str) {
  return createHash("sha256").update(str, "utf8").digest("hex");
}

export function normalizeQuestion(raw, categoryID) {
  const prompt = String(raw.prompt || "").trim();
  const answers = (raw.answers || []).map((a) => String(a).trim()).filter(Boolean);
  let correctIndex;
  if (typeof raw.correct === "number") correctIndex = raw.correct;
  else correctIndex = answers.findIndex((a) => a === String(raw.correct).trim());
  const difficulty = ["easy", "medium", "hard"].includes(raw.difficulty) ? raw.difficulty : "medium";
  const valid =
    prompt.length > 0 &&
    answers.length >= 2 &&
    answers.length <= 4 &&
    correctIndex >= 0 &&
    correctIndex < answers.length;
  return {
    valid,
    question: {
      id: uuidv5(`${categoryID}::${prompt}`),
      categoryID,
      prompt,
      answers,
      correctIndex,
      difficulty,
    },
  };
}

// `contentDir` is a test seam (defaults to the repo's content/).
export function buildPack(categoryID, contentDir = CONTENT) {
  const meta = categoryById(categoryID);
  if (!meta) throw new Error(`Unknown category id: ${categoryID}`);
  const srcPath = join(contentDir, `${categoryID}.json`);
  if (!existsSync(srcPath)) return null;
  const src = JSON.parse(readFileSync(srcPath, "utf8"));
  const version = Number(src.version || 1);
  const seen = new Set();
  const questions = [];
  let dropped = 0;
  for (const raw of src.questions || []) {
    const { valid, question } = normalizeQuestion(raw, categoryID);
    if (!valid) { dropped++; continue; }
    if (seen.has(question.id)) { dropped++; continue; } // dedupe by prompt
    seen.add(question.id);
    questions.push(question);
  }
  const pack = {
    category: { id: meta.id, title: meta.title, symbol: meta.symbol, accentHex: meta.accentHex },
    version,
    questions,
  };
  return { pack, dropped };
}

// Locales we ship translated packs for. Sidecar translation memory lives in
// content/i18n/<cat>.<lang>.json (produced by scripts/translate-pack.mjs);
// this build merges each sidecar over the base pack per-question so a
// localized pack ALWAYS has the exact same question ids / answer order /
// correctIndex as its base pack — untranslated questions ride along in
// English. That id parity is what keeps seeded multiplayer question order and
// the deterministic answer shuffle identical across devices in different
// languages.
export const LOCALES = ["de", "es", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans"];
const I18N = join(CONTENT, "i18n");

// `i18nDir` is a test seam (defaults to the repo's content/i18n/).
export function buildLocalizedPack(basePack, locale, i18nDir = I18N) {
  const sidecarPath = join(i18nDir, `${basePack.category.id}.${locale}.json`);
  if (!existsSync(sidecarPath)) return null;
  let sidecar;
  try { sidecar = JSON.parse(readFileSync(sidecarPath, "utf8")); }
  catch { console.warn(`  ✗ ${sidecarPath} is not valid JSON — skipped`); return null; }
  const memory = sidecar.questions || {};
  let translated = 0;
  const questions = basePack.questions.map((q) => {
    const t = memory[q.id];
    // Structure guard: a usable translation keeps the answer count (order is
    // by-construction: answers[i] translates answers[i]) so correctIndex
    // still points at the correct answer. Anything else → English fallback.
    const usable =
      t && typeof t.prompt === "string" && t.prompt.trim() &&
      Array.isArray(t.answers) && t.answers.length === q.answers.length &&
      t.answers.every((a) => typeof a === "string" && a.trim());
    if (!usable) return q;
    translated++;
    return { ...q, prompt: t.prompt.trim(), answers: t.answers.map((a) => a.trim()) };
  });
  if (translated === 0) return null;
  return {
    pack: {
      category: { ...basePack.category, title: (sidecar.categoryTitle || "").trim() || basePack.category.title },
      version: basePack.version, // localized pack version tracks the base pack
      language: locale,
      questions,
    },
    translated,
  };
}

export function canonicalJSON(pack) {
  // Stable stringify (sorted keys) so the sha256 is reproducible run-to-run.
  return JSON.stringify(pack, Object.keys(pack).length ? undefined : undefined, 0) === ""
    ? ""
    : stableStringify(pack);
}
export function stableStringify(value) {
  if (Array.isArray(value)) return `[${value.map(stableStringify).join(",")}]`;
  if (value && typeof value === "object") {
    return `{${Object.keys(value)
      .sort()
      .map((k) => `${JSON.stringify(k)}:${stableStringify(value[k])}`)
      .join(",")}}`;
  }
  return JSON.stringify(value);
}

export function buildAll(opts = {}) {
  const mVersion = opts.manifestVersion ?? manifestVersion;
  const base = opts.baseURL ?? baseURL;
  mkdirSync(BUNDLED, { recursive: true });
  mkdirSync(APP_BUNDLED, { recursive: true });
  // Clean stale bundled packs.
  for (const dir of [BUNDLED, APP_BUNDLED]) {
    for (const f of existsSync(dir) ? readdirSync(dir) : []) {
      if (f.endsWith(".json")) rmSync(join(dir, f));
    }
  }

  const packRefs = [];
  let total = 0;
  for (const cat of CATEGORIES) {
    const built = buildPack(cat.id);
    if (!built) {
      console.warn(`· skip ${cat.id} (no content/${cat.id}.json)`);
      continue;
    }
    const { pack, dropped } = built;
    if (pack.questions.length === 0) {
      console.warn(`· skip ${cat.id} (0 questions — not shipped)`);
      continue; // never ship an empty/unplayable category
    }
    const json = stableStringify(pack);
    const sha = sha256Hex(json);
    // Compiled pack for hosting/OTA.
    writeFileSync(join(CONTENT, `${cat.id}.pack.json`), json);
    // Offline fallbacks.
    writeFileSync(join(BUNDLED, `${cat.id}.json`), json);
    writeFileSync(join(APP_BUNDLED, `${cat.id}.json`), json);
    // Localized variants (only for categories with a translation sidecar).
    // Stale localized outputs are removed first so a deleted sidecar can't
    // leave an orphaned pack behind.
    const localizations = {};
    const locNotes = [];
    for (const locale of LOCALES) {
      const outName = `${cat.id}.${locale}.pack.json`;
      const outPath = join(CONTENT, outName);
      const built = buildLocalizedPack(pack, locale);
      if (!built) {
        if (existsSync(outPath)) rmSync(outPath);
        continue;
      }
      const locJSON = stableStringify(built.pack);
      writeFileSync(outPath, locJSON);
      writeFileSync(join(BUNDLED, `${cat.id}.${locale}.json`), locJSON);
      writeFileSync(join(APP_BUNDLED, `${cat.id}.${locale}.json`), locJSON);
      localizations[locale] = {
        url: outName,
        sha256: sha256Hex(locJSON),
        questionCount: built.pack.questions.length,
        translatedCount: built.translated,
      };
      locNotes.push(`${locale}:${built.translated}/${built.pack.questions.length}`);
    }

    packRefs.push({
      categoryID: cat.id,
      version: pack.version,
      url: `${cat.id}.pack.json`,
      sha256: sha,
      questionCount: pack.questions.length,
      ...(Object.keys(localizations).length ? { localizations } : {}),
    });
    total += pack.questions.length;
    console.log(`✓ ${cat.id.padEnd(14)} ${String(pack.questions.length).padStart(3)} questions  (dropped ${dropped})  v${pack.version}${locNotes.length ? `  [${locNotes.join(" ")}]` : ""}`);
  }

  // Safety net: re-read every localized pack we just wrote and assert it is
  // structurally identical to its base pack (same ids in the same order, same
  // correctIndex, same answer counts). A translation that broke which answer
  // is correct MUST fail the build, not ship.
  validateLocalizedOutputs(packRefs);

  const manifest = {
    version: mVersion,
    generatedAt: new Date().toISOString().replace(/\.\d+Z$/, "Z"),
    packs: packRefs,
  };
  // Note: manifest URLs are relative to the manifest's own directory; the host
  // serves content/ at baseURL so relative pack URLs resolve correctly.
  manifest.baseURL = base;
  writeFileSync(join(CONTENT, "manifest.json"), JSON.stringify(manifest, null, 2));
  console.log(`\nManifest v${mVersion}: ${packRefs.length} packs, ${total} questions → content/manifest.json`);
  console.log(`Bundled snapshot → ZapCore + Zap/Resources. OTA base: ${base}`);
  return { packs: packRefs.length, questions: total };
}

function validateLocalizedOutputs(packRefs) {
  let checked = 0;
  for (const ref of packRefs) {
    if (!ref.localizations) continue;
    const base = JSON.parse(readFileSync(join(CONTENT, `${ref.categoryID}.pack.json`), "utf8"));
    for (const [locale, loc] of Object.entries(ref.localizations)) {
      const l10n = JSON.parse(readFileSync(join(CONTENT, loc.url), "utf8"));
      const fail = (msg) => { throw new Error(`localized pack ${loc.url} ${msg}`); };
      if (l10n.category.id !== base.category.id) fail("changed category id");
      if (l10n.language !== locale) fail(`has language ${JSON.stringify(l10n.language)}, expected ${locale}`);
      if (l10n.version !== base.version) fail("version drifted from base pack");
      if (l10n.questions.length !== base.questions.length) fail("question count differs from base pack");
      for (let i = 0; i < base.questions.length; i++) {
        const b = base.questions[i], t = l10n.questions[i];
        if (t.id !== b.id) fail(`question ${i}: id mismatch (${t.id} vs ${b.id})`);
        if (t.correctIndex !== b.correctIndex) fail(`question ${b.id}: correctIndex changed`);
        if (t.answers.length !== b.answers.length) fail(`question ${b.id}: answer count changed`);
        if (t.difficulty !== b.difficulty) fail(`question ${b.id}: difficulty changed`);
        if (!t.prompt.trim() || t.answers.some((a) => !a.trim())) fail(`question ${b.id}: empty prompt/answer`);
      }
      checked++;
    }
  }
  if (checked) console.log(`✓ validated ${checked} localized packs (id order / correctIndex / answer counts match base)`);
}

// Run directly (node Tools/build_content.mjs) but stay importable.
if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  buildAll();
}
