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
#             Acme::PrettyCure->now is the series on air on a day
#   episodes  the number of episodes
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
#   image_url  her image on the official site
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
