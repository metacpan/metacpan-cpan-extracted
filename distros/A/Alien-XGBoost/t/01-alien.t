use strict;
use warnings;
use Test::More;
use Test::Alien;
use Alien::XGBoost;

alien_ok 'Alien::XGBoost';
ok defined(Alien::XGBoost->cflags), 'cflags is defined';
ok defined(Alien::XGBoost->libs),   'libs is defined';

my $inline = Alien::XGBoost->Inline('C');
is ref($inline), 'HASH', 'Inline returns hashref';
like $inline->{AUTO_INCLUDE}, qr{xgboost\/c_api\.h}, 'Inline AUTO_INCLUDE includes header';

done_testing;
