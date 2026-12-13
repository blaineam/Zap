#!/usr/bin/env node
// Pre-push guard: every capability implied by an .entitlements file must be
// enabled on that target's App ID, or Xcode Cloud's export step fails
// ("Automatic signing cannot update bundle identifier ... to enable iCloud").
// Read-only. Needs the rocket ASC config (same one `rocket ci` uses).
//   node scripts/check-app-id-capabilities.mjs
import { readFileSync } from 'node:fs';
import { homedir } from 'node:os';
const ROCKET = process.env.ROCKET_DIR || `${homedir()}/Worktrees/Ark-main/rocket`;
const { loadConfig, resolveKeyPath } = await import(`${ROCKET}/lib/config.mjs`);
const { makeToken, asc } = await import(`${ROCKET}/lib/asc.mjs`);

const TARGETS = [
  { bundle: 'com.blainemiller.zap', file: 'Zap/Zap.entitlements' },
  { bundle: 'com.blainemiller.zap.messages', file: 'ZapMessages/ZapMessages.entitlements' },
];
const MAP = {
  'com.apple.developer.game-center': 'GAME_CENTER',
  'com.apple.security.application-groups': 'APP_GROUPS',
  'com.apple.developer.ubiquity-kvstore-identifier': 'ICLOUD',
  'com.apple.developer.icloud-container-identifiers': 'ICLOUD',
  'com.apple.developer.associated-domains': 'ASSOCIATED_DOMAINS',
  'aps-environment': 'PUSH_NOTIFICATIONS',
  'com.apple.developer.applesignin': 'APPLE_ID_AUTH',
};
const cfg = await loadConfig();
const a = asc(await makeToken({ keyPath: resolveKeyPath(cfg), keyId: cfg.ascKeyId, issuerId: cfg.ascIssuerId }));
let bad = 0;
for (const t of TARGETS) {
  let plist; try { plist = readFileSync(t.file, 'utf8'); } catch { continue; }
  const need = new Set([...plist.matchAll(/<key>([^<]+)<\/key>/g)].map((m) => MAP[m[1]]).filter(Boolean));
  const b = await a.get(`/v1/bundleIds?filter[identifier]=${t.bundle}&limit=5`);
  const id = b.data.find((x) => x.attributes.identifier === t.bundle)?.id;
  if (!id) { console.error(`✗ ${t.bundle}: App ID not found`); bad++; continue; }
  const have = new Set((await a.get(`/v1/bundleIds/${id}/bundleIdCapabilities`)).data.map((c) => c.attributes.capabilityType));
  const missing = [...need].filter((c) => !have.has(c));
  if (missing.length) { console.error(`✗ ${t.bundle}: missing ${missing.join(', ')}`); bad++; }
  else console.log(`✓ ${t.bundle}: ${[...need].join(', ') || '(none needed)'}`);
}
process.exit(bad ? 1 : 0);
