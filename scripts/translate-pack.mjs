#!/usr/bin/env node
// Machine-translate a trivia pack's questions + answers into the big-8
// locales via the rocket AI CLI, preserving ids / structure / correct-answer
// mapping EXACTLY.
//
// Usage:
//   node scripts/translate-pack.mjs <categoryID> [more categoryIDs…]
//       [--langs de,es,…]   only these locales (default: all 8)
//       [--force]           retranslate everything, ignoring the sidecar cache
//
// Flow:
//   * Reads the compiled base pack content/<cat>.pack.json (run
//     `node Tools/build_content.mjs` first) — NOT the curated source, because
//     ids are stamped from the ENGLISH prompt and must be identical in every
//     language or seeded multiplayer question order breaks.
//   * Translations are stored as sidecars in content/i18n/<cat>.<lang>.json:
//         { "language": "de", "categoryTitle": "…",
//           "questions": { "<id>": { "prompt": "…", "answers": [ … ] } } }
//     The sidecar is incremental translation memory: already-translated ids
//     are skipped on later runs, so a content update only translates the new
//     or edited (id-changed) questions.
//   * `node Tools/build_content.mjs` then merges sidecars into shippable
//     localized packs (<cat>.<lang>.pack.json + bundled copies + manifest
//     `localizations` entries), falling back to English per-question for any
//     id the sidecar doesn't cover.
//
// Guardrails (validated per question, retried once, else left untranslated):
//   * answers array keeps the SAME length and the SAME order as English —
//     answers[i] must be the translation of English answers[i], so
//     `correctIndex` keeps pointing at the correct answer. The AI is never
//     shown which answer is correct, and never asked to reorder.
//   * prompt + every answer non-empty; proper nouns in the glossary kept.
//
// Languages run CONCURRENTLY (default 4 at a time, --concurrency N to tune);
// batches within a language stay sequential and each language writes only its
// own sidecar file, so interrupting at any point never loses a landed batch.
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { readFileSync, writeFileSync, mkdirSync, existsSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const CONTENT = join(ROOT, "content");
const I18N = join(CONTENT, "i18n");
const ROCKET = join(ROOT, "../_shared/rocket/rocket.mjs");

export const LOCALES = ["de", "es", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans"];
const LOCALE_NAMES = {
  de: "German", es: "Spanish (Spain)", fr: "French", it: "Italian",
  ja: "Japanese", ko: "Korean", "pt-BR": "Brazilian Portuguese",
  "zh-Hans": "Simplified Chinese",
};
const GLOSSARY = ["Zap", "Game Center", "iMessage"];
const BATCH_SIZE = 40;
const execFileAsync = promisify(execFile);

const argv = process.argv.slice(2);
const force = argv.includes("--force");
const langsArg = argv.includes("--langs") ? argv[argv.indexOf("--langs") + 1] : null;
const langs = langsArg ? langsArg.split(",").map((s) => s.trim()).filter(Boolean) : LOCALES;
const concArg = argv.includes("--concurrency") ? argv[argv.indexOf("--concurrency") + 1] : null;
const CONCURRENCY = Math.max(1, Number(concArg) || 4);
const categories = argv.filter((a) => !a.startsWith("--") && a !== langsArg && a !== concArg);
for (const l of langs) if (!LOCALES.includes(l)) { console.error(`✗ unsupported locale ${l} (supported: ${LOCALES.join(", ")})`); process.exit(1); }
if (categories.length === 0) { console.error("usage: node scripts/translate-pack.mjs <categoryID>… [--langs de,es] [--force]"); process.exit(1); }

async function askAI(prompt) {
  const { stdout: out } = await execFileAsync("node", [ROCKET, "ai", prompt, "--provider", "claude"], {
    encoding: "utf8", maxBuffer: 64 * 1024 * 1024, cwd: dirname(ROCKET),
  });
  const start = out.indexOf("{");
  const end = out.lastIndexOf("}");
  if (start < 0 || end < 0) throw new Error(`AI reply had no JSON object:\n${out.slice(0, 400)}`);
  return JSON.parse(out.slice(start, end + 1));
}

function validEntry(base, t) {
  return (
    t && typeof t.prompt === "string" && t.prompt.trim().length > 0 &&
    Array.isArray(t.answers) && t.answers.length === base.answers.length &&
    t.answers.every((a) => typeof a === "string" && a.trim().length > 0)
  );
}

function translateBatch(locale, catTitle, batch) {
  // batch: [{id, prompt, answers}] → { "<id>": {prompt, answers} }
  const input = {};
  for (const q of batch) input[q.id] = { prompt: q.prompt, answers: q.answers };
  const prompt = [
    `Translate these trivia questions (category: "${catTitle}") from English into ${LOCALE_NAMES[locale]} (locale ${locale}).`,
    `Rules:`,
    `- For each entry translate "prompt" and EVERY string in "answers".`,
    `- CRITICAL: keep the "answers" array the SAME length and the SAME ORDER — answers[i] in your output must be the translation of answers[i] in the input. Never reorder, merge, add, or drop answers.`,
    `- Translate each answer on its own so wrong answers stay wrong and distinct; do not "fix" factually wrong options.`,
    `- Keep proper nouns as commonly written in ${LOCALE_NAMES[locale]} (use the locale's conventional exonym/transliteration when one exists, otherwise keep the original). NEVER translate: ${GLOSSARY.join(", ")}.`,
    `- Keep numbers, units, dates, and quoted titles accurate; use the locale's official title for works widely released there, otherwise keep the original title.`,
    `- "True"/"False" answers become the locale's standard true/false quiz words.`,
    `- Reply with ONLY a JSON object of the same shape, keyed by the same ids. No commentary, no markdown fences.`,
    `Input JSON:`,
    JSON.stringify(input),
  ].join("\n");
  return askAI(prompt);
}

async function translateTitle(locale, title) {
  const reply = await askAI(
    `Translate this trivia category title into ${LOCALE_NAMES[locale]} (locale ${locale}): ${JSON.stringify(title)}.\n` +
    `Keep it short (it's a menu label). NEVER translate: ${GLOSSARY.join(", ")}.\n` +
    `Reply with ONLY {"title":"<translation>"}.`
  );
  return typeof reply.title === "string" && reply.title.trim() ? reply.title.trim() : null;
}

async function translateLocale(pack, categoryID, locale) {
  const sidecarPath = join(I18N, `${categoryID}.${locale}.json`);
  const sidecar = !force && existsSync(sidecarPath)
    ? JSON.parse(readFileSync(sidecarPath, "utf8"))
    : { language: locale, categoryTitle: null, questions: {} };
  sidecar.language = locale;
  sidecar.questions ||= {};

  // Drop sidecar entries whose id vanished from the base pack (question
  // removed, or prompt edited → new id) so the file doesn't hoard staleness.
  const liveIDs = new Set(pack.questions.map((q) => q.id));
  for (const id of Object.keys(sidecar.questions)) if (!liveIDs.has(id)) delete sidecar.questions[id];

  const todo = pack.questions.filter((q) => !sidecar.questions[q.id]);
  if (!sidecar.categoryTitle) {
    // A failed title call must not kill the run — leave it null (English
    // title fallback at build time) and the next run retries it.
    try { sidecar.categoryTitle = await translateTitle(locale, pack.category.title); }
    catch (e) { console.warn(`  ${locale} title failed: ${e.message.slice(0, 200)}`); }
  }
  if (todo.length === 0 && sidecar.categoryTitle) {
    writeFileSync(sidecarPath, JSON.stringify(sidecar, null, 1) + "\n");
    console.log(`· ${categoryID} ${locale}: up to date (${Object.keys(sidecar.questions).length} questions)`);
    return;
  }
  console.log(`▶ ${categoryID} ${locale}: translating ${todo.length} questions…`);
  let done = 0, failed = 0;
  for (let i = 0; i < todo.length; i += BATCH_SIZE) {
    const batch = todo.slice(i, i + BATCH_SIZE);
    let result = {};
    try { result = await translateBatch(locale, pack.category.title, batch); } catch (e) { console.warn(`  ${locale} batch failed: ${e.message.slice(0, 200)}`); }
    const bad = batch.filter((q) => !validEntry(q, result[q.id]));
    if (bad.length) {
      console.log(`  ${locale}: retrying ${bad.length} invalid entries…`);
      try { Object.assign(result, await translateBatch(locale, pack.category.title, bad)); } catch (e) { console.warn(`  ${locale} retry failed: ${e.message.slice(0, 200)}`); }
    }
    for (const q of batch) {
      const t = result[q.id];
      if (!validEntry(q, t)) { failed++; continue; }
      sidecar.questions[q.id] = { prompt: t.prompt.trim(), answers: t.answers.map((a) => a.trim()) };
      done++;
    }
    // Persist after every batch so a crash never loses paid translations.
    writeFileSync(sidecarPath, JSON.stringify(sidecar, null, 1) + "\n");
    console.log(`  ${categoryID} ${locale}: ${Math.min(i + BATCH_SIZE, todo.length)}/${todo.length}`);
  }
  console.log(`  ✓ ${categoryID} ${locale}: ${done} translated${failed ? `, ${failed} FAILED (left in English — rerun to retry)` : ""}`);
}

async function translatePack(categoryID) {
  const packPath = join(CONTENT, `${categoryID}.pack.json`);
  if (!existsSync(packPath)) { console.error(`✗ ${packPath} not found — run \`node Tools/build_content.mjs\` first`); process.exit(1); }
  const pack = JSON.parse(readFileSync(packPath, "utf8"));
  mkdirSync(I18N, { recursive: true });

  // Language pool: up to CONCURRENCY locales in flight; batches within a
  // locale stay sequential and each locale owns its sidecar file.
  const queue = [...langs];
  const workers = Array.from({ length: Math.min(CONCURRENCY, queue.length) }, async () => {
    for (let locale = queue.shift(); locale; locale = queue.shift()) {
      // One locale crashing (rate limit, transient CLI failure) must not take
      // down the other workers — its landed batches are on disk and a rerun
      // resumes the rest.
      try { await translateLocale(pack, categoryID, locale); }
      catch (e) { process.exitCode = 1; console.error(`✗ ${categoryID} ${locale} aborted: ${e.message.slice(0, 300)} — rerun to resume`); }
    }
  });
  await Promise.all(workers);
}

for (const cat of categories) await translatePack(cat);
console.log(`\nNow run \`node Tools/build_content.mjs\` (or Tools/publish_content.sh) to compile localized packs + manifest.`);
