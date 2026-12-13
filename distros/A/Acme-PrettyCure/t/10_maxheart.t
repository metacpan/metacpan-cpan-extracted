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

# ShinyLuminous transforms after the pair, on her own (#75).
($nagi, $hono, $hikari) = Acme::PrettyCure->girls('MaxHeart');
is_output sub { $nagi->transform($hono, $hikari) }, <<EOS, 'ふたりのあと、ひかりも変身';
光の使者、キュアブラック!
光の使者、キュアホワイト!
ふたりはプリキュア!
闇の力の僕たちよ!
とっととおうちに帰りなさい!
輝く命、シャイニールミナス!
光の心と光の意思
全てをひとつにするために
EOS
is [ map { $_->name } $nagi, $hono, $hikari ],
    [qw(キュアブラック キュアホワイト シャイニー・ルミナス)], '全員が変身している';

# Transformed already, she is passed over.
($nagi, $hono, $hikari) = Acme::PrettyCure->girls('MaxHeart');
quietly { $hikari->transform };
ok lives {
    quietly { $nagi->transform($hono, $hikari) }
}, '変身済みのひかりは飛ばす' or note $@;

done_testing;

