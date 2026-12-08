use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my (undef, $himari) = Acme::PrettyCure->girls('ALaMode');
is $himari->explain, 'スイーツは科学です! 説明します!', 'ひまり explains';

done_testing;
