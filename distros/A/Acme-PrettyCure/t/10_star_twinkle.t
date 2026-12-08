use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my ($hikaru, $lala, $elena, $madoka, $yuni) = Acme::PrettyCure->girls('StarTwinkle');

isa_ok $hikaru, 'Acme::PrettyCure::Girl::CureStar';
isa_ok $lala,   'Acme::PrettyCure::Girl::CureMilky';
isa_ok $elena,  'Acme::PrettyCure::Girl::CureSoleil';
isa_ok $madoka, 'Acme::PrettyCure::Girl::CureSelene';
isa_ok $yuni,   'Acme::PrettyCure::Girl::CureCosmo';

is_output sub { $hikaru->transform($lala, $elena, $madoka, $yuni); }, <<EOS, '変身時の台詞';
スターカラーペンダント! カラーチャージ!
宇宙に輝くキラキラ星! キュアスター!
天にあまねくミルキーウェイ! キュアミルキー!
宇宙を照らす! 灼熱のきらめき! キュアソレイユ!
夜空に輝く! 神秘の月あかり! キュアセレーネ!
銀河に光る! 虹色のスペクトル! キュアコスモ!
スター☆トゥインクルプリキュア!
EOS

is $yuni->age, undef, 'ユニの年齢は公式に無い';
is [ map { $_->name } Acme::PrettyCure->work('StarTwinkle')->fairies ], [qw(フワ プルンス)],
    'the fairies of the series';

done_testing;
