use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

# The language of the names and the words (#53): Japanese by default, English when it is set.

use Acme::PrettyCure;
use Acme::PrettyCure::I18N;

my $i18n = 'Acme::PrettyCure::I18N';

subtest 'the language' => sub {
    local $ENV{ACME_PRETTYCURE_LANG};
    is(Acme::PrettyCure->lang, 'ja',        'Japanese by default');
    is([ $i18n->languages ],   [qw(ja en)], 'the languages');
    {
        local $ENV{ACME_PRETTYCURE_LANG} = 'en';
        is(Acme::PrettyCure->lang, 'en', 'ACME_PRETTYCURE_LANG');
    }
    for my $env (qw(EN en_US.UTF-8 en-GB)) {
        local $ENV{ACME_PRETTYCURE_LANG} = $env;
        is(Acme::PrettyCure->lang, 'en', "ACME_PRETTYCURE_LANG=$env is en, as LANG is written");
    }
    {
        local $ENV{ACME_PRETTYCURE_LANG} = 'fr_FR.UTF-8';
        my $lang;
        like(
            warning { $lang = Acme::PrettyCure->lang },
            qr/\AACME_PRETTYCURE_LANG=fr_FR.UTF-8 is not a language/,
            'a language that is not there warns'
        );
        is($lang,                                  'ja',         'and is Japanese');
        is(Acme::PrettyCure->work('Smile')->title, 'スマイルプリキュア!', 'not dying at each word');
        is(warnings { Acme::PrettyCure->lang },    [],           'warning once');
    }
    {
        local $ENV{LANG} = 'en_US.UTF-8';
        is(Acme::PrettyCure->lang, 'ja', 'not LANG');
    }
    {
        local $Acme::PrettyCure::I18N::LANG = 'en';
        is(Acme::PrettyCure->lang, 'en', 'local in a block');
    }
    is(Acme::PrettyCure->lang, 'ja', 'and Japanese after it');
    like(
        dies { Acme::PrettyCure->lang('fr') },
        qr/\Afr is not a language of Acme::PrettyCure: ja, en/,
        'a language that is not there dies'
    );
    like(
        dies { Acme::PrettyCure->import(language => 'en') },
        qr/takes lang => \$lang only: language/,
        'use Acme::PrettyCure takes lang only'
    );
    like(
        dies { Acme::PrettyCure->import('en') },
        qr/takes lang => \$lang only: en/,
        'and not a language alone'
    );
    {
        local $Acme::PrettyCure::I18N::LANG;
        Acme::PrettyCure->import(lang => 'en');
        is(Acme::PrettyCure->lang, 'en', 'use Acme::PrettyCure lang => "en"');
    }
};

subtest 'romanize' => sub {
    for (
        [ 'プリキュア・マーブル・スクリュー' => 'Purikyua Māburu Sukuryū' ],
        [ 'にぎにぎ!'            => 'Niginigi!' ],
        [ 'キュアタッチ!'          => 'Kyuatatchi!' ],
        [ 'ちょっと'             => 'Chotto' ],
        [ 'しんあい'             => "Shin'ai" ],
        [ 'こんにちは'            => 'Konnichiha' ],
        [ 'ファイヤー・ストライク'      => 'Faiyā Sutoraiku' ],
        [ 'ヴァイオリン'           => 'Vaiorin' ],
        [ 'HUGっと!'           => 'HUGtto!' ],
        [ 'えいっ!'             => 'Ei!' ],
        [ 'ホッ'               => 'Ho' ],
        [ "\e[38;5;201mふたりは" => "\e[38;5;201mFutariha" ],
        [ 'ティアラ、ディスク。'       => 'Tiara, Disuku.' ],
        [ '変身!'              => '変身!' ],
        [ 'Cure Black'       => 'Cure Black' ],
        )
    {
        is($i18n->romanize($_->[0]), $_->[1], "$_->[0]: $_->[1]");
    }
};

subtest 'Japanese, as the data is' => sub {
    local $Acme::PrettyCure::I18N::LANG = 'ja';
    my ($nagisa, $honoka) = Acme::PrettyCure->girls;
    is($nagisa->name,                          '美墨なぎさ',      'the name');
    is(Acme::PrettyCure->work('Smile')->title, 'スマイルプリキュア!', 'the title');
    my ($nodoka) = Acme::PrettyCure->girls('Healingood');
    is_output sub { $nodoka->fairy->say('スタート!') }, "ラビリン「スタート!」\n", 'what a fairy says';
};

subtest 'English' => sub {
    local $Acme::PrettyCure::I18N::LANG = 'en';
    my ($nagisa, $honoka) = Acme::PrettyCure->girls;
    is($nagisa->name,         'Nagisa Misumi', 'the name');
    is($nagisa->fairy->name,  'Mepple',        'the name of her fairy');
    is($nagisa->precure_name, 'Cure Black',    'the name as Pretty Cure');
    quietly { $nagisa->transform($honoka) };
    is($nagisa->name, 'Cure Black', 'transformed');

    is(Acme::PrettyCure->work('Smile')->title, 'Smile Precure!', 'the title of a series');
    is(
        Acme::PrettyCure->movie('SmileMovie')->title,
        'SMILE PRECURE! THE MOVIE PANIC IN FAIRY TALE LAND!',
        'the title of a movie, as the official site writes it'
    );

    my ($nodoka) = Acme::PrettyCure->girls('Healingood');
    open my $out, '>', \my $output or die $!;
    { local *STDOUT = $out; $nodoka->transform }
    utf8::decode($output);
    like(
        $output,
        qr/^Rabirin: "Sutāto!"$/m,
        'what a fairy says: in Latin letters, without a translation'
    );
    is_output sub { $nodoka->fairy->say('Start!') }, qq{Rabirin: "Start!"\n},
        'what is given, as it is';
    ok((grep { $_ eq 'Kyuatatchi!' } $nodoka->challenge), 'what she says, in Latin letters');

    my $move = Acme::PrettyCure::SuperMove->new(name => 'MarbleScrew');
    is($move->title, 'Purikyua Māburu Sukuryū', 'the title of a finishing move');

 # A line with its placeholders is in the language as a whole, filled in: with a kanji, in Japanese.
    my ($hibiki, $kanade) = Acme::PrettyCure->girls('Suite');
    my $finale = '';
    {
        open my $out, '>', \$finale or die $!;
        local *STDOUT = $out;
        $hibiki->transform($kanade);
    }
    utf8::decode($finale);
    $finale =~ s/\e\[[0-9;]*m//g;    # without the colors
    like($finale, qr/^届け、ふたりの組曲!$/m, 'the finale of Suite with a kanji: in Japanese as a whole');
    like($finale, qr/^Suītopurikyua!!$/m, 'and without one: in Latin letters, filled in');

    # The values of a format without a translation are put in, as in Japanese.
    is(
        Acme::PrettyCure::I18N::loc('こんにちは、[_1]!', 'Alice'),
        'Konnichiha, Alice!',
        'a format in Latin letters, with its values'
    );

    my ($miyuki) = Acme::PrettyCure->girls('Smile');
    like(
        ($miyuki->challenge)[0],
        qr/\p{sc=Han}|\A[\x00-\x{24F}\s!?]+\z/,
        'with a kanji, as it is; else in Latin letters'
    );
};

# Each word of the Lexicon of English is a word of the data: none left over from data that changed.
subtest 'the Lexicon of English' => sub {
    require Acme::PrettyCure::I18N::en;
    my $data = 'Acme::PrettyCure::Data';
    my %words;
    for my $name ($data->girl_names) {
        my $girl = $data->girl($name);
        $words{$_}++ for grep { defined } $girl->@{qw(human_name precure_name fairy_name fairy)};
    }
    $words{ $data->series($_)->{title} }++ for $data->series_names;
    $words{ $data->movie($_)->{title} }++  for $data->movie_names;
    for my $name ($data->series_names) {
        $words{$_}++ for ($data->series($name)->{fairies} // [])->@*;
    }

    my @left = grep { !$words{$_} && !/\[_\d\]/ } sort keys %Acme::PrettyCure::I18N::en::Lexicon;
    is(\@left, [], 'no word left over');
    is(
        [
            grep { !length $Acme::PrettyCure::I18N::en::Lexicon{$_} }
            sort keys %Acme::PrettyCure::I18N::en::Lexicon
        ],
        [],
        'none empty'
    );
};

done_testing;
