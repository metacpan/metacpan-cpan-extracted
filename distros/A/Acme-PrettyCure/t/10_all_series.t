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
            ALaMode AllStar AllStarDX1 AllStarDX2 AllStarDX3 AllStarF AllStarMemories
            AllStarMiracleMagic AllStarNewStage AllStarNewStage2 AllStarNewStage3
            AllStarSpringCarnival Delicious DokiDoki DreamStars First Five FiveGoGo Fresh
            GoPrincess HappinessCharge Healingood HeartCatch HirogaruSky Hugtto MahoGirls MaxHeart
            MiracleLeap MiracleUniverse Smile SplashStar StarDetective StarTwinkle Suite SuperStars
            Tropical Wonderful YouAndIdol
            /
    ]
);

done_testing;
