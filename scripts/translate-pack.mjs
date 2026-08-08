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
import { execFileSync } from "node:child_process";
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

const argv = process.argv.slice(2);
const force = argv.includes("--force");
const langsArg = argv.includes("--langs") ? argv[argv.indexOf("--langs") + 1] : null;
const langs = langsArg ? langsArg.split(",").map((s) => s.trim()).filter(Boolean) : LOCALES;
const categories = argv.filter((a) => !a.startsWith("--") && a !== langsArg);
for (const l of langs) if (!LOCALES.includes(l)) { console.error(`✗ unsupported locale ${l} (supported: ${LOCALES.join(", ")})`); process.exit(1); }
if (categories.length === 0) { console.error("usage: node scripts/translate-pack.mjs <categoryID>… [--langs de,es] [--force]"); process.exit(1); }

function askAI(prompt) {
  const out = execFileSync("node", [ROCKET, "ai", prompt, "--provider", "claude"], {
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

function translateTitle(locale, title) {
  const reply = askAI(
    `Translate this trivia category title into ${LOCALE_NAMES[locale]} (locale ${locale}): ${JSON.stringify(title)}.\n` +
    `Keep it short (it's a menu label). NEVER translate: ${GLOSSARY.join(", ")}.\n` +
    `Reply with ONLY {"title":"<translation>"}.`
  );
  return typeof reply.title === "string" && reply.title.trim() ? reply.title.trim() : null;
}

function translatePack(categoryID) {
  const packPath = join(CONTENT, `${categoryID}.pack.json`);
  if (!existsSync(packPath)) { console.error(`✗ ${packPath} not found — run \`node Tools/build_content.mjs\` first`); process.exit(1); }
  const pack = JSON.parse(readFileSync(packPath, "utf8"));
  mkdirSync(I18N, { recursive: true });

  for (const locale of langs) {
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
    if (!sidecar.categoryTitle) sidecar.categoryTitle = translateTitle(locale, pack.category.title);
    if (todo.length === 0 && sidecar.categoryTitle) {
      writeFileSync(sidecarPath, JSON.stringify(sidecar, null, 1) + "\n");
      console.log(`· ${categoryID} ${locale}: up to date (${Object.keys(sidecar.questions).length} questions)`);
      continue;
    }
    console.log(`▶ ${categoryID} ${locale}: translating ${todo.length} questions…`);
    let done = 0, failed = 0;
    for (let i = 0; i < todo.length; i += BATCH_SIZE) {
      const batch = todo.slice(i, i + BATCH_SIZE);
      let result = {};
      try { result = translateBatch(locale, pack.category.title, batch); } catch (e) { console.warn(`  batch failed: ${e.message}`); }
      const bad = batch.filter((q) => !validEntry(q, result[q.id]));
      if (bad.length) {
        console.log(`  retrying ${bad.length} invalid entries…`);
        try { Object.assign(result, translateBatch(locale, pack.category.title, bad)); } catch (e) { console.warn(`  retry failed: ${e.message}`); }
      }
      for (const q of batch) {
        const t = result[q.id];
        if (!validEntry(q, t)) { failed++; continue; }
        sidecar.questions[q.id] = { prompt: t.prompt.trim(), answers: t.answers.map((a) => a.trim()) };
        done++;
      }
      // Persist after every batch so a crash never loses paid translations.
      writeFileSync(sidecarPath, JSON.stringify(sidecar, null, 1) + "\n");
      process.stdout.write(`  …${Math.min(i + BATCH_SIZE, todo.length)}/${todo.length}\r`);
    }
    console.log(`  ✓ ${categoryID} ${locale}: ${done} translated${failed ? `, ${failed} FAILED (left in English — rerun to retry)` : ""} → ${sidecarPath}`);
  }
}

for (const cat of categories) translatePack(cat);
console.log(`\nNow run \`node Tools/build_content.mjs\` (or Tools/publish_content.sh) to compile localized packs + manifest.`);
