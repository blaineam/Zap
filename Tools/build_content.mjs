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
function uuidv5(name) {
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

function sha256Hex(str) {
  return createHash("sha256").update(str, "utf8").digest("hex");
}

function normalizeQuestion(raw, categoryID) {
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

function buildPack(categoryID) {
  const meta = categoryById(categoryID);
  if (!meta) throw new Error(`Unknown category id: ${categoryID}`);
  const srcPath = join(CONTENT, `${categoryID}.json`);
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

function canonicalJSON(pack) {
  // Stable stringify (sorted keys) so the sha256 is reproducible run-to-run.
  return JSON.stringify(pack, Object.keys(pack).length ? undefined : undefined, 0) === ""
    ? ""
    : stableStringify(pack);
}
function stableStringify(value) {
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
    packRefs.push({
      categoryID: cat.id,
      version: pack.version,
      url: `${cat.id}.pack.json`,
      sha256: sha,
      questionCount: pack.questions.length,
    });
    total += pack.questions.length;
    console.log(`✓ ${cat.id.padEnd(14)} ${String(pack.questions.length).padStart(3)} questions  (dropped ${dropped})  v${pack.version}`);
  }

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

// Run directly (node Tools/build_content.mjs) but stay importable.
if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  buildAll();
}
