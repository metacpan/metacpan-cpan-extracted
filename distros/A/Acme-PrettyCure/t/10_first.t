use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my ($nagi, $hono) = Acme::PrettyCure->girls('First');

isa_ok $nagi, 'Acme::PrettyCure::Girl::CureBlack';
isa_ok $hono, 'Acme::PrettyCure::Girl::CureWhite';

like(dies { $nagi->transform },        qr/メポ/, '初代は単独変身不可能');
like(dies { $nagi->transform($nagi) }, qr/メポ/, 'ほのか以外とも変身は出来ない');

like(dies { $hono->transform },        qr/ミポ/, '初代は単独変身不可能');
like(dies { $hono->transform($hono) }, qr/ミポ/, 'なぎさ以外とも変身は出来ない');

is $nagi->name, '美墨なぎさ';
is $hono->name, '雪城ほのか';

is_output sub { $nagi->transform($hono); }, <<EOS, '変身時の台詞';
光の使者、キュアブラック!
光の使者、キュアホワイト!
ふたりはプリキュア!
闇の力の僕たちよ!
とっととおうちに帰りなさい!
EOS

is $nagi->name, 'キュアブラック';
is $hono->name, 'キュアホワイト';

done_testing;

