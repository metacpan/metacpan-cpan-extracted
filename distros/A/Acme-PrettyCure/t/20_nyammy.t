use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my ($komugi, $iroha, $yuki, $mayu) = Acme::PrettyCure->girls('Wonderful');
is $yuki->cat_team, 'ニャンダフルプリキュア!', 'ユキ is not a dog';
ok !$_->can('cat_team'), $_->human_name . ' does not name it' for $komugi, $iroha, $mayu;

done_testing;
