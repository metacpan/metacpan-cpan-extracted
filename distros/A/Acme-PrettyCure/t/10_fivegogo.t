use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my ($nozomi, $rin, $urara, $komachi, $karen, $kurumi) = Acme::PrettyCure->girls('FiveGoGo');

isa_ok $nozomi,  'Acme::PrettyCure::Girl::CureDream';
isa_ok $rin,     'Acme::PrettyCure::Girl::CureRouge';
isa_ok $urara,   'Acme::PrettyCure::Girl::CureLemonade';
isa_ok $komachi, 'Acme::PrettyCure::Girl::CureMint';
isa_ok $karen,   'Acme::PrettyCure::Girl::CureAqua';
isa_ok $kurumi,  'Acme::PrettyCure::Girl::MilkyRose';

$kurumi->powerdown();

is $kurumi->name, $kurumi->fairy_name;

# The five say the finale, and MilkyRose transforms after it (#76), wherever she is among the buddies.
my $expected = <<EOS;
大いなる希望の力、キュアドリーム!
情熱の赤い炎、キュアルージュ!
はじけるレモンの香り、キュアレモネード!
やすらぎの緑の大地、キュアミント!
知性の青き泉、キュアアクア!
希望の力と、未来の光
華麗に羽ばたく五つの心!
Yes! プリキュア5!
青いバラは秘密の印、ミルキィローズ!
EOS
($nozomi, $rin, $urara, $komachi, $karen, $kurumi) = Acme::PrettyCure->girls('FiveGoGo');
is_output sub { $nozomi->transform($rin, $urara, $komachi, $karen, $kurumi) }, $expected,
    '5 人の決め台詞のあと、ミルキィローズも変身';
ok $_->is_precure, $_->name . 'に変身している'
    for $nozomi, $rin, $urara, $komachi, $karen, $kurumi;

($nozomi, $rin, $urara, $komachi, $karen, $kurumi) = Acme::PrettyCure->girls('FiveGoGo');
is_output sub { $nozomi->transform($kurumi, $rin, $urara, $komachi, $karen) }, $expected,
    'くるみが先頭の仲間でも同じ';

# MilkyRose does not stand in for one of the five.
($nozomi, $rin, $urara, $komachi, $karen, $kurumi) = Acme::PrettyCure->girls('FiveGoGo');
is_output sub { $nozomi->transform($rin, $urara, $komachi, $kurumi) }, <<EOS, '5 人そろわなければ決め台詞は無い';
大いなる希望の力、キュアドリーム!
情熱の赤い炎、キュアルージュ!
はじけるレモンの香り、キュアレモネード!
やすらぎの緑の大地、キュアミント!
青いバラは秘密の印、ミルキィローズ!
EOS

done_testing;

