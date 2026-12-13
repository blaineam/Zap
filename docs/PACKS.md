# Optional category packs and Player Won

Owner rules (2026-12-10): the core is free; extras are optional, one-time, non-consumable
packs at $1.99, plus ONE free pack of the player's choice; Player Won (subscription only)
unlocks every pack while subscribed. Zap is a FREE app, so there is no grandfathering.

## What is free, what is a pack
`Zap/Store/PackCatalog.swift` is the single source.
- Free (9): general, science, history, geography, music, entertainment, animals, books, math.
- `teamsports` (soccer, football, baseball, basketball), `sportswheels` (sports, hockey,
  olympics, vehicles), `popculture` (anime, comics, cartoons, television), `gamestech`
  (videogames, boardgames, computers), `legends` (bible, mythology, celebrities).
- Product ids `com.blainemiller.zap.pack.<slug>`. Player Won products are
  `com.blainemiller.zap.suite.<playerwon|ultimate>.<monthly|yearly>` (MillerSuite).
- A category the catalog does not name (new OTA content) is FREE. A new pack is an app update
  (catalog entry) plus an IAP; the questions themselves already arrive over the air.
- Locked content is only the category on the picker. Saved stats, achievements and
  leaderboards are never touched.

## Code map
- `Store/PackStore.swift` StoreKit + state (cached offline, refreshed at launch, foreground,
  Transaction.updates). `Store/FreePick.swift` keychain + iCloud key-value claim.
  `Store/PlayerWon.swift` caches `SuiteAccess` into a Bool behind `PackEntitlementSource`.
- `UI/Store/PackSheet.swift` the one paywall (support note, free pick, Player Won, restore).
- Gates: `CategoryPickerView`, `FriendsLobbyView`, `GameCenterLobbyView` (at pick time),
  iMessage landing (reads `Shared/PackAccessMirror.swift`, an App Group mirror of unlocked slugs).
- Multiplayer: only the player who picks needs the pack. Joiners never call into the store.

## Tests
`ZapTests/PackAccessTests.swift` (rules, free pick, store, Player Won with a stub trust, mirror,
catalog translation), `ZapUITests/PackTests.swift` (locked tile, free pick, settings, lobby).
Hermetic UI mode runs unlocked; `-ZapUITestFree 1` shows the free app (fixture pack locks `ui-sports`).

## Release notes for whoever ships it
- Needs `blaineam/ark` (MillerSuite) pushed; `ci_scripts/ci_post_clone.sh` fetches it.
- Entitlements added: iCloud key-value store (free pick) and keychain group
  `com.blainemiller.suite` (Player Won sharing). Cross-device Player Won via CloudKit is not
  wired (needs the shared container registered).
- Create the 5 IAPs and 4 subscriptions in ASC; label paid features in store copy (2.3.2).

## Release checklist: App ID capabilities

Before pushing a build, run `node scripts/check-app-id-capabilities.mjs`. It
fails if an entitlement in `Zap.entitlements` / `ZapMessages.entitlements`
(iCloud KVS, App Groups, Game Center, ...) isn't enabled on the matching App ID.
Xcode Cloud cannot add capabilities itself; the export step fails with
"Automatic signing cannot update bundle identifier ... to enable iCloud".
