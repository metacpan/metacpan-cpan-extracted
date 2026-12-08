use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my ($yui, @others) = Acme::PrettyCure->girls('Delicious');
is $yui->kcal_punch,       '500キロカロリーパンチ!',  'ゆい punches with 500 kcal';
is $yui->kcal_punch(2000), '2000キロカロリーパンチ!', 'or more';
ok !$_->can('kcal_punch'), $_->human_name . ' does not' for @others;

done_testing;
