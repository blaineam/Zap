#!/usr/bin/env node
// Seed draft question packs from the Open Trivia Database (opentdb.com).
//
// OpenTDB is the "trustworthy source" seed: open, categorized, community-
// vetted. This tool pulls per category, normalizes to the Zap authoring
// format, HTML-decodes, dedupes, and writes DRAFTS to content/_drafts/<id>.json.
//
// Drafts are NOT shipped directly — you review/merge the good ones into the
// curated content/<id>.json, then run build_content.mjs. This keeps full
// editorial control over what reaches players.
//
// Usage:
//   node Tools/seed_from_opentdb.mjs                 # all categories, 40 each
//   node Tools/seed_from_opentdb.mjs --amount 50     # 50 each
//   node Tools/seed_from_opentdb.mjs --category science
//
// Respects OpenTDB's rate limit (~1 req / 5s) by spacing requests.
import { writeFileSync, mkdirSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { CATEGORIES, categoryById } from "./categories.mjs";

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const DRAFTS = join(ROOT, "content/_drafts");

const args = process.argv.slice(2);
const amount = Number(getArg("--amount", "40"));
const only = getArg("--category", null);

function getArg(flag, dflt) {
  const i = args.indexOf(flag);
  return i >= 0 && args[i + 1] ? args[i + 1] : dflt;
}

function decodeHTML(s) {
  return String(s)
    .replace(/&quot;/g, '"').replace(/&#039;/g, "'").replace(/&amp;/g, "&")
    .replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&eacute;/g, "é")
    .replace(/&rsquo;/g, "’").replace(/&ldquo;/g, "“").replace(/&rdquo;/g, "”")
    .replace(/&hellip;/g, "…").replace(/&shy;/g, "").replace(/&ouml;/g, "ö")
    .replace(/&uuml;/g, "ü").replace(/&auml;/g, "ä").replace(/&deg;/g, "°")
    .replace(/&amp;/g, "&");
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function fetchCategory(meta) {
  const url = `https://opentdb.com/api.php?amount=${amount}&category=${meta.opentdb}&type=multiple`;
  const res = await fetch(url);
  if (!res.ok) throw new Error(`HTTP ${res.status} for ${meta.id}`);
  const data = await res.json();
  if (data.response_code !== 0 || !Array.isArray(data.results)) {
    throw new Error(`OpenTDB response_code ${data.response_code} for ${meta.id}`);
  }
  const seen = new Set();
  const questions = [];
  for (const r of data.results) {
    const prompt = decodeHTML(r.question);
    if (seen.has(prompt)) continue;
    seen.add(prompt);
    const correct = decodeHTML(r.correct_answer);
    const answers = [correct, ...r.incorrect_answers.map(decodeHTML)];
    // Shuffle so the correct answer isn't always first (build re-stamps index).
    for (let i = answers.length - 1; i > 0; i--) {
      const j = Math.floor(Math.random() * (i + 1));
      [answers[i], answers[j]] = [answers[j], answers[i]];
    }
    questions.push({
      prompt,
      answers,
      correct,
      difficulty: ["easy", "medium", "hard"].includes(r.difficulty) ? r.difficulty : "medium",
    });
  }
  return questions;
}

async function main() {
  mkdirSync(DRAFTS, { recursive: true });
  const cats = only ? [categoryById(only)].filter(Boolean) : CATEGORIES;
  if (!cats.length) {
    console.error(`No matching category for "${only}"`);
    process.exit(1);
  }
  for (let i = 0; i < cats.length; i++) {
    const meta = cats[i];
    try {
      const questions = await fetchCategory(meta);
      const draft = { version: 1, source: "opentdb", category: meta.id, questions };
      writeFileSync(join(DRAFTS, `${meta.id}.json`), JSON.stringify(draft, null, 2));
      console.log(`✓ ${meta.id.padEnd(14)} ${questions.length} draft questions → content/_drafts/${meta.id}.json`);
    } catch (e) {
      console.warn(`✗ ${meta.id}: ${e.message}`);
    }
    if (i < cats.length - 1) await sleep(5500); // OpenTDB rate limit
  }
  console.log("\nReview drafts, then merge the keepers into content/<id>.json and run build_content.mjs.");
}

main();
