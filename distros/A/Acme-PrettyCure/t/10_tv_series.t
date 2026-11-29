use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my @all_series = sort Acme::PrettyCure->tv_series;
is(
    \@all_series,
    [
        qw/
            DokiDoki First Five FiveGoGo Fresh
            HeartCatch MaxHeart Smile
            SplashStar Suite
            /
    ]
);

done_testing;
