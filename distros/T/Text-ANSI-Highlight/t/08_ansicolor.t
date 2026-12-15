use v5.16;
use warnings;
use utf8;

# The colors are those of the terminal of the test, not of the one
# which runs it
BEGIN { delete @ENV{qw(COLORTERM ANSICOLOR_RGB24 TERM_BGCOLOR)} }

use Test::More 0.98;

use lib 't/lib';
use Highlighters;

use Text::ANSI::Highlight;
use Term::ANSIColor::Concise ();

my @highlighter = Highlighters::available();

subtest 'the parameter' => sub {
    is(Text::ANSI::Highlight->new('pandoc')->ansicolor, undef, 'not given');
    for my $n (qw(16 256 24bit)) {
        is(Text::ANSI::Highlight->new('pandoc', ansicolor => $n)->ansicolor, $n, "ansicolor => $n");
    }
    for my $n (qw(8 true)) {
        ok !eval { Text::ANSI::Highlight->new('pandoc', ansicolor => $n); 1 }, "$n dies";
        like $@, qr/ansicolor/, "$n: the message";
    }
};

# The colors of a theme for each token, by the names of the classes of
# the HTML of pandoc, in the specs of Term::ANSIColor::Concise
subtest 'theme_spec' => sub {
    my $spec = \&Text::ANSI::Highlight::skylighting::theme_spec;
    my $ajisai = $spec->('ajisai');
    ok $ajisai, 'ajisai';
    is $ajisai->{at}, '#a020a0', 'attribute';
    is $ajisai->{pp}, '#a020a0', 'preprocessor';
    is $ajisai->{co}, '#60a0b0I', 'comment, italic';
    is $ajisai->{kw}, '#007020D', 'keyword, bold';
    is $ajisai->{background}, undef, 'no background';
    is $spec->('nosuchstyle'), undef, 'a style which is not there';

    # every class has its name in the theme
    no warnings 'once';
    my %name = %Text::ANSI::Highlight::skylighting::TOKEN;
    is scalar(keys %name), 29, 'the classes';
    my $file = Text::ANSI::Highlight::skylighting::theme('ajisai');
    my $json = do { local(@ARGV, $/) = $file; <> };
    is_deeply [ grep { $json !~ /"\Q$_\E":/ } sort values %name ], [],
        'the names are those of a theme';

    SKIP: {
        skip 'pandoc is not installed', 3 unless grep { $_ eq 'pandoc' } @highlighter;
        my $tango = $spec->('tango');
        is $tango->{background}, '#f8f8f8', 'tango: the background';
        is $tango->{kw}, '#204a87/#f8f8f8D', 'tango: on the background';
        is $spec->($file)->{at}, '#a020a0', 'a theme file';
    }
};

my $plain = sub { $_[0] =~ s/\e\[[\d;:]*m//gr };
my @code = (
    [ c    => "#include <stdio.h>\nint main() { return 0; } /* a\n b */\n" ],
    [ yaml => "name: install tools\ndescription: 'the tools' # c\n" ],
    [ perl => qq{my \$s = "<a & 'b'>";\tprint \$s;   \n\nprint 1;} ],
);

for my $name (grep { /pandoc|skylighting/ } @highlighter) {
    my $hl = sub { Text::ANSI::Highlight->new($name, @_)->highlight(@code) };
    subtest "$name: ansicolor" => sub {
        my @out = $hl->(ansicolor => '24bit');
        # the attributes can follow the color, as skylighting puts them
        my $more = qr/(?:;[\d;]*)?/;
        like $out[1], qr/\e\[38;2;160;32;160${more}m install tools/, '24bit: a value of YAML';
        like $out[0], qr/\e\[38;2;160;32;160${more}m#include/, '24bit: the preprocessor';
        like $out[0], qr/\e\[38;2;96;160;176;(?:[\d;]*;)?3${more}m\/\* a/,
            '24bit: the comment, italic';
        is_deeply [ map { $plain->($_) } @out ], [ map { $_->[1] } @code ],
            '24bit: the text is the same';

        @out = $hl->(ansicolor => 256);
        like "@out", qr/\e\[38;5;/, '256';
        unlike "@out", qr/\e\[38;2;/, '256: not 24bit';
        # one sequence for a token, as in 24bit: skylighting gives the
        # color and the attributes in sequences of their own.  A reset,
        # which ends a token, can be before it.
        unlike "@out", qr/\e\[(?!0?m)[\d;]+m\e\[[\d;]+m/, '256: one sequence';
        is_deeply [ map { $plain->($_) } @out ], [ map { $_->[1] } @code ],
            '256: the text is the same';

        @out = $hl->(ansicolor => 16);
        unlike "@out", qr/\e\[[\d;]*38;/, '16: not 256 nor 24bit';
        like "@out", qr/\e\[3[0-7];/, '16: the colors';
        is_deeply [ map { $plain->($_) } @out ], [ map { $_->[1] } @code ],
            '16: the text is the same';

        {
            local $Term::ANSIColor::Concise::RGB24 = 1;
            like(($hl->())[1], qr/\e\[38;2;/, 'not given: 24bit by Concise');
        }
        {
            local $Term::ANSIColor::Concise::RGB24 = 0;
            like(($hl->())[1], qr/\e\[38;5;/, 'not given: 256 by Concise');
        }

        # the colors which are kept are not mixed
        like(($hl->(ansicolor => '24bit'))[1], qr/\e\[38;2;/, 'again 24bit');
        like(($hl->(ansicolor => 256))[1], qr/\e\[38;5;/, 'again 256');
        like(($hl->(ansicolor => '24bit'))[1], qr/\e\[38;2;/, 'and 24bit');

        @out = $hl->(style => 'tango', ansicolor => '24bit');
        like "@out", qr/48;2;248;248;248/, 'tango: the background';
        @out = $hl->(style => 'tango', ansicolor => '24bit', background => 0);
        unlike "@out", qr/48;/, 'tango: background => 0';

        is_deeply [ $hl->(style => 'nosuchstyle', ansicolor => '24bit') ],
            [ (undef) x @code ], 'a style which is not there';
    };
}

# A block of a language which pandoc does not know is not colored, and
# the others are as they are
SKIP: {
    skip 'pandoc is not installed', 1 unless grep { $_ eq 'pandoc' } @highlighter;
    no warnings 'once';
    local $Text::ANSI::Highlight::pandoc::ANSICOLOR = '24bit';
    local $Text::ANSI::Highlight::pandoc::STYLE;
    my @out = Text::ANSI::Highlight::pandoc::highlight(
        $code[0], [ nosuchlanguage => "a <b>\n" ], $code[1]);
    is scalar(@out), 3, 'three';
    is $plain->($out[1] // ''), "a <b>", 'not known: the text';
    unlike $out[1] // '', qr/\e/, 'not known: no color';
    like $out[2], qr/\e\[38;2;160;32;160m install tools/, 'the next one';
}

# A token is the text between the sequences of the color of its class,
# as Term::ANSIColor::Concise puts them, and a character which ends a
# line for Concise (form feed) ends the color as it does
SKIP: {
    skip 'pandoc is not installed', 3 unless grep { $_ eq 'pandoc' } @highlighter;
    my $hl = Text::ANSI::Highlight->new('pandoc', ansicolor => '24bit');
    my $concise = sub {
        local $Term::ANSIColor::Concise::RGB24 = 1;
        local $Term::ANSIColor::Concise::NO_RESET_EL = 1;
        local $Term::ANSIColor::Concise::NO_COLOR = 0;
        Term::ANSIColor::Concise::cached_ansi_color({}, @_);
    };
    my($out) = $hl->highlight([ c => "int x; /* a\fb */\n" ]);
    is $out, $concise->('#902000', 'int') . ' x' . $concise->('#666666', ';') . ' '
        . $concise->('#60a0b0I', "/* a\fb */") . "\n", 'as by Concise';
    like $out, qr/\e\[m\f\e\[/, 'form feed: the color ends and starts again';
    is $plain->($out), "int x; /* a\fb */\n", 'form feed: the text is the same';
}

# NO_COLOR of Term::ANSIColor::Concise is not for this module: the
# colors are asked for, as in 16 colors and by skylighting
SKIP: {
    skip 'pandoc is not installed', 2 unless grep { $_ eq 'pandoc' } @highlighter;
    local $Term::ANSIColor::Concise::NO_COLOR = 1;
    for my $n (qw(24bit 256)) {
        my($out) = Text::ANSI::Highlight->new('pandoc', ansicolor => $n)->highlight($code[1]);
        like $out // '', qr/\e\[38;/, "NO_COLOR of Concise: $n";
    }
}

# A theme whose colors are #AARRGGBB, as KDE writes them: the alpha is
# not used, as by pandoc.  A broken theme is not colored, and does not
# die.
SKIP: {
    skip 'pandoc is not installed', 4 unless grep { $_ eq 'pandoc' } @highlighter;
    require File::Temp;
    require JSON::PP;
    my $file = Text::ANSI::Highlight::skylighting::theme('ajisai');
    my $json = JSON::PP::decode_json(do { local(@ARGV, $/) = $file; <> });
    $json->{'text-styles'}{Attribute}{'text-color'} = '#ffa020a0';
    $json->{'text-styles'}{Comment}{'text-color'} = 'red';
    my $theme = File::Temp->new(SUFFIX => '.theme');
    print $theme JSON::PP::encode_json($json);
    $theme->flush;
    my $out;
    ok eval { ($out) = Text::ANSI::Highlight->new('pandoc', style => "$theme",
                  ansicolor => '24bit')->highlight($code[1]); 1 }, '#AARRGGBB: does not die';
    like $out // '', qr/\e\[38;2;160;32;160m install tools/, '#AARRGGBB: the color';

    my $broken = File::Temp->new(SUFFIX => '.theme');
    print $broken '{"text-styles": "none"}';
    $broken->flush;
    my @out;
    ok eval { @out = Text::ANSI::Highlight->new('pandoc', style => "$broken",
                  ansicolor => '24bit')->highlight($code[1]); 1 }, 'a broken theme: does not die';
    is_deeply \@out, [ undef ], 'a broken theme: not colored';
}

# The command
SKIP: {
    skip 'pandoc is not installed', 3 unless grep { $_ eq 'pandoc' } @highlighter;
    require File::Spec;
    require File::Temp;
    my $lib = File::Spec->rel2abs('lib');
    my $cmd = qq{$^X -I"$lib" } . File::Spec->rel2abs('script/ansihighlight');
    my $c = File::Temp->new(SUFFIX => '.c');
    print $c "int x = 1; /* c */\n";
    $c->flush;
    like `$cmd -w pandoc --ansicolor=24bit $c`, qr/\e\[38;2;/, '--ansicolor=24bit';
    unlike `$cmd -w pandoc --ansicolor=16 $c`, qr/\e\[[\d;]*38;/, '--ansicolor=16';
    system("$cmd --ansicolor=8 $c >/dev/null 2>&1");
    is $? >> 8, 2, '--ansicolor=8 is an error';
}

done_testing;
