use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my ($sora, @others) = Acme::PrettyCure->girls('HirogaruSky');
is $sora->hero_time, 'ヒーローの出番です!', 'ソラ is a hero';
ok !$_->can('hero_time'), $_->human_name . ' does not say it' for @others;

done_testing;
