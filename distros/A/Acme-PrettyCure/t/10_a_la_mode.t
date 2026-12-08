use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my ($ichika, $himari, $aoi, $yukari, $akira, $ciel) = Acme::PrettyCure->girls('ALaMode');

isa_ok $ichika, 'Acme::PrettyCure::Girl::CureWhip';
isa_ok $himari, 'Acme::PrettyCure::Girl::CureCustard';
isa_ok $aoi,    'Acme::PrettyCure::Girl::CureGelato';
isa_ok $yukari, 'Acme::PrettyCure::Girl::CureMacaron';
isa_ok $akira,  'Acme::PrettyCure::Girl::CureChocolat';
isa_ok $ciel,   'Acme::PrettyCure::Girl::CureParfait';

is_output sub { $ichika->transform($himari, $aoi, $yukari, $akira, $ciel); }, <<EOS, '変身時の台詞';
キュアラモード・デコレーション! ショートケーキ!
元気と笑顔を! レッツ・ラ・まぜまぜ!
キュアホイップ! できあがり!
キュアラモード・デコレーション! プリン!
知性と勇気を! レッツ・ラ・まぜまぜ!
キュアカスタード! できあがり!
キュアラモード・デコレーション! アイス!
自由と情熱を! レッツ・ラ・まぜまぜ!
キュアジェラート! できあがり!
キュアラモード・デコレーション! マカロン!
美しさとトキメキを! レッツ・ラ・まぜまぜ!
キュアマカロン! できあがり!
キュアラモード・デコレーション! チョコレート!
強さと愛を! レッツ・ラ・まぜまぜ!
キュアショコラ! できあがり!
キュアラモード・デコレーション! パフェ!
夢と希望を! レッツ・ラ・まぜまぜ!
キュアパルフェ! できあがり!
キラキラ☆プリキュアアラモード!
EOS

is $ciel->fairy_name, 'キラリン', 'シエル was the fairy キラリン';
is [ map { $_->name } Acme::PrettyCure->work('ALaMode')->fairies ], ['ペコリン'],
    'the fairy of the series';

done_testing;
