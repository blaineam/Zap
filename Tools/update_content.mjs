#!/usr/bin/env node
// One command to refresh Zap's questions from the Open Trivia Database and
// ship them. No drafts, no review folder — pulls fresh questions, merges them
// into content/<id>.json (keeping anything already there, de-duplicated), bumps
// each changed pack's version, then compiles packs + manifest + the bundled
// offline snapshot.
//
//   node Tools/update_content.mjs                 # exhaust every category (no-repeat), merge
//   node Tools/update_content.mjs --max 200       # cap big categories at 200 Qs
//   node Tools/update_content.mjs --fresh         # REPLACE each category (don't merge)
//   node Tools/update_content.mjs --category music # just one category
//   node Tools/update_content.mjs --from-mirror     # rebuild from local mirror (OFFLINE)
//   node Tools/update_content.mjs --base-url https://raw.githubusercontent.com/blaineam/zap-content/main/
//
// Uses an OpenTDB session token to page each category with no repeats, pulling
// both multiple-choice and true/false questions until the pool is exhausted.
// Respects OpenTDB's ~1 req/5s limit, so a full run takes several minutes.
//
// content/<id>.json stays a plain, hand-editable file — edit it directly any
// time and re-run `node Tools/build_content.mjs` if you'd rather not touch OpenTDB.
import { readFileSync, writeFileSync, existsSync, readdirSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { CATEGORIES, categoryById } from "./categories.mjs";
import { buildAll } from "./build_content.mjs";

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const CONTENT = join(ROOT, "content");

const args = process.argv.slice(2);
// Per-category cap. Default 0 = exhaust the category fully (page until OpenTDB
// reports it has no more questions). Set e.g. --max 200 to cap big categories.
const max = Number(getArg("--max", "0"));
const fresh = args.includes("--fresh");
const only = getArg("--category", null);
const baseURL = getArg("--base-url", null); // null → build_content default
// Regenerate from the committed local OpenTDB mirror instead of the live API —
// fully offline, works even if opentdb.com is gone.
const fromMirror = args.includes("--from-mirror");
const MIRROR_Q = join(ROOT, "opentdb-mirror", "questions");

function getArg(flag, dflt) {
  const i = args.indexOf(flag);
  return i >= 0 && args[i + 1] ? args[i + 1] : dflt;
}

// Base64-encoded results so we never wrangle HTML entities — clean UTF-8.
const b64 = (s) => Buffer.from(String(s), "base64").toString("utf8");
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// OpenTDB allows ~1 request / 5s per IP. Keep a global gap between every call.
let lastRequestAt = 0;
async function throttledJSON(url) {
  const gap = 5200;
  const wait = lastRequestAt + gap - Date.now();
  if (wait > 0) await sleep(wait);
  lastRequestAt = Date.now();
  const res = await fetch(url);
  if (!res.ok) throw new Error(`HTTP ${res.status}`);
  return res.json();
}

// A session token makes OpenTDB never return a question twice until the token's
// pool is exhausted — that's what lets us page a whole category with no repeats.
async function requestToken() {
  try {
    const d = await throttledJSON("https://opentdb.com/api_token.php?command=request");
    return d.response_code === 0 ? d.token : null;
  } catch { return null; }
}

// Read a category's questions from the committed local OpenTDB mirror
// (opentdb-mirror/questions/<opentdbId>-*.json) — no network needed.
function fetchCategoryFromMirror(meta) {
  if (!existsSync(MIRROR_Q)) throw new Error("no opentdb-mirror/ (run Tools/mirror_opentdb.mjs first)");
  const file = readdirSync(MIRROR_Q).find((f) => f.startsWith(`${meta.opentdb}-`));
  if (!file) throw new Error(`category ${meta.opentdb} not in mirror`);
  const data = JSON.parse(readFileSync(join(MIRROR_Q, file), "utf8"));
  return (data.questions || []).map((r) => {
    const answers = [r.correct_answer, ...(r.incorrect_answers || [])];
    for (let i = answers.length - 1; i > 0; i--) {
      const j = Math.floor(Math.random() * (i + 1));
      [answers[i], answers[j]] = [answers[j], answers[i]];
    }
    const difficulty = ["easy", "medium", "hard"].includes(r.difficulty) ? r.difficulty : "medium";
    return { prompt: r.question, answers, correct: r.correct_answer, difficulty };
  });
}

export function mapResults(results) {
  return results.map((r) => {
    const correct = b64(r.correct_answer);
    const answers = [correct, ...r.incorrect_answers.map(b64)];
    for (let i = answers.length - 1; i > 0; i--) {
      const j = Math.floor(Math.random() * (i + 1));
      [answers[i], answers[j]] = [answers[j], answers[i]];
    }
    const difficulty = b64(r.difficulty);
    return {
      prompt: b64(r.question),
      answers,
      correct,
      difficulty: ["easy", "medium", "hard"].includes(difficulty) ? difficulty : "medium",
    };
  });
}

// Page a category until OpenTDB says it's out of questions (response_code 4),
// up to `max` if a cap is set. Pulls both multiple-choice and true/false types.
async function fetchCategory(meta, token) {
  const out = [];
  for (const type of ["multiple", "boolean"]) {
    while (true) {
      const tokenParam = token ? `&token=${token}` : "";
      const url = `https://opentdb.com/api.php?amount=50&category=${meta.opentdb}&type=${type}&encode=base64${tokenParam}`;
      let data;
      try { data = await throttledJSON(url); } catch (e) { throw e; }
      if (data.response_code === 4) break;          // category exhausted for this type
      if (data.response_code === 5) { await sleep(5500); continue; } // rate limited — back off
      if (data.response_code !== 0 || !Array.isArray(data.results) || !data.results.length) break;
      out.push(...mapResults(data.results));
      if (max > 0 && out.length >= max) return out.slice(0, max);
      if (data.results.length < 50) break;          // last page for this type
    }
  }
  return out;
}

function loadExisting(id) {
  const p = join(CONTENT, `${id}.json`);
  if (!existsSync(p)) return { version: 0, questions: [] };
  try { return JSON.parse(readFileSync(p, "utf8")); } catch { return { version: 0, questions: [] }; }
}

export function mergeQuestions(existing, incoming) {
  const seen = new Set(existing.map((q) => q.prompt.trim().toLowerCase()));
  const merged = [...existing];
  let added = 0;
  for (const q of incoming) {
    const key = q.prompt.trim().toLowerCase();
    if (seen.has(key)) continue;
    seen.add(key);
    merged.push(q);
    added++;
  }
  return { merged, added };
}

async function main() {
  const cats = only ? [categoryById(only)].filter(Boolean) : CATEGORIES;
  if (!cats.length) { console.error(`No category "${only}"`); process.exit(1); }

  let token = null;
  if (fromMirror) {
    console.log(`Source: local OpenTDB mirror (offline) — opentdb-mirror/\n`);
  } else {
    console.log(`Requesting OpenTDB session token (no-repeat paging)…`);
    token = await requestToken();
    console.log(token ? `Token acquired. ${max > 0 ? `Capping at ${max}/category.` : "Exhausting each category fully."}\n`
                      : `No token (continuing without no-repeat guarantee).\n`);
  }

  let touched = 0;
  for (const meta of cats) {
    if (!meta.opentdb) { console.log(`· skip ${meta.id} (curated, not on OpenTDB)`); continue; }
    const existing = loadExisting(meta.id);
    try {
      const incoming = fromMirror ? fetchCategoryFromMirror(meta) : await fetchCategory(meta, token);
      let questions, added;
      if (fresh) {
        questions = incoming;
        added = incoming.length;
      } else {
        ({ merged: questions, added } = mergeQuestions(existing.questions || [], incoming));
      }
      const changed = fresh || added > 0;
      const version = changed ? Number(existing.version || 0) + 1 : Number(existing.version || 1);
      writeFileSync(join(CONTENT, `${meta.id}.json`), JSON.stringify({ version, questions }, null, 2) + "\n");
      if (changed) touched++;
      console.log(`✓ ${meta.id.padEnd(14)} +${added} new  → ${questions.length} total  v${version}`);
    } catch (e) {
      console.warn(`· ${meta.id.padEnd(14)} kept existing (${(existing.questions || []).length} Qs) — OpenTDB: ${e.message}`);
    }
  }

  console.log(`\nCompiling packs + manifest + bundled snapshot…\n`);
  // Bump the manifest version whenever any pack changed so clients refetch.
  const manifestPath = join(CONTENT, "manifest.json");
  let manifestVersion = 1;
  if (existsSync(manifestPath)) {
    try { manifestVersion = Number(JSON.parse(readFileSync(manifestPath, "utf8")).version || 1) + (touched ? 1 : 0); } catch {}
  }
  buildAll({ manifestVersion, ...(baseURL ? { baseURL } : {}) });
}

// Run directly (node Tools/update_content.mjs) but stay importable for tests.
if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main();
}
