<p align="center">
  <a href="https://wemiller.com/apps/zap/"><img src="docs/readme/icon.png" width="128" height="128" alt="Zap's app icon"></a>
</p>

<h1 align="center">Zap</h1>

<p align="center"><b>Race to answer. Press your luck.</b></p>

<p align="center">
  <a href="https://apps.apple.com/app/id6776907420"><img src="docs/readme/app-store.png" height="44" alt="Get Zap on the App Store"></a>&nbsp;
  <a href="https://wemiller.com/apps/zap/"><img src="docs/readme/website.png" height="44" alt="See more on the website"></a>
</p>

<p align="center">
  <img src="docs/readme/hero.webp" width="100%" alt="Five Zap screens on an iPhone: the category list, a question against the clock, the menu, the card grid with a pot of six points, and a winner">
</p>

You know that friend who shouts the answer before the question is finished? Zap was made for beating them.

You both get the same question on the same clock. Be right and be first, and you win a turn at the cards. Now comes the hard part: knowing when to stop.

## How a round goes wrong

- **Press your luck.** Flip cards worth 1, 2 or 3 points, then lock in your pot or go again. Two Zaps hide among the nine cards, and one is enough to wipe out your round.
- **27 categories, over 5,000 questions.** Science, history, anime, the Bible, six sports and plenty more. New questions arrive by themselves, with no app update.
- **Duels anywhere.** Pass the phone across the couch, take turns in iMessage, or play on Game Center, live or whenever you both have a minute.
- **Friends join by link.** Send one, and they play right in their browser.
- **Nine languages, one duel.** The questions are translated too, in the same order, so you can each play in your own language.
- **Solo works offline.** So does Pass N' Play. Handy in a tent.

## Free, and a few extras

Nine categories, every mode and every leaderboard are free, with no ads and no tracking.

The other 18 categories come in five optional packs. You buy a pack once, and you can pick one to keep for free. An optional Player Won subscription opens all of them while you're subscribed. Friends you invite always join free, whatever you picked.

## Get it

[Download Zap from the App Store](https://apps.apple.com/app/id6776907420). It runs on iPhone and iPad with iOS or iPadOS 17 or later.

## Build it yourself

You need a Mac with a current version of Xcode, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) to make the project file. Zap expects three other projects next to it, in these exact folders:

```sh
mkdir quiznight && cd quiznight
git clone https://github.com/blaineam/MillerKit.git Libraries/MillerKit
git clone https://github.com/blaineam/Tether.git
git clone https://github.com/blaineam/ark.git _shared
git clone https://github.com/blaineam/Zap.git
cd Zap
brew install xcodegen
xcodegen generate
open Zap.xcodeproj
```

Choose your own team under Signing, then press Run. [How Zap works](docs/HOW-IT-WORKS.md) explains the code, the tests, and how new questions reach the app.

## Got a spark?

Bugs, ideas and pull requests are all welcome. [Open an issue](https://github.com/blaineam/Zap/issues), or read [how to contribute](CONTRIBUTING.md) first. We keep things friendly here, and the [code of conduct](CODE_OF_CONDUCT.md) says how. For a security problem, please use **Report a vulnerability** on the Security tab.

## The people behind the lightning

Zap is a rebuild of a game first started in 2014.

- **Marty Buck** made the branding.
- **Austin Buck** did the sound design and gave the game its original spark. The 2014 sound effects are still in here. They belong to Austin and aren't part of the open-source license.
- **Blaine Miller** wrote the code and the theme music.
- Many of the questions come from the [Open Trivia Database](https://opentdb.com). The question packs are shared under [CC BY-SA 4.0](content/ATTRIBUTION.md).

## License

Zap's code is free software under the [GNU AGPL, version 3 or later](LICENSE). Read it, learn from it, change it and share it, as long as you pass the same freedoms on.

The name, icon and artwork stay with Zap, and [TRADEMARKS.md](TRADEMARKS.md) explains what that means for a fork. Parts made by other people keep [their own licenses](THIRD-PARTY-NOTICES.md).

<p align="center"><sub>Made by <a href="https://wemiller.com">Blaine Miller</a>, along with <a href="https://wemiller.com/apps/">a whole family of apps</a>.</sub></p>
