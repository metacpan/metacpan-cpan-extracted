use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my ($uta, $nana, $kokoro, $purin, $meron) = Acme::PrettyCure->girls('YouAndIdol');

isa_ok $uta,    'Acme::PrettyCure::Girl::CureIdol';
isa_ok $nana,   'Acme::PrettyCure::Girl::CureWink';
isa_ok $kokoro, 'Acme::PrettyCure::Girl::CureKyunKyun';
isa_ok $purin,  'Acme::PrettyCure::Girl::CureZukyoon';
isa_ok $meron,  'Acme::PrettyCure::Girl::CureKiss';

is_output sub { $uta->transform($nana, $kokoro, $purin, $meron); }, <<EOS, '変身時の台詞';
プリキュア! ライトアップ!
キラキラ、ドレスチェンジ! YEAH!
キミと歌う、ハートのキラキラ! 笑顔ニッコリ、キュアアイドル!
プリキュア! ライトアップ!
キラキラ、ドレスチェンジ! YEAH!
キミと瞬く、ハートの勇気! お目目パッチン、キュアウインク!
プリキュア! ライトアップ!
キラキラ、ドレスチェンジ! YEAH!
キミと踊る、ハートのリズム! 心キュンキュン、キュアキュンキュン!
プリキュア! ライトアップ!
キラキラ、ショータイム! YEAH!
ハートをプリっとロックオン! キミとズッキュン、キュアズキューン!
プリキュア! ライトアップ!
キラキラ、ショータイム! YEAH!
ハートをメロっとひとりじめ! キミと口づけ、キュアキッス!
ウィアー! キミとアイドルプリキュア!
EOS

is $purin->fairy_name, 'プリルン', 'ぷりん is the fairy プリルン';
is $meron->fairy_name, 'メロロン', 'and めろん is メロロン';
is [ map { $_->name } Acme::PrettyCure->work('YouAndIdol')->fairies ], [qw(プリルン メロロン タナカーン)],
    'the fairies of the series';

done_testing;
