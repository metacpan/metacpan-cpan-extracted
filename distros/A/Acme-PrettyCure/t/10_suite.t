use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my ($hibi, $kana, $eren, $ako) = Acme::PrettyCure->girls('Suite');

isa_ok $hibi, 'Acme::PrettyCure::Girl::CureMelody';
isa_ok $kana, 'Acme::PrettyCure::Girl::CureRhythm';
isa_ok $eren, 'Acme::PrettyCure::Girl::CureBeat';
isa_ok $ako,  'Acme::PrettyCure::Girl::CureMuse';

like(dies { $hibi->transform },        qr/ニャ/, 'スイートのメロディ、リズムは単独変身不可能');
like(dies { $hibi->transform($eren) }, qr/ニャ/, '奏以外とも変身は出来ない');

like(dies { $kana->transform },        qr/ニャ/, 'スイートのメロディ、リズムは単独変身不可能');
like(dies { $kana->transform($eren) }, qr/ニャ/, '響以外とも変身は出来ない');

is $hibi->name, '北条響';
is $kana->name, '南野奏';
is $eren->name, '黒川エレン';
is $ako->name,  '調辺アコ';

is_output sub { $hibi->transform($kana, $eren, $ako) }, <<EOS, '変身時の台詞';
絶対に許さない!!!!
爪弾くは荒ぶる調べ! キュアメロディ!
爪弾くはたおやかな調べ! キュアリズム!
爪弾くは魂の調べ! キュアビート!
爪弾くは女神の調べ! キュアミューズ!
届け、みんなの組曲!
スイートプリキュア!!!!
EOS

is $hibi->name, 'キュアメロディ';
is $kana->name, 'キュアリズム';
is $eren->name, 'キュアビート';
is $ako->name,  'キュアミューズ';

done_testing;

