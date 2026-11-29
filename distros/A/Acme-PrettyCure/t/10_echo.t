use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure::Girl::CureEcho;

my $ayumi = Acme::PrettyCure::Girl::CureEcho->new;

is_output sub { $ayumi->transform; }, <<EOS, '変身時の台詞';
想いよ届け! キュアエコー!
EOS

done_testing;

