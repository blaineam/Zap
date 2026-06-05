# Zap — App Store listing kit

Copy/paste-ready metadata for App Store Connect. Keep within the character
limits noted. Screenshots are produced by `../_shared/update-screenshots.sh`.

## Names
- **App Name** (30 max): `Zap — Electric Trivia`
- **Subtitle** (30 max): `Quiz duels with friends`

## Promotional Text (170 max)
Spark up a trivia duel! Answer fast, chain electric streaks, and challenge
friends over Game Center or right inside iMessage. Fresh questions, no waiting.

## Description
Zap is fast, electric trivia built for head-to-head play.

Answer quickly to bank big points — the faster you lock in, the bigger the
spark. Miss and the screen crackles red. Every correct answer fires a bolt of
lightning.

PLAY YOUR WAY
• Solo — sharpen up across eight categories.
• Pass N' Play — hand the phone back and forth for a local duel.
• Game Center — challenge friends to async turn-based matches.
• iMessage — start a match and take your turn right in the conversation.

EIGHT CATEGORIES (AND GROWING)
General Knowledge, Science & Nature, History, Geography, Film & TV, Music,
Sports, and Video Games. New questions arrive automatically — no app update
required.

BUILT TO FEEL GREAT
Electric bolt effects, snappy haptics, and the original Zap sound design make
every right answer satisfying.

Both players always get the same questions in the same order, so every duel is
fair. Answer fast. Stay sharp. Zap your friends.

Some trivia questions are provided by the Open Trivia Database (opentdb.com),
licensed under CC BY-SA 4.0.

## Keywords (100 max, comma-separated)
trivia,quiz,game center,imessage,multiplayer,friends,questions,duel,brain,party

## Category
- Primary: Games → Trivia
- Secondary: Games → Word (or Family)

## Age Rating
4+ — no objectionable content. Game Center adds online multiplayer.

## Privacy (App Privacy answers)
- Data collected: none for tracking.
- Game Center uses your player identifier to run matches and leaderboards
  (linked to you, not used for tracking).
- No analytics SDKs, no ads.
- `ITSAppUsesNonExemptEncryption` = NO.

## What's New (1.0.0)
First spark! Solo, Pass N' Play, Game Center, and iMessage trivia duels across
eight categories, with over-the-air question updates.

## URLs
- Support: https://wemiller.com/apps/zap/
- Marketing: https://wemiller.com/apps/zap/
- Privacy: https://wemiller.com/apps/zap/#privacy

## Game Center configuration (App Store Connect → Features)
Leaderboards (IDs must match GameCenterManager):
- `zap.global.wins` — Wins (high score, integer)
- `zap.global.bestScore` — Best Match Score (high score, integer)
- `zap.global.streak` — Best Streak (high score, integer)

## Credits
- Branding: Marty Buck
- Sound design & original inspiration: Austin Buck
- Development & theme music: Blaine Miller

## Attribution (required — CC BY-SA 4.0)
A large portion of the trivia questions come from the Open Trivia Database
(opentdb.com), licensed CC BY-SA 4.0. Attribution is shown in-app under
Settings → Credits and on the marketing page. Consider adding to the App Store
description footer:
> Some trivia questions are provided by the Open Trivia Database (opentdb.com),
> licensed under CC BY-SA 4.0.

## Bundle IDs
- App: `com.blainemiller.zap`
- iMessage extension: `com.blainemiller.zap.messages`
- App Group: `group.com.blainemiller.zap`
