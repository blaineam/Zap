// Behavioural tests for the OTA content pipeline helpers. Hermetic: fixtures
// live in a per-test temp dir; nothing touches the network or the repo's
// content/ outputs.  Run: node --test Tools/tests/
import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, writeFileSync, mkdirSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createHash } from "node:crypto";
import {
  uuidv5, sha256Hex, normalizeQuestion, buildPack, buildLocalizedPack,
  canonicalJSON, stableStringify, LOCALES,
} from "../build_content.mjs";
import { mergeQuestions, mapResults } from "../update_content.mjs";

const UUID_V5 = /^[0-9A-F]{8}-[0-9A-F]{4}-5[0-9A-F]{3}-[89AB][0-9A-F]{3}-[0-9A-F]{12}$/;

function tempDir(t) {
  const dir = mkdtempSync(join(tmpdir(), "zap-content-test-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return dir;
}

test("uuidv5 is deterministic, RFC 4122 v5-shaped, and name-sensitive", () => {
  const a = uuidv5("science::What is H2O?");
  assert.match(a, UUID_V5);
  assert.equal(a, uuidv5("science::What is H2O?"));
  assert.notEqual(a, uuidv5("science::What is H2O? "));
  assert.notEqual(a, uuidv5("history::What is H2O?"));
  // Pinned: ids in shipped packs depend on this exact derivation.
  assert.equal(uuidv5("animals::What is the collective noun for bears?"), "634E67AA-F557-54E9-A295-5FD84DA283D2");
});

test("sha256Hex matches node:crypto over UTF-8", () => {
  const s = "Zap ⚡ ü 漢字";
  assert.equal(sha256Hex(s), createHash("sha256").update(Buffer.from(s, "utf8")).digest("hex"));
  assert.equal(sha256Hex(""), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
});

test("normalizeQuestion: correct by index and by text", () => {
  const byIndex = normalizeQuestion({ prompt: " Q? ", answers: ["a", "b", "c"], correct: 2, difficulty: "hard" }, "science");
  assert.equal(byIndex.valid, true);
  assert.equal(byIndex.question.correctIndex, 2);
  assert.equal(byIndex.question.prompt, "Q?");
  assert.equal(byIndex.question.difficulty, "hard");
  assert.equal(byIndex.question.categoryID, "science");
  assert.equal(byIndex.question.id, uuidv5("science::Q?"));

  const byText = normalizeQuestion({ prompt: "T/F", answers: ["True", " False "], correct: "False" }, "general");
  assert.equal(byText.valid, true);
  assert.equal(byText.question.correctIndex, 1);
  assert.deepEqual(byText.question.answers, ["True", "False"]);
});

test("normalizeQuestion: invalid shapes are flagged", () => {
  const bad = [
    { prompt: "", answers: ["a", "b"], correct: 0 },
    { prompt: "Q", answers: ["only one"], correct: 0 },
    { prompt: "Q", answers: ["a", "b", "c", "d", "e"], correct: 0 },
    { prompt: "Q", answers: ["a", "b"], correct: 2 },
    { prompt: "Q", answers: ["a", "b"], correct: -1 },
    { prompt: "Q", answers: ["a", "b"], correct: "c" },
    { prompt: "Q", answers: ["a", "  "], correct: 0 }, // blank answer dropped → 1 answer
  ];
  for (const raw of bad) assert.equal(normalizeQuestion(raw, "x").valid, false, JSON.stringify(raw));
});

test("normalizeQuestion: unknown difficulty becomes medium", () => {
  for (const d of [undefined, "insane", "EASY", 3]) {
    assert.equal(normalizeQuestion({ prompt: "Q", answers: ["a", "b"], correct: 0, difficulty: d }, "x").question.difficulty, "medium");
  }
});

test("stableStringify / canonicalJSON are key-order independent and nest", () => {
  const a = { b: 1, a: { d: [3, { z: 1, y: 2 }], c: "x" } };
  const b = { a: { c: "x", d: [3, { y: 2, z: 1 }] }, b: 1 };
  assert.equal(stableStringify(a), stableStringify(b));
  assert.equal(stableStringify(a), '{"a":{"c":"x","d":[3,{"y":2,"z":1}]},"b":1}');
  assert.equal(canonicalJSON(a), stableStringify(a));
  assert.deepEqual(JSON.parse(stableStringify(a)), a);
  assert.equal(stableStringify([null, true, "é"]), '[null,true,"é"]');
});

test("buildPack drops invalid questions, dedupes by prompt, and stamps category metadata", (t) => {
  const dir = tempDir(t);
  writeFileSync(join(dir, "science.json"), JSON.stringify({
    version: 3,
    questions: [
      { prompt: "Q1", answers: ["a", "b"], correct: "b" },
      { prompt: " Q1 ", answers: ["x", "y"], correct: 0 },   // same prompt after trim → dup
      { prompt: "Q2", answers: ["a"], correct: 0 },          // invalid
      { prompt: "Q3", answers: ["a", "b", "c", "d"], correct: 3, difficulty: "easy" },
    ],
  }));
  const { pack, dropped } = buildPack("science", dir);
  assert.equal(dropped, 2);
  assert.equal(pack.version, 3);
  assert.equal(pack.category.id, "science");
  assert.equal(pack.category.title, "Science & Nature");
  assert.deepEqual(pack.questions.map((q) => q.prompt), ["Q1", "Q3"]);
  assert.equal(pack.questions[0].correctIndex, 1);
  assert.equal(buildPack("music", dir), null, "no source file → null");
  assert.throws(() => buildPack("no-such-category", dir), /Unknown category/);
});

function basePack() {
  const q = (p, answers, correctIndex) => ({ id: uuidv5(`science::${p}`), categoryID: "science", prompt: p, answers, correctIndex, difficulty: "medium" });
  return {
    category: { id: "science", title: "Science & Nature", symbol: "atom", accentHex: "1FB6FF" },
    version: 5,
    questions: [q("Q1", ["a", "b", "c", "d"], 2), q("Q2", ["True", "False"], 0), q("Q3", ["x", "y", "z"], 1)],
  };
}

test("buildLocalizedPack merges per question, keeps id/correctIndex parity, falls back to English", (t) => {
  const dir = tempDir(t);
  const base = basePack();
  const [q1, q2, q3] = base.questions;
  writeFileSync(join(dir, "science.de.json"), JSON.stringify({
    language: "de", categoryTitle: " Wissenschaft ",
    questions: {
      [q1.id]: { prompt: " F1 ", answers: ["A", "B", "C", "D"] },
      [q2.id]: { prompt: "F2", answers: ["Wahr"] },              // wrong answer count → English
      [q3.id]: { prompt: "F3", answers: ["X", "", "Z"] },        // blank answer → English
      "not-a-real-id": { prompt: "ignored", answers: ["a", "b"] },
    },
  }));
  const built = buildLocalizedPack(base, "de", dir);
  assert.equal(built.translated, 1);
  const p = built.pack;
  assert.equal(p.language, "de");
  assert.equal(p.version, 5);
  assert.equal(p.category.title, "Wissenschaft");
  assert.equal(p.category.symbol, "atom");
  assert.deepEqual(p.questions.map((q) => q.id), base.questions.map((q) => q.id));
  assert.deepEqual(p.questions.map((q) => q.correctIndex), base.questions.map((q) => q.correctIndex));
  assert.equal(p.questions[0].prompt, "F1");
  assert.deepEqual(p.questions[0].answers, ["A", "B", "C", "D"]);
  assert.deepEqual(p.questions[1], q2, "untranslatable question rides along in English");
  assert.deepEqual(p.questions[2], q3);
});

test("buildLocalizedPack: missing, corrupt, or empty sidecars produce no pack", (t) => {
  const dir = tempDir(t);
  const base = basePack();
  assert.equal(buildLocalizedPack(base, "fr", dir), null);
  writeFileSync(join(dir, "science.it.json"), "{ not json");
  assert.equal(buildLocalizedPack(base, "it", dir), null);
  writeFileSync(join(dir, "science.ja.json"), JSON.stringify({ questions: {} }));
  assert.equal(buildLocalizedPack(base, "ja", dir), null);
  // No categoryTitle → keeps the base title.
  writeFileSync(join(dir, "science.ko.json"), JSON.stringify({ questions: { [base.questions[0].id]: { prompt: "K", answers: ["1", "2", "3", "4"] } } }));
  assert.equal(buildLocalizedPack(base, "ko", dir).pack.category.title, "Science & Nature");
});

test("LOCALES matches the app's shipped languages", () => {
  assert.deepEqual([...LOCALES].sort(), ["de", "es", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans"]);
});

test("mergeQuestions dedupes case- and whitespace-insensitively and keeps existing first", () => {
  const existing = [{ prompt: "What is 2+2?" }, { prompt: "Capital of France?" }];
  const incoming = [{ prompt: "  what is 2+2?  " }, { prompt: "CAPITAL OF FRANCE?" }, { prompt: "New one" }, { prompt: "new ONE " }];
  const { merged, added } = mergeQuestions(existing, incoming);
  assert.equal(added, 1);
  assert.deepEqual(merged.map((q) => q.prompt), ["What is 2+2?", "Capital of France?", "New one"]);
  assert.deepEqual(mergeQuestions([], []), { merged: [], added: 0 });
});

test("mapResults decodes OpenTDB base64 and keeps the correct answer by text", () => {
  const b = (s) => Buffer.from(s, "utf8").toString("base64");
  const out = mapResults([{
    question: b("Who wrote “Hamlet”?"), correct_answer: b("Shakespeare"),
    incorrect_answers: [b("Marlowe"), b("Jonson"), b("Kyd")], difficulty: b("weird"),
  }]);
  assert.equal(out.length, 1);
  assert.equal(out[0].prompt, "Who wrote “Hamlet”?");
  assert.equal(out[0].correct, "Shakespeare");
  assert.deepEqual([...out[0].answers].sort(), ["Jonson", "Kyd", "Marlowe", "Shakespeare"]);
  assert.equal(out[0].difficulty, "medium");
  // The mapped shape survives normalization with the right correct index.
  const n = normalizeQuestion(out[0], "books");
  assert.equal(n.valid, true);
  assert.equal(n.question.answers[n.question.correctIndex], "Shakespeare");
});

test("importing the pipeline scripts has no side effects (no main() on import)", async () => {
  // If main() ran on import, these scripts would hit OpenTDB (and rewrite
  // content/ / opentdb-mirror/). Re-import fresh module instances with fetch
  // replaced by a recorder; a broken run-directly guard shows up as a call.
  const calls = [];
  const realFetch = globalThis.fetch;
  globalThis.fetch = (url) => { calls.push(String(url)); return new Promise(() => {}); };
  try {
    for (const f of ["../mirror_opentdb.mjs", "../update_content.mjs"]) {
      await import(`${f}?import-probe=${Date.now()}`);
    }
    await new Promise((r) => setImmediate(r));
  } finally {
    globalThis.fetch = realFetch;
  }
  assert.deepEqual(calls, [], "importing a pipeline script must not start main()");
});
