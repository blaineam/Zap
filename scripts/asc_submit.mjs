#!/usr/bin/env node
//
// Zap — create/ensure the 1.1.1 App Store version, set its "What's New", wait
// for the uploaded build to finish processing, attach it, and submit for App
// Review. Idempotent: safe to re-run (reuses the version/submission).
//
// Usage:  node scripts/asc_submit.mjs [buildNumber]   (default 26)
//
import { readFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import {
  makeToken, asc, resolveApp, versionByString, buildsForVersion,
  attachBuildToVersion, versionBuild, submitVersionForReview,
  versionLocalization, patchVersionLocalization,
} from '../../_shared/rocket/lib/asc.mjs';

const BUNDLE_ID = 'com.blainemiller.zap';
const MARKETING_VERSION = '1.1.1';
const PLATFORM = 'IOS';
const BUILD_NUMBER = process.argv[2] || '26';
const WHATS_NEW =
  'Fixes the Game Center badge artwork — the leaderboard and achievement ' +
  'icons were displaying upside down. They now appear right-side up.';

const cfg = JSON.parse(readFileSync(join(homedir(), '.rocket/config.json'), 'utf8'));
const token = await makeToken({ keyPath: cfg.ascKeyPath, keyId: cfg.ascKeyId, issuerId: cfg.ascIssuerId });
const api = asc(token);

const app = await resolveApp(api, BUNDLE_ID);
console.log(`▸ app ${app.id} (${BUNDLE_ID})`);

// Ensure the 1.1.1 version exists (1.1.0 is already approved/live).
let version = await versionByString(api, app.id, PLATFORM, MARKETING_VERSION);
if (!version) {
  const created = await api.post('/v1/appStoreVersions', {
    data: {
      type: 'appStoreVersions',
      attributes: { platform: PLATFORM, versionString: MARKETING_VERSION },
      relationships: { app: { data: { type: 'apps', id: app.id } } },
    },
  });
  version = created.data;
  console.log(`✓ created version ${MARKETING_VERSION} → ${version.id}`);
} else {
  console.log(`▸ version ${MARKETING_VERSION} → ${version.id} (${version.attributes.appStoreState})`);
}

// Set "What's New" (required for an update). Create the en-US localization if missing.
let loc = await versionLocalization(api, version.id, 'en-US');
if (!loc) {
  const made = await api.post('/v1/appStoreVersionLocalizations', {
    data: {
      type: 'appStoreVersionLocalizations',
      attributes: { locale: 'en-US', whatsNew: WHATS_NEW },
      relationships: { appStoreVersion: { data: { type: 'appStoreVersions', id: version.id } } },
    },
  });
  loc = made.data;
  console.log('✓ created en-US localization + whatsNew');
} else {
  await patchVersionLocalization(api, loc.id, { whatsNew: WHATS_NEW });
  console.log('✓ set whatsNew');
}

// Wait for the uploaded build to finish processing (state VALID).
let build = null;
const deadline = Date.now() + 30 * 60 * 1000;
for (;;) {
  const builds = await buildsForVersion(api, app.id, PLATFORM, MARKETING_VERSION, BUILD_NUMBER);
  build = builds[0] || null;
  const state = build?.attributes?.processingState;
  if (state === 'VALID') break;
  if (state === 'FAILED' || state === 'INVALID') {
    console.error(`✗ build ${BUILD_NUMBER} processing state: ${state}`); process.exit(1);
  }
  if (Date.now() > deadline) { console.error('✗ timed out waiting for build processing'); process.exit(1); }
  console.log(`  … build ${BUILD_NUMBER} ${state ?? 'not visible yet'}; waiting 60s`);
  await new Promise((r) => setTimeout(r, 60_000));
}
console.log(`✓ build ${BUILD_NUMBER} processed (${build.id})`);

const attached = await versionBuild(api, version.id);
if (attached?.id === build.id) {
  console.log('▸ build already attached');
} else {
  await attachBuildToVersion(api, version.id, build.id);
  console.log(`✓ build attached to ${MARKETING_VERSION}`);
}

await submitVersionForReview(api, app.id, PLATFORM, version.id, (m) => console.log(`  ${m}`));
console.log('✓ submitted for App Review');
