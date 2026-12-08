use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my @all_series = sort Acme::PrettyCure->all_series;
is(
    \@all_series,
    [
        qw/
            ALaMode AllStar AllStarDX1 AllStarDX2 AllStarDX3 AllStarNewStage AllStarNewStage2
            Delicious DokiDoki First Five FiveGoGo Fresh GoPrincess HappinessCharge Healingood
            HeartCatch HirogaruSky Hugtto MahoGirls MaxHeart Smile SplashStar StarDetective
            StarTwinkle Suite Tropical Wonderful YouAndIdol
            /
    ]
);

done_testing;
