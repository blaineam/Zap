#!/usr/bin/env node
// Translate the app's UI string catalog (Shared/Localizable.xcstrings) into
// the big-8 locales using the rocket AI CLI.
//
// Flow:
//   1. `xcodegen generate` (if needed) then
//      `xcodebuild -exportLocalizations -project Zap.xcodeproj \
//         -localizationPath build/loc-export -exportLanguage en`
//      (SWIFT_EMIT_LOC_STRINGS in project.yml makes the export see every
//      SwiftUI Text/Label/Button literal.)
//   2. `node scripts/translate-ui-catalog.mjs` — reads the exported en.xliff
//      for Shared/Localizable.xcstrings, machine-translates every key, and
//      rewrites Shared/Localizable.xcstrings with stringUnit state
//      "translated" for each locale. Existing translations are kept unless
//      `--force` is passed.
//
// Guardrails: placeholders (%@ %lld %1$@ …) must survive verbatim in every
// translation, and glossary terms (Zap, Game Center, iMessage, …) are never
// translated. Any string that fails validation is retried once, then left
// untranslated (falls back to English at runtime).
import { execFileSync } from "node:child_process";
import { readFileSync, writeFileSync, existsSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const CATALOG = join(ROOT, "Shared/Localizable.xcstrings");
const XLIFF = join(ROOT, "build/loc-export/en.xcloc/Localized Contents/en.xliff");
const ROCKET = join(ROOT, "../_shared/rocket/rocket.mjs");

export const LOCALES = ["de", "es", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans"];
const LOCALE_NAMES = {
  de: "German", es: "Spanish (Spain)", fr: "French", it: "Italian",
  ja: "Japanese", ko: "Korean", "pt-BR": "Brazilian Portuguese",
  "zh-Hans": "Simplified Chinese",
};
// Product / platform names that must appear verbatim in every translation.
const GLOSSARY = ["Zap", "Game Center", "iMessage"];
// Keys that are pure placeholders / digits / brand marks — never translated.
const NO_TRANSLATE = new Set(["%@ %lld", "%lld", "9", "14", "+%lld", "ZAP", "ZAP!", "opentdb.com", "Game Center"]);

const force = process.argv.includes("--force");

function extractKeys() {
  const xml = readFileSync(XLIFF, "utf8");
  // Pull the <file original="Shared/Localizable.xcstrings"> block only.
  const fileMatch = xml.match(/<file original="Shared\/Localizable\.xcstrings"[\s\S]*?<\/file>/);
  if (!fileMatch) throw new Error("Shared/Localizable.xcstrings block not found in en.xliff — run the exportLocalizations step first");
  const keys = [];
  const re = /<trans-unit id="((?:[^"\\]|\\.)*)"/g;
  for (let m; (m = re.exec(fileMatch[0])); ) {
    keys.push(m[1].replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&amp;/g, "&"));
  }
  return keys;
}

function placeholders(s) {
  return (s.match(/%(\d+\$)?(@|lld|d|f|s|ld|u|%)/g) || []).sort();
}

function validTranslation(en, translated) {
  if (typeof translated !== "string" || !translated.trim()) return false;
  if (String(placeholders(en)) !== String(placeholders(translated))) return false;
  for (const term of GLOSSARY) if (en.includes(term) && !translated.includes(term)) return false;
  return true;
}

function askAI(prompt) {
  const out = execFileSync("node", [ROCKET, "ai", prompt, "--provider", "claude"], {
    encoding: "utf8", maxBuffer: 64 * 1024 * 1024, cwd: dirname(ROCKET),
  });
  const start = out.indexOf("{");
  const end = out.lastIndexOf("}");
  if (start < 0 || end < 0) throw new Error(`AI reply had no JSON object:\n${out.slice(0, 400)}`);
  return JSON.parse(out.slice(start, end + 1));
}

function translateBatch(locale, keys) {
  const numbered = {};
  keys.forEach((k, i) => (numbered[String(i)] = k));
  const prompt = [
    `Translate the following iOS trivia-game UI strings from English into ${LOCALE_NAMES[locale]} (locale ${locale}).`,
    `Rules:`,
    `- NEVER translate these product names; keep them verbatim: ${GLOSSARY.join(", ")}.`,
    `- Preserve every format placeholder (%@, %lld, %1$@, %llds, \\n) EXACTLY as-is and in a natural position. "%llds" means "<number>s" (seconds) — keep "%lld" and translate only the seconds abbreviation if your language has one.`,
    `- These are on-screen game UI strings: keep them short, idiomatic, and in the tone of a playful trivia game. "Qs" abbreviates "questions". "Pass N' Play" is a local pass-the-phone mode name — translate it naturally.`,
    `- Reply with ONLY a JSON object mapping each input number to its translation. No commentary, no markdown fences.`,
    `Input JSON:`,
    JSON.stringify(numbered),
  ].join("\n");
  const reply = askAI(prompt);
  const out = {};
  keys.forEach((k, i) => (out[k] = reply[String(i)]));
  return out;
}

function main() {
  const keys = extractKeys().filter((k) => !NO_TRANSLATE.has(k));
  const catalog = existsSync(CATALOG)
    ? JSON.parse(readFileSync(CATALOG, "utf8"))
    : { sourceLanguage: "en", strings: {}, version: "1.0" };
  catalog.sourceLanguage = "en";
  catalog.strings ||= {};

  // Register every key; pure-placeholder keys get shouldTranslate: false.
  for (const k of extractKeys()) {
    catalog.strings[k] ||= {};
    if (NO_TRANSLATE.has(k)) catalog.strings[k].shouldTranslate = false;
  }

  for (const locale of LOCALES) {
    const missing = keys.filter(
      (k) => force || !catalog.strings[k]?.localizations?.[locale]?.stringUnit?.value
    );
    if (missing.length === 0) { console.log(`· ${locale}: up to date`); continue; }
    console.log(`▶ ${locale}: translating ${missing.length} strings…`);
    let result = translateBatch(locale, missing);
    // One retry pass for anything that failed validation.
    const bad = missing.filter((k) => !validTranslation(k, result[k]));
    if (bad.length) {
      console.log(`  retrying ${bad.length} invalid translations…`);
      Object.assign(result, translateBatch(locale, bad));
    }
    let ok = 0, skipped = 0;
    for (const k of missing) {
      if (!validTranslation(k, result[k])) { skipped++; console.warn(`  ✗ skipped (invalid): ${JSON.stringify(k)} -> ${JSON.stringify(result[k])}`); continue; }
      catalog.strings[k].localizations ||= {};
      catalog.strings[k].localizations[locale] = {
        stringUnit: { state: "translated", value: result[k] },
      };
      ok++;
    }
    console.log(`  ✓ ${locale}: ${ok} translated${skipped ? `, ${skipped} left in English` : ""}`);
    writeFileSync(CATALOG, JSON.stringify(catalog, null, 2) + "\n");
  }
  console.log(`\nWrote ${CATALOG}`);
}

main();
