use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my ($yui, $kokone, $ran, $amane) = Acme::PrettyCure->girls('Delicious');

isa_ok $yui,    'Acme::PrettyCure::Girl::CurePrecious';
isa_ok $kokone, 'Acme::PrettyCure::Girl::CureSpicy';
isa_ok $ran,    'Acme::PrettyCure::Girl::CureYumYum';
isa_ok $amane,  'Acme::PrettyCure::Girl::CureFinale';

# The partner answers each of her words (#48).
is_output sub { $yui->transform($kokone, $ran, $amane); }, <<EOS, '変身時の台詞';
プリキュア! デリシャスタンバイ! パーティ・ゴー!
にぎにぎ!
コメコメ「コメコメ!」
ハートを!
コメコメ「コメコメ!」
シェアリンエナジー!
コメコメ「コメー!」
あつあつごはんで、みなぎるパワー! キュアプレシャス!
おいしい笑顔で満たしてあげる!
プリキュア! デリシャスタンバイ! パーティ・ゴー!
オープン!
パムパム「パムパム!」
サンド!
パムパム「パムパム!」
シェアリンエナジー!
パムパム「テイスティー!」
ふわふわサンドde心にスパイス! キュアスパイシー!
分け合うおいしさ、焼きつけるわ!
プリキュア! デリシャスタンバイ! パーティ・ゴー!
くるくる!
メンメン「メンメン!」
ミラクル!
メンメン「メンメン!」
シェアリンエナジー!
メンメン「ワンターン!」
きらめくヌードル・エモーション! キュアヤムヤム!
おいしいの独り占め、ゆるさないよ!
プリキュア! デリシャスタンバイ! パーティ・ゴー!
ジェントルにゴージャスに、咲き誇るスウィートネス! キュアフィナーレ!
食卓の最後を、このわたしが飾ろう
デリシャスパーティ♡プリキュア!
EOS

is [ map { $_->fairy->name } $yui, $kokone, $ran ], [qw(コメコメ パムパム メンメン)], 'the partners';
is $amane->fairy, undef, 'あまね has none';
is $kokone->image_url, $ran->image_url, 'ここね and らん are on one image';

done_testing;
