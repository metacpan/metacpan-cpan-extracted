use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my ($nodoka, $chiyu, $hinata, $asumi) = Acme::PrettyCure->girls('Healingood');

isa_ok $nodoka, 'Acme::PrettyCure::Girl::CureGrace';
isa_ok $chiyu,  'Acme::PrettyCure::Girl::CureFontaine';
isa_ok $hinata, 'Acme::PrettyCure::Girl::CureSparkle';
isa_ok $asumi,  'Acme::PrettyCure::Girl::CureEarth';

is_output sub { $nodoka->transform($chiyu, $hinata, $asumi); }, <<EOS, '変身時の台詞';
プリキュア・オペレーション!
重なる二つの花! キュアグレース! ラビ!
プリキュア・オペレーション!
交わる二つの流れ! キュアフォンテーヌ! ペエ!
プリキュア・オペレーション!
溶け合う二つの光! キュアスパークル! ニャ!
プリキュア・オペレーション!
時を経て繋がる二つの風! キュアアース! ワン!
地球をお手当て! ヒーリングっど♥プリキュア!
EOS

is [ map { $_->fairy->name } $nodoka, $chiyu, $hinata, $asumi ], [qw(ラビリン ペギタン ニャトラン ラテ)],
    'each has her partner';

done_testing;
