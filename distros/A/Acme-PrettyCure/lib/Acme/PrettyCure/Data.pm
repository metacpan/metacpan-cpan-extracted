package Acme::PrettyCure::Data;
use v5.44;
use utf8;

# All the data of Acme::PrettyCure: the TV series, the teams of the movies, and the girls. Acme::PrettyCure,
# Acme::PrettyCure::Girl and Acme::PrettyCure::Team read it; this file has no code of its own besides
# the functions at the end, so that adding a series is adding to the data here (and a test).
#
# The strings of the transform calls and the finales take two placeholders:
#
#   {!}      as many "!" as the girls who transform together (one girl: "!", five girls: "!!!!!")
#   {count}  the word for that number, from `count` of the series ("ふたり", "三人", "みんな")

# The TV series, in the order they were on air (Acme::PrettyCure::Work).
#
#   number    the place of the series in the whole of Pretty Cure
#   on_air    the days of the first and the last episodes (YYYY-MM-DD), on TV Asahi (from the table
#             of the series in ja.wikipedia.org/wiki/プリキュアシリーズ, as of 2026-11-28);
#             Acme::PrettyCure->now is the series on air on a day. The last series may be on air
#             still: then only the first day is given
#   episodes  the number of episodes (none for the series on air)
#   fairies   the fairies of the whole team, besides the partner of each girl (`fairy` of the girl)
#   transform how its girls transform together (Acme::PrettyCure::Team):
#
#               futari  the leader says the call of the pair, and the buddy transforms with her
#               each    the leader transforms, then each buddy on her own; with `finale_with`
#                       buddies, the finale
#               chain   the leader transforms, and each buddy transforms after her; the leader
#                       says the finale
my %SERIES = (
    First => {
        number    => 1,
        title     => 'ふたりはプリキュア',
        on_air    => [ '2004-02-01', '2005-01-30' ],
        episodes  => 49,
        members   => [qw(CureBlack CureWhite)],
        transform => { style => 'futari' },
    },
    MaxHeart => {
        number    => 2,
        title     => 'ふたりはプリキュア Max Heart',
        on_air    => [ '2005-02-06', '2006-01-29' ],
        episodes  => 47,
        members   => [qw(CureBlackMH CureWhiteMH ShinyLuminous)],
        transform => { style => 'futari' },
    },
    SplashStar => {
        number    => 3,
        title     => 'ふたりはプリキュア Splash☆Star',
        on_air    => [ '2006-02-05', '2007-01-28' ],
        episodes  => 49,
        members   => [qw(CureBloom CureEgret)],
        transform => { style => 'futari' },
    },
    Five => {
        number    => 4,
        title     => 'Yes!プリキュア5',
        on_air    => [ '2007-02-04', '2008-01-27' ],
        episodes  => 49,
        fairies   => [qw(ココ ナッツ)],
        members   => [qw(CureDream CureRouge CureLemonade CureMint CureAqua)],
        transform => {
            style       => 'each',
            finale_with => 4,
            finale      => [ '希望の力と、未来の光', '華麗に羽ばたく五つの心!', 'Yes! プリキュア5!' ],
        },
    },
    FiveGoGo => {
        number    => 5,
        title     => 'Yes!プリキュア5GoGo!',
        on_air    => [ '2008-02-03', '2009-01-25' ],
        episodes  => 48,
        fairies   => [qw(ココ ナッツ シロップ ミルク)],
        members   => [qw(CureDream CureRouge CureLemonade CureMint CureAqua MilkyRose)],
        transform => {
            style       => 'each',
            finale_with => 4,
            finale      => [ '希望の力と、未来の光', '華麗に羽ばたく五つの心!', 'Yes! プリキュア5!' ],
        },
    },
    Fresh => {
        number    => 6,
        title     => 'フレッシュプリキュア!',
        on_air    => [ '2009-02-01', '2010-01-31' ],
        episodes  => 50,
        fairies   => [qw(タルト シフォン)],
        members   => [qw(CurePeach CureBerry CurePine CurePassion)],
        transform => {
            style  => 'chain',
            call   => 'チェインジ・プリキュア! ビートアップ{!}',
            finale => ['フレッシュプリキュア{!}'],
        },
    },
    HeartCatch => {
        number    => 7,
        title     => 'ハートキャッチプリキュア!',
        on_air    => [ '2010-02-07', '2011-01-30' ],
        episodes  => 49,
        members   => [qw(CureBlossom CureMarine CureSunshine CureMoonlight)],
        transform => {
            style  => 'chain',
            call   => 'プリキュア・オープンマイハート{!}',
            finale => ['ハートキャッチプリキュア{!}'],
        },
    },
    Suite => {
        number    => 8,
        title     => 'スイートプリキュア♪',
        on_air    => [ '2011-02-06', '2012-01-29' ],
        episodes  => 48,
        fairies   => [qw(ハミィ)],
        members   => [qw(CureMelody CureRhythm CureBeat CureMuse)],
        transform => {
            style  => 'chain',
            count  => [ '', 'ふたり', '三人', 'みんな' ],
            finale => [ '届け、{count}の組曲!', 'スイートプリキュア{!}' ],
        },
    },
    Smile => {
        number    => 9,
        title     => 'スマイルプリキュア!',
        on_air    => [ '2012-02-05', '2013-01-27' ],
        episodes  => 48,
        fairies   => [qw(キャンディ)],
        members   => [qw(CureHappy CureSunny CurePeace CureMarch CureBeauty)],
        transform => {
            style       => 'each',
            finale_with => 4,
            finale      => [ '五つの心が導く未来!', '輝け! スマイルプリキュア!' ],
        },
    },
    DokiDoki => {
        number    => 10,
        title     => 'ドキドキ!プリキュア',
        on_air    => [ '2013-02-03', '2014-01-26' ],
        episodes  => 49,
        members   => [qw(CureHeart CureDiamond CureRosetta CureSword CureAce)],
        transform => {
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
        on_air    => [ '2015-02-01', '2016-01-31' ],
        episodes  => 50,
        fairies   => [qw(パフ アロマ)],
        members   => [qw(CureFlora CureMermaid CureTwinkle CureScarlet)],
        transform => {
            style  => 'chain',
            call   => 'プリキュア! プリンセスエンゲージ!',
            finale => [ '強く! 優しく! 美しく!', 'Go! プリンセスプリキュア!' ],
        },
    },
    MahoGirls => {
        number    => 13,
        title     => '魔法つかいプリキュア!',
        on_air    => [ '2016-02-07', '2017-01-29' ],
        episodes  => 50,
        members   => [qw(CureMiracle CureMagical CureFelice)],
        transform => { style => 'futari' },
    },
    ALaMode => {
        number    => 14,
        title     => 'キラキラ☆プリキュアアラモード',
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
        on_air    => [ '2018-02-04', '2019-01-27' ],
        episodes  => 49,
        fairies   => [qw(ハリー はぐたん)],
        members   => [qw(CureYell CureAnge CureEtoile CureMacherie CureAmour)],
        transform => {
            style  => 'chain',
            call   => 'ミライクリスタル! ハート、キラっと!',
            finale => ['HUGっと!プリキュア!'],
        },
    },
    StarTwinkle => {
        number    => 16,
        title     => 'スター☆トゥインクルプリキュア',
        on_air    => [ '2019-02-03', '2020-01-26' ],
        episodes  => 49,
        fairies   => [qw(フワ プルンス)],
        members   => [qw(CureStar CureMilky CureSoleil CureSelene CureCosmo)],
        transform => {
            style  => 'chain',
            call   => 'スターカラーペンダント! カラーチャージ!',
            finale => ['スター☆トゥインクルプリキュア!'],
        },
    },
    Healingood => {
        number    => 17,
        title     => 'ヒーリングっど♥プリキュア',
        on_air    => [ '2020-02-02', '2021-02-21' ],
        episodes  => 45,
        members   => [qw(CureGrace CureFontaine CureSparkle CureEarth)],
        transform => {
            style  => 'chain',
            finale => ['地球をお手当て! ヒーリングっど♥プリキュア!'],
        },
    },
    Tropical => {
        number    => 18,
        title     => 'トロピカル～ジュ!プリキュア',
        on_air    => [ '2021-02-28', '2022-01-30' ],
        episodes  => 46,
        fairies   => [qw(くるるん)],
        members   => [qw(CureSummer CureCoral CurePapaya CureFlamingo CureLaMer)],
        transform => {
            style  => 'chain',
            finale => ['トロピカル～ジュ!プリキュア!'],
        },
    },
    Delicious => {
        number    => 19,
        title     => 'デリシャスパーティ♡プリキュア',
        on_air    => [ '2022-02-06', '2023-01-29' ],
        episodes  => 45,
        members   => [qw(CurePrecious CureSpicy CureYumYum CureFinale)],
        transform => {
            style  => 'chain',
            finale => ['デリシャスパーティ♡プリキュア!'],
        },
    },
    HirogaruSky => {
        number    => 20,
        title     => 'ひろがるスカイ!プリキュア',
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
        on_air    => [ '2024-02-04', '2025-01-26' ],
        episodes  => 50,
        fairies   => [qw(ニコ メエメエ)],
        members   => [qw(CureWonderful CureFriendy CureNyammy CureLillian)],
        transform => {
            style  => 'chain',
            finale => ['わんだふるぷりきゅあ!'],
        },
    },
    YouAndIdol => {
        number    => 22,
        title     => 'キミとアイドルプリキュア♪',
        on_air    => [ '2025-02-02', '2026-01-25' ],
        episodes  => 49,
        fairies   => [qw(プリルン メロロン タナカーン)],
        members   => [qw(CureIdol CureWink CureKyunKyun CureZukyoon CureKiss)],
        transform => {
            style  => 'chain',
            finale => ['ウィアー! キミとアイドルプリキュア!'],
        },
    },
    StarDetective => {
        number    => 23,
        title     => '名探偵プリキュア!',
        on_air    => ['2026-02-01'],
        members   => [qw(CureAnswer CureMystic CureEclair CureArcana)],
        transform => {
            style  => 'chain',
            finale => ['名探偵プリキュア!'],
        },
    },
);

# The teams of the movies, across the series. A name of a series stands for all its members.
my %TEAMS = (
    AllStar => {
        members => [qw(MaxHeart SplashStar FiveGoGo Fresh HeartCatch Suite Smile DokiDoki)],

        # How Acme::PrettyCure->allstar transforms them: each group is a leader and her buddies.
        allstar => [
            'First',       ['ShinyLuminous'], 'SplashStar', 'Five',
            ['MilkyRose'], 'Fresh',           'HeartCatch', 'Suite',
            'Smile',       'DokiDoki',
        ],
    },
    AllStarDX1 => { members => [qw(MaxHeart SplashStar FiveGoGo CurePeach CureBerry CurePine)] },
    AllStarDX2 => { members => [qw(MaxHeart SplashStar FiveGoGo Fresh CureBlossom CureMarine)] },
    AllStarDX3 =>
        { members => [qw(MaxHeart SplashStar FiveGoGo Fresh HeartCatch CureMelody CureRhythm)] },
    AllStarNewStage =>
        { members => [qw(MaxHeart SplashStar FiveGoGo Fresh HeartCatch Suite Smile CureEcho)] },
    AllStarNewStage2 => {
        members => [
            qw(MaxHeart SplashStar FiveGoGo Fresh HeartCatch Suite Smile),
            qw(CureHeart CureDiamond CureRosetta CureSword),
        ],
    },
);

# The girls, by the last part of their package name (Acme::PrettyCure::Girl::<name>). A girl with
# `isa` is another form of that girl: she has all her data, but what she gives here.
#
#   series     the series she transforms with (how: `transform` of the series)
#   transform  'alone' for a girl who transforms on her own even in her series
#   needs      the buddy she cannot transform without (that girl or another form of her), and what
#              she says without her
#   call       what she says before her team transforms, in place of the call of the series
#   fairy      her partner fairy, who she transforms with
#   forms      the girls of her other forms (CureBright of CureBloom): `form` and `powerup`
#   challenge  what she says when she transforms (a line each)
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
        precure_name => 'キュアブライト',
        challenge    => [
            "\e[38;5;227m天空に満ちる月、キュアブライト!\e[0m", "\e[38;5;195m大地に薫る風、キュアウィンディ!\e[0m",
            "\e[38;5;201mふたりはプリキュア!\e[0m",       "\e[38;5;195m聖なる泉を汚す者よ!\e[0m",
            "\e[38;5;227mアコギな真似はおやめなさい!\e[0m",
        ],
    },
    CureWindy => {
        isa          => 'CureEgret',
        precure_name => 'キュアウィンディ',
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
        challenge    => ['青いバラは秘密の印、ミルキィローズ!'],
        color        => 93,
        age          => 14,
        fairy_name   => 'ミルク',
    },
    CurePeach => {
        series       => 'Fresh',
        human_name   => '桃園ラブ',
        precure_name => 'キュアピーチ',
        challenge    => [ 'ピンクのハートは愛ある印', 'もぎたてフレッシュ、キュアピーチ!', ],
        color        => 198,
        age          => 14,
        image_url    =>
            'https://www.toei-anim.co.jp/tv/fresh_precure/character/img/main/curepeach_l.jpg',
    },
    CureBerry => {
        series       => 'Fresh',
        human_name   => '蒼乃美希',
        precure_name => 'キュアベリー',
        challenge    => [ 'ブルーのハートは希望の印', 'つみたてフレッシュ、キュアベリー!', ],
        color        => 63,
        age          => 14,
        image_url    =>
            'https://www.toei-anim.co.jp/tv/fresh_precure/character/img/main/cureberry_l.jpg',
    },
    CurePine => {
        series       => 'Fresh',
        human_name   => '山吹祈里',
        precure_name => 'キュアパイン',
        challenge    => [ 'イエローハートは祈りの印', 'とれたてフレッシュ、キュアパイン!', ],
        color        => 214,
        age          => 14,
        image_url    =>
            'https://www.toei-anim.co.jp/tv/fresh_precure/character/img/main/curepain_l.jpg',
    },
    CurePassion => {
        series       => 'Fresh',
        human_name   => '東せつな',
        precure_name => 'キュアパッション',
        challenge    => [ '真っ赤なハートは幸せの証', 'うれたてフレッシュ、キュアパッション!', ],
        color        => 196,
        age          => 14,
        image_url    =>
            'https://www.toei-anim.co.jp/tv/fresh_precure/character/img/main/curepassion_l.jpg',
    },
    CureBlossom => {
        fairy => 'シプレ',
        series       => 'HeartCatch',
        human_name   => '花咲つぼみ',
        precure_name => 'キュアブロッサム',
        challenge    => ['大地に咲く一輪の花、キュアブロッサム!'],
        color        => 207,
        age          => 14,
        image_url    => 'https://www.toei-anim.co.jp/tv/hc_precure/images/chara/chara01.jpg',
    },
    CureMarine => {
        fairy => 'コフレ',
        series       => 'HeartCatch',
        human_name   => '来海えりか',
        precure_name => 'キュアマリン',
        challenge    => ['海風に揺れる一輪の花、キュアマリン!'],
        color        => 33,
        age          => 14,
        image_url    => 'https://www.toei-anim.co.jp/tv/hc_precure/images/chara/chara02.jpg',
    },
    CureSunshine => {
        fairy => 'ポプリ',
        series       => 'HeartCatch',
        human_name   => '明堂院いつき',
        precure_name => 'キュアサンシャイン',
        challenge    => ['陽の光浴びる一輪の花、キュアサンシャイン!'],
        color        => 227,
        age          => 14,
        image_url    => 'https://www.toei-anim.co.jp/tv/hc_precure/images/chara/chara14.jpg',
    },
    CureMoonlight => {
        fairy => 'コロン',
        series       => 'HeartCatch',
        human_name   => '月影ゆり',
        precure_name => 'キュアムーンライト',
        challenge    => ['月光に冴える一輪の花、キュアムーンライト!'],
        color        => 141,
        age          => 17,
        image_url    => 'https://www.toei-anim.co.jp/tv/hc_precure/images/chara/chara05.jpg',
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
        series       => 'Smile',
        human_name   => '星空みゆき',
        precure_name => 'キュアハッピー',
        challenge    => ['キラキラ輝く未来の光! キュアハッピー!'],
        color        => 200,
        age          => 14,
        image_url    => 'https://www.toei-anim.co.jp/tv/smile_precure/images/character/c1_1.jpg',
    },
    CureSunny => {
        series       => 'Smile',
        human_name   => '日野あかね',
        precure_name => 'キュアサニー',
        challenge    => ['太陽サンサン熱血パワー! キュアサニー!'],
        color        => 202,
        age          => 14,
        image_url    => 'https://www.toei-anim.co.jp/tv/smile_precure/images/character/c2_1.jpg',
    },
    CurePeace => {
        series       => 'Smile',
        human_name   => '黄瀬やよい',
        precure_name => 'キュアピース',
        challenge    => ['ピカピカぴかりんじゃんけんぽん♪ キュアピース!'],
        color        => 226,
        age          => 14,
        image_url    => 'https://www.toei-anim.co.jp/tv/smile_precure/images/character/c3_1.jpg',
    },
    CureMarch => {
        series       => 'Smile',
        human_name   => '緑川なお',
        precure_name => 'キュアマーチ',
        challenge    => ['勇気リンリン直球勝負! キュアマーチ!'],
        color        => 34,
        age          => 14,
        image_url    => 'https://www.toei-anim.co.jp/tv/smile_precure/images/character/c4_1.jpg',
    },
    CureBeauty => {
        series       => 'Smile',
        human_name   => '青木れいか',
        precure_name => 'キュアビューティ',
        challenge    => ['しんしんと降りつもる清き心! キュアビューティ!'],
        color        => 27,
        age          => 14,
        image_url    => 'https://www.toei-anim.co.jp/tv/smile_precure/images/character/c5_1.jpg',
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
    # Healingood: the images are of ABC TV (#30). Each transforms with her partner, who says the end of
    # her name. No age: the official site says 中学2年生 of the three, and of アスミ that she looks 20
    # years old, born just now. No birthday: the official site gives the month and the day.
    CureGrace => {
        fairy        => 'ラビリン',
        series       => 'Healingood',
        human_name   => '花寺のどか',
        precure_name => 'キュアグレース',
        challenge    => [ 'プリキュア・オペレーション!', '重なる二つの花! キュアグレース! ラビ!' ],
        color        => 218,
        image_url    => 'https://www.asahi.co.jp/precure/healingood/character/img/curegrace/pict_precure.png',
    },
    CureFontaine => {
        fairy        => 'ペギタン',
        series       => 'Healingood',
        human_name   => '沢泉ちゆ',
        precure_name => 'キュアフォンテーヌ',
        challenge    => [ 'プリキュア・オペレーション!', '交わる二つの流れ! キュアフォンテーヌ! ペエ!' ],
        color        => 45,
        image_url    => 'https://www.asahi.co.jp/precure/healingood/character/img/curefontaine/pict_precure.png',
    },
    CureSparkle => {
        fairy        => 'ニャトラン',
        series       => 'Healingood',
        human_name   => '平光ひなた',
        precure_name => 'キュアスパークル',
        challenge    => [ 'プリキュア・オペレーション!', '溶け合う二つの光! キュアスパークル! ニャ!' ],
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
    # Delicious: the images are of the top page of ABC TV (#30), of キュアプレシャス on the left and of
    # キュアスパイシー above キュアヤムヤム on the right; image_crop cuts out each. That of キュアフィナーレ
    # is of Toei Animation, of her alone. No age: the official site gives the grades. No birthday: the
    # month and the day only.
    CurePrecious => {
        fairy        => 'コメコメ',
        series       => 'Delicious',
        human_name   => '和実ゆい',
        precure_name => 'キュアプレシャス',
        challenge    => [
            'プリキュア! デリシャスタンバイ! パーティ・ゴー!',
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
        challenge    => [ 'ひろがるチェンジ・マジェスティ!', '降り立つ気高き神秘! キュアマジェスティ!' ],
        color        => 135,
        image_url    => 'https://www.toei-anim.co.jp/tv/hirogaru-sky_precure/assets/img/character/p_05_style2-1_pc.png',
        image_crop   => { left => 318, width => 392 },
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
);

# The data of a series by its name, or undef.
sub series ($class, $name) { $SERIES{$name} }

# The names of the series, in the order they were on air.
sub series_names ($class) {
    sort { $SERIES{$a}{number} <=> $SERIES{$b}{number} } keys %SERIES;
}

# The data of a team of a movie by its name, or undef.
sub team ($class, $name) { $TEAMS{$name} }

sub team_names ($class) { sort keys %TEAMS }

# The data of a girl by her name (Acme::PrettyCure::Girl::<name>), with what she has from the girl she
# is another form of (`isa`), or undef.
sub girl ($class, $name) {
    my $girl = $GIRLS{$name} or return;
    my %data = $girl->{isa} ? ($class->girl($girl->{isa})->%*, $girl->%*) : $girl->%*;
    return \%data;
}

sub girl_names ($class) { sort keys %GIRLS }

# The girls of a series or a team, in order. A name of a series in the members of a team stands for
# all the girls of that series.
sub members ($class, $name) {
    my $data = $SERIES{$name} // $TEAMS{$name} // return;
    return map { $SERIES{$_} ? $SERIES{$_}{members}->@* : $_ } $data->{members}->@*;
}

1;

__END__

=encoding utf8

=head1 NAME

Acme::PrettyCure::Data - プリキュアの作品、チーム、キャラクターのデータ

=head1 DESCRIPTION

作品（C<%SERIES>）、オールスターズ映画のチーム（C<%TEAMS>）、キャラクター（C<%GIRLS>）を、依存の無い Perl のデータとして持つ。項目の意味は、このファイルのコメントにある。

新しい作品を足すときは、ここに作品とキャラクターを足し、C<perl -Ilib author/generate-girls.pl> でキャラクターごとのクラスのファイルを作り、テストを足す。C<t/50_data.t> が整合性（必須の項目、参照先があるか、放送期間が重ならないか、名前の重複など）を確かめる。手順は C<AGENTS.md>。

=head1 FUNCTIONS

C<series($name)>、C<series_names>（放送の順）、C<team($name)>、C<team_names>、C<girl($name)>（別の姿は元の子のデータと合わせて）、C<girl_names>、C<members($name)>（作品またはチームのキャラクターの名前）。

=cut
