#!/usr/bin/env node
// One command to refresh Zap's questions from the Open Trivia Database and
// ship them. No drafts, no review folder — pulls fresh questions, merges them
// into content/<id>.json (keeping anything already there, de-duplicated), bumps
// each changed pack's version, then compiles packs + manifest + the bundled
// offline snapshot.
//
//   node Tools/update_content.mjs                 # ~40 new Qs per category, merge
//   node Tools/update_content.mjs --amount 50     # pull more per category
//   node Tools/update_content.mjs --fresh         # REPLACE each category (don't merge)
//   node Tools/update_content.mjs --category music # just one category
//   node Tools/update_content.mjs --base-url https://raw.githubusercontent.com/blaineam/zap-content/main/
//
// content/<id>.json stays a plain, hand-editable file — edit it directly any
// time and re-run `node Tools/build_content.mjs` if you'd rather not touch OpenTDB.
import { readFileSync, writeFileSync, existsSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { CATEGORIES, categoryById } from "./categories.mjs";
import { buildAll } from "./build_content.mjs";

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const CONTENT = join(ROOT, "content");

const args = process.argv.slice(2);
const amount = Number(getArg("--amount", "40"));
const fresh = args.includes("--fresh");
const only = getArg("--category", null);
const baseURL = getArg("--base-url", null); // null → build_content default

function getArg(flag, dflt) {
  const i = args.indexOf(flag);
  return i >= 0 && args[i + 1] ? args[i + 1] : dflt;
}

// Request base64-encoded results so we never have to wrangle HTML entities —
// OpenTDB returns clean UTF-8 once decoded.
const b64 = (s) => Buffer.from(String(s), "base64").toString("utf8");

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function fetchCategory(meta) {
  const url = `https://opentdb.com/api.php?amount=${amount}&category=${meta.opentdb}&type=multiple&encode=base64`;
  const res = await fetch(url);
  if (!res.ok) throw new Error(`HTTP ${res.status}`);
  const data = await res.json();
  if (data.response_code !== 0 || !Array.isArray(data.results)) {
    throw new Error(`OpenTDB response_code ${data.response_code}`);
  }
  return data.results.map((r) => {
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

function loadExisting(id) {
  const p = join(CONTENT, `${id}.json`);
  if (!existsSync(p)) return { version: 0, questions: [] };
  try { return JSON.parse(readFileSync(p, "utf8")); } catch { return { version: 0, questions: [] }; }
}

function mergeQuestions(existing, incoming) {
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

  let touched = 0;
  for (let i = 0; i < cats.length; i++) {
    const meta = cats[i];
    const existing = loadExisting(meta.id);
    try {
      const incoming = await fetchCategory(meta);
      let questions, added;
      if (fresh) {
        questions = incoming;
        added = incoming.length;
      } else {
        ({ merged: questions, added } = mergeQuestions(existing.questions || [], incoming));
      }
      // Bump version only when content actually changed, so unchanged packs
      // don't trigger needless OTA downloads.
      const changed = fresh || added > 0;
      const version = changed ? Number(existing.version || 0) + 1 : Number(existing.version || 1);
      writeFileSync(join(CONTENT, `${meta.id}.json`), JSON.stringify({ version, questions }, null, 2) + "\n");
      if (changed) touched++;
      console.log(`✓ ${meta.id.padEnd(14)} +${added} new  → ${questions.length} total  v${version}`);
    } catch (e) {
      console.warn(`· ${meta.id.padEnd(14)} kept existing (${(existing.questions || []).length} Qs) — OpenTDB: ${e.message}`);
    }
    if (i < cats.length - 1) await sleep(5500); // OpenTDB rate limit (~1 req / 5s)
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

main();
