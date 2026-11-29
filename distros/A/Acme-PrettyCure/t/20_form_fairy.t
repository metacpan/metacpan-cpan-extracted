use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

# The forms of a girl (`form`, `powerup`) and the fairies (Acme::PrettyCure::Fairy) (#8).

use Acme::PrettyCure;

my ($saki, $mai) = Acme::PrettyCure->girls('SplashStar');

is([ $saki->forms ], [qw(CureBloom CureBright)], 'the forms of Bloom');
my $bright = $saki->form('CureBright');
isa_ok($bright, ['Acme::PrettyCure::Girl::CureBright'], 'form');
ok(!$bright->is_precure, 'not transformed, as she was not');
is([ $bright->forms ], [qw(CureBloom CureBright)], 'Bright has the same forms');
isa_ok(
    $bright->form('CureBloom'),
    ['Acme::PrettyCure::Girl::CureBloom'],
    'and turns back into Bloom'
);
is(ref $bright->form('CureBloom'), 'Acme::PrettyCure::Girl::CureBloom',
    'Bloom herself, not Bright');

$saki->transform($mai);
ok($saki->form('CureBright')->is_precure, 'a transformed girl stays transformed in her other form');
is($saki->powerup->name, 'キュアブライト', 'powerup is her first other form');

like(dies { $saki->form('CureWindy') }, qr/\ACureWindy is not a form of 日向咲/, 'not her form');
my ($happy) = Acme::PrettyCure->girls('Smile');
is([ $happy->forms ], ['CureHappy'], 'a girl with no other form');
like(dies { $happy->powerup }, qr/\A星空みゆき has no other form/, 'has no powerup');

# Fairies.
my $fairy = $saki->fairy;
isa_ok($fairy, ['Acme::PrettyCure::Fairy'], 'fairy');
is($fairy->name,            'フラッピ',      'the partner of Bloom');
is($fairy->partner,         'CureBloom', 'whose partner is Bloom');
is($bright->fairy->name,    'フラッピ',      'also of Bright');
is($bright->fairy->partner, 'CureBloom', 'whose partner is still Bloom');
is($happy->fairy,           undef,       'a girl of Smile has no partner of her own');

my @fairies = Acme::PrettyCure->work('Smile')->fairies;
is(
    [ map { [ $_->name, $_->partner ] } @fairies ],
    [ [ 'キャンディ', undef ] ],
    'the fairy of the team of Smile'
);
is([ map { $_->name } Acme::PrettyCure->work('MaxHeart')->fairies ],
    [qw(メップル ミップル ポルン)], 'the partners of MaxHeart');
is([ map { $_->name } Acme::PrettyCure->work('FiveGoGo')->fairies ],
    [qw(ココ ナッツ シロップ ミルク)], 'the fairies of the team of Yes!5GoGo');

done_testing;
