package Acme::PrettyCure::Data;
use v5.44;
use utf8;

# All the data of Acme::PrettyCure: the TV series, the teams, the movies, and the girls.
# Acme::PrettyCure, Acme::PrettyCure::Girl, Acme::PrettyCure::Team and Acme::PrettyCure::Movie read
# it; this file has no code of its own besides
# the functions at the end, so that adding a series is adding to the data here (and a test).
#
# The strings of the transform calls and the finales take two placeholders:
#
#   {!}      as many "!" as the girls who transform together (one girl: "!", five girls: "!!!!!")
#   {count}  the word for that number, from `count` of the series ("ふたり", "三人", "みんな")

# The TV series, in the order they were on air (Acme::PrettyCure::Work).
#
#   number    the place of the series in the whole of Pretty Cure
#   wikipedia the title of its article in ja.wikipedia.org, as Wikipedia writes it (Work->wikipedia_url
#             makes the URL of it). MaxHeart and FiveGoGo have no article of their own: they are in
#             the articles of First and Five
#   on_air    the days of the first and the last episodes (YYYY-MM-DD), on TV Asahi (from the table
#             of the series in ja.wikipedia.org/wiki/プリキュアシリーズ, as of 2026-11-28);
#             Acme::PrettyCure->now is the series on air on a day. The last series may be on air
#             still: then only the first day is given
#   episodes  the number of episodes (none for the series on air)
#   fairies   the fairies of the whole team, besides the partner of each girl (`fairy` of the girl)
#   powerups  the forms its girls take together (`team_form` of the forms), and what the leader says
#             then (`call`), when they `powerup` together (#49)
#   transform how its girls transform together (Acme::PrettyCure::Team):
#
#               futari  the leader says the call of the pair, and the buddy transforms with her;
#                       then the other girls, each on her own
#               each    the leader transforms, then each buddy on her own; with `finale_with`
#                       buddies (but those who transform 'alone', who come after it), the finale
#               chain  the leader transforms, and each buddy transforms after her; the leader
#                       says the finale
#
#             and `calls`: the calls its girls transform with (#51), the name of the method (in ASCII)
#             to the words, as ja.wikipedia.org writes them (with "!" for "！"). A girl transforms
#             by the method (`dual_aurora_wave`), or by the words without the marks
#             (`デュアルオーロラウェイブ`). None for a series with no call in the sources
my %SERIES = (
    First => {
        number    => 1,
        title     => 'ふたりはプリキュア',
        wikipedia => 'ふたりはプリキュア',
        on_air    => [ '2004-02-01', '2005-01-30' ],
        episodes  => 49,
        members   => [qw(CureBlack CureWhite)],
        transform => {
            style => 'futari',
            calls => { dual_aurora_wave => 'デュアル・オーロラ・ウェイブ!' },
        },
    },
    MaxHeart => {
        number    => 2,
        title     => 'ふたりはプリキュア Max Heart',
        wikipedia => 'ふたりはプリキュア',
        on_air    => [ '2005-02-06', '2006-01-29' ],
        episodes  => 47,
        members   => [qw(CureBlackMH CureWhiteMH ShinyLuminous)],
        transform => {
            style => 'futari',
            calls => { dual_aurora_wave => 'デュアル・オーロラ・ウェイブ!' },
        },
    },
    SplashStar => {
        number    => 3,
        title     => 'ふたりはプリキュア Splash☆Star',
        wikipedia => 'ふたりはプリキュア Splash Star',
        on_air    => [ '2006-02-05', '2007-01-28' ],
        episodes  => 49,
        members   => [qw(CureBloom CureEgret)],
        transform => {
            style => 'futari',
            calls => { dual_spiritual_power => 'デュアル・スピリチュアル・パワー!' },
        },
    },
    Five => {
        number    => 4,
        title     => 'Yes!プリキュア5',
        wikipedia => 'Yes!プリキュア5',
        on_air    => [ '2007-02-04', '2008-01-27' ],
        episodes  => 49,
        fairies   => [qw(ココ ナッツ)],
        members   => [qw(CureDream CureRouge CureLemonade CureMint CureAqua)],
        transform => {
            calls  => { metamorphose => 'プリキュア・メタモルフォーゼ!' },
            style       => 'each',
            finale_with => 4,
            finale      => [ '希望の力と、未来の光', '華麗に羽ばたく五つの心!', 'Yes! プリキュア5!' ],
        },
    },
    FiveGoGo => {
        number    => 5,
        title     => 'Yes!プリキュア5GoGo!',
        wikipedia => 'Yes!プリキュア5',
        on_air    => [ '2008-02-03', '2009-01-25' ],
        episodes  => 48,
        fairies   => [qw(ココ ナッツ シロップ ミルク)],
        members   => [qw(CureDream CureRouge CureLemonade CureMint CureAqua MilkyRose)],
        transform => {
            calls  => { metamorphose => 'プリキュア・メタモルフォーゼ!' },
            style       => 'each',
            finale_with => 4,
            finale      => [ '希望の力と、未来の光', '華麗に羽ばたく五つの心!', 'Yes! プリキュア5!' ],
        },
    },
    Fresh => {
        number    => 6,
        title     => 'フレッシュプリキュア!',
        wikipedia => 'フレッシュプリキュア!',
        on_air    => [ '2009-02-01', '2010-01-31' ],
        episodes  => 50,
        fairies   => [qw(タルト シフォン)],
        members   => [qw(CurePeach CureBerry CurePine CurePassion)],
        powerups  => { CureAngel => { call => ['ホワイトハートはみんなの心! 羽ばたけフレッシュ キュアエンジェル!'] } },
        transform => {
            calls  => { change_precure_beat_up => 'チェインジ・プリキュア ビートアップ!' },
            style  => 'chain',
            call   => 'チェインジ・プリキュア! ビートアップ{!}',
            finale => ['フレッシュプリキュア{!}'],
        },
    },
    HeartCatch => {
        number    => 7,
        title     => 'ハートキャッチプリキュア!',
        wikipedia => 'ハートキャッチプリキュア!',
        on_air    => [ '2010-02-07', '2011-01-30' ],
        episodes  => 49,
        members   => [qw(CureBlossom CureMarine CureSunshine CureMoonlight)],
        powerups  => {
            SuperSilhouette => {
                call => ['鏡よ鏡、プリキュアに力を! 世界に輝く一面の花、ハートキャッチプリキュア! スーパーシルエット!!'],
            },
        },
        transform => {
            calls  => { open_my_heart => 'プリキュア・オープンマイハート!' },
            style  => 'chain',
            call   => 'プリキュア・オープンマイハート{!}',
            finale => ['ハートキャッチプリキュア{!}'],
        },
    },
    Suite => {
        number    => 8,
        title     => 'スイートプリキュア♪',
        wikipedia => 'スイートプリキュア♪',
        on_air    => [ '2011-02-06', '2012-01-29' ],
        episodes  => 48,
        fairies   => [qw(ハミィ)],
        members   => [qw(CureMelody CureRhythm CureBeat CureMuse)],
        transform => {
            calls  => { precure_modulation => 'レッツプレイ! プリキュア・モジュレーション!' },
            style  => 'chain',
            count  => [ '', 'ふたり', '三人', 'みんな' ],
            finale => [ '届け、{count}の組曲!', 'スイートプリキュア{!}' ],
        },
    },
    Smile => {
        number    => 9,
        title     => 'スマイルプリキュア!',
        wikipedia => 'スマイルプリキュア!',
        on_air    => [ '2012-02-05', '2013-01-27' ],
        episodes  => 48,
        fairies   => [qw(キャンディ)],
        members   => [qw(CureHappy CureSunny CurePeace CureMarch CureBeauty)],
        powerups  => { PrincessForm => { call => [ 'ペガサスよ、私達に力を!', 'プリキュア・プリンセスフォーム!' ] } },
        transform => {
            calls  => { smile_charge => 'プリキュア、スマイルチャージ!' },
            style       => 'each',
            finale_with => 4,
            finale      => [ '五つの心が導く未来!', '輝け! スマイルプリキュア!' ],
        },
    },
    DokiDoki => {
        number    => 10,
        title     => 'ドキドキ!プリキュア',
        wikipedia => 'ドキドキ!プリキュア',
        on_air    => [ '2013-02-03', '2014-01-26' ],
        episodes  => 49,
        members   => [qw(CureHeart CureDiamond CureRosetta CureSword CureAce)],
        transform => {
            calls  => { love_link => 'プリキュア、ラブリンク!' },
            style  => 'chain',
            call   => 'プリキュア{!} ラブリンク{!} L・O・V・E{!}',
            finale => ['響け、愛の鼓動{!} ドキドキ!プリキュア{!}'],

            # One girl who transforms alone says her message (`message` of the girl) instead.
            alone => 'message',
        },
    },
    HappinessCharge => {
        number    => 11,
        title     => 'ハピネスチャージプリキュア!',
        wikipedia => 'ハピネスチャージプリキュア!',
        on_air    => [ '2014-02-02', '2015-01-25' ],
        episodes  => 49,
        members   => [qw(CureLovely CurePrincess CureHoney CureFortune)],
        transform => {
            style  => 'chain',
            finale => [ 'ハピネス注入! 幸せチャージ!', 'ハピネスチャージプリキュア!' ],
        },
    },
    GoPrincess => {
        number    => 12,
        title     => 'Go!プリンセスプリキュア',
        wikipedia => 'Go!プリンセスプリキュア',
        on_air    => [ '2015-02-01', '2016-01-31' ],
        episodes  => 50,
        fairies   => [qw(パフ アロマ)],
        members   => [qw(CureFlora CureMermaid CureTwinkle CureScarlet)],
        transform => {
            calls  => { princess_engage => 'プリキュア! プリンセスエンゲージ!' },
            style  => 'chain',
            call   => 'プリキュア! プリンセスエンゲージ!',
            finale => [ '強く! 優しく! 美しく!', 'Go! プリンセスプリキュア!' ],
        },
    },
    MahoGirls => {
        number    => 13,
        title     => '魔法つかいプリキュア!',
        wikipedia => '魔法つかいプリキュア!',
        on_air    => [ '2016-02-07', '2017-01-29' ],
        episodes  => 50,
        members   => [qw(CureMiracle CureMagical CureFelice)],
        transform => {
            style => 'futari',
            calls => { miracle_magical_jewelryle => 'ミラクル・マジカル・ジュエリーレ!' },
        },
    },
    ALaMode => {
        number    => 14,
        title     => 'キラキラ☆プリキュアアラモード',
        wikipedia => 'キラキラ☆プリキュアアラモード',
        on_air    => [ '2017-02-05', '2018-01-28' ],
        episodes  => 49,
        fairies   => [qw(ペコリン)],
        members   => [qw(CureWhip CureCustard CureGelato CureMacaron CureChocolat CureParfait)],
        transform => {
            style  => 'chain',
            finale => ['キラキラ☆プリキュアアラモード!'],
        },
    },
    Hugtto => {
        number    => 15,
        title     => 'HUGっと!プリキュア',
        wikipedia => 'HUGっと!プリキュア',
        on_air    => [ '2018-02-04', '2019-01-27' ],
        episodes  => 49,
        fairies   => [qw(ハリー はぐたん)],
        members   => [qw(CureYell CureAnge CureEtoile CureMacherie CureAmour)],
        transform => {
            calls  => { mirai_crystal_heart_kiratto => 'ミライクリスタル! ハート、キラっと!' },
            style  => 'chain',
            call   => 'ミライクリスタル! ハート、キラっと!',
            finale => ['HUGっと!プリキュア!'],
        },
    },
    StarTwinkle => {
        number    => 16,
        title     => 'スター☆トゥインクルプリキュア',
        wikipedia => 'スター☆トゥインクルプリキュア',
        on_air    => [ '2019-02-03', '2020-01-26' ],
        episodes  => 49,
        fairies   => [qw(フワ プルンス)],
        members   => [qw(CureStar CureMilky CureSoleil CureSelene CureCosmo)],
        transform => {
            calls  => { color_charge => 'スターカラーペンダント! カラーチャージ!' },
            style  => 'chain',
            call   => 'スターカラーペンダント! カラーチャージ!',
            finale => ['スター☆トゥインクルプリキュア!'],
        },
    },
    Healingood => {
        number    => 17,
        title     => 'ヒーリングっど♥プリキュア',
        wikipedia => 'ヒーリングっど♥プリキュア',
        on_air    => [ '2020-02-02', '2021-02-21' ],
        episodes  => 45,
        members   => [qw(CureGrace CureFontaine CureSparkle CureEarth)],
        transform => {
            calls  => { precure_operation => 'プリキュア・オペレーション!' },
            style  => 'chain',
            finale => ['地球をお手当て! ヒーリングっど♥プリキュア!'],
        },
    },
    Tropical => {
        number    => 18,
        title     => 'トロピカル～ジュ!プリキュア',
        wikipedia => 'トロピカル〜ジュ!プリキュア',
        on_air    => [ '2021-02-28', '2022-01-30' ],
        episodes  => 46,
        fairies   => [qw(くるるん)],
        members   => [qw(CureSummer CureCoral CurePapaya CureFlamingo CureLaMer)],
        transform => {
            calls  => { tropical_change => 'プリキュア! トロピカルチェンジ!' },
            style  => 'chain',
            finale => ['トロピカル～ジュ!プリキュア!'],
        },
    },
    Delicious => {
        number    => 19,
        title     => 'デリシャスパーティ♡プリキュア',
        wikipedia => 'デリシャスパーティ♡プリキュア',
        on_air    => [ '2022-02-06', '2023-01-29' ],
        episodes  => 45,
        members   => [qw(CurePrecious CureSpicy CureYumYum CureFinale)],
        transform => {
            calls  => { delicious_standby_party_go => 'プリキュア! デリシャスタンバイ! パーティ・ゴー!' },
            style  => 'chain',
            finale => ['デリシャスパーティ♡プリキュア!'],
        },
    },
    HirogaruSky => {
        number    => 20,
        title     => 'ひろがるスカイ!プリキュア',
        wikipedia => 'ひろがるスカイ!プリキュア',
        on_air    => [ '2023-02-05', '2024-01-28' ],
        episodes  => 50,
        members   => [qw(CureSky CurePrism CureWing CureButterfly CureMajesty)],
        transform => {
            style  => 'chain',
            finale => ['ひろがるスカイ!プリキュア!'],
        },
    },
    Wonderful => {
        number    => 21,
        title     => 'わんだふるぷりきゅあ!',
        wikipedia => 'わんだふるぷりきゅあ!',
        on_air    => [ '2024-02-04', '2025-01-26' ],
        episodes  => 50,
        fairies   => [qw(ニコ メエメエ)],
        members   => [qw(CureWonderful CureFriendy CureNyammy CureLillian)],
        transform => {
            calls  => { my_evolution => 'プリキュア・マイ・エボリューション!' },
            style  => 'chain',
            finale => ['わんだふるぷりきゅあ!'],
        },
    },
    YouAndIdol => {
        number    => 22,
        title     => 'キミとアイドルプリキュア♪',
        wikipedia => 'キミとアイドルプリキュア♪',
        on_air    => [ '2025-02-02', '2026-01-25' ],
        episodes  => 49,
        fairies   => [qw(プリルン メロロン タナカーン)],
        members   => [qw(CureIdol CureWink CureKyunKyun CureZukyoon CureKiss)],
        transform => {
            calls  => { light_up => 'プリキュア! ライトアップ!' },
            style  => 'chain',
            finale => ['ウィアー! キミとアイドルプリキュア!'],
        },
    },
    StarDetective => {
        number    => 23,
        title     => '名探偵プリキュア!',
        wikipedia => '名探偵プリキュア!',
        on_air    => ['2026-02-01'],
        members   => [qw(CureAnswer CureMystic CureEclair CureArcana)],
        transform => {
            calls  => { wake_up_time => 'プリキュア! ウェイクアップタイム!' },
            style  => 'chain',
            finale => ['名探偵プリキュア!'],
        },
    },
);

# The teams across the series, besides those of the movies (%MOVIES). A name of a series stands for
# all its members.
my %TEAMS = (

    # All the girls of the TV series. The girls only of the movies (CureEcho, ...) are not.
    AllStar => {
        members => [
            qw(MaxHeart SplashStar FiveGoGo Fresh HeartCatch Suite Smile DokiDoki),
            qw(HappinessCharge GoPrincess MahoGirls ALaMode Hugtto StarTwinkle Healingood),
            qw(Tropical Delicious HirogaruSky Wonderful YouAndIdol StarDetective),
        ],

        # How Acme::PrettyCure->allstar transforms them: each group is a leader and her buddies.
        # The groups of 1.0.0 come first, as they were (t/40_golden.t).
        # ShinyLuminous and MilkyRose are groups of their own, as the pair of First and the girls of
        # Five come without them.
        allstar => [
            'First',       ['ShinyLuminous'], 'SplashStar',      'Five',
            ['MilkyRose'], 'Fresh',           'HeartCatch',      'Suite',
            'Smile',       'DokiDoki',        'HappinessCharge', 'GoPrincess',
            'MahoGirls',   'ALaMode',         'Hugtto',          'StarTwinkle',
            'Healingood',  'Tropical',        'Delicious',       'HirogaruSky',
            'Wonderful',   'YouAndIdol',      'StarDetective',
        ],
    },
);

# The movies, in the order they were released (Acme::PrettyCure::Movie): the movies of the series
# and the movies across the series. The titles and the days are of the table of the movies in
# ja.wikipedia.org/wiki/プリキュアシリーズ, as of 2026-12-08; the short movies shown with them are not
# here.
#
#   title     its title
#   released  the day it was released (YYYY-MM-DD)
#   series    the series it is the movie of. Its girls are the girls of the series, and `guests`,
#             unless it has `members`
#   guests    the other girls in a movie of a series: of other series (a name of a series stands for
#             all its members; from the notes of the table and the characters of the page of the
#             movie), or only of the movie (CureMofurun)
#   members   the girls who are Pretty Cure in a movie across the series (from the characters of the
#             page of each movie in ja.wikipedia.org): a team, as Acme::PrettyCure->girls takes it.
#             A name of a series stands for all its members
my %MOVIES = (
    MaxHeartMovie => {
        title    => '映画 ふたりはプリキュア Max Heart',
        released => '2005-04-16',
        series   => 'MaxHeart',
    },
    MaxHeartMovie2 => {
        title    => '映画 ふたりはプリキュア Max Heart 2 雪空のともだち',
        released => '2005-12-10',
        series   => 'MaxHeart',
    },
    SplashStarMovie => {
        title    => '映画 ふたりはプリキュア Splash Star チクタク危機一髪!',
        released => '2006-12-09',
        series   => 'SplashStar',
    },
    FiveMovie => {
        title    => '映画 Yes!プリキュア5 鏡の国のミラクル大冒険!',
        released => '2007-11-10',
        series   => 'Five',
    },
    FiveGoGoMovie => {
        title    => '映画 Yes!プリキュア5GoGo! お菓子の国のハッピーバースディ♪',
        released => '2008-11-08',
        series   => 'FiveGoGo',
    },
    AllStarDX1 => {
        title    => '映画 プリキュアオールスターズDX みんなともだちっ☆奇跡の全員大集合!',
        released => '2009-03-20',
        members  => [qw(MaxHeart SplashStar FiveGoGo CurePeach CureBerry CurePine)],
    },
    FreshMovie => {
        title    => '映画 フレッシュプリキュア! おもちゃの国は秘密がいっぱい!?',
        released => '2009-10-31',
        series   => 'Fresh',
    },
    AllStarDX2 => {
        title    => '映画 プリキュアオールスターズDX2 希望の光☆レインボージュエルを守れ!',
        released => '2010-03-20',
        members  => [qw(MaxHeart SplashStar FiveGoGo Fresh CureBlossom CureMarine)],
    },
    HeartCatchMovie => {
        title    => '映画 ハートキャッチプリキュア! 花の都でファッションショー…ですか!?',
        released => '2010-10-30',
        series   => 'HeartCatch',
    },
    AllStarDX3 => {
        title    => '映画 プリキュアオールスターズDX3 未来にとどけ! 世界をつなぐ☆虹色の花',
        released => '2011-03-19',
        members  => [qw(MaxHeart SplashStar FiveGoGo Fresh HeartCatch CureMelody CureRhythm)],
    },
    SuiteMovie => {
        title    => '映画 スイートプリキュア♪ とりもどせ! 心がつなぐ奇跡のメロディ♪',
        released => '2011-10-29',
        series   => 'Suite',
    },
    AllStarNewStage => {
        title    => '映画 プリキュアオールスターズNewStage みらいのともだち',
        released => '2012-03-17',
        members  => [qw(MaxHeart SplashStar FiveGoGo Fresh HeartCatch Suite Smile CureEcho)],
    },
    SmileMovie => {
        title    => '映画 スマイルプリキュア! 絵本の中はみんなチグハグ!',
        released => '2012-10-27',
        series   => 'Smile',
    },
    AllStarNewStage2 => {
        title    => '映画 プリキュアオールスターズNewStage2 こころのともだち',
        released => '2013-03-16',
        members  => [
            qw(MaxHeart SplashStar FiveGoGo Fresh HeartCatch Suite Smile),
            qw(CureHeart CureDiamond CureRosetta CureSword),
        ],
    },
    DokiDokiMovie => {
        title    => '映画 ドキドキ!プリキュア マナ結婚!!? 未来につなぐ希望のドレス',
        released => '2013-10-26',
        series   => 'DokiDoki',
    },

    # CureEcho comes, though the 36 girls of the count of Toei are without her.
    AllStarNewStage3 => {
        title    => '映画 プリキュアオールスターズNewStage3 永遠のともだち',
        released => '2014-03-15',
        members  => [
            qw(MaxHeart SplashStar FiveGoGo Fresh HeartCatch Suite Smile DokiDoki),
            qw(CureLovely CurePrincess CureHoney CureEcho),
        ],
    },
    HappinessChargeMovie => {
        title    => '映画 ハピネスチャージプリキュア! 人形の国のバレリーナ',
        released => '2014-10-11',
        series   => 'HappinessCharge',
    },
    AllStarSpringCarnival => {
        title    => '映画 プリキュアオールスターズ 春のカーニバル♪',
        released => '2015-03-14',
        members  => [
            qw(MaxHeart SplashStar FiveGoGo Fresh HeartCatch Suite Smile DokiDoki),
            qw(HappinessCharge CureFlora CureMermaid CureTwinkle),
        ],
    },
    GoPrincessMovie => {
        title    => '映画 Go!プリンセスプリキュア Go!Go!!豪華3本立て!!!',
        released => '2015-10-31',
        series   => 'GoPrincess',
    },
    AllStarMiracleMagic => {
        title    => '映画 プリキュアオールスターズ みんなで歌う♪奇跡の魔法!',
        released => '2016-03-19',
        members  => [
            qw(MaxHeart SplashStar FiveGoGo Fresh HeartCatch Suite Smile DokiDoki),
            qw(HappinessCharge GoPrincess CureMiracle CureMagical CureEcho),
        ],
    },
    MahoGirlsMovie => {
        title    => '映画 魔法つかいプリキュア! 奇跡の変身!キュアモフルン!',
        released => '2016-10-29',
        series   => 'MahoGirls',
        guests   => ['CureMofurun'],
    },
    DreamStars => {
        title    => '映画 プリキュアドリームスターズ!',
        released => '2017-03-18',
        members  => [
            qw(GoPrincess MahoGirls),
            qw(CureWhip CureCustard CureGelato CureMacaron CureChocolat),
        ],
    },
    ALaModeMovie => {
        title    => '映画 キラキラ☆プリキュアアラモード パリッと!想い出のミルフィーユ!',
        released => '2017-10-28',
        series   => 'ALaMode',
        guests   => ['MahoGirls'],
    },
    SuperStars => {
        title    => '映画 プリキュアスーパースターズ!',
        released => '2018-03-17',
        members  => [qw(MahoGirls ALaMode CureYell CureAnge CureEtoile)],
    },

    # A movie of Hugtto as well (Work->movies).
    AllStarMemories => {
        title    => '映画 HUGっと!プリキュア♡ふたりはプリキュア オールスターズメモリーズ',
        released => '2018-10-27',
        series   => 'Hugtto',
        members  => [
            qw(MaxHeart SplashStar FiveGoGo Fresh HeartCatch Suite Smile DokiDoki),
            qw(HappinessCharge GoPrincess MahoGirls ALaMode Hugtto),
        ],
    },

    # The girls of the series before them cheer with the miracle lights, but do not come.
    MiracleUniverse => {
        title    => '映画 プリキュアミラクルユニバース',
        released => '2019-03-16',
        members  => [qw(CureStar CureMilky CureSoleil CureSelene Hugtto ALaMode)],
    },
    StarTwinkleMovie => {
        title    => '映画 スター☆トゥインクルプリキュア 星のうたに想いをこめて',
        released => '2019-10-19',
        series   => 'StarTwinkle',
    },
    MiracleLeap => {
        title    => '映画 プリキュアミラクルリープ みんなとの不思議な1日',
        released => '2020-10-31',
        members  => [qw(CureGrace CureFontaine CureSparkle StarTwinkle Hugtto)],
    },
    HealingoodMovie => {
        title    => '映画 ヒーリングっど♥プリキュア ゆめのまちでキュン!っとGoGo!大変身!!',
        released => '2021-03-20',
        series   => 'Healingood',
        guests   => ['FiveGoGo'],
    },
    TropicalMovie => {
        title    => '映画 トロピカル〜ジュ!プリキュア 雪のプリンセスと奇跡の指輪!',
        released => '2021-10-23',
        series   => 'Tropical',
        guests   => ['HeartCatch'],
    },
    DeliciousMovie => {
        title    => '映画 デリシャスパーティ♡プリキュア 夢みる♡お子さまランチ!',
        released => '2022-09-23',
        series   => 'Delicious',
    },

    # The 78 girls of the TV series, CureSupreme and CurePuka. CureEcho and others only cheer.
    AllStarF => {
        title    => '映画 プリキュアオールスターズF',
        released => '2023-09-15',
        members  => [
            qw(MaxHeart SplashStar FiveGoGo Fresh HeartCatch Suite Smile DokiDoki),
            qw(HappinessCharge GoPrincess MahoGirls ALaMode Hugtto StarTwinkle Healingood),
            qw(Tropical Delicious HirogaruSky CureSupreme CurePuka),
        ],
    },
    WonderfulMovie => {
        title    => 'わんだふるぷりきゅあ!ざ・むーびー! ドキドキ♡ゲームの世界で大冒険!',
        released => '2024-09-13',
        series   => 'Wonderful',
        guests   => [qw(HirogaruSky MahoGirls)],
    },
    YouAndIdolMovie => {
        title    => '映画 キミとアイドルプリキュア♪ お待たせ!キミに届けるキラッキライブ!',
        released => '2025-09-12',
        series   => 'YouAndIdol',
        guests   => [qw(Wonderful HirogaruSky)],
    },
    StarDetectiveMovie => {
        title    => '映画 名探偵プリキュア! 不思議な庭と2人の秘密',
        released => '2026-09-18',
        series   => 'StarDetective',
        guests   => [qw(YouAndIdol Wonderful)],
    },
);

# The finishing moves (Acme::PrettyCure::SuperMove) (#52), in the order of the series, and in a series
# in the order they came in it: the first move of a girl is her `super_move`. A list of pairs, not a
# hash, to keep the order.
#
#   title    its name, as the girls call it
#   series   the series it is of
#   method   the name of the method of the girls that does it (`marble_screw`)
#   members  the girls who do it, in the order they say their lines: one girl, or all of them
#            together
#   lines    what they say when they do it, a line each: [ who, words ], where who is a name of
#            `members`, an array ref of the names of some of them who say it at once, or `together`
#            for a line all of them say. Only the short words of the official
#            site or of ja.wikipedia.org, never the words of a song; none when they are not known
my @SUPER_MOVES = (

    # First: the moves of the two of them; neither has a move of her own.
    MarbleScrew => {
        title   => 'プリキュア・マーブル・スクリュー',
        series  => 'First',
        method  => 'marble_screw',
        members => [qw(CureBlack CureWhite)],
        lines   => [
            [ CureBlack => 'ブラックサンダー!' ],
            [ CureWhite => 'ホワイトサンダー!' ],
            [ CureWhite => 'プリキュアの美しき魂が!' ],
            [ CureBlack => '邪悪な心を打ち砕く!' ],
        ],
    },
    RainbowStorm => {
        title   => 'プリキュア・レインボー・ストーム',
        series  => 'First',
        method  => 'rainbow_storm',
        members => [qw(CureBlack CureWhite)],
        lines   => [
            [ CureWhite => '希望の力よ! 光の意志よ!' ],
            [ CureBlack => '未来へ向かって、突き進め!' ],
        ],
    },
    # Max Heart: the moves of the first series are not used (ja.wikipedia.org). The words of Marble
    # Screw Max are those of Marble Screw; who says "Max!" after them is not known.
    MarbleScrewMax => {
        title   => 'プリキュア・マーブル・スクリュー・マックス',
        series  => 'MaxHeart',
        method  => 'marble_screw_max',
        members => [qw(CureBlackMH CureWhiteMH)],
        lines   => [
            [ CureBlackMH => 'ブラックサンダー!' ],
            [ CureWhiteMH => 'ホワイトサンダー!' ],
            [ CureWhiteMH => 'プリキュアの美しき魂が!' ],
            [ CureBlackMH => '邪悪な心を打ち砕く!' ],
        ],
    },
    ExtremeLuminario => {
        title   => 'エキストリーム・ルミナリオ',
        series  => 'MaxHeart',
        method  => 'extreme_luminario',
        members => [qw(CureBlackMH CureWhiteMH ShinyLuminous)],
        lines   => [
            [ CureBlackMH   => '漲る勇気!' ],
            [ CureWhiteMH   => '溢れる希望!' ],
            [ ShinyLuminous => '光輝く絆とともに!' ],
        ],
    },

    # Splash Star: every move needs the two of them.
    TwinStreamSplash => {
        title   => 'プリキュア・ツイン・ストリーム・スプラッシュ',
        series  => 'SplashStar',
        method  => 'twin_stream_splash',
        members => [qw(CureBloom CureEgret)],
        lines   => [
            [ CureBloom => '大地の精霊よ!' ],
            [ CureEgret => '大空の精霊よ!' ],
            [ CureEgret => '今、プリキュアとともに!' ],
            [ CureBloom => '奇跡の力を解き放て!' ],
        ],
    },
    SpiralHeartSplash => {
        title   => 'プリキュア・スパイラル・ハート・スプラッシュ',
        series  => 'SplashStar',
        method  => 'spiral_heart_splash',
        members => [qw(CureBloom CureEgret)],
        lines   => [ [ CureEgret => '精霊の光よ! 命の輝きよ!' ], [ CureBloom => '希望へ導け! 二つの心!' ] ],
    },
    SpiralStarSplash => {
        title   => 'プリキュア・スパイラル・スター・スプラッシュ',
        series  => 'SplashStar',
        method  => 'spiral_star_splash',
        members => [qw(CureBright CureWindy)],
        lines   => [ [ CureWindy => '精霊の光よ! 命の輝きよ!' ], [ CureBright => '希望へ導け! 二つの心!' ] ],
    },

    # Yes! 5: a move of her own each, with her words, and the move of the five of them.
    DreamAttack => {
        title   => 'プリキュア・ドリーム・アタック',
        series  => 'Five',
        method  => 'dream_attack',
        members => [qw(CureDream)],
        lines   => [ [ CureDream => '夢見る乙女の底力、受けてみなさい!' ] ],
    },
    RougeFire => {
        title   => 'プリキュア・ルージュ・ファイヤー',
        series  => 'Five',
        method  => 'rouge_fire',
        members => [qw(CureRouge)],
        lines   => [ [ CureRouge => '純情乙女の炎の力、受けてみなさい!' ] ],
    },
    LemonadeFlash => {
        title   => 'プリキュア・レモネード・フラッシュ',
        series  => 'Five',
        method  => 'lemonade_flash',
        members => [qw(CureLemonade)],
        lines   => [ [ CureLemonade => '輝く乙女のはじける力、受けてみなさい!' ] ],
    },
    MintProtection => {
        title   => 'プリキュア・ミント・プロテクション',
        series  => 'Five',
        method  => 'mint_protection',
        members => [qw(CureMint)],
        lines   => [ [ CureMint => '大地を揺るがす乙女の怒り、受けてみなさい!' ] ],
    },
    AquaStream => {
        title   => 'プリキュア・アクア・ストリーム',
        series  => 'Five',
        method  => 'aqua_stream',
        members => [qw(CureAqua)],
        lines   => [ [ CureAqua => '岩をも砕く乙女の激流、受けてみなさい!' ] ],
    },
    FiveExplosion => {
        title   => 'プリキュア・ファイブ・エクスプロージョン',
        series  => 'Five',
        method  => 'five_explosion',
        members => [qw(CureDream CureRouge CureLemonade CureMint CureAqua)],
        lines   => [
            [ CureDream                     => '夢と希望の力とともに!' ],
            [ [qw(CureAqua CureMint)]       => '5つの光よ!' ],
            [ [qw(CureRouge CureLemonade)] => '今ここに!' ],
        ],
    },

    # GoGo!: the moves of their own have no words (ja.wikipedia.org).
    ShootingStar => {
        title   => 'プリキュア・シューティング・スター',
        series  => 'FiveGoGo',
        method  => 'shooting_star',
        members => [qw(CureDream)],
    },
    FireStrike => {
        title   => 'プリキュア・ファイヤー・ストライク',
        series  => 'FiveGoGo',
        method  => 'fire_strike',
        members => [qw(CureRouge)],
    },
    PrismChain => {
        title   => 'プリキュア・プリズム・チェーン',
        series  => 'FiveGoGo',
        method  => 'prism_chain',
        members => [qw(CureLemonade)],
    },
    EmeraldSaucer => {
        title   => 'プリキュア・エメラルド・ソーサー',
        series  => 'FiveGoGo',
        method  => 'emerald_saucer',
        members => [qw(CureMint)],
    },
    SapphireArrow => {
        title   => 'プリキュア・サファイア・アロー',
        series  => 'FiveGoGo',
        method  => 'sapphire_arrow',
        members => [qw(CureAqua)],
    },
    MilkyRoseBlizzard => {
        title   => 'ミルキィローズ・ブリザード',
        series  => 'FiveGoGo',
        method  => 'milky_rose_blizzard',
        members => [qw(MilkyRose)],
        lines   => [
            [ MilkyRose => '邪悪な力を包み込む、バラの吹雪を咲かせましょう!' ],
            [ MilkyRose => 'ミルキィローズ・ブリザード!' ],
        ],
    },
    RainbowRoseExplosion => {
        title   => 'プリキュア・レインボー・ローズ・エクスプロージョン',
        series  => 'FiveGoGo',
        method  => 'rainbow_rose_explosion',
        members => [qw(CureDream CureRouge CureLemonade CureMint CureAqua)],
        lines   => [
            [ CureDream                                       => '5つの光に!' ],
            [ [qw(CureRouge CureLemonade CureMint CureAqua)] => '勇気をのせて!' ],
        ],
    },
    MilkyRoseFloralExplosion => {
        title   => 'プリキュア・ミルキィローズ・フローラル・エクスプロージョン',
        series  => 'FiveGoGo',
        method  => 'milky_rose_floral_explosion',
        members => [qw(CureDream CureRouge CureLemonade CureMint CureAqua MilkyRose)],
    },

    # Fresh: the moves with the Cure Sticks, which have words; the first moves have none.
    LoveSunshineFresh => {
        title   => 'プリキュア・ラブサンシャイン・フレッシュ',
        series  => 'Fresh',
        method  => 'love_sunshine_fresh',
        members => [qw(CurePeach)],
        lines   => [ [ CurePeach => '届け! 愛のメロディ!' ] ],
    },
    EspoirShowerFresh => {
        title   => 'プリキュア・エスポワールシャワー・フレッシュ',
        series  => 'Fresh',
        method  => 'espoir_shower_fresh',
        members => [qw(CureBerry)],
        lines   => [ [ CureBerry => '響け! 希望のリズム!' ] ],
    },
    HealingPrayerFresh => {
        title   => 'プリキュア・ヒーリングプレアー・フレッシュ',
        series  => 'Fresh',
        method  => 'healing_prayer_fresh',
        members => [qw(CurePine)],
        lines   => [ [ CurePine => '癒せ! 祈りのハーモニー!' ] ],
    },
    HappinessHurricane => {
        title   => 'プリキュア・ハピネス・ハリケーン',
        series  => 'Fresh',
        method  => 'happiness_hurricane',
        members => [qw(CurePassion)],
        lines   => [
            [ CurePassion => '歌え! 幸せのラプソディ! パッションハープ!' ],
            [ CurePassion => '吹き荒れよ! 幸せの嵐!' ],
        ],
    },
    LuckyCloverGrandFinale => {
        title   => 'ラッキークローバー・グランドフィナーレ',
        series  => 'Fresh',
        method  => 'lucky_clover_grand_finale',
        members => [qw(CurePeach CureBerry CurePine CurePassion)],
        lines   => [
            [ CurePeach   => 'クローバーボックスよ、私達に力を貸して!' ],
            [ CurePeach   => 'プリキュア・フォーメーション・レディーゴー!' ],
            [ CurePassion => 'ハピネスリーフ' ],
            [ CurePine    => 'プレアーリーフ' ],
            [ CureBerry   => 'エスポワールリーフ' ],
            [ CurePeach   => 'ラブリーリーフ' ],
        ],
    },

    # HeartCatch!
    PinkForteWave => {
        title   => 'プリキュア・ピンクフォルテウェイブ',
        series  => 'HeartCatch',
        method  => 'pink_forte_wave',
        members => [qw(CureBlossom)],
        lines   => [ [ CureBlossom => '花よ輝け!' ] ],
    },
    BlueForteWave => {
        title   => 'プリキュア・ブルーフォルテウェイブ',
        series  => 'HeartCatch',
        method  => 'blue_forte_wave',
        members => [qw(CureMarine)],
        lines   => [ [ CureMarine => '花よ煌け!' ] ],
    },
    GoldForteBurst => {
        title   => 'プリキュア・ゴールドフォルテバースト',
        series  => 'HeartCatch',
        method  => 'gold_forte_burst',
        members => [qw(CureSunshine)],
        lines   => [ [ CureSunshine => '花よ舞い踊れ!' ] ],
    },
    SilverForteWave => {
        title   => 'プリキュア・シルバーフォルテウェイブ',
        series  => 'HeartCatch',
        method  => 'silver_forte_wave',
        members => [qw(CureMoonlight)],
        lines   => [ [ CureMoonlight => '花よ輝け!' ] ],
    },
    FloralPowerFortissimo => {
        title   => 'プリキュア・フローラルパワー・フォルティシモ',
        series  => 'HeartCatch',
        method  => 'floral_power_fortissimo',
        members => [qw(CureBlossom CureMarine)],
    },
    ShiningFortissimo => {
        title   => 'プリキュア・シャイニング・フォルティシモ',
        series  => 'HeartCatch',
        method  => 'shining_fortissimo',
        members => [qw(CureBlossom CureMarine CureSunshine)],
    },
    HeartCatchOrchestra => {
        title   => 'プリキュア・ハートキャッチ・オーケストラ',
        series  => 'HeartCatch',
        method  => 'heartcatch_orchestra',
        members => [qw(CureBlossom CureMarine CureSunshine CureMoonlight)],
        lines   => [ [ together => '花よ咲き誇れ!' ] ],
    },

    # Suite: Melody and Rhythm call their moves by the same name.
    MusicRondoMelody => {
        title   => 'プリキュア・ミュージックロンド',
        series  => 'Suite',
        method  => 'music_rondo_melody',
        members => [qw(CureMelody)],
        lines   => [
            [ CureMelody => '翔けめぐれ、トーンのリング!' ],
            [ CureMelody => '三拍子! 1・2・3!' ],
            [ CureMelody => 'フィナーレ!' ],
        ],
    },
    MusicRondoRhythm => {
        title   => 'プリキュア・ミュージックロンド',
        series  => 'Suite',
        method  => 'music_rondo_rhythm',
        members => [qw(CureRhythm)],
        lines   => [ [ CureRhythm => 'フィナーレ!' ] ],
    },
    HeartfulBeatRock => {
        title   => 'プリキュア・ハートフルビートロック',
        series  => 'Suite',
        method  => 'heartful_beat_rock',
        members => [qw(CureBeat)],
        lines   => [ [ CureBeat => '三拍子! 1・2・3!' ], [ CureBeat => 'フィナーレ!' ] ],
    },
    SparklingShower => {
        title   => 'プリキュア・スパークリングシャワー',
        series  => 'Suite',
        method  => 'sparkling_shower',
        members => [qw(CureMuse)],
        lines   => [ [ CureMuse => '三拍子! 1・2・3!' ], [ CureMuse => 'フィナーレ!' ] ],
    },
    MiracleHeartArpeggio => {
        title   => 'プリキュア・ミラクルハート・アルペジオ',
        series  => 'Suite',
        method  => 'miracle_heart_arpeggio',
        members => [qw(CureMelody)],
        lines   => [ [ CureMelody => '溢れるメロディの、ミラクルセッション!' ] ],
    },
    FantasticPiacere => {
        title   => 'プリキュア・ファンタスティック・ピアチェーレ',
        series  => 'Suite',
        method  => 'fantastic_piacere',
        members => [qw(CureRhythm)],
        lines   => [ [ CureRhythm => '弾けるリズムの、ファンタスティックセッション!' ] ],
    },
    MusicRondoSuperQuartet => {
        title   => 'プリキュア・ミュージックロンド・スーパーカルテット',
        series  => 'Suite',
        method  => 'music_rondo_super_quartet',
        members => [qw(CureMelody CureRhythm)],
        lines   => [
            [ together => '駆け巡れ、トーンのリング!' ],
            [ together => 'プリキュア! ミュージックロンド! スーパーカルテット!' ],
            [ together => 'せーの、フィナーレ!' ],
        ],
    },
    SweetSessionEnsemble => {
        title   => 'プリキュア・スイートセッション・アンサンブル',
        series  => 'Suite',
        method  => 'sweet_session_ensemble',
        members => [qw(CureMelody CureRhythm CureBeat)],
        lines   => [
            [ together => '出でよ、全ての音の源よ!' ],
            [ together => '届けましょう、希望のシンフォニー!' ],
            [ together => 'フィナーレ!' ],
        ],
    },
    SweetSessionEnsembleCrescendo => {
        title   => 'プリキュア・スイートセッション・アンサンブル・クレッシェンド',
        series  => 'Suite',
        method  => 'sweet_session_ensemble_crescendo',
        members => [qw(CureMelody CureRhythm CureBeat CureMuse)],
        lines   => [
            [ together => '出でよ、全ての音の源よ!' ],
            [ together => '届けましょう、希望のシンフォニー!' ],
            [ together => 'フィナーレ!' ],
        ],
    },

    # Smile: the moves of their own have no words (ja.wikipedia.org).
    HappyShower => {
        title   => 'プリキュア・ハッピーシャワー',
        series  => 'Smile',
        method  => 'happy_shower',
        members => [qw(CureHappy)],
    },
    SunnyFire => {
        title   => 'プリキュア・サニーファイヤー',
        series  => 'Smile',
        method  => 'sunny_fire',
        members => [qw(CureSunny)],
    },
    PeaceThunder => {
        title   => 'プリキュア・ピースサンダー',
        series  => 'Smile',
        method  => 'peace_thunder',
        members => [qw(CurePeace)],
    },
    MarchShoot => {
        title   => 'プリキュア・マーチシュート',
        series  => 'Smile',
        method  => 'march_shoot',
        members => [qw(CureMarch)],
    },
    BeautyBlizzard => {
        title   => 'プリキュア・ビューティブリザード',
        series  => 'Smile',
        method  => 'beauty_blizzard',
        members => [qw(CureBeauty)],
    },
    FireShoot => {
        title   => 'プリキュア・ファイヤーシュート',
        series  => 'Smile',
        method  => 'fire_shoot',
        members => [qw(CureSunny CureMarch)],
    },
    ThunderBlizzard => {
        title   => 'プリキュア・サンダーブリザード',
        series  => 'Smile',
        method  => 'thunder_blizzard',
        members => [qw(CurePeace CureBeauty)],
    },
    RainbowHealing => {
        title   => 'プリキュア・レインボーヒーリング',
        series  => 'Smile',
        method  => 'rainbow_healing',
        members => [qw(CureHappy CureSunny CurePeace CureMarch CureBeauty)],
    },
    RainbowBurst => {
        title   => 'プリキュア・レインボーバースト',
        series  => 'Smile',
        method  => 'rainbow_burst',
        members => [qw(CureHappy CureSunny CurePeace CureMarch CureBeauty)],
        lines   => [
            [ CureHappy                                      => '届け! 希望の光!' ],
            [ [qw(CureSunny CurePeace CureMarch CureBeauty)] => 'はばたけ! 未来へ!' ],
            [ together                                       => '輝け! ハッピースマイル!' ],
        ],
    },
    RoyalRainbowBurst => {
        title   => 'プリキュア・ロイヤルレインボーバースト',
        series  => 'Smile',
        method  => 'royal_rainbow_burst',
        members => [qw(CureHappy CureSunny CurePeace CureMarch CureBeauty)],
        lines   => [
            [ CureHappy                                      => '開け、ロイヤルクロック!' ],
            [ [qw(CureSunny CurePeace CureMarch CureBeauty)] => 'はばたけ! 光輝く未来へ!' ],
            [ together                                       => '輝け! ハッピースマイル!' ],
        ],
    },

    # DokiDoki.
    MySweetHeart => {
        title   => 'マイ・スイートハート',
        series  => 'DokiDoki',
        method  => 'my_sweet_heart',
        members => [qw(CureHeart)],
        lines   => [
            [ CureHeart => 'あなたに届け! マイ・スイートハート!' ],
        ],
    },
    TwinkleDiamond => {
        title   => 'トゥインクルダイヤモンド',
        series  => 'DokiDoki',
        method  => 'twinkle_diamond',
        members => [qw(CureDiamond)],
        lines   => [
            [ CureDiamond => '煌めきなさい! トゥインクルダイヤモンド!' ],
        ],
    },
    RosettaWall => {
        title   => 'ロゼッタウォール',
        series  => 'DokiDoki',
        method  => 'rosetta_wall',
        members => [qw(CureRosetta)],
        lines   => [
            [ CureRosetta => 'カッチカチのロゼッタウォール!' ],
        ],
    },
    HolySword => {
        title   => 'ホーリーソード',
        series  => 'DokiDoki',
        method  => 'holy_sword',
        members => [qw(CureSword)],
        lines   => [
            [ CureSword => '閃け! ホーリーソード!' ],
        ],
    },
    AceShot => {
        title   => 'エースショット',
        series  => 'DokiDoki',
        method  => 'ace_shot',
        members => [qw(CureAce)],
        lines   => [
            [ CureAce => 'ときめきなさい! エースショット! ばきゅ〜ん!' ],
        ],
    },
    LovelyForceArrow => {
        title   => 'プリキュア・ラブリーフォースアロー',
        series  => 'DokiDoki',
        method  => 'lovely_force_arrow',
        members => [qw(CureHeart CureDiamond CureRosetta CureSword)],
    },
    LovelyStraightFlash => {
        title   => 'プリキュア・ラブリーストレートフラッシュ',
        series  => 'DokiDoki',
        method  => 'lovely_straight_flash',
        members => [qw(CureHeart CureDiamond CureRosetta CureSword CureAce)],
        lines   => [
            [ [qw(CureDiamond CureRosetta CureSword CureAce)] => '私たちの力をキュアハートの元へ!' ],
        ],
    },
    RoyalLovelyStraightFlash => {
        title   => 'プリキュア・ロイヤルラブリーストレートフラッシュ',
        series  => 'DokiDoki',
        method  => 'royal_lovely_straight_flash',
        members => [qw(CureHeart CureDiamond CureRosetta CureSword CureAce)],
    },

    # HappinessCharge.
    PinkyLoveShoot => {
        title   => 'プリキュア・ピンキーラブシュート',
        series  => 'HappinessCharge',
        method  => 'pinky_love_shoot',
        members => [qw(CureLovely)],
        lines   => [
            [ CureLovely => '愛の光を聖なる力に ラブプリブレス!' ],
            [ CureLovely => '愛よ 天に帰れ!' ],
        ],
    },
    BlueHappyShoot => {
        title   => 'プリキュア・ブルーハッピーシュート',
        series  => 'HappinessCharge',
        method  => 'blue_happy_shoot',
        members => [qw(CurePrincess)],
        lines   => [
            [ CurePrincess => '勇気の光を聖なる力へ ラブプリブレス!' ],
            [ CurePrincess => '勇気よ 天に帰れ!' ],
        ],
    },
    SparklingBatonAttack => {
        title   => 'プリキュア・スパークリングバトンアタック',
        series  => 'HappinessCharge',
        method  => 'sparkling_baton_attack',
        members => [qw(CureHoney)],
        lines   => [
            [ CureHoney => '命の光を聖なる力へ ハニーバトン!' ],
            [ CureHoney => 'イエーイ!' ],
            [ CureHoney => '命よ 天に帰れ!' ],
        ],
    },
    StardustShoot => {
        title   => 'プリキュア・スターダストシュート',
        series  => 'HappinessCharge',
        method  => 'stardust_shoot',
        members => [qw(CureFortune)],
        lines   => [
            [ CureFortune => '星の光を聖なる力に ラブプリブレス!' ],
            [ CureFortune => '星よ 天に帰れ!' ],
        ],
    },
    TwinMiraclePowerShoot => {
        title   => 'プリキュア・ツインミラクルパワーシュート',
        series  => 'HappinessCharge',
        method  => 'twin_miracle_power_shoot',
        members => [qw(CureLovely CurePrincess)],
        lines   => [
            [ together => 'あなたにハッピーお届けデリバリー!' ],
            [ together => 'ハッピー!' ],
            [ together => 'ハピネスチャージ!' ],
        ],
    },
    HappinessBigBurn => {
        title   => 'プリキュア・ハピネスビッグバーン',
        series  => 'HappinessCharge',
        method  => 'happiness_big_burn',
        members => [qw(CureLovely CurePrincess CureHoney CureFortune)],
        lines   => [
            [ CureLovely => '輝け!' ],
            [ together   => 'シャイニングメイクドレッサー!' ],
        ],
    },

    # GoPrincess: the words have the name of the move in them.
    FloralTourbillon => {
        title   => 'プリキュア・フローラル・トルビヨン',
        series  => 'GoPrincess',
        method  => 'floral_tourbillon',
        members => [qw(CureFlora)],
        lines   => [
            [ CureFlora => '舞え、花よ! プリキュア・フローラル・トルビヨン!' ],
        ],
    },
    MermaidRipple => {
        title   => 'プリキュア・マーメイド・リップル',
        series  => 'GoPrincess',
        method  => 'mermaid_ripple',
        members => [qw(CureMermaid)],
        lines   => [
            [ CureMermaid => '高鳴れ、海よ! プリキュア・マーメイド・リップル!' ],
        ],
    },
    TwinkleHumming => {
        title   => 'プリキュア・トゥインクル・ハミング',
        series  => 'GoPrincess',
        method  => 'twinkle_humming',
        members => [qw(CureTwinkle)],
        lines   => [
            [ CureTwinkle => 'キラキラ、星よ! プリキュア・トゥインクル・ハミング!' ],
        ],
    },
    PhoenixBlaze => {
        title   => 'プリキュア・フェニックス・ブレイズ',
        series  => 'GoPrincess',
        method  => 'phoenix_blaze',
        members => [qw(CureScarlet)],
        lines   => [
            [ CureScarlet => '羽ばたけ、炎の翼! プリキュア・フェニックス・ブレイズ!' ],
        ],
    },
    TrinityLumiere => {
        title   => 'プリキュア・トリニティ・リュミエール',
        series  => 'GoPrincess',
        method  => 'trinity_lumiere',
        members => [qw(CureFlora CureMermaid CureTwinkle)],
        lines   => [
            [ together => '輝け! 3つの力! プリキュア・トリニティ・リュミエール!' ],
        ],
    },
    EclatEspoir => {
        title   => 'プリキュア・エクラ・エスポワール',
        series  => 'GoPrincess',
        method  => 'eclat_espoir',
        members => [qw(CureFlora CureMermaid CureTwinkle CureScarlet)],
        lines   => [
            [ together => '響け! 全ての力! プリキュア・エクラ・エスポワール!' ],
        ],
    },
    GrandPrintemps => {
        title   => 'プリキュア・グラン・プランタン',
        series  => 'GoPrincess',
        method  => 'grand_printemps',
        members => [qw(CureFlora CureMermaid CureTwinkle CureScarlet)],
        lines   => [
            [ together => '響け! はるか彼方へ! プリキュア・グラン・プランタン!' ],
        ],
    },

    # MahoGirls.
    DiamondEternal => {
        title   => 'プリキュア・ダイヤモンド・エターナル',
        series  => 'MahoGirls',
        method  => 'diamond_eternal',
        members => [qw(CureMiracle CureMagical)],
        lines   => [
            [ together => '永遠の輝きよ! 私たちの手に!' ],
            [ together => 'フルフルリンクル!' ],
            [ together => 'プリキュア・ダイヤモンド・エターナル!' ],
        ],
    },
    EmeraldReincarnation => {
        title   => 'プリキュア・エメラルド・リンカネーション',
        series  => 'MahoGirls',
        method  => 'emerald_reincarnation',
        members => [qw(CureFelice)],
        lines   => [
            [ CureFelice => 'キュアー・アップ!' ],
            [ CureFelice => 'プリキュア・エメラルド・リンカネーション!' ],
        ],
    },
    ExtremeRainbow => {
        title   => 'プリキュア・エクストリーム・レインボー',
        series  => 'MahoGirls',
        method  => 'extreme_rainbow',
        members => [qw(CureMiracle CureMagical CureFelice)],
        lines   => [
            [ together => '巡り会う奇跡よ! 繋がる魔法よ! 育まれし幸福よ! 今私たちの手に!' ],
            [ together => 'フル・フル・フルフルリンクル! プリキュア・エクストリーム・レインボー!' ],
            [ together => 'キュアップ・ラパパ! 虹の彼方に!' ],
        ],
    },

    # ALaMode: Parfait purifies with Kiracle Rainbow, the others with their moves of their own.
    WhipDecoration => {
        title   => 'ホイップ・デコレーション',
        series  => 'ALaMode',
        method  => 'whip_decoration',
        members => [qw(CureWhip)],
        lines   => [
            [ CureWhip => 'キラキラキラルン! ホイップ・デコレーション!' ],
        ],
    },
    CustardIllusion => {
        title   => 'カスタード・イリュージョン',
        series  => 'ALaMode',
        method  => 'custard_illusion',
        members => [qw(CureCustard)],
        lines   => [
            [ CureCustard => 'キラキラキラルン! カスタード・イリュージョン!' ],
        ],
    },
    GelatoShake => {
        title   => 'ジェラート・シェイク',
        series  => 'ALaMode',
        method  => 'gelato_shake',
        members => [qw(CureGelato)],
        lines   => [
            [ CureGelato => 'キラキラキラルン! ジェラート・シェイク!' ],
        ],
    },
    MacaronJulienne => {
        title   => 'マカロン・ジュリエンヌ',
        series  => 'ALaMode',
        method  => 'macaron_julienne',
        members => [qw(CureMacaron)],
        lines   => [
            [ CureMacaron => 'キラキラキラルン! マカロン・ジュリエンヌ!' ],
        ],
    },
    ChocolatAromase => {
        title   => 'ショコラ・アロマーゼ',
        series  => 'ALaMode',
        method  => 'chocolat_aromase',
        members => [qw(CureChocolat)],
        lines   => [
            [ CureChocolat => 'キラキラキラルン! ショコラ・アロマーゼ!' ],
        ],
    },
    KiracleRainbow => {
        title   => 'キラクル・レインボー',
        series  => 'ALaMode',
        method  => 'kiracle_rainbow',
        members => [qw(CureParfait)],
        lines   => [
            [ CureParfait => '行くよ! アン・ドゥ・トレビアン!' ],
            [ CureParfait => 'キラクル・レインボー!' ],
        ],
    },
    ParfaitEtoile => {
        title   => 'パルフェ・エトワール',
        series  => 'ALaMode',
        method  => 'parfait_etoile',
        members => [qw(CureParfait)],
        lines   => [
            [ CureParfait => 'キラキラキラリン! パルフェ・エトワール!' ],
        ],
    },
    SweetToWonderfulALaMode => {
        title   => 'スイー・ツー・ワンダフル・アラモード',
        series  => 'ALaMode',
        method  => 'sweet_to_wonderful_a_la_mode',
        members => [qw(CureWhip CureCustard CureGelato CureMacaron CureChocolat)],
        lines   => [
            [ together => 'キラキラキラルン、フルチャージ!' ],
            [ together => 'スイー、ツー、ワンダフルアラモード!' ],
        ],
    },
    AnimalGoRound => {
        title   => 'プリキュア・アニマルゴーランド',
        series  => 'ALaMode',
        method  => 'animal_go_round',
        members => [qw(CureWhip CureCustard CureGelato CureMacaron CureChocolat CureParfait)],
        lines   => [
            [ together => 'キラッと輝け! クリスタルアニマル!' ],
            [ together => 'プリキュア・アニマルゴーランド!' ],
        ],
    },
    FantasticAnimale => {
        title   => 'プリキュア・ファンタスティックアニマーレ',
        series  => 'ALaMode',
        method  => 'fantastic_animale',
        members => [qw(CureWhip CureCustard CureGelato CureMacaron CureChocolat CureParfait)],
        lines   => [
            [ together => 'キラッと輝け! クリスタルアニマル!' ],
            [ together => 'プリキュア・ファンタスティックアニマーレ!' ],
        ],
    },

    # Hugtto.
    HeartForYou => {
        title   => 'ハート・フォー・ユー',
        series  => 'Hugtto',
        method  => 'heart_for_you',
        members => [qw(CureYell)],
        lines   => [
            [ CureYell => 'フレフレ! ハート・フォー・ユー!' ],
        ],
    },
    FlowerShoot => {
        title   => 'フラワーシュート',
        series  => 'Hugtto',
        method  => 'flower_shoot',
        members => [qw(CureYell)],
        lines   => [
            [ CureYell => 'フラワーシュート!' ],
        ],
    },
    FeatherBlast => {
        title   => 'フェザーブラスト',
        series  => 'Hugtto',
        method  => 'feather_blast',
        members => [qw(CureAnge)],
        lines   => [
            [ CureAnge => 'フェザーブラスト!' ],
        ],
    },
    StarSlash => {
        title   => 'スタースラッシュ',
        series  => 'Hugtto',
        method  => 'star_slash',
        members => [qw(CureEtoile)],
        lines   => [
            [ CureEtoile => 'スタースラッシュ!' ],
        ],
    },
    MacheriPoppin => {
        title   => 'マシェリポップン',
        series  => 'Hugtto',
        method  => 'macheri_poppin',
        members => [qw(CureMacherie)],
        lines   => [
            [ CureMacherie => 'マシェリポップン!' ],
        ],
    },
    AmourRockNRoll => {
        title   => 'アムールロックンロール',
        series  => 'Hugtto',
        method  => 'amour_rock_n_roll',
        members => [qw(CureAmour)],
        lines   => [
            [ CureAmour => 'アムールロックンロール!' ],
        ],
    },
    TrinityConcert => {
        title   => 'プリキュア・トリニティ・コンサート',
        series  => 'Hugtto',
        method  => 'trinity_concert',
        members => [qw(CureYell CureAnge CureEtoile)],
        lines   => [
            [ together   => 'ミライクリスタル!' ],
            [ CureYell   => 'エールタクト!' ],
            [ CureAnge   => 'アンジュハープ!' ],
            [ CureEtoile => 'エトワールフルート!' ],
            [ together   => '心のトゲトゲ飛んでいけ〜!' ],
            [ together   => 'プリキュア・トリニティコンサート!' ],
        ],
    },
    TwinLoveRockBeat => {
        title   => 'ツインラブ・ロックビート',
        series  => 'Hugtto',
        method  => 'twin_love_rock_beat',
        members => [qw(CureMacherie CureAmour)],
        lines   => [
            [ together     => 'ツインラブギター! ミライクリスタル!' ],
            [ CureAmour    => 'Are you ready?' ],
            [ CureMacherie => '行くのです!' ],
        ],
    },
    CheerfulAttack => {
        title   => 'プリキュア・チアフル・アタック',
        series  => 'Hugtto',
        method  => 'cheerful_attack',
        members => [qw(CureYell CureAnge CureEtoile CureMacherie CureAmour)],
        lines   => [
            [ together => 'メモリアルキュアクロック! チアフル!' ],
        ],
    },
    AllForYou => {
        title   => 'プリキュア・オール・フォー・ユー',
        series  => 'Hugtto',
        method  => 'all_for_you',
        members => [qw(CureYell CureAnge CureEtoile CureMacherie CureAmour)],
        lines   => [
            [ together => 'プリキュア・オール・フォー・ユー!' ],
        ],
    },

    # StarTwinkle: the moves of the constellations, which are stronger, are left out.
    StarPunch => {
        title   => 'プリキュア・スター・パンチ',
        series  => 'StarTwinkle',
        method  => 'star_punch',
        members => [qw(CureStar)],
        lines   => [
            [ CureStar => 'プリキュア! スター・パンチ!' ],
        ],
    },
    MilkyShock => {
        title   => 'プリキュア・ミルキー・ショック',
        series  => 'StarTwinkle',
        method  => 'milky_shock',
        members => [qw(CureMilky)],
        lines   => [
            [ CureMilky => 'プリキュア! ミルキー・ショック!' ],
        ],
    },
    SoleilShoot => {
        title   => 'プリキュア・ソレイユ・シュート',
        series  => 'StarTwinkle',
        method  => 'soleil_shoot',
        members => [qw(CureSoleil)],
        lines   => [
            [ CureSoleil => 'プリキュア! ソレイユ・シュート!' ],
        ],
    },
    SeleneArrow => {
        title   => 'プリキュア・セレーネ・アロー',
        series  => 'StarTwinkle',
        method  => 'selene_arrow',
        members => [qw(CureSelene)],
        lines   => [
            [ CureSelene => 'プリキュア! セレーネ・アロー!' ],
        ],
    },
    CosmoShining => {
        title   => 'プリキュア・コスモ・シャイニング',
        series  => 'StarTwinkle',
        method  => 'cosmo_shining',
        members => [qw(CureCosmo)],
        lines   => [
            [ CureCosmo => 'レインボーパフューム! 行くニャン♡' ],
            [ CureCosmo => 'プリキュア! コスモシャイニング!' ],
        ],
    },
    RainbowSplash => {
        title   => 'プリキュア・レインボー・スプラッシュ',
        series  => 'StarTwinkle',
        method  => 'rainbow_splash',
        members => [qw(CureCosmo)],
        lines   => [
            [ CureCosmo => 'レインボーパフューム! 行くニャン♡' ],
            [ CureCosmo => 'クルクルチャージ!' ],
            [ CureCosmo => 'プリキュア! レインボースプラッシュ!' ],
        ],
    },
    SouthernCrossShot => {
        title   => 'プリキュア・サザンクロス・ショット',
        series  => 'StarTwinkle',
        method  => 'southern_cross_shot',
        members => [qw(CureStar CureMilky CureSoleil CureSelene)],
        lines   => [
            [ together   => '宇宙に輝け! イマジネーションの力! トゥインクルステッキ!' ],
            [ CureStar   => 'スター☆トゥインクル!' ],
            [ CureMilky  => 'ミルキー☆トゥインクル!' ],
            [ CureSoleil => 'ソレイユ☆トゥインクル!' ],
            [ CureSelene => 'セレーネ☆トゥインクル!' ],
            [ together   => 'プリキュア・サザンクロス・ショット!' ],
        ],
    },
    StarTwinkleImagination => {
        title   => 'プリキュア・スタートゥインクル・イマジネーション',
        series  => 'StarTwinkle',
        method  => 'star_twinkle_imagination',
        members => [qw(CureStar CureMilky CureSoleil CureSelene CureCosmo)],
        lines   => [
            [ CureStar => 'シャイニートゥインクルペン!' ],
            [ together => 'トゥインクル!' ],
            [ together => 'トゥインクル!' ],
            [ together => 'イマジネーションの輝き! なりたい自分に!' ],
            [ together => 'プリキュア・スタートゥインクル・イマジネーション!' ],
        ],
    },

    # Healingood.
    HealingFlower => {
        title   => 'プリキュア・ヒーリング・フラワー',
        series  => 'Healingood',
        method  => 'healing_flower',
        members => [qw(CureGrace)],
        lines   => [
            [ CureGrace => 'エレメントチャージ!' ],
            [ CureGrace => 'ヒーリングゲージ上昇!' ],
            [ CureGrace => 'プリキュア! ヒーリング・フラワー!' ],
        ],
    },
    HealingStream => {
        title   => 'プリキュア・ヒーリング・ストリーム',
        series  => 'Healingood',
        method  => 'healing_stream',
        members => [qw(CureFontaine)],
        lines   => [
            [ CureFontaine => 'エレメントチャージ!' ],
            [ CureFontaine => 'ヒーリングゲージ上昇!' ],
            [ CureFontaine => 'プリキュア! ヒーリング・ストリーム!' ],
        ],
    },
    HealingFlash => {
        title   => 'プリキュア・ヒーリング・フラッシュ',
        series  => 'Healingood',
        method  => 'healing_flash',
        members => [qw(CureSparkle)],
        lines   => [
            [ CureSparkle => 'エレメントチャージ!' ],
            [ CureSparkle => 'ヒーリングゲージ上昇!' ],
            [ CureSparkle => 'プリキュア! ヒーリング・フラッシュ!' ],
        ],
    },
    HealingHurricane => {
        title   => 'プリキュア・ヒーリング・ハリケーン',
        series  => 'Healingood',
        method  => 'healing_hurricane',
        members => [qw(CureEarth)],
        lines   => [
            [ CureEarth => 'エレメントチャージ!' ],
            [ CureEarth => '舞い上がれ、癒やしの風! プリキュア! ヒーリング・ハリケーン!' ],
        ],
    },
    HealingOasis => {
        title   => 'プリキュア・ヒーリング・オアシス',
        series  => 'Healingood',
        method  => 'healing_oasis',
        members => [qw(CureGrace CureFontaine CureSparkle)],
        lines   => [
            [ together     => 'トリプルハートチャージ!' ],
            [ CureGrace    => '届け!' ],
            [ CureFontaine => '癒しの!' ],
            [ CureSparkle  => 'パワー!' ],
        ],
    },
    FinalHealingoodShower => {
        title   => 'プリキュア・ファイナル・ヒーリングっどシャワー',
        series  => 'Healingood',
        method  => 'final_healingood_shower',
        members => [qw(CureGrace CureFontaine CureSparkle CureEarth)],
        lines   => [
            [ together => 'アメイジングお手当て! 準備OK♥' ],
            [ together => 'プリキュア! ファイナル! ヒーリングっど♥シャワー!' ],
        ],
    },

    # Tropical.
    OtentoSummerStrike => {
        title   => 'プリキュア・おてんとサマーストライク',
        series  => 'Tropical',
        method  => 'otento_summer_strike',
        members => [qw(CureSummer)],
        lines   => [
            [ CureSummer => 'プリキュア! おてんとサマーストライク!' ],
        ],
    },
    MokomokoCoralDiffusion => {
        title   => 'プリキュア・もこもこコーラルディフュージョン',
        series  => 'Tropical',
        method  => 'mokomoko_coral_diffusion',
        members => [qw(CureCoral)],
        lines   => [
            [ CureCoral => 'プリキュア! もこもこコーラルディフュージョン!' ],
        ],
    },
    PanpakaPapayaShot => {
        title   => 'プリキュア・ぱんぱかパパイアショット',
        series  => 'Tropical',
        method  => 'panpaka_papaya_shot',
        members => [qw(CurePapaya)],
        lines   => [
            [ CurePapaya => 'プリキュア! ぱんぱかパパイアショット!' ],
        ],
    },
    ButtobiFlamingoSmash => {
        title   => 'プリキュア・ぶっとびフラミンゴスマッシュ',
        series  => 'Tropical',
        method  => 'buttobi_flamingo_smash',
        members => [qw(CureFlamingo)],
        lines   => [
            [ CureFlamingo => 'プリキュア! ぶっとびフラミンゴスマッシュ!' ],
        ],
    },
    KurukuruLaMerStream => {
        title   => 'プリキュア・くるくるラメールストリーム',
        series  => 'Tropical',
        method  => 'kurukuru_la_mer_stream',
        members => [qw(CureLaMer)],
        lines   => [
            [ CureLaMer => 'プリキュア! くるくるラメールストリーム!' ],
        ],
    },
    MixTropical => {
        title   => 'プリキュア・ミックストロピカル',
        series  => 'Tropical',
        method  => 'mix_tropical',
        members => [qw(CureSummer CureCoral CurePapaya CureFlamingo)],
        lines   => [
            [ CureSummer   => '飛び出せ元気なハート!' ],
            [ CureCoral    => 'やさしいハート!' ],
            [ CurePapaya   => 'かしこいハート!' ],
            [ CureFlamingo => '燃え立つハート!' ],
            [ together     => 'ハートドキドキドッキング!' ],
            [ together     => 'プリキュア・ミックストロピカル!' ],
        ],
    },
    LandBeatDynamic => {
        title   => 'プリキュア・ランドビートダイナミック',
        series  => 'Tropical',
        method  => 'land_beat_dynamic',
        members => [qw(CureSummer CureCoral CurePapaya CureFlamingo CureLaMer)],
        lines   => [
            [ together => '5つの力! 大地を照らせ!' ],
            [ together => 'プリキュア・ランドビート・ダイナミック!' ],
        ],
    },
    MarineBeatDynamic => {
        title   => 'プリキュア・マリンビートダイナミック',
        series  => 'Tropical',
        method  => 'marine_beat_dynamic',
        members => [qw(CureSummer CureCoral CurePapaya CureFlamingo CureLaMer)],
        lines   => [
            [ together => '5つの力! 海に轟け!!' ],
            [ together => 'プリキュア・マリンビート・ダイナミック!' ],
        ],
    },
    SuperTropicalParadise => {
        title   => 'プリキュア・スーパートロピカルパラダイス',
        series  => 'Tropical',
        method  => 'super_tropical_paradise',
        members => [qw(CureSummer CureCoral CurePapaya CureFlamingo CureLaMer)],
        lines   => [
            [ together => '5つの力! 世界にドカンとトロピカれ!!' ],
            [ together => 'プリキュア・スーパートロピカルパラダイス!' ],
        ],
    },

    # Delicious.
    PreciousTriangle => {
        title   => 'プリキュア・プレシャストライアングル',
        series  => 'Delicious',
        method  => 'precious_triangle',
        members => [qw(CurePrecious)],
        lines   => [
            [ CurePrecious => 'プリキュア! プレシャストライアングル!' ],
        ],
    },
    SpicyCircle => {
        title   => 'プリキュア・スパイシーサークル',
        series  => 'Delicious',
        method  => 'spicy_circle',
        members => [qw(CureSpicy)],
        lines   => [
            [ CureSpicy => 'プリキュア! スパイシーサークル!' ],
        ],
    },
    YumYumLines => {
        title   => 'プリキュア・ヤムヤムラインズ',
        series  => 'Delicious',
        method  => 'yum_yum_lines',
        members => [qw(CureYumYum)],
        lines   => [
            [ CureYumYum => 'プリキュア! ヤムヤムラインズ!' ],
        ],
    },
    FinaleBouquet => {
        title   => 'プリキュア・フィナーレ・ブーケ',
        series  => 'Delicious',
        method  => 'finale_bouquet',
        members => [qw(CureFinale)],
        lines   => [
            [ CureFinale => 'プリキュア! フィナーレ・ブーケ!' ],
        ],
    },
    DeliciousFinaleFanfare => {
        title   => 'プリキュア・デリシャスフィナーレ・ファンファーレ',
        series  => 'Delicious',
        method  => 'delicious_finale_fanfare',
        members => [qw(CureFinale)],
        lines   => [
            [ CureFinale => 'ブルーミン・ダンシンフルーツ!' ],
        ],
    },
    MixHeartAttack => {
        title   => 'プリキュア・ミックスハートアタック',
        series  => 'Delicious',
        method  => 'mix_heart_attack',
        members => [qw(CurePrecious CureSpicy CureYumYum)],
        lines   => [
            [ together     => 'トリプルミックス!' ],
            [ together     => 'デリシャスチャージ!' ],
            [ CurePrecious => 'プレシャスフレイバー!' ],
            [ CureSpicy    => 'スパイシーフレイバー!' ],
            [ CureYumYum   => 'ヤムヤムフレイバー!' ],
        ],
    },
    LightMyDelicious => {
        title   => 'プリキュア・ライト・マイ・デリシャス',
        series  => 'Delicious',
        method  => 'light_my_delicious',
        members => [qw(CurePrecious CureSpicy CureYumYum CureFinale)],
        lines   => [
            [ together => '心をひとつに!' ],
            [ together => 'プリキュア! ライト・マイ・デリシャス!' ],
        ],
    },

    # HirogaruSky: the words of the moves of their own are not given as such (ja.wikipedia.org).
    HeroGirlSkyPunch => {
        title   => 'ヒーローガールスカイパンチ',
        series  => 'HirogaruSky',
        method  => 'hero_girl_sky_punch',
        members => [qw(CureSky)],
    },
    HeroGirlPrismShot => {
        title   => 'ヒーローガールプリズムショット',
        series  => 'HirogaruSky',
        method  => 'hero_girl_prism_shot',
        members => [qw(CurePrism)],
    },
    HirogaruWingAttack => {
        title   => 'ひろがるウィングアタック',
        series  => 'HirogaruSky',
        method  => 'hirogaru_wing_attack',
        members => [qw(CureWing)],
    },
    HirogaruButterflyPress => {
        title   => 'ひろがるバタフライプレス',
        series  => 'HirogaruSky',
        method  => 'hirogaru_butterfly_press',
        members => [qw(CureButterfly)],
    },
    HirogaruMagicAwardsEnd => {
        title   => 'ひろがるマジックアワーズエンド',
        series  => 'HirogaruSky',
        method  => 'hirogaru_magic_awards_end',
        members => [qw(CureMajesty)],
    },
    UpdraftShining => {
        title   => 'プリキュア・アップドラフト・シャイニング',
        series  => 'HirogaruSky',
        method  => 'updraft_shining',
        members => [qw(CureSky CurePrism)],
        lines   => [
            [ CureSky   => 'スカイブルー!' ],
            [ CurePrism => 'プリズムホワイト!' ],
            [ together  => 'プリキュア・アップドラフト・シャイニング!' ],
        ],
    },
    TitanicRainbowAttack => {
        title   => 'プリキュア・タイタニック・レインボーアタック',
        series  => 'HirogaruSky',
        method  => 'titanic_rainbow_attack',
        members => [qw(CureWing CureButterfly)],
        lines   => [
            [ CureButterfly => 'すべての色を1つに! ミックスパレット!' ],
            [ CureButterfly => 'レッド! イエロー! ブルー! ホワイト!' ],
            [ CureButterfly => 'まぜまぜカラーチャージ!' ],
            [ CureButterfly => 'プリキュア・タイタニック・レインボー!' ],
            [ CureButterfly => 'アタック!' ],
        ],
    },
    MajesticHalation => {
        title   => 'プリキュア・マジェスティック・ハレーション',
        series  => 'HirogaruSky',
        method  => 'majestic_halation',
        members => [qw(CureSky CurePrism CureWing CureButterfly CureMajesty)],
        lines   => [
            [ together => 'マジェスティクルニクルン!' ],
            [ together => 'ひろがる世界にテイクオフ!' ],
            [ together => 'プリキュア・マジェスティック・ハレーション!' ],
        ],
    },

    # Wonderful: no move of her own to purify; the moves of two, and of the four of them.
    FriendLiberare => {
        title   => 'プリキュア・フレンドリベラーレ',
        series  => 'Wonderful',
        method  => 'friend_liberare',
        members => [qw(CureWonderful CureFriendy)],
        lines   => [
            [ together => 'ワンダフルをきみに!' ],
            [ together => 'ワン! ワン! わーん!' ],
            [ together => 'ガルガルなこころ、とんでけー!' ],
        ],
    },
    AmitieLumiere => {
        title   => 'プリキュア・アミティールミエール',
        series  => 'Wonderful',
        method  => 'amitie_lumiere',
        members => [qw(CureNyammy CureLillian)],
        lines   => [
            [ together => 'ニャンダフルをあなたに!' ],
            [ together => 'ニャン! ドゥ! トロワ! ガルガルなこころ、さようなら!' ],
        ],
    },
    EternalKizunaShower => {
        title   => 'プリキュア・エターナルキズナシャワー',
        series  => 'Wonderful',
        method  => 'eternal_kizuna_shower',
        members => [qw(CureWonderful CureFriendy CureNyammy CureLillian)],
        lines   => [
            [ [qw(CureWonderful CureFriendy)] => 'も～っと友達!' ],
        ],
    },

    # YouAndIdol: only the words before they sing, never the song.
    IdolSmiling => {
        title   => 'プリキュア・アイドルスマイリング',
        series  => 'YouAndIdol',
        method  => 'idol_smiling',
        members => [qw(CureIdol)],
        lines   => [
            [ CureIdol => 'クライマックスはわたし! もり上がっていくよー!' ],
        ],
    },
    WinkCrescendo => {
        title   => 'プリキュア・ウインククレッシェンド',
        series  => 'YouAndIdol',
        method  => 'wink_crescendo',
        members => [qw(CureWink)],
        lines   => [
            [ CureWink => 'クライマックスはわたし! 聴いてください' ],
        ],
    },
    KyunKyunBeat => {
        title   => 'プリキュア・キュンキュンビート',
        series  => 'YouAndIdol',
        method  => 'kyun_kyun_beat',
        members => [qw(CureKyunKyun)],
        lines   => [
            [ CureKyunKyun => 'クライマックスはわたし! 準備はOKー!?' ],
        ],
    },
    HighEmotion => {
        title   => 'プリキュア・ハイエモーション',
        series  => 'YouAndIdol',
        method  => 'high_emotion',
        members => [qw(CureIdol CureWink CureKyunKyun)],
    },
    ZukyoonKissDestiny => {
        title   => 'プリキュア・ズキューンキッスディスティニー',
        series  => 'YouAndIdol',
        method  => 'zukyoon_kiss_destiny',
        members => [qw(CureZukyoon CureKiss)],
        lines   => [
            [ together => 'ふたりの誓い、いま輝け!' ],
        ],
    },
    KirakkiranForYou => {
        title   => 'プリキュア・キラッキラン・フォー・ユー',
        series  => 'YouAndIdol',
        method  => 'kirakkiran_for_you',
        members => [qw(CureIdol CureWink CureKyunKyun CureZukyoon CureKiss)],
        lines   => [
            [ together => '感じてYou and Iキズナリボン、クライマックスはわたしたち!' ],
        ],
    },

    # StarDetective.
    AnswerHanamaruSword => {
        title   => 'プリキュア・アンサーはなまるソード',
        series  => 'StarDetective',
        method  => 'answer_hanamaru_sword',
        members => [qw(CureAnswer)],
    },
    MysticStrike => {
        title   => 'プリキュア・ミスティックストライク',
        series  => 'StarDetective',
        method  => 'mystic_strike',
        members => [qw(CureMystic)],
    },
    FlyingInfinity => {
        title   => 'プリキュアフライングインフィニティ',
        series  => 'StarDetective',
        method  => 'flying_infinity',
        members => [qw(CureEclair)],
        lines   => [
            [ CureEclair => '優雅に、羽ばたき、謎を解く。これが私のアンサーよ。' ],
            [ CureEclair => 'プリキュア、フライングインフィニティ!' ],
            [ CureEclair => 'キュアット解決!!' ],
        ],
    },
    ArcanaWhiteLily => {
        title   => 'プリキュア・アルカナホワイトリリー',
        series  => 'StarDetective',
        method  => 'arcana_white_lily',
        members => [qw(CureArcana)],
        lines   => [
            [ CureArcana => 'これが私のアンサー!' ],
            [ CureArcana => 'キュアット解決!!' ],
        ],
    },
    FlyingSpectrum => {
        title   => 'プリキュア・フライング・スペクトル',
        series  => 'StarDetective',
        method  => 'flying_spectrum',
        members => [qw(CureAnswer CureMystic)],
        lines   => [
            [ together => '見て!' ],
            [ together => '感じて!' ],
            [ together => '謎を解く!!' ],
            [ together => 'これが私たちのアンサーだ!!' ],
            [ together => 'キュアット解決!!' ],
        ],
    },
    StarDetectiveMove => {
        title   => 'プリキュア・スターディテクティブ',
        series  => 'StarDetective',
        method  => 'star_detective',
        members => [qw(CureAnswer CureMystic CureEclair CureArcana)],
        lines   => [
            [ [qw(CureAnswer CureMystic CureEclair)] => 'オープン!' ],
            [ together                               => 'これが私たちのアンサー!!' ],
            [ together                               => 'キュアット解決!!' ],
        ],
    },
);
my %SUPER_MOVES = @SUPER_MOVES;

# The styles and forms the girls take without a name of their own (Acme::PrettyCure::Style) (#85):
# Cure Answer is Cure Answer still in the Star Kiraring Form. The forms with a name of their own are
# girls (`forms` of the girls), and so are those the team takes together (`team_form`); the forms only
# for the time of a finishing move (Mode Elegant, the Mix Tropical Style) are not here. In the order
# of the series, and in a series in the order they came in it. A list of pairs, as @SUPER_MOVES.
#
#   title    its name, as ja.wikipedia.org writes it
#   series   the series it is of
#   members  the girls who take it: one girl, or all of them together
#   lines    what is said when they take it, a line each: [ who, words ], where who is a name of
#            `members`, an array ref of the names of some of them who say it at once, `together` for
#            a line all of them say, or `{ fairy => name }` for a line of a fairy (or of the fairies
#            of the team, by the name of them all). Only the lines ja.wikipedia.org says who says;
#            none when they are not known
my @STYLES = (

    # Mahō Tsukai: the styles of the Linkle Stones. Miracle and Magical take each of them together
    # (Alexandrite with Felice); the words to transform are the same in every style.
    DiamondStyle => {
        title   => 'ダイヤスタイル',
        series  => 'MahoGirls',
        members => [qw(CureMiracle CureMagical)],
    },
    RubyStyle => {
        title   => 'ルビースタイル',
        series  => 'MahoGirls',
        members => [qw(CureMiracle CureMagical)],
    },
    SapphireStyle => {
        title   => 'サファイアスタイル',
        series  => 'MahoGirls',
        members => [qw(CureMiracle CureMagical)],
    },
    TopazStyle => {
        title   => 'トパーズスタイル',
        series  => 'MahoGirls',
        members => [qw(CureMiracle CureMagical)],
    },
    EmeraldStyle => {
        title   => 'エメラルドスタイル',
        series  => 'MahoGirls',
        members => [qw(CureFelice)],
    },
    AlexandriteStyle => {
        title   => 'アレキサンドライトスタイル',
        series  => 'MahoGirls',
        members => [qw(CureMiracle CureMagical CureFelice)],
    },

    # Happiness Charge: the form changes of each girl, by her cards; each girl has an Innocent Form
    # of her own.
    CherryFlamenco => {
        title   => 'チェリーフラメンコ',
        series  => 'HappinessCharge',
        members => [qw(CureLovely)],
    },
    LollipopHipHop => {
        title   => 'ロリポップヒップホップ',
        series  => 'HappinessCharge',
        members => [qw(CureLovely)],
    },
    SherbetBallet => {
        title   => 'シャーベットバレエ',
        series  => 'HappinessCharge',
        members => [qw(CurePrincess)],
    },
    MacadamiaHulaDance => {
        title   => 'マカダミアフラダンス',
        series  => 'HappinessCharge',
        members => [qw(CurePrincess)],
    },
    PopcornCheer => {
        title   => 'ポップコーンチア',
        series  => 'HappinessCharge',
        members => [qw(CureHoney)],
    },
    CoconutSamba => {
        title   => 'ココナッツサンバ',
        series  => 'HappinessCharge',
        members => [qw(CureHoney)],
    },
    PineArabian => {
        title   => 'パインアラビアン',
        series  => 'HappinessCharge',
        members => [qw(CureFortune)],
    },
    AnmitsuKomachi => {
        title   => 'あんみつこまち',
        series  => 'HappinessCharge',
        members => [qw(CureFortune)],
    },
    InnocentFormFortune => {
        title   => 'イノセントフォーム',
        series  => 'HappinessCharge',
        members => [qw(CureFortune)],
    },
    InnocentFormPrincess => {
        title   => 'イノセントフォーム',
        series  => 'HappinessCharge',
        members => [qw(CurePrincess)],
    },
    InnocentFormHoney => {
        title   => 'イノセントフォーム',
        series  => 'HappinessCharge',
        members => [qw(CureHoney)],
    },
    InnocentFormLovely => {
        title   => 'イノセントフォーム',
        series  => 'HappinessCharge',
        members => [qw(CureLovely)],
    },

    ALaModeStyle => {
        title   => 'アラモードスタイル',
        series  => 'ALaMode',
        members => [qw(CureWhip CureCustard CureGelato CureMacaron CureChocolat CureParfait)],
    },

    # HUGtto: the five say the first words of the Cheerful Style; who says "ミライパッド・オープン!"
    # after them, and the words of the Mother Heart Style, ja.wikipedia.org does not say.
    CheerfulStyle => {
        title   => 'チアフルスタイル',
        series  => 'Hugtto',
        members => [qw(CureYell CureAnge CureEtoile CureMacherie CureAmour)],
        lines   => [ [ together => 'メモリアルキュアクロック! チアフル!' ] ],
    },
    MotherHeartStyle => {
        title   => 'マザーハートスタイル',
        series  => 'Hugtto',
        members => [qw(CureYell CureAnge CureEtoile CureMacherie CureAmour)],
    },

    # Star Twinkle: who says "イマジネーションの輝き! なりたい自分に!", ja.wikipedia.org does not say.
    TwinkleStyle => {
        title   => 'トゥインクルスタイル',
        series  => 'StarTwinkle',
        members => [qw(CureStar CureMilky CureSoleil CureSelene CureCosmo)],
    },

    # Healin' Good: the four Healing Animals call it, and the girls take it.
    SpecialHealingoodStyle => {
        title   => 'スペシャルヒーリングっどスタイル',
        series  => 'Healingood',
        members => [qw(CureGrace CureFontaine CureSparkle CureEarth)],
        lines   => [ [ { fairy => 'ヒーリングアニマル' } => 'ヒーリングアニマルパワー・全開!' ] ],
    },

    # Delicious Party: who says each of "笑顔のパワー!" and the three after it, ja.wikipedia.org does not
    # say.
    PartyUpStyle => {
        title   => 'パーティアップスタイル',
        series  => 'Delicious',
        members => [qw(CurePrecious CureSpicy CureYumYum CureFinale)],
        lines   => [
            [ { fairy => 'コメコメ' } => 'コメコメの力をみんなに!' ],
            [ together            => 'パーティキャンドルタクト!' ],
            [ { fairy => 'コメコメ' } => 'プリキュア・パーティアップ!' ],
        ],
    },

    DiamondRibbonStyle => {
        title   => 'ダイヤモンドリボンスタイル',
        series  => 'Wonderful',
        members => [qw(CureWonderful CureFriendy CureNyammy CureLillian)],
        lines   => [
            [ { fairy => 'ニコ' } => 'ニコの力をみんなに!' ],
            [ together         => 'ひらけ! ニコエボリューション!!' ],
        ],
    },

    IdolHeartRibbonStyle => {
        title   => 'アイドルハートリボンスタイル',
        series  => 'YouAndIdol',
        members => [qw(CureIdol)],
    },

    StarKiraringForm => {
        title   => 'スターキラリングフォーム',
        series  => 'StarDetective',
        members => [qw(CureAnswer CureMystic CureEclair CureArcana)],
        lines   => [
            [ CureAnswer => '答え!!' ],
            [ CureMystic => '神秘!!' ],
            [ CureEclair => 'きらめき!!' ],
            [ CureArcana => '秘密!!' ],
            [ together   => 'スターキラリングフォーム!!' ],
        ],
    },
);
my %STYLES = @STYLES;

# The girls, by the last part of their package name (Acme::PrettyCure::Girl::<name>). A girl with
# `isa` is another form of that girl: she has all her data, but what she gives here.
#
#   series     the series she transforms with (how: `transform` of the series)
#   transform  'alone' for a girl who transforms on her own even in her series
#   needs      the buddy she cannot transform without (that girl or another form of her), and what
#              is said without her (by her fairy, as メップル says it, but as the message of `die`)
#   call       what she says before her team transforms, in place of the call of the series
#   calls      the calls she transforms with, in place of `calls` of `transform` of her series (#51)
#   fairy      her partner fairy, who she transforms with
#   forms      the girls of her other forms (CureBright of CureBloom): `form` and `powerup`
#   challenge  what she says when she transforms (a line each). A line of her fairy is
#              `{ fairy => ... }`, and one she says with her fairy `{ together => ... }`
#   powerup    of another form: what she says, as `challenge`, when she takes this form as `powerup`
#              transformed
#   kind       of another form: 'other' for a form that is not a stronger one (CureCandy), which
#              `powerup` does not take
#   team_form  of another form: the name of the form her team takes together (`powerups` of the
#              series), so that `powerup` with the buddies takes theirs too
#   color      the color of what she says, of the 256 colors of the terminal
#   birthday   as YYYY-MM-DD
#   image_url  her image on the official site, of Toei Animation or of ABC TV (t/50_data.t)
#   image_crop the part of the image that is her, for an image of more than her (left, top, width,
#              height of Imager's `crop`; left and top are 0 when left out, width and height the
#              rest of the image): the official site of
#              DokiDoki shows its sprite of her poses 357 pixels at a time, the first one at the left
my %GIRLS = (
    CureBlack => {
        fairy => 'メップル',
        series       => 'First',
        needs        => { buddy => 'CureWhite', message => 'ほのかがいないと変身できないメポ!' },
        human_name   => '美墨なぎさ',
        precure_name => 'キュアブラック',
        challenge    => [
            "\e[38;5;255m\e[48;5;232m光の使者、キュアブラック!\e[0m",
            "\e[38;5;232m\e[48;5;255m光の使者、キュアホワイト!\e[0m",
            "\e[38;5;201mふたりはプリキュア!\e[0m",
            "\e[38;5;232m\e[48;5;255m闇の力の僕たちよ!\e[0m",
            "\e[38;5;255m\e[48;5;232mとっととおうちに帰りなさい!\e[0m",
        ],
        age        => 14,
        birthday   => '1990-10-10',
        blood_type => 'O',
        image_url  => 'https://www.toei-anim.co.jp/tv/f_precure/i-images/cha_cureblack.gif',
    },
    CureWhite => {
        fairy => 'ミップル',
        series       => 'First',
        needs        => { buddy => 'CureBlack', message => 'なぎさがいないと変身できないミポ!' },
        human_name   => '雪城ほのか',
        precure_name => 'キュアホワイト',
        challenge    => [
            "\e[38;5;255m\e[48;5;232m光の使者、キュアブラック!\e[0m",
            "\e[38;5;232m\e[48;5;255m光の使者、キュアホワイト!\e[0m",
            "\e[38;5;201mふたりはプリキュア!\e[0m",
            "\e[38;5;232m\e[48;5;255m闇の力の僕たちよ!\e[0m",
            "\e[38;5;255m\e[48;5;232mとっととおうちに帰りなさい!\e[0m",
        ],
        color      => 255,
        age        => 14,
        birthday   => '1990-04-04',
        blood_type => 'B',
        image_url  => 'https://www.toei-anim.co.jp/tv/f_precure/i-images/cha_curewhite.gif',
    },
    CureBlackMH => {
        isa       => 'CureBlack',
        series    => 'MaxHeart',
        age       => 15,
        image_url => 'https://www.toei-anim.co.jp/tv/precure_MH/image/nagisa/p01.gif',
    },
    CureWhiteMH => {
        isa       => 'CureWhite',
        series    => 'MaxHeart',
        age       => 15,
        image_url => 'https://www.toei-anim.co.jp/tv/precure_MH/image/honoka/p01.gif',
    },
    ShinyLuminous => {
        fairy => 'ポルン',
        series       => 'MaxHeart',
        transform    => 'alone',
        human_name   => '九条ひかり',
        precure_name => 'シャイニー・ルミナス',
        calls        => { luminous_shining_stream => 'ルミナス・シャイニング・ストリーム!' },
        challenge    => [ '輝く命、シャイニールミナス!', '光の心と光の意思', '全てをひとつにするために', ],
        color        => 213,
        age          => 13,
        birthday     => '1990-02-02',
        blood_type   => 'AB',
        image_url    => 'https://www.toei-anim.co.jp/tv/precure_MH/image/hikari/p01.gif',
    },
    CureBloom => {
        fairy => 'フラッピ',
        forms => ['CureBright'],
        series       => 'SplashStar',
        needs        => { buddy => 'CureEgret', message => '舞がいないと変身できないラピ!' },
        human_name   => '日向咲',
        precure_name => 'キュアブルーム',
        challenge    => [
            "\e[38;5;198m輝く金の花、キュアブルーム!\e[0m", "\e[38;5;250mきらめく銀の翼、キュアイーグレット!\e[0m",
            "\e[38;5;201mふたりはプリキュア!\e[0m",     "\e[38;5;250m聖なる泉を汚す者よ!\e[0m",
            "\e[38;5;198mアコギな真似はおやめなさい!\e[0m",
        ],
        age        => 14,
        birthday   => '1992-08-07',
        blood_type => 'O',
        image_url  => 'https://www.toei-anim.co.jp/tv/precure_SS/character/chara_saki01.gif',
    },
    CureEgret => {
        fairy => 'チョッピ',
        forms => ['CureWindy'],
        series       => 'SplashStar',
        needs        => { buddy => 'CureBloom', message => '咲がいないと変身できないチョピ!' },
        human_name   => '美翔舞',
        precure_name => 'キュアイーグレット',
        challenge    => [
            "\e[38;5;198m輝く金の花、キュアブルーム!\e[0m", "\e[38;5;250mきらめく銀の翼、キュアイーグレット!\e[0m",
            "\e[38;5;201mふたりはプリキュア!\e[0m",     "\e[38;5;250m聖なる泉を汚す者よ!\e[0m",
            "\e[38;5;198mアコギな真似はおやめなさい!\e[0m",
        ],
        age        => 14,
        birthday   => '1992-11-20',
        blood_type => 'AB',
        image_url  => 'https://www.toei-anim.co.jp/tv/precure_SS/character/chara_mai01.gif',
    },
    CureBright => {
        isa          => 'CureBloom',
        team_form    => 'BrightWindy',
        precure_name => 'キュアブライト',
        powerup      => ['未来を照らし!'],
        challenge    => [
            "\e[38;5;227m天空に満ちる月、キュアブライト!\e[0m", "\e[38;5;195m大地に薫る風、キュアウィンディ!\e[0m",
            "\e[38;5;201mふたりはプリキュア!\e[0m",       "\e[38;5;195m聖なる泉を汚す者よ!\e[0m",
            "\e[38;5;227mアコギな真似はおやめなさい!\e[0m",
        ],
    },
    CureWindy => {
        isa          => 'CureEgret',
        team_form    => 'BrightWindy',
        precure_name => 'キュアウィンディ',
        powerup      => ['勇気を運べ!'],
        challenge    => [
            "\e[38;5;229m天空に満ちる月、キュアブライト!\e[0m", "\e[38;5;45m大地に薫る風、キュアウィンディ!\e[0m",
            "\e[38;5;201mふたりはプリキュア!\e[0m",       "\e[38;5;45m聖なる泉を汚す者よ!\e[0m",
            "\e[38;5;229mアコギな真似はおやめなさい!\e[0m",
        ],
    },
    CureDream => {
        series       => 'Five',
        human_name   => '夢原のぞみ',
        precure_name => 'キュアドリーム',
        challenge    => ['大いなる希望の力、キュアドリーム!'],
        color        => 199,
        age          => 14,
        image_url    => 'https://www.toei-anim.co.jp/tv/yes_precure5/character/img/body_dream.jpg',
    },
    CureRouge => {
        series       => 'Five',
        human_name   => '夏木りん',
        precure_name => 'キュアルージュ',
        challenge    => ['情熱の赤い炎、キュアルージュ!'],
        color        => 160,
        age          => 14,
        image_url    => 'https://www.toei-anim.co.jp/tv/yes_precure5/character/img/body_rouge.jpg',
    },
    CureLemonade => {
        series       => 'Five',
        human_name   => '春日野うらら',
        precure_name => 'キュアレモネード',
        challenge    => ['はじけるレモンの香り、キュアレモネード!'],
        color        => 220,
        age          => 13,
        image_url => 'https://www.toei-anim.co.jp/tv/yes_precure5/character/img/body_lemonade.jpg',
    },
    CureMint => {
        series       => 'Five',
        human_name   => '秋元こまち',
        precure_name => 'キュアミント',
        challenge    => ['やすらぎの緑の大地、キュアミント!'],
        color        => 34,
        age          => 15,
        image_url    => 'https://www.toei-anim.co.jp/tv/yes_precure5/character/img/body_mint.jpg',
    },
    CureAqua => {
        series       => 'Five',
        human_name   => '水無月かれん',
        precure_name => 'キュアアクア',
        challenge    => ['知性の青き泉、キュアアクア!'],
        color        => 20,
        age          => 15,
        image_url    => 'https://www.toei-anim.co.jp/tv/yes_precure5/character/img/body_aqua.jpg',
    },
    MilkyRose => {
        series       => 'FiveGoGo',
        transform    => 'alone',
        human_name   => '美々野くるみ',
        precure_name => 'ミルキィーローズ',
        calls        => { sky_rose_translate => 'スカイローズ・トランスレイト!' },
        challenge    => ['青いバラは秘密の印、ミルキィローズ!'],
        color        => 93,
        age          => 14,
        fairy_name   => 'ミルク',
    },
    CurePeach => {
        forms => [qw(AngelPeach)],
        series       => 'Fresh',
        human_name   => '桃園ラブ',
        precure_name => 'キュアピーチ',
        challenge    => [ 'ピンクのハートは愛ある印', 'もぎたてフレッシュ、キュアピーチ!', ],
        color        => 198,
        age          => 14,
        image_url    =>
            'https://www.toei-anim.co.jp/tv/fresh_precure/character/img/main/curepeach_l.jpg',
    },

    # Fresh: キュアエンジェル, the four of them together (#49)
    AngelPeach => {
        isa          => 'CurePeach',
        precure_name => 'エンジェルピーチ',
        team_form    => 'CureAngel',
    },
    CureBerry => {
        forms => [qw(AngelBerry)],
        series       => 'Fresh',
        human_name   => '蒼乃美希',
        precure_name => 'キュアベリー',
        challenge    => [ 'ブルーのハートは希望の印', 'つみたてフレッシュ、キュアベリー!', ],
        color        => 63,
        age          => 14,
        image_url    =>
            'https://www.toei-anim.co.jp/tv/fresh_precure/character/img/main/cureberry_l.jpg',
    },
    AngelBerry => {
        isa          => 'CureBerry',
        precure_name => 'エンジェルベリー',
        team_form    => 'CureAngel',
    },
    CurePine => {
        forms => [qw(AngelPine)],
        series       => 'Fresh',
        human_name   => '山吹祈里',
        precure_name => 'キュアパイン',
        challenge    => [ 'イエローハートは祈りの印', 'とれたてフレッシュ、キュアパイン!', ],
        color        => 214,
        age          => 14,
        image_url    =>
            'https://www.toei-anim.co.jp/tv/fresh_precure/character/img/main/curepain_l.jpg',
    },
    AngelPine => {
        isa          => 'CurePine',
        precure_name => 'エンジェルパイン',
        team_form    => 'CureAngel',
    },
    CurePassion => {
        forms => [qw(AngelPassion)],
        series       => 'Fresh',
        human_name   => '東せつな',
        precure_name => 'キュアパッション',
        challenge    => [ '真っ赤なハートは幸せの証', 'うれたてフレッシュ、キュアパッション!', ],
        color        => 196,
        age          => 14,
        image_url    =>
            'https://www.toei-anim.co.jp/tv/fresh_precure/character/img/main/curepassion_l.jpg',
    },
    AngelPassion => {
        isa          => 'CurePassion',
        precure_name => 'エンジェルパッション',
        team_form    => 'CureAngel',
    },
    CureBlossom => {
        forms => [qw(SuperCureBlossom)],
        fairy => 'シプレ',
        series       => 'HeartCatch',
        human_name   => '花咲つぼみ',
        precure_name => 'キュアブロッサム',
        challenge    => ['大地に咲く一輪の花、キュアブロッサム!'],
        color        => 207,
        age          => 14,
        image_url    => 'https://www.toei-anim.co.jp/tv/hc_precure/images/chara/chara01.jpg',
    },

    # HeartCatch: スーパーシルエット, the four of them together (#49)
    SuperCureBlossom => {
        isa          => 'CureBlossom',
        precure_name => 'スーパーキュアブロッサム',
        team_form    => 'SuperSilhouette',
    },
    CureMarine => {
        forms => [qw(SuperCureMarine)],
        fairy => 'コフレ',
        series       => 'HeartCatch',
        human_name   => '来海えりか',
        precure_name => 'キュアマリン',
        challenge    => ['海風に揺れる一輪の花、キュアマリン!'],
        color        => 33,
        age          => 14,
        image_url    => 'https://www.toei-anim.co.jp/tv/hc_precure/images/chara/chara02.jpg',
    },
    SuperCureMarine => {
        isa          => 'CureMarine',
        precure_name => 'スーパーキュアマリン',
        team_form    => 'SuperSilhouette',
    },
    CureSunshine => {
        forms => [qw(SuperCureSunshine)],
        fairy => 'ポプリ',
        series       => 'HeartCatch',
        human_name   => '明堂院いつき',
        precure_name => 'キュアサンシャイン',
        challenge    => ['陽の光浴びる一輪の花、キュアサンシャイン!'],
        color        => 227,
        age          => 14,
        image_url    => 'https://www.toei-anim.co.jp/tv/hc_precure/images/chara/chara14.jpg',
    },
    SuperCureSunshine => {
        isa          => 'CureSunshine',
        precure_name => 'スーパーキュアサンシャイン',
        team_form    => 'SuperSilhouette',
    },
    CureMoonlight => {
        forms => [qw(SuperCureMoonlight)],
        fairy => 'コロン',
        series       => 'HeartCatch',
        human_name   => '月影ゆり',
        precure_name => 'キュアムーンライト',
        challenge    => ['月光に冴える一輪の花、キュアムーンライト!'],
        color        => 141,
        age          => 17,
        image_url    => 'https://www.toei-anim.co.jp/tv/hc_precure/images/chara/chara05.jpg',
    },
    SuperCureMoonlight => {
        isa          => 'CureMoonlight',
        precure_name => 'スーパーキュアムーンライト',
        team_form    => 'SuperSilhouette',
    },
    CureFlower => {
        series       => 'HeartCatch',
        transform    => 'alone',
        human_name   => '花咲薫子',
        precure_name => 'キュアフラワー',
        challenge    => ['聖なる光に輝く一輪の花、キュアフラワー！'],
        age          => 67,
    },
    CureMelody => {
        series       => 'Suite',
        needs        => { buddy => 'CureRhythm', message => '奏がいないと変身できないニャ!' },
        call         => '絶対に許さない{!}',
        human_name   => '北条響',
        precure_name => 'キュアメロディ',
        challenge    => ['爪弾くは荒ぶる調べ! キュアメロディ!'],
        color        => 199,
        age          => 14,
        image_url    => 'https://www.toei-anim.co.jp/tv/suite_precure/character/00_01/01.jpg',
    },
    CureRhythm => {
        series       => 'Suite',
        needs        => { buddy => 'CureMelody', message => '響がいないと変身できないニャ!' },
        human_name   => '南野奏',
        precure_name => 'キュアリズム',
        challenge    => ['爪弾くはたおやかな調べ! キュアリズム!'],
        color        => 225,
        age          => 14,
        image_url    => 'https://www.toei-anim.co.jp/tv/suite_precure/character/00_02/01.jpg',
    },
    CureBeat => {
        series       => 'Suite',
        human_name   => '黒川エレン',
        precure_name => 'キュアビート',
        challenge    => ['爪弾くは魂の調べ! キュアビート!'],
        color        => 111,
        fairy_name   => 'セイレーン',
        image_url    => 'https://www.toei-anim.co.jp/tv/suite_precure/character/18_01/01.jpg',
    },
    CureMuse => {
        series       => 'Suite',
        human_name   => '調辺アコ',
        precure_name => 'キュアミューズ',
        challenge    => ['爪弾くは女神の調べ! キュアミューズ!'],
        color        => 228,
        age          => 9,
        image_url    => 'https://www.toei-anim.co.jp/tv/suite_precure/character/35_01/01.jpg',
    },
    CureHappy => {
        forms => [qw(PrincessHappy UltraHappy CureCandy)],
        series       => 'Smile',
        human_name   => '星空みゆき',
        precure_name => 'キュアハッピー',
        challenge    => ['キラキラ輝く未来の光! キュアハッピー!'],
        color        => 200,
        age          => 14,
        image_url    => 'https://www.toei-anim.co.jp/tv/smile_precure/images/character/c1_1.jpg',
    },

    # Smile: プリンセスフォーム, and ウルトラプリキュア after it, the five of them together (#49)
    PrincessHappy => {
        isa          => 'CureHappy',
        precure_name => 'プリンセスハッピー',
        team_form    => 'PrincessForm',
    },
    UltraHappy => {
        isa          => 'CureHappy',
        precure_name => 'ウルトラハッピー',
        team_form    => 'UltraPrecure',
    },

    # キュアキャンディ: みゆき, transformed in the body of キャンディ (episode 8). Another form of hers, not a
    # stronger one (`kind`)
    CureCandy => {
        isa          => 'CureHappy',
        kind         => 'other',
        precure_name => 'キュアキャンディ',
        challenge    => ['クルクルきらめく未来の光! キュアキャンディ!'],
    },
    CureSunny => {
        forms => [qw(PrincessSunny UltraSunny)],
        series       => 'Smile',
        human_name   => '日野あかね',
        precure_name => 'キュアサニー',
        challenge    => ['太陽サンサン熱血パワー! キュアサニー!'],
        color        => 202,
        age          => 14,
        image_url    => 'https://www.toei-anim.co.jp/tv/smile_precure/images/character/c2_1.jpg',
    },
    PrincessSunny => {
        isa          => 'CureSunny',
        precure_name => 'プリンセスサニー',
        team_form    => 'PrincessForm',
    },
    UltraSunny => {
        isa          => 'CureSunny',
        precure_name => 'ウルトラサニー',
        team_form    => 'UltraPrecure',
    },
    CurePeace => {
        forms => [qw(PrincessPeace UltraPeace)],
        series       => 'Smile',
        human_name   => '黄瀬やよい',
        precure_name => 'キュアピース',
        challenge    => ['ピカピカぴかりんじゃんけんぽん♪ キュアピース!'],
        color        => 226,
        age          => 14,
        image_url    => 'https://www.toei-anim.co.jp/tv/smile_precure/images/character/c3_1.jpg',
    },
    PrincessPeace => {
        isa          => 'CurePeace',
        precure_name => 'プリンセスピース',
        team_form    => 'PrincessForm',
    },
    UltraPeace => {
        isa          => 'CurePeace',
        precure_name => 'ウルトラピース',
        team_form    => 'UltraPrecure',
    },
    CureMarch => {
        forms => [qw(PrincessMarch UltraMarch)],
        series       => 'Smile',
        human_name   => '緑川なお',
        precure_name => 'キュアマーチ',
        challenge    => ['勇気リンリン直球勝負! キュアマーチ!'],
        color        => 34,
        age          => 14,
        image_url    => 'https://www.toei-anim.co.jp/tv/smile_precure/images/character/c4_1.jpg',
    },
    PrincessMarch => {
        isa          => 'CureMarch',
        precure_name => 'プリンセスマーチ',
        team_form    => 'PrincessForm',
    },
    UltraMarch => {
        isa          => 'CureMarch',
        precure_name => 'ウルトラマーチ',
        team_form    => 'UltraPrecure',
    },
    CureBeauty => {
        forms => [qw(PrincessBeauty UltraBeauty)],
        series       => 'Smile',
        human_name   => '青木れいか',
        precure_name => 'キュアビューティ',
        challenge    => ['しんしんと降りつもる清き心! キュアビューティ!'],
        color        => 27,
        age          => 14,
        image_url    => 'https://www.toei-anim.co.jp/tv/smile_precure/images/character/c5_1.jpg',
    },
    PrincessBeauty => {
        isa          => 'CureBeauty',
        precure_name => 'プリンセスビューティ',
        team_form    => 'PrincessForm',
    },
    UltraBeauty => {
        isa          => 'CureBeauty',
        precure_name => 'ウルトラビューティ',
        team_form    => 'UltraPrecure',
    },
    CureEcho => {
        transform    => 'alone',
        human_name   => '坂上あゆみ',
        precure_name => 'キュアエコー',
        challenge    => ['想いよ届け! キュアエコー!'],
    },
    CureHeart => {
        fairy => 'シャルル',
        series       => 'DokiDoki',
        human_name   => '相田マナ',
        precure_name => 'キュアハート',
        challenge    => ['みなぎる愛!キュアハート!'],
        message      => '愛を失くした悲しい%sさん、このキュアハートがあなたのドキドキ取り戻してみせる!',
        color        => 219,
        age          => 14,
        image_url    => 'https://www.toei-anim.co.jp/tv/dokidoki_precure/character/img/cure/image_cure01.png',
        image_crop   => { width => 357 },
    },
    CureDiamond => {
        fairy => 'ラケル',
        series       => 'DokiDoki',
        human_name   => '菱川六花',
        precure_name => 'キュアダイヤモンド',
        challenge    => ['英知の光!キュアダイヤモンド!'],
        message      => 'このキュアダイヤモンドがあなたの頭を冷やしてあげる!',
        color        => 69,
        age          => 14,
        image_url    => 'https://www.toei-anim.co.jp/tv/dokidoki_precure/character/img/cure/image_cure02.png',
        image_crop   => { width => 357 },
    },
    CureRosetta => {
        fairy => 'ランス',
        series       => 'DokiDoki',
        human_name   => '四葉ありす',
        precure_name => 'キュアロゼッタ',
        challenge    => ['ひだまりポカポカ♪キュアロゼッタ!'],
        message      => '世界を制するのは愛だけです。さあ、あなたも私と愛を育んでくださいな',
        color        => 214,
        age          => 14,
        image_url    => 'https://www.toei-anim.co.jp/tv/dokidoki_precure/character/img/cure/image_cure03.png',
        image_crop   => { width => 357 },
    },
    CureSword => {
        fairy => 'ダビィ',
        series       => 'DokiDoki',
        human_name   => '剣崎真琴',
        precure_name => 'キュアソード',
        challenge    => ['勇気の刃!キュアソード!'],
        message      => 'このキュアソードが、愛の剣であなたの野望を断ち切ってみせる!',
        color        => 183,
        image_url    => 'https://www.toei-anim.co.jp/tv/dokidoki_precure/character/img/cure/image_cure04.png',
        image_crop   => { width => 357 },
    },
    CureAce => {
        fairy => 'アイちゃん',
        series       => 'DokiDoki',
        human_name   => '円亜久里',
        precure_name => 'キュアエース',
        calls        => { dress_up => 'プリキュア・ドレスアップ!' },
        challenge    => ['愛の切り札!キュアエース!'],
        message      => '美しさは正義の証、ウインク1つで、あなたのハートを射抜いてさしあげますわ!',
        color        => 196,
        age          => 10,
        image_url    => 'https://www.toei-anim.co.jp/tv/dokidoki_precure/character/img/cure/image_cure05.png',
        image_crop   => { width => 357 },
    },
    # HappinessCharge: the images are of ABC TV (#30), whose card of each girl has her profile beside
    # her; image_crop cuts out her transformed figure. No birthday: set after the series, at the 10th
    # anniversary fan meeting, without a year.
    CureLovely => {
        forms => [qw(ForeverLovely)],
        fairy => 'リボン',
        series       => 'HappinessCharge',
        human_name   => '愛乃めぐみ',
        precure_name => 'キュアラブリー',
        challenge    => ['世界に広がるビッグな愛! キュアラブリー!'],
        color        => 205,
        age          => 14,
        image_url    => 'https://www.asahi.co.jp/precure/happiness/img/character/img_lovely.jpg',
        image_crop   => { width => 238 },
    },

    # The last form of CureLovely, of episode 48 (#49)
    ForeverLovely => {
        isa          => 'CureLovely',
        precure_name => 'フォーエバーラブリー',
        challenge    => ['世界を照らす永遠の愛! フォーエバーラブリー!'],
        powerup      => ['世界を照らす永遠の愛! フォーエバーラブリー!'],
    },
    CurePrincess => {
        fairy => 'リボン',
        series       => 'HappinessCharge',
        human_name   => '白雪ひめ',
        precure_name => 'キュアプリンセス',
        challenge    => ['天空に舞う蒼き風! キュアプリンセス!'],
        color        => 39,
        age          => 14,
        image_url    => 'https://www.asahi.co.jp/precure/happiness/img/character/img_princess.jpg',
        image_crop   => { left => 600 },
    },
    CureHoney => {
        series       => 'HappinessCharge',
        human_name   => '大森ゆうこ',
        precure_name => 'キュアハニー',
        challenge    => ['大地に実る命の光! キュアハニー!'],
        color        => 220,
        age          => 14,
        image_url    => 'https://www.asahi.co.jp/precure/happiness/img/character/img_honey_aft.jpg',
        image_crop   => { width => 226 },
    },
    CureFortune => {
        fairy => 'ぐらさん',
        series       => 'HappinessCharge',
        human_name   => '氷川いおな',
        precure_name => 'キュアフォーチュン',
        challenge    => ['夜空にきらめく希望の星! キュアフォーチュン!'],
        color        => 135,
        age          => 14,
        image_url    => 'https://www.asahi.co.jp/precure/happiness/img/character/img_fortune_aft_hjgd.jpg',
        image_crop   => { left => 598 },
    },

    # The girls of HappinessCharge besides the team, each on her own (#49): the sister of 氷川いおな, and
    # the queen of the 幻影帝国 as she was 300 years ago. What they say is not known
    CureTender => {
        series       => 'HappinessCharge',
        transform    => 'alone',
        human_name   => '氷川まりあ',
        precure_name => 'キュアテンダー',
        challenge    => [],
    },
    CureMirage => {
        series       => 'HappinessCharge',
        transform    => 'alone',
        human_name   => 'ミラージュ',
        precure_name => 'キュアミラージュ',
        challenge    => [],
    },
    # GoPrincess: the images are of ABC TV (#30), each her transformed figure alone. No birthday: the
    # official site gives the month and the day, not the year.
    CureFlora => {
        series       => 'GoPrincess',
        human_name   => '春野はるか',
        precure_name => 'キュアフローラ',
        challenge    => ['咲きほこる花のプリンセス! キュアフローラ!'],
        color        => 211,
        age          => 13,
        image_url    => 'https://www.asahi.co.jp/precure/princess/img/character/flora/img_default.png',
    },
    CureMermaid => {
        series       => 'GoPrincess',
        human_name   => '海藤みなみ',
        precure_name => 'キュアマーメイド',
        challenge    => ['澄みわたる海のプリンセス! キュアマーメイド!'],
        color        => 45,
        age          => 14,
        image_url    => 'https://www.asahi.co.jp/precure/princess/img/character/mermaid/img_default.png',
    },
    CureTwinkle => {
        series       => 'GoPrincess',
        human_name   => '天ノ川きらら',
        precure_name => 'キュアトゥインクル',
        challenge    => ['きらめく星のプリンセス! キュアトゥインクル!'],
        color        => 214,
        age          => 13,
        image_url    => 'https://www.asahi.co.jp/precure/princess/img/character/twinkle/img_default.png',
    },
    CureScarlet => {
        series       => 'GoPrincess',
        human_name   => '紅城トワ',
        precure_name => 'キュアスカーレット',
        challenge    => ['深紅の炎のプリンセス! キュアスカーレット!'],
        color        => 160,
        age          => 13,
        image_url =>
            'https://www.asahi.co.jp/precure/princess/img/character/scarlet_ydem/img_default.png',
    },
    # MahoGirls: the images are of ABC TV (#30); those of the pair are of the diamond style, with its
    # name at the lower left. No birthday: the official site gives the month and the day, not the year.
    CureMiracle => {
        fairy => 'モフルン',
        series       => 'MahoGirls',
        needs        => { buddy => 'CureMagical', message => 'リコがいないと変身できないモフ!' },
        human_name   => '朝日奈みらい',
        precure_name => 'キュアミラクル',
        challenge    => [
            'キュアップ・ラパパ! ダイヤ!', 'ミラクル・マジカル・ジュエリーレ!',
            "\e[38;5;213mふたりの奇跡! キュアミラクル!\e[0m", "\e[38;5;98mふたりの魔法! キュアマジカル!\e[0m",
            '魔法つかいプリキュア!',
        ],
        color     => 213,
        age       => 13,
        image_url => 'https://www.asahi.co.jp/precure/maho/img/character/miracle/img_cahra-diamond.png',
    },
    CureMagical => {
        fairy => 'モフルン',
        series       => 'MahoGirls',
        needs        => { buddy => 'CureMiracle', message => 'みらいがいないと変身できないモフ!' },
        human_name   => '十六夜リコ',
        precure_name => 'キュアマジカル',
        challenge    => [
            'キュアップ・ラパパ! ダイヤ!', 'ミラクル・マジカル・ジュエリーレ!',
            "\e[38;5;213mふたりの奇跡! キュアミラクル!\e[0m", "\e[38;5;98mふたりの魔法! キュアマジカル!\e[0m",
            '魔法つかいプリキュア!',
        ],
        color     => 98,
        age       => 13,
        image_url => 'https://www.asahi.co.jp/precure/maho/img/character/magical/img_cahra-diamond.png',
    },
    CureFelice => {
        series       => 'MahoGirls',
        transform    => 'alone',
        human_name   => '花海ことは',
        precure_name => 'キュアフェリーチェ',
        calls        => { felice_fanfan_flowerle => 'フェリーチェ・ファンファン・フラワーレ!' },
        challenge    => [
            'キュアップ・ラパパ! エメラルド!', 'フェリーチェ・ファンファン・フラワーレ!',
            'あまねく生命に祝福を! キュアフェリーチェ!',
        ],
        color      => 121,
        fairy_name => 'はーちゃん',
        image_url  =>
            'https://www.asahi.co.jp/precure/maho/img/character/felice_sqie/img_cahra-emerald.png',
    },
    # ALaMode: the images are of ABC TV (#30), whose card of each girl has her name and her animal
    # sweets beside her; image_crop cuts out her figure. Ages and birthdays: see the pull request of #9.
    CureWhip => {
        series       => 'ALaMode',
        human_name   => '宇佐美いちか',
        precure_name => 'キュアホイップ',
        challenge    => [
            'キュアラモード・デコレーション! ショートケーキ!',
            '元気と笑顔を! レッツ・ラ・まぜまぜ!',
            'キュアホイップ! できあがり!',
        ],
        color      => 218,
        image_url  => 'https://www.asahi.co.jp/precure/kirakira/img/character/whip/img_precure.png',
        image_crop => { left => 290, width => 375 },
    },
    CureCustard => {
        series       => 'ALaMode',
        human_name   => '有栖川ひまり',
        precure_name => 'キュアカスタード',
        challenge    => [
            'キュアラモード・デコレーション! プリン!',
            '知性と勇気を! レッツ・ラ・まぜまぜ!',
            'キュアカスタード! できあがり!',
        ],
        color      => 220,
        image_url  => 'https://www.asahi.co.jp/precure/kirakira/img/character/custard/img_precure.png',
        image_crop => { left => 328, width => 252 },
    },
    CureGelato => {
        series       => 'ALaMode',
        human_name   => '立神あおい',
        precure_name => 'キュアジェラート',
        challenge    => [
            'キュアラモード・デコレーション! アイス!',
            '自由と情熱を! レッツ・ラ・まぜまぜ!',
            'キュアジェラート! できあがり!',
        ],
        color      => 33,
        image_url  => 'https://www.asahi.co.jp/precure/kirakira/img/character/gelato/img_precure.png',
        image_crop => { left => 306, width => 274 },
    },
    CureMacaron => {
        series       => 'ALaMode',
        human_name   => '琴爪ゆかり',
        precure_name => 'キュアマカロン',
        challenge    => [
            'キュアラモード・デコレーション! マカロン!',
            '美しさとトキメキを! レッツ・ラ・まぜまぜ!',
            'キュアマカロン! できあがり!',
        ],
        color      => 141,
        image_url  => 'https://www.asahi.co.jp/precure/kirakira/img/character/macaron/img_precure.png',
        image_crop => { left => 345, width => 305 },
    },
    CureChocolat => {
        series       => 'ALaMode',
        human_name   => '剣城あきら',
        precure_name => 'キュアショコラ',
        challenge    => [
            'キュアラモード・デコレーション! チョコレート!',
            '強さと愛を! レッツ・ラ・まぜまぜ!',
            'キュアショコラ! できあがり!',
        ],
        color      => 124,
        image_url  => 'https://www.asahi.co.jp/precure/kirakira/img/character/chocolat/img_precure.png',
        image_crop => { left => 322, width => 290 },
    },
    CureParfait => {
        series       => 'ALaMode',
        human_name   => 'キラ星シエル',
        precure_name => 'キュアパルフェ',
        challenge    => [
            'キュアラモード・デコレーション! パフェ!',
            '夢と希望を! レッツ・ラ・まぜまぜ!',
            'キュアパルフェ! できあがり!',
        ],
        color      => 159,
        age        => 13,
        fairy_name => 'キラリン',
        image_url  => 'https://www.asahi.co.jp/precure/kirakira/img/character/parfait/img_precure.png',
        image_crop => { left => 350, width => 285 },
    },
    # Hugtto: the images are of ABC TV (#30), her transformed figure with the item she transforms
    # with at the lower left; image_crop leaves the item out, but that of CureYell, under her arm.
    CureYell => {
        series       => 'Hugtto',
        human_name   => '野乃はな',
        precure_name => 'キュアエール',
        challenge    => [
            '輝く未来を抱きしめて!! みんなを応援! 元気のプリキュア! キュアエール!',
        ],
        color      => 218,
        age        => 13,
        image_url  => 'https://www.asahi.co.jp/precure/hugtto/character/img/cureyell/pict_precure.png',
        image_crop => { left => 228, width => 524 },
    },
    CureAnge => {
        series       => 'Hugtto',
        human_name   => '薬師寺さあや',
        precure_name => 'キュアアンジュ',
        challenge    => [
            '輝く未来を抱きしめて!! みんなを癒す! 知恵のプリキュア! キュアアンジュ!',
        ],
        color      => 117,
        image_url  => 'https://www.asahi.co.jp/precure/hugtto/character/img/cureange/pict_precure.png',
        image_crop => { left => 345, width => 518 },
    },
    CureEtoile => {
        series       => 'Hugtto',
        human_name   => '輝木ほまれ',
        precure_name => 'キュアエトワール',
        challenge    => [
            '輝く未来を抱きしめて!! みんな輝け! 力のプリキュア! キュアエトワール!',
        ],
        color      => 221,
        image_url  => 'https://www.asahi.co.jp/precure/hugtto/character/img/cureetoile/pict_precure.png',
        image_crop => { left => 420, width => 404 },
    },
    CureMacherie => {
        series       => 'Hugtto',
        human_name   => '愛崎えみる',
        precure_name => 'キュアマシェリ',
        challenge    => [
            '輝く未来を抱きしめて!! みんな大好き! 愛のプリキュア!',
            'キュアマシェリ!',
        ],
        color      => 197,
        image_url  => 'https://www.asahi.co.jp/precure/hugtto/character/img/curemacherie/pict_precure.png',
        image_crop => { left => 208, width => 456 },
    },
    CureAmour => {
        series       => 'Hugtto',
        human_name   => 'ルールー・アムール',
        precure_name => 'キュアアムール',
        challenge    => [
            '輝く未来を抱きしめて!! みんな大好き! 愛のプリキュア!',
            'キュアアムール!',
        ],
        color      => 183,
        image_url  => 'https://www.asahi.co.jp/precure/hugtto/character/img/cureamour/pict_precure.png',
        image_crop => { left => 251, width => 413 },
    },

    # Of Hugtto besides the team, each on her own (#49): はぐたん as a Pretty Cure of the future, and
    # 若宮アンリ, who became one for a while in episode 42. What they say is not known
    CureTomorrow => {
        series       => 'Hugtto',
        transform    => 'alone',
        human_name   => 'はぐたん',
        precure_name => 'キュアトゥモロー',
        challenge    => [],
    },
    CureInfini => {
        series       => 'Hugtto',
        transform    => 'alone',
        human_name   => '若宮アンリ',
        precure_name => 'キュアアンフィニ',
        challenge    => [],
    },
    # StarTwinkle: the images are of ABC TV (#30), of her transformed figure with her items at the lower
    # left; image_crop cuts out her figure, and a part of the items is left beside her feet. No
    # birthday: the official site gives the month and the day, not the year. ユニ has no age.
    CureStar => {
        series       => 'StarTwinkle',
        human_name   => '星奈ひかる',
        precure_name => 'キュアスター',
        challenge    => ['宇宙に輝くキラキラ星! キュアスター!'],
        color        => 211,
        age          => 13,
        image_url    => 'https://www.asahi.co.jp/precure/twinkle/character/img/curestar/pict_precure.png',
        image_crop   => { left => 240, width => 472 },
    },
    CureMilky => {
        series       => 'StarTwinkle',
        human_name   => '羽衣ララ',
        precure_name => 'キュアミルキー',
        challenge    => ['天にあまねくミルキーウェイ! キュアミルキー!'],
        color        => 79,
        age          => 13,
        image_url    => 'https://www.asahi.co.jp/precure/twinkle/character/img/curemilky/pict_precure.png',
        image_crop   => { left => 266, width => 497 },
    },
    CureSoleil => {
        series       => 'StarTwinkle',
        human_name   => '天宮えれな',
        precure_name => 'キュアソレイユ',
        challenge    => ['宇宙を照らす! 灼熱のきらめき! キュアソレイユ!'],
        color        => 214,
        age          => 14,
        image_url    => 'https://www.asahi.co.jp/precure/twinkle/character/img/curesoleil/pict_precure.png',
        image_crop   => { left => 292, width => 352 },
    },
    CureSelene => {
        series       => 'StarTwinkle',
        human_name   => '香久矢まどか',
        precure_name => 'キュアセレーネ',
        challenge    => ['夜空に輝く! 神秘の月あかり! キュアセレーネ!'],
        color        => 141,
        age          => 14,
        image_url    => 'https://www.asahi.co.jp/precure/twinkle/character/img/cureselene/pict_precure.png',
        image_crop   => { left => 233, width => 443 },
    },
    CureCosmo => {
        series       => 'StarTwinkle',
        human_name   => 'ユニ',
        precure_name => 'キュアコスモ',
        challenge    => ['銀河に光る! 虹色のスペクトル! キュアコスモ!'],
        color        => 81,
        image_url    => 'https://www.asahi.co.jp/precure/twinkle/character/img/curecosmo/pict_precure.png',
        image_crop   => { left => 270, width => 562 },
    },
    # Healingood: the images are of ABC TV (#30). Each transforms with her partner, who says スタート! and
    # エレメントレベル上昇 with the end of her words (ラビ, ペエ, ニャ: ja.wikipedia.org), and the end of
    # her name. No age: the official site says 中学2年生 of the three, and of アスミ that she looks 20
    # years old, born just now. No birthday: the official site gives the month and the day.
    CureGrace => {
        fairy        => 'ラビリン',
        series       => 'Healingood',
        human_name   => '花寺のどか',
        precure_name => 'キュアグレース',
        challenge    => [
            { fairy => 'スタート!' },
            'プリキュア・オペレーション!',
            { fairy    => 'エレメントレベル上昇ラビ!' },
            { together => 'キュアタッチ!' },
            '重なる二つの花! キュアグレース! ラビ!',
        ],
        color        => 218,
        image_url    => 'https://www.asahi.co.jp/precure/healingood/character/img/curegrace/pict_precure.png',
    },
    CureFontaine => {
        fairy        => 'ペギタン',
        series       => 'Healingood',
        human_name   => '沢泉ちゆ',
        precure_name => 'キュアフォンテーヌ',
        challenge    => [
            { fairy => 'スタート!' },
            'プリキュア・オペレーション!',
            { fairy    => 'エレメントレベル上昇ペエ!' },
            { together => 'キュアタッチ!' },
            '交わる二つの流れ! キュアフォンテーヌ! ペエ!',
        ],
        color        => 45,
        image_url    => 'https://www.asahi.co.jp/precure/healingood/character/img/curefontaine/pict_precure.png',
    },
    CureSparkle => {
        fairy        => 'ニャトラン',
        series       => 'Healingood',
        human_name   => '平光ひなた',
        precure_name => 'キュアスパークル',
        challenge    => [
            { fairy => 'スタート!' },
            'プリキュア・オペレーション!',
            { fairy    => 'エレメントレベル上昇ニャ!' },
            { together => 'キュアタッチ!' },
            '溶け合う二つの光! キュアスパークル! ニャ!',
        ],
        color        => 220,
        image_url    => 'https://www.asahi.co.jp/precure/healingood/character/img/curesparkle/pict_precure.png',
    },
    CureEarth => {
        fairy        => 'ラテ',
        series       => 'Healingood',
        human_name   => '風鈴アスミ',
        precure_name => 'キュアアース',
        challenge    => [ 'プリキュア・オペレーション!', '時を経て繋がる二つの風! キュアアース! ワン!' ],
        color        => 140,
        image_url    => 'https://www.asahi.co.jp/precure/healingood/character/img/cureearth/pict_precure.png',
    },
    # Tropical: the image of キュアサマー is of the top page of ABC TV (#30), and those of the others
    # are of Toei Animation, with her line on the left; image_crop cuts it off (a hand of キュアパパイア
    # goes with it). No age: the official site gives the grades. No birthday: the month and the day
    # only.
    CureSummer => {
        series       => 'Tropical',
        human_name   => '夏海まなつ',
        precure_name => 'キュアサマー',
        challenge    => [ 'プリキュア! トロピカルチェンジ!', 'レッツメイク! キャッチ!', 'ときめく常夏! キュアサマー!' ],
        color        => 231,
        image_url    => 'https://www.asahi.co.jp/precure/tropical/img/common/curesummer.png',
    },
    CureCoral => {
        series       => 'Tropical',
        human_name   => '涼村さんご',
        precure_name => 'キュアコーラル',
        challenge    => [ 'プリキュア! トロピカルチェンジ!', 'レッツメイク! キャッチ!', 'きらめく宝石! キュアコーラル!' ],
        color        => 213,
        image_url    => 'https://www.toei-anim.co.jp/tv/tropical-rouge_precure/assets/img/character/p_02_style1_pc.png',
        image_crop   => { left => 290, width => 341 },
    },
    CurePapaya => {
        series       => 'Tropical',
        human_name   => '一之瀬みのり',
        precure_name => 'キュアパパイア',
        challenge    => [ 'プリキュア! トロピカルチェンジ!', 'レッツメイク! キャッチ!', 'ひらめく果実! キュアパパイア!' ],
        color        => 220,
        image_url    => 'https://www.toei-anim.co.jp/tv/tropical-rouge_precure/assets/img/character/p_03_style1_pc.png',
        image_crop   => { left => 280, width => 302 },
    },
    CureFlamingo => {
        series       => 'Tropical',
        human_name   => '滝沢あすか',
        precure_name => 'キュアフラミンゴ',
        challenge    => [ 'プリキュア! トロピカルチェンジ!', 'レッツメイク! キャッチ!', 'はためく翼! キュアフラミンゴ!' ],
        color        => 196,
        image_url    => 'https://www.toei-anim.co.jp/tv/tropical-rouge_precure/assets/img/character/p_04_style1_pc.png',
        image_crop   => { left => 280, width => 426 },
    },
    CureLaMer => {
        series       => 'Tropical',
        human_name   => 'ローラ',
        precure_name => 'キュアラメール',
        challenge    => [ 'プリキュア! トロピカルチェンジ!', 'レッツメイク! キャッチ!', 'ゆらめく大海原! キュアラメール!' ],
        color        => 45,
        image_url    => 'https://www.toei-anim.co.jp/tv/tropical-rouge_precure/assets/img/character/p_05_style3_pc.png',
        image_crop   => { left => 280, width => 483 },
    },

    # The legendary Pretty Cure of long ago, on her own (#49)
    CureOasis => {
        series       => 'Tropical',
        transform    => 'alone',
        human_name   => 'アウネーテ',
        precure_name => 'キュアオアシス',
        challenge    => ['乾いた心に! キュアオアシス!'],
        image_url    => 'https://www.toei-anim.co.jp/tv/tropical-rouge_precure/assets/img/character/p_08_style1_pc.png',
    },
    # Delicious: the images are of the top page of ABC TV (#30), of キュアプレシャス on the left and of
    # キュアスパイシー above キュアヤムヤム on the right; image_crop cuts out each. That of キュアフィナーレ
    # is of Toei Animation, of her alone. No age: the official site gives the grades. No birthday: the
    # month and the day only. The partners of the three answer each of her words (in parentheses in
    # ja.wikipedia.org: にぎにぎ!(コメコメ!)); キュアフィナーレ has no partner.
    CurePrecious => {
        fairy        => 'コメコメ',
        series       => 'Delicious',
        human_name   => '和実ゆい',
        precure_name => 'キュアプレシャス',
        challenge    => [
            'プリキュア! デリシャスタンバイ! パーティ・ゴー!',
            'にぎにぎ!',
            { fairy => 'コメコメ!' },
            'ハートを!',
            { fairy => 'コメコメ!' },
            'シェアリンエナジー!',
            { fairy => 'コメー!' },
            'あつあつごはんで、みなぎるパワー! キュアプレシャス!',
            'おいしい笑顔で満たしてあげる!',
        ],
        color        => 205,
        image_url    => 'https://www.asahi.co.jp/precure/delicious/img/pc/person_l.png',
        image_crop   => { height => 340 },
    },
    CureSpicy => {
        fairy        => 'パムパム',
        series       => 'Delicious',
        human_name   => '芙羽ここね',
        precure_name => 'キュアスパイシー',
        challenge    => [
            'プリキュア! デリシャスタンバイ! パーティ・ゴー!',
            'オープン!',
            { fairy => 'パムパム!' },
            'サンド!',
            { fairy => 'パムパム!' },
            'シェアリンエナジー!',
            { fairy => 'テイスティー!' },
            'ふわふわサンドde心にスパイス! キュアスパイシー!',
            '分け合うおいしさ、焼きつけるわ!',
        ],
        color        => 45,
        image_url    => 'https://www.asahi.co.jp/precure/delicious/img/pc/person_r.png',
        image_crop   => { height => 362 },
    },
    CureYumYum => {
        fairy        => 'メンメン',
        series       => 'Delicious',
        human_name   => '華満らん',
        precure_name => 'キュアヤムヤム',
        challenge    => [
            'プリキュア! デリシャスタンバイ! パーティ・ゴー!',
            'くるくる!',
            { fairy => 'メンメン!' },
            'ミラクル!',
            { fairy => 'メンメン!' },
            'シェアリンエナジー!',
            { fairy => 'ワンターン!' },
            'きらめくヌードル・エモーション! キュアヤムヤム!',
            'おいしいの独り占め、ゆるさないよ!',
        ],
        color        => 220,
        image_url    => 'https://www.asahi.co.jp/precure/delicious/img/pc/person_r.png',
        image_crop   => { top => 380, width => 225, height => 412 },
    },
    CureFinale => {
        series       => 'Delicious',
        human_name   => '菓彩あまね',
        precure_name => 'キュアフィナーレ',
        challenge    => [
            'プリキュア! デリシャスタンバイ! パーティ・ゴー!',
            'ジェントルにゴージャスに、咲き誇るスウィートネス! キュアフィナーレ!',
            '食卓の最後を、このわたしが飾ろう',
        ],
        color        => 178,
        image_url    => 'https://www.toei-anim.co.jp/tv/delicious-party_precure/assets/img/character/p_04_style1_pc.png',
    },
    # HirogaruSky: the image is of the top page of ABC TV (#30), of the four side by side, and
    # image_crop cuts out each (her neighbors' hair comes in). That of キュアマジェスティ is of Toei
    # Animation, of her from the side, the front and the back; image_crop cuts out the front (the hair
    # of the others comes in). Of her call, Wikipedia gives ひろがるチェンジ only, not スカイミラージュ
    # nor HOP, STEP and JUMP. Ages: only those of ツバサ (a boy) and あげは are given. No birthday: the
    # month and the day only.
    CureSky => {
        series       => 'HirogaruSky',
        human_name   => 'ソラ・ハレワタール',
        precure_name => 'キュアスカイ',
        calls        => { hirogaru_change_sky => 'ひろがるチェンジ・スカイ!' },
        challenge    => [
            'スカイミラージュ! トーンコネクト! ひろがるチェンジ! スカイ!',
            'きらめきHOP、さわやかSTEP、はればれJUMP',
            '無限にひろがる青い空! キュアスカイ!',
        ],
        color        => 45,
        image_url    => 'https://www.asahi.co.jp/precure/hirogarusky/img/common/chara_pc.png',
        image_crop   => { left => 215, width => 270 },
    },
    CurePrism => {
        series       => 'HirogaruSky',
        human_name   => '虹ヶ丘ましろ',
        precure_name => 'キュアプリズム',
        calls        => { hirogaru_change_prism => 'ひろがるチェンジ・プリズム!' },
        challenge    => [
            'スカイミラージュ! トーンコネクト! ひろがるチェンジ! プリズム!',
            'きらめきHOP、さわやかSTEP、はればれJUMP',
            'ふわりひろがる優しい光! キュアプリズム!',
        ],
        color        => 218,
        image_url    => 'https://www.asahi.co.jp/precure/hirogarusky/img/common/chara_pc.png',
        image_crop   => { left => 470, width => 300 },
    },
    CureWing => {
        series       => 'HirogaruSky',
        human_name   => '夕凪ツバサ',
        precure_name => 'キュアウィング',
        calls        => { hirogaru_change_wing => 'ひろがるチェンジ・ウィング!' },
        challenge    => [
            'スカイミラージュ! トーンコネクト! ひろがるチェンジ! ウィング!',
            'きらめきHOP、さわやかSTEP、はればれJUMP',
            '天高くひろがる勇気! キュアウィング!',
        ],
        color        => 208,
        age          => 12,
        image_url    => 'https://www.asahi.co.jp/precure/hirogarusky/img/common/chara_pc.png',
        image_crop   => { width => 225 },
    },
    CureButterfly => {
        series       => 'HirogaruSky',
        human_name   => '聖あげは',
        precure_name => 'キュアバタフライ',
        calls        => { hirogaru_change_butterfly => 'ひろがるチェンジ・バタフライ!' },
        challenge    => [
            'スカイミラージュ! トーンコネクト! ひろがるチェンジ! バタフライ!',
            'きらめきHOP、さわやかSTEP、はればれJUMP',
            'アゲてひろがるワンダホー! キュアバタフライ!',
        ],
        color        => 211,
        age          => 18,
        image_url    => 'https://www.asahi.co.jp/precure/hirogarusky/img/common/chara_pc.png',
        image_crop   => { left => 760 },
    },
    CureMajesty => {
        series       => 'HirogaruSky',
        human_name   => 'エル',
        precure_name => 'キュアマジェスティ',
        calls        => { hirogaru_change_majesty => 'ひろがるチェンジ・マジェスティ!' },
        challenge    => [ 'ひろがるチェンジ・マジェスティ!', '降り立つ気高き神秘! キュアマジェスティ!' ],
        color        => 135,
        image_url    => 'https://www.toei-anim.co.jp/tv/hirogaru-sky_precure/assets/img/character/p_05_style2-1_pc.png',
        image_crop   => { left => 318, width => 392 },
    },

    # The legendary Pretty Cure of Skyland 300 years ago, on her own (#49)
    CureNoble => {
        series       => 'HirogaruSky',
        transform    => 'alone',
        human_name   => 'エルレイン',
        precure_name => 'キュアノーブル',
        challenge    => ['降り立つ気高き神秘! キュアノーブル!'],
    },
    # Wonderful: the image is of the top page of ABC TV (#30), of the four side by side; image_crop
    # cuts out each. こむぎ is a dog and ユキ a cat, so they have no age; いろは and まゆ have grades
    # only. No birthday: the month and the day only.
    CureWonderful => {
        series       => 'Wonderful',
        human_name   => '犬飼こむぎ',
        precure_name => 'キュアワンダフル',
        challenge    => [
            'プリキュア・マイ・エボリューション!',
            'スリー! ツー! ワン!',
            'みんな大好き素敵な世界! キュアワンダフル!',
            '一緒に遊ぼ♪',
        ],
        color        => 211,
        image_url    => 'https://www.asahi.co.jp/precure/wonderful/img/common/chara.png',
        image_crop   => { left => 225, width => 245 },
    },
    CureFriendy => {
        series       => 'Wonderful',
        human_name   => '犬飼いろは',
        precure_name => 'キュアフレンディ',
        challenge    => [
            'プリキュア・マイ・エボリューション!',
            'スリー! ツー! ワン!',
            'みんなの笑顔で彩る世界! キュアフレンディ!',
            'あなたの声をきかせて',
        ],
        color        => 141,
        image_url    => 'https://www.asahi.co.jp/precure/wonderful/img/common/chara.png',
        image_crop   => { left => 465, width => 175 },
    },
    CureNyammy => {
        series       => 'Wonderful',
        human_name   => '猫屋敷ユキ',
        precure_name => 'キュアニャミー',
        challenge    => [
            'プリキュア・マイ・エボリューション!',
            '気高くかわいくきらめく世界! キュアニャミー!',
            '仕方ない、構ってあげる',
        ],
        color        => 75,
        image_url    => 'https://www.asahi.co.jp/precure/wonderful/img/common/chara.png',
        image_crop   => { width => 240 },
    },
    CureLillian => {
        series       => 'Wonderful',
        human_name   => '猫屋敷まゆ',
        precure_name => 'キュアリリアン',
        challenge    => [
            'プリキュア・マイ・エボリューション!',
            '結んで紡いでつながる世界! キュアリリアン!',
            'こわくない、こわくない',
        ],
        color        => 121,
        image_url    => 'https://www.asahi.co.jp/precure/wonderful/img/common/chara.png',
        image_crop   => { left => 630 },
    },
    # YouAndIdol: the image is of the top page of ABC TV (#30), of the first three side by side;
    # image_crop cuts out each. Those of キュアズキューン and キュアキッス (the fairies プリルン and
    # メロロン) are of Toei Animation, with her lines on both sides; image_crop cuts them off. No age:
    # the official site gives the grades. No birthday: the month and the day only.
    CureIdol => {
        series       => 'YouAndIdol',
        human_name   => '咲良うた',
        precure_name => 'キュアアイドル',
        challenge    => [
            'プリキュア! ライトアップ!',
            'キラキラ、ドレスチェンジ! YEAH!',
            'キミと歌う、ハートのキラキラ! 笑顔ニッコリ、キュアアイドル!',
        ],
        color        => 211,
        image_url    => 'https://www.asahi.co.jp/precure/you-and-idol/img/common/chara.png',
        image_crop   => { left => 490, width => 520 },
    },
    CureWink => {
        series       => 'YouAndIdol',
        human_name   => '蒼風なな',
        precure_name => 'キュアウインク',
        challenge    => [
            'プリキュア! ライトアップ!',
            'キラキラ、ドレスチェンジ! YEAH!',
            'キミと瞬く、ハートの勇気! お目目パッチン、キュアウインク!',
        ],
        color        => 33,
        image_url    => 'https://www.asahi.co.jp/precure/you-and-idol/img/common/chara.png',
        image_crop   => { left => 1000 },
    },
    CureKyunKyun => {
        series       => 'YouAndIdol',
        human_name   => '紫雨こころ',
        precure_name => 'キュアキュンキュン',
        challenge    => [
            'プリキュア! ライトアップ!',
            'キラキラ、ドレスチェンジ! YEAH!',
            'キミと踊る、ハートのリズム! 心キュンキュン、キュアキュンキュン!',
        ],
        color        => 135,
        image_url    => 'https://www.asahi.co.jp/precure/you-and-idol/img/common/chara.png',
        image_crop   => { width => 500 },
    },
    CureZukyoon => {
        series       => 'YouAndIdol',
        human_name   => '田中ぷりん',
        precure_name => 'キュアズキューン',
        challenge    => [
            'プリキュア! ライトアップ!',
            'キラキラ、ショータイム! YEAH!',
            'ハートをプリっとロックオン! キミとズッキュン、キュアズキューン!',
        ],
        color        => 213,
        fairy_name   => 'プリルン',
        image_url    => 'https://www.toei-anim.co.jp/tv/you-and-idol_precure/assets/images/character/curezukyoon/p_style01-01.png',
        image_crop   => { left => 720, width => 630 },
    },
    CureKiss => {
        series       => 'YouAndIdol',
        human_name   => '田中めろん',
        precure_name => 'キュアキッス',
        challenge    => [
            'プリキュア! ライトアップ!',
            'キラキラ、ショータイム! YEAH!',
            'ハートをメロっとひとりじめ! キミと口づけ、キュアキッス!',
        ],
        color        => 99,
        fairy_name   => 'メロロン',
        image_url    => 'https://www.toei-anim.co.jp/tv/you-and-idol_precure/assets/images/character/curekiss/p_style01-01.png',
        image_crop   => { left => 715, width => 635 },
    },
    # StarDetective: on air. The images are of the top page of ABC TV (#30), of the four side by side;
    # image_crop cuts out each, and キュアアルカナ there is キュアアルカナ・シャドウ, so she has none (the
    # images of Toei Animation are of WebP, which t/50_data.t does not take).
    # The birthdays have the years: あんな lives in 2027, and went back to 1999.
    CureAnswer => {
        fairy        => 'ポチタン',
        series       => 'StarDetective',
        human_name   => '明智あんな',
        precure_name => 'キュアアンサー',
        challenge    => [
            'オープン! ジュエルキュアウォッチ!',
            'プリキュア! ウェイクアップタイム!',
            'どんな謎でもはなまる解決! 名探偵キュアアンサー',
        ],
        color        => 135,
        age          => 14,
        birthday     => '2013-01-24',
        image_url    => 'https://www.asahi.co.jp/precure/star-detective/img/common/chara.png',
        image_crop   => { left => 400, width => 400 },
    },
    CureMystic => {
        fairy        => 'ポチタン',
        series       => 'StarDetective',
        human_name   => '小林みくる',
        precure_name => 'キュアミスティック',
        challenge    => [
            'オープン! ジュエルキュアウォッチ!',
            'プリキュア! ウェイクアップタイム!',
            '重ねた推理で笑顔でジャンプ! 名探偵キュアミスティック',
        ],
        color        => 211,
        age          => 14,
        birthday     => '1985-04-22',
        image_url    => 'https://www.asahi.co.jp/precure/star-detective/img/common/chara.png',
        image_crop   => { left => 780, width => 380 },
    },
    CureEclair => {
        fairy        => 'シュシュタン',
        series       => 'StarDetective',
        human_name   => '帆羽くれあ',
        precure_name => 'キュアエクレール',
        challenge    => [
            'オープン! トップオブリリーフレグランス!',
            'プリキュア! ウェイクアップタイム!',
            '解き放て! 内なる真実の香り 名探偵キュアエクレール!',
        ],
        color        => 123,
        age          => 16,
        image_url    => 'https://www.asahi.co.jp/precure/star-detective/img/common/chara.png',
        image_crop   => { width => 410 },
    },
    CureArcana => {
        forms => [qw(CureArcanaShadow)],
        fairy        => 'マシュタン',
        series       => 'StarDetective',
        human_name   => '森亜るるか',
        precure_name => 'キュアアルカナ',
        challenge    => [
            'オープン! シャインアルカナロッド!',
            'プリキュア! ウェイクアップタイム!',
            '真実を照らす白き光 名探偵 キュアアルカナ!',
        ],
        color        => 255,
        age          => 16,
        birthday     => '1983-11-01',
    },

    # キュアアルカナ・シャドウ: るるか, transformed by the power of the shadow, before she became
    # CureArcana (#49). Another form of hers, not a stronger one (`kind`)
    CureArcanaShadow => {
        isa          => 'CureArcana',
        kind         => 'other',
        precure_name => 'キュアアルカナ・シャドウ',
        challenge    => ['神秘と秘密で包み込む キュアアルカナ・シャドウ!'],
    },

    # The girls only of the movies, after CureEcho (%MOVIES): of no series, each on her own.
    # CureMofurun is モフルン, the fairy of CureMiracle and CureMagical, who became a girl and then
    # Pretty Cure by the wish stone, in MahoGirlsMovie.
    CureMofurun => {
        transform    => 'alone',
        human_name   => 'モフルン',
        precure_name => 'キュアモフルン',
        challenge    => ['モフモフモフルン!キュアモフルン!'],
    },

    # Of AllStarF. What they say when they transform is not known (ja.wikipedia.org has none), so
    # they say nothing: an empty challenge, the only ones.
    CureSupreme => {
        transform    => 'alone',
        human_name   => 'プリム',
        precure_name => 'キュアシュプリーム',
        challenge    => [],
    },
    CurePuka => {
        transform    => 'alone',
        human_name   => 'プーカ',
        precure_name => 'キュアプーカ',
        challenge    => [],
    },
);

# The data of a series by its name, or undef.
sub series ($class, $name) { $SERIES{$name} }

# The names of the series, in the order they were on air.
sub series_names ($class) {
    sort { $SERIES{$a}{number} <=> $SERIES{$b}{number} } keys %SERIES;
}

# The data of a team by its name, or undef: AllStar, or a movie across the series (with `members`).
sub team ($class, $name) {
    my $movie = $MOVIES{$name};
    return $TEAMS{$name} // ($movie && $movie->{members} ? $movie : undef);
}

sub team_names ($class) { sort keys %TEAMS, grep { $class->team($_) } keys %MOVIES }

# The data of a movie by its name, or undef.
sub movie ($class, $name) { $MOVIES{$name} }

# The names of the movies, in the order they were released.
sub movie_names ($class) {
    sort { $MOVIES{$a}{released} cmp $MOVIES{$b}{released} } keys %MOVIES;
}

# The data of a girl by her name (Acme::PrettyCure::Girl::<name>), with what she has from the girl she
# is another form of (`isa`), or undef.
sub girl ($class, $name) {
    my $girl = $GIRLS{$name} or return;
    my %data = $girl->{isa} ? ($class->girl($girl->{isa})->%*, $girl->%*) : $girl->%*;
    return \%data;
}

sub girl_names ($class) { sort keys %GIRLS }

# The data of a finishing move by its name, or undef.
sub super_move ($class, $name) { $SUPER_MOVES{$name} }

# The names of a list of pairs, in order.
my sub names_of_pairs (@pairs) {
    my @names;
    for my ($name, $value) (@pairs) { push @names, $name }
    return @names;
}

# The names of the finishing moves, in order (`@SUPER_MOVES`).
sub super_move_names ($class) { names_of_pairs(@SUPER_MOVES) }

# The data of a style by its name, or undef.
sub style ($class, $name) { $STYLES{$name} }

# The names of the styles, in order (`@STYLES`).
sub style_names ($class) { names_of_pairs(@STYLES) }

# The calls to transform with (`calls` of the series and of the girls), as pairs of the name of the
# method and the words, sorted by the name: each name once.
sub transform_calls ($class) {
    my %calls = map { %$_ }
        grep {defined} (map { $_->{transform}{calls} } values %SERIES), (map { $_->{calls} } values %GIRLS);
    return map { $_ => $calls{$_} } sort keys %calls;
}

# The girls of a series, a team or a movie, in order. A name of a series in the members of a team
# stands for all the girls of that series. A movie of a series without `members` has the girls of
# the series, then its `guests`.
sub members ($class, $name) {
    my $data  = $SERIES{$name} // $TEAMS{$name} // $MOVIES{$name} // return;
    my @names =
        $data->{members}
        ? $data->{members}->@*
        : ($data->{series}, ($data->{guests} // [])->@*);
    return map { $SERIES{$_} ? $SERIES{$_}{members}->@* : $_ } @names;
}

1;

__END__

=encoding utf8

=head1 NAME

Acme::PrettyCure::Data - プリキュアの作品、チーム、キャラクターのデータ

=head1 DESCRIPTION

作品（C<%SERIES>）、作品をまたぐチーム（C<%TEAMS>。C<AllStar>）、映画（C<%MOVIES>。作品の映画と、オールスターズなどの作品をまたぐ映画）、キャラクター（C<%GIRLS>）を、依存の無い Perl のデータとして持つ。項目の意味は、このファイルのコメントにある。

新しい作品を足すときは、ここに作品とキャラクターを足し、C<perl -Ilib author/generate-girls.pl> でキャラクターごとのクラスのファイルを作り、テストを足す。C<t/50_data.t> が整合性（必須の項目、参照先があるか、放送期間が重ならないか、名前の重複など）を確かめる。手順は C<AGENTS.md>。

=head1 FUNCTIONS

C<series($name)>、C<series_names>（放送の順）、C<team($name)>、C<team_names>（C<AllStar> と、作品をまたぐ映画）、C<movie($name)>、C<movie_names>（公開の順）、C<girl($name)>（別の姿は元の子のデータと合わせて）、C<girl_names>、C<super_move($name)>、C<super_move_names>（作品の順、作品の中では出た順）、C<style($name)>、C<style_names>（作品の順、作品の中では出た順）、C<members($name)>（作品、チーム、映画のキャラクターの名前）。

=cut
