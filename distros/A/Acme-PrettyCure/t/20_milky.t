use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my ($hikaru, $lala, @others) = Acme::PrettyCure->girls('StarTwinkle');
is $lala->id_number, 90862773, 'ララ has an ID number on Samaan';
ok !$_->can('id_number'), $_->human_name . ' has none' for $hikaru, @others;

done_testing;
