use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my ($nagi, $hono, $hikari) = Acme::PrettyCure->girls('MaxHeart');

isa_ok $nagi,   'Acme::PrettyCure::Girl::CureBlackMH';
isa_ok $hono,   'Acme::PrettyCure::Girl::CureWhiteMH';
isa_ok $hikari, 'Acme::PrettyCure::Girl::ShinyLuminous';

like(dies { $nagi->transform },        qr/メポ/, '初代は単独変身不可能');
like(dies { $nagi->transform($nagi) }, qr/メポ/, 'ほのか以外とも変身は出来ない');

like(dies { $hono->transform },        qr/ミポ/, '初代は単独変身不可能');
like(dies { $hono->transform($hono) }, qr/ミポ/, 'なぎさ以外とも変身は出来ない');

is $nagi->name, '美墨なぎさ';
is $hono->name, '雪城ほのか';

$nagi->transform($hono);

is $nagi->name, 'キュアブラック';
is $hono->name, 'キュアホワイト';

done_testing;

