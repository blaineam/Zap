#!/usr/bin/env node
// Machine-translate a trivia pack's questions + answers into the big-8
// locales via the rocket AI CLI, preserving ids / structure / correct-answer
// mapping EXACTLY.
//
// Usage:
//   node scripts/translate-pack.mjs <categoryID> [more categoryIDs…]
//       [--langs de,es,…]   only these locales (default: all 8)
//       [--force]           retranslate everything, ignoring the sidecar cache
//       [--provider claude|apple|grok]  AI provider (default: grok)
//       [--concurrency N]   locales in flight (default: 4)
//       [--batch-size N]    questions per AI call (default: 40)
//       [--model <id>]      grok model id (default: grok-4-1-fast-non-reasoning)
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
import { homedir } from "node:os";

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const CONTENT = join(ROOT, "content");
const I18N = join(CONTENT, "i18n");
const ROCKET = join(ROOT, "../_shared/rocket/rocket.mjs");
const HOME = homedir();

export const LOCALES = ["de", "es", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans"];
const LOCALE_NAMES = {
  de: "German", es: "Spanish (Spain)", fr: "French", it: "Italian",
  ja: "Japanese", ko: "Korean", "pt-BR": "Brazilian Portuguese",
  "zh-Hans": "Simplified Chinese",
};
const GLOSSARY = ["Zap", "Game Center", "iMessage"];
const PROVIDERS = ["claude", "apple", "grok"];
const execFileAsync = promisify(execFile);

const argv = process.argv.slice(2);
const force = argv.includes("--force");
const langsArg = argv.includes("--langs") ? argv[argv.indexOf("--langs") + 1] : null;
const langs = langsArg ? langsArg.split(",").map((s) => s.trim()).filter(Boolean) : LOCALES;
const concArg = argv.includes("--concurrency") ? argv[argv.indexOf("--concurrency") + 1] : null;
const CONCURRENCY = Math.max(1, Number(concArg) || 4);
const providerArg = argv.includes("--provider") ? argv[argv.indexOf("--provider") + 1] : "grok";
const PROVIDER = String(providerArg || "grok");
const batchArg = argv.includes("--batch-size") ? argv[argv.indexOf("--batch-size") + 1] : null;
const BATCH_SIZE = Math.max(1, Number(batchArg) || 40);
const modelArg = argv.includes("--model") ? argv[argv.indexOf("--model") + 1] : null;
const GROK_MODEL = String(modelArg || process.env.ZAP_GROK_MODEL || "grok-4-1-fast-non-reasoning");
const flagValues = new Set([langsArg, concArg, providerArg, batchArg, modelArg].filter(Boolean));
const categories = argv.filter((a) => !a.startsWith("--") && !flagValues.has(a));
for (const l of langs) if (!LOCALES.includes(l)) { console.error(`✗ unsupported locale ${l} (supported: ${LOCALES.join(", ")})`); process.exit(1); }
if (!PROVIDERS.includes(PROVIDER)) { console.error(`✗ unsupported provider ${PROVIDER} (supported: ${PROVIDERS.join(", ")})`); process.exit(1); }
if (categories.length === 0) {
  console.error("usage: node scripts/translate-pack.mjs <categoryID>… [--langs de,es] [--force] [--provider grok|claude|apple] [--batch-size N] [--model id]");
  process.exit(1);
}

function parseJSONObject(text) {
  // Strip markdown fences and control chars that break JSON.parse.
  let s = String(text || "").replace(/```(?:json)?/gi, "").replace(/```/g, "");
  // eslint-disable-next-line no-control-regex
  s = s.replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F]/g, " ");
  const start = s.indexOf("{");
  if (start < 0) throw new Error(`AI reply had no JSON object:\n${s.slice(0, 400)}`);
  // Brace-scan the first complete object so trailing commentary / second objects don't break parse.
  let depth = 0;
  let inStr = false;
  let esc = false;
  let end = -1;
  for (let i = start; i < s.length; i++) {
    const ch = s[i];
    if (inStr) {
      if (esc) esc = false;
      else if (ch === "\\") esc = true;
      else if (ch === "\"") inStr = false;
      continue;
    }
    if (ch === "\"") { inStr = true; continue; }
    if (ch === "{") depth++;
    else if (ch === "}") {
      depth--;
      if (depth === 0) { end = i; break; }
    }
  }
  if (end < 0) throw new Error(`AI reply had incomplete JSON object:\n${s.slice(0, 400)}`);
  return JSON.parse(s.slice(start, end + 1));
}

function loadGrokToken() {
  if (process.env.XAI_API_KEY) return process.env.XAI_API_KEY;
  if (process.env.GROK_API_KEY) return process.env.GROK_API_KEY;
  const authPath = join(HOME || "", ".grok", "auth.json");
  if (!existsSync(authPath)) throw new Error("no XAI_API_KEY and ~/.grok/auth.json missing");
  const auth = JSON.parse(readFileSync(authPath, "utf8"));
  const entry = Object.values(auth).find((v) => v && typeof v === "object" && v.key);
  if (!entry?.key) throw new Error("no usable token in ~/.grok/auth.json");
  return entry.key;
}

async function askGrok(prompt) {
  const token = loadGrokToken();
  const body = {
    model: GROK_MODEL,
    temperature: 0.2,
    messages: [
      {
        role: "system",
        content: "You are a precise localization engine. Reply with ONLY a single valid JSON object. No markdown fences, no commentary, no trailing text.",
      },
      { role: "user", content: prompt },
    ],
  };
  const res = await fetch("https://api.x.ai/v1/chat/completions", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${token}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(body),
  });
  const raw = await res.text();
  if (!res.ok) throw new Error(`grok HTTP ${res.status}: ${raw.slice(0, 300)}`);
  let content;
  try {
    content = JSON.parse(raw)?.choices?.[0]?.message?.content;
  } catch {
    throw new Error(`grok envelope not JSON: ${raw.slice(0, 300)}`);
  }
  if (typeof content !== "string") throw new Error(`grok empty content: ${raw.slice(0, 300)}`);
  return parseJSONObject(content);
}

async function askRocket(prompt) {
  const { stdout: out } = await execFileAsync("node", [ROCKET, "ai", prompt, "--provider", PROVIDER], {
    encoding: "utf8", maxBuffer: 64 * 1024 * 1024, cwd: dirname(ROCKET),
    timeout: 600_000,
  });
  return parseJSONObject(out);
}

async function askAI(prompt) {
  if (PROVIDER === "grok") return askGrok(prompt);
  return askRocket(prompt);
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
