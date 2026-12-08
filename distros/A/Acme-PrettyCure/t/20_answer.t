use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my ($anna, @others) = Acme::PrettyCure->girls('StarDetective');
is $anna->answer, '私の答え、見せてあげる!', 'あんな gives her answer';
ok !$_->can('answer'), $_->human_name . ' has her own words' for @others;

done_testing;
