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
