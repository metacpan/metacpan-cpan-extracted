use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;
use Time::Piece ();

# The series (Acme::PrettyCure::Work), and `now` by the days they were on air (#8).

use Acme::PrettyCure;

my $hc = Acme::PrettyCure->work('HeartCatch');
isa_ok($hc, ['Acme::PrettyCure::Work'], 'work');
is($hc->title,            'ハートキャッチプリキュア!', 'title');
is($hc->number,           7,               'number');
is($hc->episodes,         49,              'episodes');
is($hc->first_aired->ymd, '2010-02-07',    'first aired');
is($hc->last_aired->ymd,  '2011-01-30',    'last aired');
is(
    [ map { ref } $hc->girls ],
    [ map { "Acme::PrettyCure::Girl::$_" } qw(CureBlossom CureMarine CureSunshine CureMoonlight) ],
    'girls'
);

# The article in ja.wikipedia.org (#50).
is($hc->wikipedia_title, 'ハートキャッチプリキュア!', 'wikipedia_title');
is(
    $hc->wikipedia_url,
    'https://ja.wikipedia.org/wiki/'
        . '%E3%83%8F%E3%83%BC%E3%83%88%E3%82%AD%E3%83%A3%E3%83%83%E3%83%81'
        . '%E3%83%97%E3%83%AA%E3%82%AD%E3%83%A5%E3%82%A2!',
    'wikipedia_url: percent-encoded in UTF-8, with "!" as it is'
);
is(
    Acme::PrettyCure->work('SplashStar')->wikipedia_url,
    'https://ja.wikipedia.org/wiki/'
        . '%E3%81%B5%E3%81%9F%E3%82%8A%E3%81%AF%E3%83%97%E3%83%AA%E3%82%AD%E3%83%A5%E3%82%A2_Splash_Star',
    'a space is "_"; the title of the article has no "☆"'
);
is(Acme::PrettyCure->work('Tropical')->wikipedia_title,
    "トロピカル\x{301C}ジュ!プリキュア", 'the wave dash of the article, not the fullwidth tilde of the title');
like(Acme::PrettyCure->work('Tropical')->wikipedia_url, qr/%E3%80%9C/, 'in the URL too');
is(
    Acme::PrettyCure->work('MaxHeart')->wikipedia_url,
    Acme::PrettyCure->work('First')->wikipedia_url,
    'MaxHeart is in the article of First'
);
is(
    Acme::PrettyCure->work('FiveGoGo')->wikipedia_url,
    Acme::PrettyCure->work('Five')->wikipedia_url,
    'FiveGoGo is in the article of Five'
);

for my $work (Acme::PrettyCure->works) {
    like(
        $work->wikipedia_url,
        qr{\Ahttps://ja\.wikipedia\.org/wiki/[A-Za-z0-9\-._~!*'()%]+\z},
        $work->name . ': wikipedia_url is a URL of ja.wikipedia.org'
    );
}

ok($hc->is_on_air('2010-02-07'),                                    'on air on the first day');
ok($hc->is_on_air(Time::Piece->strptime('2011-01-30', '%Y-%m-%d')), 'and on the last day');
ok(!$hc->is_on_air('2011-02-06'), 'not on the first day of the next series');

like(
    dies { Acme::PrettyCure->work('NoSuchSeries') },
    qr/\Acan't find NoSuchSeries at pretty cure/,
    'unknown series'
);

is(
    [ map { $_->name } Acme::PrettyCure->works ],
    [
        qw(
            First MaxHeart SplashStar Five FiveGoGo Fresh HeartCatch Suite Smile DokiDoki
            HappinessCharge GoPrincess MahoGirls ALaMode Hugtto StarTwinkle Healingood Tropical
            Delicious HirogaruSky Wonderful YouAndIdol StarDetective
        )
    ],
    'works in the order they were on air'
);

sub now_on ($day) {
    [ map { ref =~ s/.*:://r } Acme::PrettyCure->now(on => $day) ]
}

is(now_on('2004-02-01'), [qw(CureBlack CureWhite)], 'the first day of Pretty Cure');
is(
    now_on('2010-03-01'),
    [qw(CureBlossom CureMarine CureSunshine CureMoonlight)],
    'a day of HeartCatch'
);
is(
    now_on('2011-02-01'),
    [qw(CureBlossom CureMarine CureSunshine CureMoonlight)],
    'between two series, the one before'
);
is(
    now_on(Time::Piece->strptime('2012-06-01', '%Y-%m-%d')),
    [qw(CureHappy CureSunny CurePeace CureMarch CureBeauty)],
    'a Time::Piece'
);
is(
    now_on('2014-01-27'),
    [qw(CureHeart CureDiamond CureRosetta CureSword CureAce)],
    'the day after the last episode of DokiDoki, still DokiDoki'
);
is(
    now_on('2014-02-02'),
    [qw(CureLovely CurePrincess CureHoney CureFortune)],
    'the first day of HappinessCharge'
);
is(now_on('2003-12-31'), [], 'before Pretty Cure, none');
is(
    [ map { ref } Acme::PrettyCure->now ],
    [ map { ref } (Acme::PrettyCure->works)[-1]->girls ],
    'today: after the last series in the data, the last one'
);

like(
    dies { Acme::PrettyCure->now(at => '2010-03-01') },
    qr/Unrecognized named parameter 'at'/,
    'now takes only `on`'
);

done_testing;
