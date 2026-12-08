use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my ($mirai) = Acme::PrettyCure->girls('MahoGirls');
is $mirai->cure_up_rapapa,                'キュアップ・ラパパ! 今日もいい日になあれ!',  'the spell of the ending';
is $mirai->cure_up_rapapa('テストが通りますように'), 'キュアップ・ラパパ! テストが通りますように!', 'with a wish';

done_testing;
