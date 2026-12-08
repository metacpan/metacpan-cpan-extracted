use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my ($manatsu, $sango, $minori, $asuka, $laura) = Acme::PrettyCure->girls('Tropical');

isa_ok $manatsu, 'Acme::PrettyCure::Girl::CureSummer';
isa_ok $sango,   'Acme::PrettyCure::Girl::CureCoral';
isa_ok $minori,  'Acme::PrettyCure::Girl::CurePapaya';
isa_ok $asuka,   'Acme::PrettyCure::Girl::CureFlamingo';
isa_ok $laura,   'Acme::PrettyCure::Girl::CureLaMer';

is_output sub { $manatsu->transform($sango, $minori, $asuka, $laura); },
    join('', map { "プリキュア! トロピカルチェンジ!\nレッツメイク! キャッチ!\n$_\n" }
        'ときめく常夏! キュアサマー!',
        'きらめく宝石! キュアコーラル!',
        'ひらめく果実! キュアパパイア!',
        'はためく翼! キュアフラミンゴ!',
        'ゆらめく大海原! キュアラメール!')
    . "トロピカル～ジュ!プリキュア!\n", '変身時の台詞';

is Acme::PrettyCure->work('Tropical')->title, 'トロピカル～ジュ!プリキュア', 'the title, with the tilde of the official site';
is [ map { $_->name } Acme::PrettyCure->work('Tropical')->fairies ], [qw(くるるん)], 'the fairy of the series';

done_testing;
