use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my ($sora, $mashiro, $tsubasa, $ageha, $elle) = Acme::PrettyCure->girls('HirogaruSky');

isa_ok $sora,    'Acme::PrettyCure::Girl::CureSky';
isa_ok $mashiro, 'Acme::PrettyCure::Girl::CurePrism';
isa_ok $tsubasa, 'Acme::PrettyCure::Girl::CureWing';
isa_ok $ageha,   'Acme::PrettyCure::Girl::CureButterfly';
isa_ok $elle,    'Acme::PrettyCure::Girl::CureMajesty';

is_output sub { $sora->transform($mashiro, $tsubasa, $ageha, $elle); },
    join('', map { "スカイミラージュ! トーンコネクト! ひろがるチェンジ! $_->[0]!\n"
                 . "きらめきHOP、さわやかSTEP、はればれJUMP\n$_->[1]\n" }
        [ 'スカイ',     '無限にひろがる青い空! キュアスカイ!' ],
        [ 'プリズム',   'ふわりひろがる優しい光! キュアプリズム!' ],
        [ 'ウィング',   '天高くひろがる勇気! キュアウィング!' ],
        [ 'バタフライ', 'アゲてひろがるワンダホー! キュアバタフライ!' ])
    . "ひろがるチェンジ・マジェスティ!\n降り立つ気高き神秘! キュアマジェスティ!\nひろがるスカイ!プリキュア!\n",
    '変身時の台詞';

is $tsubasa->age, 12, 'ツバサ is 12';
is $ageha->age,   18, 'あげは is 18, a grown-up';
is $_->image_url, $sora->image_url, $_->human_name . ' is on the image of the four'
    for $mashiro, $tsubasa, $ageha;

done_testing;
