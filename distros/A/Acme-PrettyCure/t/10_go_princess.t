use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my ($haruka, $minami, $kirara, $towa) = Acme::PrettyCure->girls('GoPrincess');

isa_ok $haruka, 'Acme::PrettyCure::Girl::CureFlora';
isa_ok $minami, 'Acme::PrettyCure::Girl::CureMermaid';
isa_ok $kirara, 'Acme::PrettyCure::Girl::CureTwinkle';
isa_ok $towa,   'Acme::PrettyCure::Girl::CureScarlet';

is_output sub { $haruka->transform($minami, $kirara, $towa); }, <<EOS, '変身時の台詞';
プリキュア! プリンセスエンゲージ!
咲きほこる花のプリンセス! キュアフローラ!
澄みわたる海のプリンセス! キュアマーメイド!
きらめく星のプリンセス! キュアトゥインクル!
深紅の炎のプリンセス! キュアスカーレット!
強く! 優しく! 美しく!
Go! プリンセスプリキュア!
EOS

is [ map { $_->name } Acme::PrettyCure->work('GoPrincess')->fairies ], [qw(パフ アロマ)],
    'the fairies of the series';

done_testing;
