use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my ($komugi, $iroha, $yuki, $mayu) = Acme::PrettyCure->girls('Wonderful');

isa_ok $komugi, 'Acme::PrettyCure::Girl::CureWonderful';
isa_ok $iroha,  'Acme::PrettyCure::Girl::CureFriendy';
isa_ok $yuki,   'Acme::PrettyCure::Girl::CureNyammy';
isa_ok $mayu,   'Acme::PrettyCure::Girl::CureLillian';

is_output sub { $komugi->transform($iroha, $yuki, $mayu); }, <<EOS, '変身時の台詞';
プリキュア・マイ・エボリューション!
スリー! ツー! ワン!
みんな大好き素敵な世界! キュアワンダフル!
一緒に遊ぼ♪
プリキュア・マイ・エボリューション!
スリー! ツー! ワン!
みんなの笑顔で彩る世界! キュアフレンディ!
あなたの声をきかせて
プリキュア・マイ・エボリューション!
気高くかわいくきらめく世界! キュアニャミー!
仕方ない、構ってあげる
プリキュア・マイ・エボリューション!
結んで紡いでつながる世界! キュアリリアン!
こわくない、こわくない
わんだふるぷりきゅあ!
EOS

is [ map { $_->name } Acme::PrettyCure->work('Wonderful')->fairies ], [qw(ニコ メエメエ)],
    'the fairies of the series';

done_testing;
