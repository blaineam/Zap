#!/usr/bin/env node
// Mirror the ENTIRE Open Trivia Database into opentdb-mirror/ as a local,
// self-hostable backup. OpenTDB content is CC BY-SA 4.0, so this archive is
// licensed the same (see opentdb-mirror/README.md).
//
// What it does:
//   1. GET api_category.php       → the full category list.
//   2. Request a session token    → no-repeat paging.
//   3. For every category, page api.php (base64) until exhausted, decoding to
//      clean UTF-8 and storing OpenTDB's NATIVE question shape.
//
// Output:
//   opentdb-mirror/
//     categories.json                  the category list ([{id,name}])
//     meta.json                        fetchedAt, counts, per-category totals
//     questions/<id>-<slug>.json       every question for that category
//
// Usage:
//   node Tools/mirror_opentdb.mjs                 # full mirror (several minutes)
//   node Tools/mirror_opentdb.mjs --category 15   # one OpenTDB category id
//
// Respects OpenTDB's ~1 req/5s limit, so a full run takes ~10 minutes.
import { writeFileSync, mkdirSync, readFileSync, existsSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const MIRROR = join(ROOT, "opentdb-mirror");
const QDIR = join(MIRROR, "questions");

const args = process.argv.slice(2);
const onlyCat = getArg("--category", null);
function getArg(f, d) { const i = args.indexOf(f); return i >= 0 && args[i + 1] ? args[i + 1] : d; }

const b64 = (s) => Buffer.from(String(s), "base64").toString("utf8");
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const slug = (s) => s.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/(^-|-$)/g, "");

// Global throttle — OpenTDB allows ~1 request / 5s per IP.
let lastAt = 0;
async function throttledJSON(url) {
  const wait = lastAt + 5200 - Date.now();
  if (wait > 0) await sleep(wait);
  lastAt = Date.now();
  const res = await fetch(url);
  if (!res.ok) throw new Error(`HTTP ${res.status}`);
  return res.json();
}

async function requestToken() {
  try {
    const d = await throttledJSON("https://opentdb.com/api_token.php?command=request");
    return d.response_code === 0 ? d.token : null;
  } catch { return null; }
}

// Page a category until OpenTDB has returned every question (no type filter, so
// multiple-choice AND true/false are included). Returns native-shape questions.
async function mirrorCategory(cat, token) {
  const out = [];
  while (true) {
    const tk = token ? `&token=${token}` : "";
    const url = `https://opentdb.com/api.php?amount=50&category=${cat.id}&encode=base64${tk}`;
    let data;
    try { data = await throttledJSON(url); } catch (e) { throw e; }
    if (data.response_code === 4) break;                 // exhausted
    if (data.response_code === 5) { await sleep(5500); continue; } // rate limited
    if (data.response_code !== 0 || !Array.isArray(data.results) || !data.results.length) break;
    for (const r of data.results) {
      out.push({
        category: b64(r.category),
        type: b64(r.type),
        difficulty: b64(r.difficulty),
        question: b64(r.question),
        correct_answer: b64(r.correct_answer),
        incorrect_answers: (r.incorrect_answers || []).map(b64),
      });
    }
    if (data.results.length < 50) break;
  }
  return out;
}

async function main() {
  mkdirSync(QDIR, { recursive: true });

  console.log("Fetching OpenTDB category list…");
  const catResp = await throttledJSON("https://opentdb.com/api_category.php");
  let categories = (catResp.trivia_categories || []).map((c) => ({ id: c.id, name: c.name }));
  writeFileSync(join(MIRROR, "categories.json"), JSON.stringify(categories, null, 2) + "\n");
  console.log(`${categories.length} categories.`);

  if (onlyCat) categories = categories.filter((c) => String(c.id) === String(onlyCat));

  console.log("Requesting session token (no-repeat paging)…");
  const token = await requestToken();

  // Preserve prior per-category totals so a single-category run still produces
  // an accurate combined meta.json.
  const prev = existsSync(join(MIRROR, "meta.json"))
    ? JSON.parse(readFileSync(join(MIRROR, "meta.json"), "utf8")) : { categories: {} };
  const perCat = { ...(prev.categories || {}) };

  for (const cat of categories) {
    try {
      const qs = await mirrorCategory(cat, token);
      const file = `${cat.id}-${slug(cat.name)}.json`;
      writeFileSync(join(QDIR, file),
        JSON.stringify({ category: cat, count: qs.length, questions: qs }, null, 2) + "\n");
      perCat[cat.id] = { name: cat.name, file, count: qs.length };
      console.log(`✓ ${String(cat.id).padStart(2)} ${cat.name.padEnd(34)} ${qs.length} questions`);
    } catch (e) {
      console.warn(`✗ ${cat.id} ${cat.name}: ${e.message}`);
    }
  }

  const total = Object.values(perCat).reduce((s, c) => s + (c.count || 0), 0);
  const meta = {
    source: "https://opentdb.com",
    license: "CC BY-SA 4.0 (https://creativecommons.org/licenses/by-sa/4.0/)",
    fetchedAt: new Date().toISOString().replace(/\.\d+Z$/, "Z"),
    totalCategories: Object.keys(perCat).length,
    totalQuestions: total,
    categories: perCat,
  };
  writeFileSync(join(MIRROR, "meta.json"), JSON.stringify(meta, null, 2) + "\n");
  console.log(`\nMirror complete: ${meta.totalCategories} categories, ${total} questions → opentdb-mirror/`);
}

// Run directly (node Tools/mirror_opentdb.mjs) but stay importable (no network on import).
if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main();
}
