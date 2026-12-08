use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my (@girls) = Acme::PrettyCure->girls('Tropical');
my $laura = pop @girls;
is $laura->full_name, 'ローラ・アポロドーロス・ヒュギーヌス・ラメール', 'the full name of ローラ';
ok !$_->can('full_name'), $_->human_name . ' has no longer name' for @girls;

done_testing;
