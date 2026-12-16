use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;
use experimental qw(class);

# The styles and forms without a name of their own (Acme::PrettyCure::Style) (#85).

use Acme::PrettyCure;
use Acme::PrettyCure::Style;

my $style = Acme::PrettyCure::Style->new(name => 'StarKiraringForm');
isa_ok($style, ['Acme::PrettyCure::Style'], 'new');
is($style->name,             'StarKiraringForm',                                'name');
is($style->title,            'スターキラリングフォーム',                                    'title');
is($style->series_name,      'StarDetective',                                   'series_name');
is([ $style->member_names ], [qw(CureAnswer CureMystic CureEclair CureArcana)], 'member_names');
ok($style->is_combined, 'a style of four');
is(
    [ $style->lines ],
    [
        { by => 'CureAnswer', words => '答え!!' },
        { by => 'CureMystic', words => '神秘!!' },
        { by => 'CureEclair', words => 'きらめき!!' },
        { by => 'CureArcana', words => '秘密!!' },
        { by => 'together',   words => 'スターキラリングフォーム!!' },
    ],
    'lines: who says what'
);
is([ $style->words ], [qw(答え!! 神秘!! きらめき!! 秘密!! スターキラリングフォーム!!)], 'words');
ok($style->is_called($_),         "is_called $_") for qw(StarKiraringForm スターキラリングフォーム);
ok(!$style->is_called('ダイヤスタイル'), 'not by another name');
like(
    dies { Acme::PrettyCure::Style->new(name => 'NoSuchStyle') },
    qr/\Acan't find NoSuchStyle at pretty cure/,
    'unknown style'
);
is(
    [ map { $_->name } Acme::PrettyCure::Style->all ],
    [ Acme::PrettyCure::Data->style_names ],
    'all, in the order of the data'
);

# The lines are copies.
my ($first) = $style->lines;
$first->{words} = 'changed';
is(($style->lines)[0]{words}, '答え!!', 'the data does not change');

# She takes it with her buddies, transformed; her name does not change.
my ($anna, @buddies) = Acme::PrettyCure->girls('StarDetective');
is([ map { $_->name } $anna->styles ], ['StarKiraringForm'], 'her styles');
like(
    dies { $anna->style_up('スターキラリングフォーム', @buddies) },
    qr/\A明智あんな is not transformed/,
    'not transformed'
);
quietly { $anna->transform(@buddies) };
like(
    dies { $anna->style_up('スターキラリングフォーム', @buddies[ 0, 1 ]) },
    qr/\Aスターキラリングフォーム needs CureArcana/,
    'without one of them'
);
my $words = "答え!!\n神秘!!\nきらめき!!\n秘密!!\nスターキラリングフォーム!!\n";
is_output sub { $anna->style_up('スターキラリングフォーム',     @buddies) }, $words, 'style_up by the title';
is_output sub { $anna->style_up('StarKiraringForm', @buddies) }, $words, 'and by the name';
is_output sub { $buddies[0]->style_up('StarKiraringForm', $anna, @buddies[ 1, 2 ]) }, $words,
    'whoever leads, each says her line';
my $taken = quietly { $anna->style_up('StarKiraringForm', @buddies) };
is($taken,      exact_ref($anna), 'returns her, as she is');
is($anna->name, 'キュアアンサー',        'her name does not change');
like(dies { $anna->style_up('ダイヤスタイル') }, qr/\A明智あんな has no style ダイヤスタイル/, 'not her style');

# A line of a fairy: with her name, in the color of the terminal.
my ($yui, @party) = Acme::PrettyCure->girls('Delicious');
quietly { $yui->transform(@party) };
is_output sub { $yui->style_up('パーティアップスタイル', @party) },
    "コメコメ「コメコメの力をみんなに!」\nパーティキャンドルタクト!\nコメコメ「プリキュア・パーティアップ!」\n",
    'the lines of a fairy';
my ($fairy_line) = Acme::PrettyCure::Style->new(name => 'PartyUpStyle')->lines;
is($fairy_line->{by}, { fairy => 'コメコメ' }, 'by a fairy');

# A style of one girl, and one whose words are not known.
my ($megumi, $hime) = Acme::PrettyCure->girls('HappinessCharge');
is(
    [ map { $_->name } $megumi->styles ],
    [qw(CherryFlamenco LollipopHipHop InnocentFormLovely)],
    'the forms of CureLovely'
);
is([ map { $_->title } $hime->styles ], [qw(シャーベットバレエ マカダミアフラダンス イノセントフォーム)],
    'and of CurePrincess');
ok(!Acme::PrettyCure::Style->new(name => 'CherryFlamenco')->is_combined, 'a form of one girl');
quietly { $megumi->transform($hime) };
is_output sub { $megumi->style_up('イノセントフォーム') }, '',
    'her own Innocent Form, saying nothing: not known';

# A class of a user's own under her is her: she takes her styles.
class My::Mirai :isa(Acme::PrettyCure::Girl::CureMiracle) { }
ok(Acme::PrettyCure::Style->new(name => 'RubyStyle')->is_member(My::Mirai->new),
    'a class of a user\'s own is her');

# take: the leader must be one of them, even with them as her buddies.
my ($nozomi) = Acme::PrettyCure->girls('Five');
like(
    dies { $style->take($nozomi, $anna, @buddies) },
    qr/\A夢原のぞみ does not take スターキラリングフォーム/,
    'not hers to take'
);

# The base class says nothing of where its data is: a class under it does.
like(
    dies { Acme::PrettyCure::Ensemble->new(name => 'StarKiraringForm') },
    qr/\AAcme::PrettyCure::Ensemble does not say where its data is/,
    'Ensemble has no data of its own'
);
like(
    dies { Acme::PrettyCure::Ensemble->all },
    qr/\AAcme::PrettyCure::Ensemble does not say where its data is/,
    'nor names'
);

# A girl with no style.
my ($nagisa) = Acme::PrettyCure->girls('First');
is([ $nagisa->styles ], [], 'no styles');
like(dies { $nagisa->style_up('ダイヤスタイル') }, qr/\A美墨なぎさ has no style ダイヤスタイル/, 'no style_up');

# In English: the titles without an English name of a source are in Latin letters.
{
    local $Acme::PrettyCure::I18N::LANG = 'en';
    my $title = $style->title;
    isnt($title, 'スターキラリングフォーム', 'the title in the language');
    ok($style->is_called('スターキラリングフォーム'), 'called by the title in Japanese still');
    ok($style->is_called($title),         'and in the language');
}

done_testing;
