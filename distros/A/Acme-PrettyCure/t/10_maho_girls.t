use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my ($mirai, $riko, $kotoha) = Acme::PrettyCure->girls('MahoGirls');

isa_ok $mirai,  'Acme::PrettyCure::Girl::CureMiracle';
isa_ok $riko,   'Acme::PrettyCure::Girl::CureMagical';
isa_ok $kotoha, 'Acme::PrettyCure::Girl::CureFelice';

is_output sub { $mirai->transform($riko); }, <<EOS, 'ふたりで変身';
キュアップ・ラパパ! ダイヤ!
ミラクル・マジカル・ジュエリーレ!
ふたりの奇跡! キュアミラクル!
ふたりの魔法! キュアマジカル!
魔法つかいプリキュア!
EOS
ok $riko->is_precure, 'リコも変身している';

# Whoever starts the transformation says both names, each in the color of the girl named.
for my $girl ($mirai, $riko) {
    my @lines = $girl->challenge;
    like $lines[2], qr/\A\e\[38;5;213m/, 'キュアミラクル is said in her color';
    like $lines[3], qr/\A\e\[38;5;98m/,  'キュアマジカル in hers';
}

($mirai, $riko) = Acme::PrettyCure->girls('MahoGirls');
like dies { $mirai->transform }, qr/\Aリコがいないと変身できないモフ!/,  'みらいだけでは変身できない';
like dies { $riko->transform },  qr/\Aみらいがいないと変身できないモフ!/, 'リコだけでも';

is_output sub { $kotoha->transform }, <<EOS, 'ことはは、ひとりで変身';
キュアップ・ラパパ! エメラルド!
フェリーチェ・ファンファン・フラワーレ!
あまねく生命に祝福を! キュアフェリーチェ!
EOS

# CureFelice transforms after the pair, on her own (#75).
($mirai, $riko, $kotoha) = Acme::PrettyCure->girls('MahoGirls');
is_output sub { $mirai->transform($riko, $kotoha) }, <<EOS, 'ふたりのあと、ことはも変身';
キュアップ・ラパパ! ダイヤ!
ミラクル・マジカル・ジュエリーレ!
ふたりの奇跡! キュアミラクル!
ふたりの魔法! キュアマジカル!
魔法つかいプリキュア!
キュアップ・ラパパ! エメラルド!
フェリーチェ・ファンファン・フラワーレ!
あまねく生命に祝福を! キュアフェリーチェ!
EOS
ok $_->is_precure, $_->name . 'に変身している' for $mirai, $riko, $kotoha;

is $mirai->fairy->name, 'モフルン',  'the fairy of みらい';
is $riko->fairy->name,  'モフルン',  'and of リコ';
is $kotoha->fairy_name, 'はーちゃん', 'ことは was the fairy はーちゃん';

done_testing;
