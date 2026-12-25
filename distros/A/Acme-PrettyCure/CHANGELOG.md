# Changelog

All notable changes to Acme-PrettyCure are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Versions up to 0.1.3 were released from `Changes`, before this file existed.

## [Unreleased]

## [3.1.1] - 2026-12-24

- The Docker image is on scratch, with Perl built on Alpine Linux and only the Alpine packages it is linked to (musl, OpenSSL, zlib, the libraries of the images, the certificates and the time zones), instead of distroless: Grype finds 1 vulnerability in it (of Perl 5.44.0 itself) instead of 19, as glibc and the Debian packages that Debian does not fix are not there. It is 78 MB instead of 89 MB. TZ, the volume of the cache and `--entrypoint perl` work as before

- The Docker image of the newest version is built again between releases, when Grype finds a vulnerability of one of its Alpine packages that Alpine has a fix for (the weekly scan of image-scan.yml), and pushed if it has fewer: `latest` and `<version>` then point to a new image of the same version, with the packages of the day. Pin a digest (`@sha256:...`) to keep an image as it is

## [3.1.0] - 2026-12-15

- The Docker image is on distroless (gcr.io/distroless/base-debian13), with Perl and the libraries it is linked to copied in, instead of perl:5.44-slim: without a shell, apt, curl, the headers of libc and make, which the command did not use. It is a third of the size (264 MB to 89 MB), and Grype finds 19 vulnerabilities in it instead of 349 (2 of high and none of critical, instead of 113 and 16). There is no `sh` to run with `--entrypoint`: run `perl` instead. The user is still precure (uid 1000), so that a volume of the cache made before is hers (#87)
- The styles and forms in which a girl keeps her name (the Star Kiraring Form, the styles of Mahō Tsukai, the form changes of Happiness Charge, ...) are `Acme::PrettyCure::Style`: `$girl->styles` gives hers, and `$girl->style_up($name, @buddies)` says the words to take one, by its name in the data or its title, and returns her as she is. `Acme::PrettyCure::SuperMove` and it are under `Acme::PrettyCure::Ensemble` (#85)

## [3.0.1] - 2026-12-13

- The five of FiveGoGo say their finale (Yes! プリキュア5!) when they transform with MilkyRose, who transforms after it; before, there was no finale with her among them. In the movies with the girls of FiveGoGo too (#76)
  - MilkyRose no longer counts as one of the five: CureDream with three of the others and MilkyRose says no finale
- The third girl of a series of a pair transforms with her team: after the pair, ShinyLuminous of MaxHeart and CureFelice of MahoGirls say their lines and are transformed, in the teams of the movies too; before, they were silent and not transformed. To `transform` her again after the team now dies with "already transformed" (#75)

## [3.0.0] - 2026-12-11

- `girls` takes First only for a team left out (or undef): `girls(0)` and `girls('')` die as teams that are not there, as `precure girls 0` does (#69)
- `transform` with the girls of other series as buddies (the teams of the movies): after her own team, those of each other series transform as their series does, and a girl of no series on her own (#68)
  - DreamStars, ALaModeMovie, HealingoodMovie and WonderfulMovie died before; now they transform
  - In the other movies of more than one series (AllStarDX, NewStage, AllStarF and so on), the girls of the other series were silent and not transformed; now they say their lines and are transformed
- The Docker image `ghcr.io/kan/p5-acme-prettycure` (amd64 and arm64), to try the command without a Perl 5.44: `docker run --rm -it ghcr.io/kan/p5-acme-prettycure transform HeartCatch` (#47)
- The command `precure` (Acme::PrettyCure::CLI): `now`, `works`, `girls`, `transform`, `move` (they transform, and do their first finishing move), `allstar` and `image` from the terminal, with `--lang en` (#46)
- `Acme::PrettyCure->girl($name)`: a girl by the name of her class (CureBlack, ...). The message of `girls` for an unknown team is without the place in the code (#46)
- The names, the titles and the words in English (Acme::PrettyCure::I18N, with Locale::Maketext), for nobody's good: `use Acme::PrettyCure lang => 'en'`, `Acme::PrettyCure->lang('en')` or ACME_PRETTYCURE_LANG=en (en_US.UTF-8 too; a language that is not there warns and is Japanese; not LANG: Japanese stays the default). The names of the girls and the fairies and the titles are of the official English (and else of en.wikipedia.org); the words without a translation are in Hepburn (Purikyua Māburu Sukuryū), and those with a kanji in Japanese. `name` of Acme::PrettyCure::Fairy is a method now, not a reader of the field, and `use Acme::PrettyCure` dies with an argument but `lang` (#53)
- `AllStar` has all the girls of the TV series up to StarDetective (91 girls, from 33), and `allstar` transforms them after the girls it transformed before (#45)
- `movie` and `movies` give the movies (Acme::PrettyCure::Movie), with their titles and the days they were released: the 21 movies of the series and the 14 movies across the series; `movies` of a series (Acme::PrettyCure::Work) gives its movies (#45)
- The teams of the movies across the series from 2014 on: AllStarNewStage3, AllStarSpringCarnival, AllStarMiracleMagic, DreamStars, SuperStars, AllStarMemories, MiracleUniverse, MiracleLeap and AllStarF (#45)
- CureMofurun, CureSupreme and CurePuka, the girls only of the movies after CureEcho; CureSupreme and CurePuka say nothing when they transform, as what they say is not known (#45)
- The finishing moves (Acme::PrettyCure::SuperMove), with their names and what the girls say when they do them: `super_moves`, `super_move` and a method by the name of each move (`marble_screw`) of a girl; the moves of First, プリキュア・マーブル・スクリュー and プリキュア・レインボー・ストーム, come first, and the other series follow (#52)
- The finishing moves of the series from Max Heart to Suite: 40 moves, from プリキュア・マーブル・スクリュー・マックス to プリキュア・スイートセッション・アンサンブル・クレッシェンド; a line of a move may be said by some of the girls at once (#52)
- The finishing moves of the series from Smile to Hugtto: 54 moves, from プリキュア・ハッピーシャワー to プリキュア・オール・フォー・ユー (#52)
- The finishing moves of the series from StarTwinkle to StarDetective: 53 moves, from プリキュア・スター・パンチ to プリキュア・スターディテクティブ; all the TV series now have their moves (#52)
- A girl transforms by the name of the call of her series, in ASCII or in Japanese without the marks (`dual_aurora_wave` / `デュアルオーロラウェイブ`, `metamorphose`, ...), for the 20 series and the 9 girls with a call in ja.wikipedia.org; a girl of another series dies at it, with her own call (`transform_calls`, `transform_by`) (#51)
- `wikipedia_url` and `wikipedia_title` of a series (Acme::PrettyCure::Work) give its article in ja.wikipedia.org; MaxHeart and FiveGoGo give the articles of First and Five, which they are in (#50)
- The partner fairies say their lines, with their names, when the girls transform (`say` of Acme::PrettyCure::Fairy): スタート! and エレメントレベル上昇 of Healingood, and the answers of the fairies of Delicious; `challenge` of Healingood and Delicious gives more lines (キュアタッチ!, にぎにぎ! and so on: what a girl says, with her fairy or not, but not what her fairy says alone), and `powerup` of a transformed girl says the words of the form (未来を照らし! of CureBright, 勇気を運べ! of CureWindy) (#48)
- **Breaking:** `transform` says the lines of the data, and no longer calls `challenge`: a class of a user's own that overrides `challenge` to change what she says when she transforms says the lines of the data now (#48)
- More other forms of the girls (#49): キュアエンジェル of Fresh, スーパーシルエット of HeartCatch, プリンセスフォーム and ウルトラプリキュア of Smile, フォーエバーラブリー, and キュアキャンディ and キュアアルカナ・シャドウ, which are not stronger forms; `forms` of these girls gives more names
- `powerup(@buddies)` takes the form of the team with the buddies who have it and are transformed as she is (a buddy not transformed stays as she is with a transformed girl), after the call of the team (スーパーシルエット, プリンセスフォーム, キュアエンジェル, and Bright and Windy), and gives them all in list context; from a stronger form, `powerup` takes the next one (ウルトラプリキュア from プリンセスフォーム); `powerup` does not take a form that is not stronger (CureCandy), and dies with "has no stronger form" for a girl who has only such forms (#49)
- CureTender, CureMirage, CureTomorrow, CureInfini, CureOasis and CureNoble, the girls of the middle of the series, each on her own; the first four say nothing when they transform, as what they say is not known (#49)

## [2.1.0] - 2026-12-08

- HappinessCharge (ハピネスチャージプリキュア!, 2014) is a TV series, with CureLovely, CurePrincess, CureHoney and CureFortune; `now` gives its girls after the last day of DokiDoki (#9)
- `full_name` of CurePrincess is the full name of 白雪ひめ, the princess of the Blue Sky Kingdom (#9)
- GoPrincess (Go!プリンセスプリキュア, 2015) is a TV series, with CureFlora, CureMermaid, CureTwinkle and CureScarlet (#9)
- `full_name` of CureScarlet is the royal name of 紅城トワ, the princess of the Hope Kingdom (#9)
- MahoGirls (魔法つかいプリキュア!, 2016) is a TV series: CureMiracle and CureMagical transform as a pair, with their fairy モフルン, and CureFelice on her own (#9)
- `cure_up_rapapa` of CureMiracle casts the spell of the magic users, with a wish (#9)
- ALaMode (キラキラ☆プリキュアアラモード, 2017) is a TV series, with CureWhip, CureCustard, CureGelato, CureMacaron, CureChocolat and CureParfait (#9)
- `explain` of CureCustard is what 有栖川ひまり always says about sweets (#9)
- Hugtto (HUGっと!プリキュア, 2018) is a TV series, with CureYell, CureAnge, CureEtoile, CureMacherie and CureAmour (#9)
- `model_number` of CureAmour is the model of ルールー・アムール, an android (#9)
- StarTwinkle (スター☆トゥインクルプリキュア, 2019) is a TV series, with CureStar, CureMilky, CureSoleil, CureSelene and CureCosmo (#9)
- `id_number` of CureMilky is the ID number of 羽衣ララ on the planet Samaan (#9)
- Healingood (ヒーリングっど♥プリキュア, 2020) is a TV series, with CureGrace, CureFontaine, CureSparkle and CureEarth, each with her partner (#9)
- `apparent_age` of CureEarth is how old 風鈴アスミ looks, born of the earth just now (#9)
- Tropical (トロピカル～ジュ!プリキュア, 2021) is a TV series, with CureSummer, CureCoral, CurePapaya, CureFlamingo and CureLaMer (#9)
- `full_name` of CureLaMer is the full name of ローラ, the mermaid (#9)
- Delicious (デリシャスパーティ♡プリキュア, 2022) is a TV series, with CurePrecious, CureSpicy, CureYumYum and CureFinale (#9)
- `kcal_punch` of CurePrecious is the punch of 和実ゆい, of 500 kcal or of as much as you give (#9)
- HirogaruSky (ひろがるスカイ!プリキュア, 2023) is a TV series, with CureSky, CurePrism, CureWing, CureButterfly and CureMajesty (#9)
- `hero_time` of CureSky is what ソラ・ハレワタール always says (#9)
- Wonderful (わんだふるぷりきゅあ!, 2024) is a TV series, with CureWonderful, CureFriendy, CureNyammy and CureLillian (#9)
- `cat_team` of CureNyammy is the name of the cats, for ユキ would not say "wan" (#9)
- YouAndIdol (キミとアイドルプリキュア♪, 2025) is a TV series, with CureIdol, CureWink, CureKyunKyun, CureZukyoon and CureKiss (#9)
- `kyun` of CureKyunKyun is what 紫雨こころ always says (#9)
- StarDetective (名探偵プリキュア!, 2026), on air, is a TV series, with CureAnswer, CureMystic, CureEclair and CureArcana; `now` is its girls (#9)
- A series on air has no last day nor episodes yet: `last_aired` and `episodes` of Acme::PrettyCure::Work are undef for it, and `is_on_air` is true from its first day on (#9)
- `answer` of CureAnswer is what 明智あんな says when she has solved the case (#9)

## [2.0.0] - 2026-11-29

- **Breaking:** Perl 5.44 or later is required. The classes are written with `feature 'class'` instead of Moo, and Moo, UNIVERSAL::require, List::MoreUtils and Math::Random::MT are no longer needed (#8)
- The data of the series and the girls is in Acme::PrettyCure::Data, and how a team transforms is Acme::PrettyCure::Team; what the girls say and return is the same as in 1.0.0 (#8)
- `now` is the series on air on a day, from the days each series was on air, and takes `on => $day`; after the last series in the data, it is the last one (#8)
- `work` and `works` give the TV series (Acme::PrettyCure::Work): the title, the days on air, the number of episodes, the girls and the fairies (#8)
- `fairy` of a girl is her partner fairy (Acme::PrettyCure::Fairy), and `form` and `forms` give her other forms; `powerup` is her first other form (#8)
- **Breaking:** `image` draws the image in the terminal itself, by the Kitty graphics protocol, the inline images of iTerm2, Sixel, or 24-bit colors and half blocks, as the terminal has (`protocol => ...` to choose), `width` cells wide; aview is no longer used. The image is fetched over HTTPS with HTTP::Tiny and kept in `~/.cache/acme-prettycure`; Furl, Net::DNS::Lite and Cache::LRU are no longer needed (#8)
- The images of the girls of Smile and DokiDoki, which moved on the official site, are found again, and CureBerry shows her own image instead of CurePeach's (#8)
- A girl of DokiDoki shows her alone: her image on the official site is a sprite of her poses, and `image` cuts out the first of them (`image_crop` of the data, `crop` of Acme::PrettyCure::Image)
- The documentation is written in Japanese, with the list of the features of Perl the module uses, and `allstar` is documented (#8)
- Work on Windows: a girl of DokiDoki who transforms alone calls the user by USERNAME, as getpwuid is not there, and the images are kept in `%LOCALAPPDATA%\acme-prettycure`. The tests run on Linux, macOS and Windows (#21)
- **Breaking:** `is_precure` returns a boolean (`true` or `false`) instead of 1 or 0, and also takes one (#8)

## [1.0.0] - 2026-11-28

- Document that only the latest stable Perl is supported, and why (#6)
- Build the distribution with Module::Build::Tiny instead of Module::Build (#6)
- Pass the tests when installed from CPAN: they no longer need `.` in `@INC`, which Perl has not had since 5.26 (#7)
- `birthday` returns the birthday as a Time::Piece; it died for CureBlack, CureBloom, CureEgret and ShinyLuminous, and gave the current time for CureWhite (#7)
- `girls` with an unknown team dies with the name of the team, not `$team` (#7)
- The `AllStar` team has the members of "DokiDoki! Precure", whom the `allstar` method already transforms (#7)
- A girl of "DokiDoki! Precure" who transforms alone no longer warns "Redundant argument in sprintf" (#7)
- Fix the heading of `girls` and the addresses of the authors in the documentation (#7)

## [0.1.3] - 2014-01-03

- Add the members of "DokiDoki! Precure"

## [0.1] - 2013-02-03

- Add the title "DokiDoki! Precure"
- Change Any::Moose to Moo

## [0.08] - 2012-11-04

- Support the image method

## [0.072] - 2012-10-21

- Fix a bug when Moose is used

## [0.07] - 2012-10-06

- Fix the transform message of Suite
- Support colorized transform messages

## [0.06] - 2012-10-02

- Add `challenge_with_jankenpon` to CurePeace (thanks @maka2_donzoko)

## [0.05] - 2012-06-10

- Add the title "Smile Precure"
- Add the girl "CureEcho"
- Add the group "AllStarNewStage"

## [0.04] - 2011-10-25

- Add the title "Suite Precure"
- Add the girl "CureFlower"
- Add the group "AllStarDX3"
- Fix the challenge at transform

## [0.03] - 2010-12-08

- Add the TV series info (thanks yappo)
- CureBlack and CureWhite are 15 years old in MaxHeart

## [0.02] - 2010-12-06

- Fix bugs
- Add the teams "AllStarDX1" and "AllStarDX2"

## [0.01] - 2010-11-30

- Original version

[3.1.1]: https://github.com/kan/p5-acme-prettycure/releases/tag/v3.1.1
[3.1.0]: https://github.com/kan/p5-acme-prettycure/releases/tag/v3.1.0
[3.0.1]: https://github.com/kan/p5-acme-prettycure/releases/tag/v3.0.1
[3.0.0]: https://github.com/kan/p5-acme-prettycure/releases/tag/v3.0.0
[2.1.0]: https://github.com/kan/p5-acme-prettycure/releases/tag/v2.1.0
[2.0.0]: https://github.com/kan/p5-acme-prettycure/releases/tag/v2.0.0
[1.0.0]: https://github.com/kan/p5-acme-prettycure/releases/tag/v1.0.0
[0.1.3]: https://metacpan.org/release/MIKIHOSHI/Acme-PrettyCure-0.1.3
[0.1]: https://metacpan.org/release/MIKIHOSHI/Acme-PrettyCure-0.1
[0.08]: https://metacpan.org/release/MIKIHOSHI/Acme-PrettyCure-0.08
[0.072]: https://metacpan.org/release/MIKIHOSHI/Acme-PrettyCure-0.072
[0.07]: https://metacpan.org/release/MIKIHOSHI/Acme-PrettyCure-0.07
[0.06]: https://metacpan.org/release/MIKIHOSHI/Acme-PrettyCure-0.06
[0.05]: https://metacpan.org/release/MIKIHOSHI/Acme-PrettyCure-0.05
[0.04]: https://metacpan.org/release/MIKIHOSHI/Acme-PrettyCure-0.04
[0.03]: https://metacpan.org/release/MIKIHOSHI/Acme-PrettyCure-0.03
[0.02]: https://metacpan.org/release/MIKIHOSHI/Acme-PrettyCure-0.02
[0.01]: https://metacpan.org/release/MIKIHOSHI/Acme-PrettyCure-0.01
