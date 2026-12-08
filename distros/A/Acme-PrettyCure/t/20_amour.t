use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my (@girls) = Acme::PrettyCure->girls('Hugtto');
my $ruru = pop @girls;
is $ruru->model_number, 'RUR-9500', 'ルールー is an android';
ok !$_->can('model_number'), $_->human_name . ' is not' for @girls;

done_testing;
