use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my ($hana, $saaya, $homare, $emiru, $ruru) = Acme::PrettyCure->girls('Hugtto');

isa_ok $hana,   'Acme::PrettyCure::Girl::CureYell';
isa_ok $saaya,  'Acme::PrettyCure::Girl::CureAnge';
isa_ok $homare, 'Acme::PrettyCure::Girl::CureEtoile';
isa_ok $emiru,  'Acme::PrettyCure::Girl::CureMacherie';
isa_ok $ruru,   'Acme::PrettyCure::Girl::CureAmour';

is_output sub { $hana->transform($saaya, $homare, $emiru, $ruru); }, <<EOS, '変身時の台詞';
ミライクリスタル! ハート、キラっと!
輝く未来を抱きしめて!! みんなを応援! 元気のプリキュア! キュアエール!
輝く未来を抱きしめて!! みんなを癒す! 知恵のプリキュア! キュアアンジュ!
輝く未来を抱きしめて!! みんな輝け! 力のプリキュア! キュアエトワール!
輝く未来を抱きしめて!! みんな大好き! 愛のプリキュア!
キュアマシェリ!
輝く未来を抱きしめて!! みんな大好き! 愛のプリキュア!
キュアアムール!
HUGっと!プリキュア!
EOS

is [ map { $_->name } Acme::PrettyCure->work('Hugtto')->fairies ], [qw(ハリー はぐたん)],
    'the fairies of the series';

done_testing;
