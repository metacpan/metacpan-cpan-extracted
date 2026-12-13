use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my ($saki, $mai) = Acme::PrettyCure->girls('SplashStar');

isa_ok $saki, 'Acme::PrettyCure::Girl::CureBloom';
isa_ok $mai,  'Acme::PrettyCure::Girl::CureEgret';

like(dies { $saki->transform },        qr/ラピ/, 'SSも単独変身不可能');
like(dies { $saki->transform($saki) }, qr/ラピ/, '舞以外とも変身は出来ない');

like(dies { $mai->transform },       qr/チョピ/, '初代は単独変身不可能');
like(dies { $mai->transform($mai) }, qr/チョピ/, '咲以外とも変身は出来ない');

is $saki->name, '日向咲';
is $mai->name,  '美翔舞';

is_output sub { $saki->transform($mai); }, <<EOS, '変身時の台詞';
輝く金の花、キュアブルーム!
きらめく銀の翼、キュアイーグレット!
ふたりはプリキュア!
聖なる泉を汚す者よ!
アコギな真似はおやめなさい!
EOS

is $saki->name, 'キュアブルーム';
is $mai->name,  'キュアイーグレット';

$saki = $saki->powerup;
$mai  = $mai->powerup;

isa_ok $saki, 'Acme::PrettyCure::Girl::CureBloom';
isa_ok $mai,  'Acme::PrettyCure::Girl::CureEgret';

is $saki->name, 'キュアブライト';
is $mai->name,  'キュアウィンディ';

# A third girl who needs a partner of her own is left as she is (#75).
($saki, $mai) = Acme::PrettyCure->girls('SplashStar');
my $bright = $saki->form('CureBright');
ok lives {
    quietly { $saki->transform($mai, $bright) }
}, '相方の要る 3 人目がいても死なない' or note $@;
ok !$bright->is_precure, '3 人目は変身しない';

done_testing;

