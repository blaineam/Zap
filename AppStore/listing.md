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
• Solo — sharpen up across 19 categories.
• Pass N' Play — hand the phone back and forth for a local duel.
• Live — real-time Game Center matches: same question, racing the clock.
• Turn-Based — async Game Center matches at your own pace.
• iMessage — start a match and take your turn right in the conversation.

19 CATEGORIES, 4,000+ QUESTIONS (AND GROWING)
General Knowledge, Science, History, Geography, Film & TV, Television, Music,
Sports, Video Games, Anime, and more. New questions arrive automatically — no
app update required. Climb the leaderboards and unlock 12 achievements.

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
First spark! Solo, Pass N' Play, real-time + turn-based Game Center, and iMessage
trivia duels across 19 categories and 4,000+ questions, with leaderboards,
12 achievements, and over-the-air question updates.

## URLs
- Support: https://wemiller.com/apps/zap/
- Marketing: https://wemiller.com/apps/zap/
- Privacy: https://wemiller.com/apps/zap/#privacy

## Game Center configuration (App Store Connect → Features)
Leaderboards (IDs must match GameCenterManager):
- `zap.global.wins` — Wins (high score, integer)
- `zap.global.bestScore` — Best Match Score (high score, integer)
- `zap.global.streak` — Best Streak (high score, integer)

Achievements (IDs must match AchievementEngine.ID; create each in ASC):
| ID | Title | Description | Points | Hidden |
|---|---|---|---|---|
| `zap.ach.firstWin` | First Spark | Win your first match. | 10 | No |
| `zap.ach.win10` | Charged Up | Win 10 matches. | 20 | No |
| `zap.ach.win25` | Overloaded | Win 25 matches. | 30 | No |
| `zap.ach.perfectGame` | Flawless | Answer every question correctly in a match. | 25 | No |
| `zap.ach.streak5` | On a Roll | Get 5 correct answers in a row. | 10 | No |
| `zap.ach.streak10` | Unstoppable | Get 10 correct answers in a row. | 20 | No |
| `zap.ach.speedster` | Quick Draw | Answer 25 questions correctly in under 3 seconds. | 20 | No |
| `zap.ach.highScorer` | High Voltage | Score 1,200+ in a single match. | 15 | No |
| `zap.ach.explorer` | Explorer | Play 10 different categories. | 15 | No |
| `zap.ach.categoryMaster` | Category Master | Play all 19 categories. | 30 | No |
| `zap.ach.dedicated` | Dedicated | Play 50 matches. | 20 | No |
| `zap.ach.brainiac` | Brainiac | Answer 500 questions correctly. | 30 | No |

Note: real-time "Live" matches use GKMatch (online matchmaking) — no extra
entitlement beyond Game Center. Turn-based uses GKTurnBasedMatch.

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

## App Store
- Live: https://apps.apple.com/us/app/zap-trivia/id6776907420 (App ID 6776907420, "Zap Trivia")
