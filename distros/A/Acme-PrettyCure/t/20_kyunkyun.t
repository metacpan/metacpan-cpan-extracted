use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my ($uta, $nana, $kokoro, @fairies) = Acme::PrettyCure->girls('YouAndIdol');
is $kokoro->kyun, '心キュンキュンしてます!', 'こころ is moved';
ok !$_->can('kyun'), $_->human_name . ' does not say it' for $uta, $nana, @fairies;

done_testing;
