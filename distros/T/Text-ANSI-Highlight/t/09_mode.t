use v5.16;
use warnings;
use utf8;

# The colors and the background are those of the test, not of the
# terminal which runs it
BEGIN { delete @ENV{qw(COLORTERM ANSICOLOR_RGB24 TERM_BGCOLOR)} }

use Test::More 0.98;

use lib 't/lib';
use Highlighters;

use Text::ANSI::Highlight;

my @highlighter = Highlighters::available();

# The mode by TERM_BGCOLOR: dark when its luminance is under 50.  It
# is a full color of Term::ANSIColor::Concise, and the luminance is
# the L of Lab.  The 216 colors and R,G,B without parentheses are not
# read.
subtest 'background_mode' => sub {
    my $mode = \&Text::ANSI::Highlight::background_mode;
    for ([ undef, 'light' ], [ '#282C34', 'dark' ], [ '#282c34', 'dark' ],
         [ '282C34', 'dark' ], [ '#FFFFFF', 'light' ], [ '#222', 'dark' ],
         [ '#EEE', 'light' ], [ 'rgb(40,44,52)', 'dark' ], [ '<black>', 'dark' ],
         [ '40,44,52', 'light' ], [ '000', 'light' ], [ '555', 'light' ],
         [ 'black', 'light' ], [ '# 28 2C 34', 'light' ], [ '', 'light' ]) {
        my($bg, $want) = @$_;
        local $ENV{TERM_BGCOLOR} = $bg;
        delete $ENV{TERM_BGCOLOR} unless defined $bg;
        is $mode->(), $want, 'TERM_BGCOLOR=' . ($bg // 'none');
    }
    # 50 is light
    { local $ENV{TERM_BGCOLOR} = '#777777'; is $mode->(), 'light', '50: light' }
    { local $ENV{TERM_BGCOLOR} = '#767676'; is $mode->(), 'dark', '49: dark' }
};

subtest 'the parameter' => sub {
    is(Text::ANSI::Highlight->new('pandoc')->mode, undef, 'not given');
    for my $m (qw(light dark)) {
        is(Text::ANSI::Highlight->new('pandoc', mode => $m)->mode, $m, "mode => $m");
    }
    ok !eval { Text::ANSI::Highlight->new('pandoc', mode => 'gray'); 1 }, 'gray dies';
    like $@, qr/mode/, 'gray: the message';
};

# The default style by the mode, and a style which is given in both
subtest 'the style' => sub {
    my $style = \&Text::ANSI::Highlight::skylighting::style;
    like $style->(undef, 'dark'), qr/hydrangea\.theme\z/, 'dark: hydrangea';
    like $style->(undef, 'light'), qr/ajisai\.theme\z/, 'light: ajisai';
    like $style->(undef), qr/ajisai\.theme\z/, 'no mode: ajisai';
    is $style->('haddock', 'dark'), 'haddock', 'a style in dark';
    like $style->(undef, 'dark', 16), qr/ajisai\.theme\z/, 'dark in 16 colors: ajisai';
    like $style->(undef, 'dark', 256), qr/hydrangea\.theme\z/, 'dark in 256 colors: hydrangea';
};

my @yaml = ([ yaml => "name: install tools # c\n" ]);

for my $name (grep { /pandoc|skylighting/ } @highlighter) {
    my $hl = sub {
        my $n = shift;
        (Text::ANSI::Highlight->new($name, ansicolor => $n, @_)->highlight(@yaml))[0];
    };
    subtest "$name: colors by the mode" => sub {
        for my $n (qw(24bit 16)) {
            my($dark, $ajisai, $haddock) = do {
                local $ENV{TERM_BGCOLOR} = '#FFFFFF';
                map { $hl->($n, style => $_) } qw(hydrangea ajisai haddock);
            };
            isnt $dark, $ajisai, "$n: hydrangea is not ajisai";
            # in 16 colors, those of the terminal, which are for its
            # background: ajisai on either
            my $default_dark = $n eq '16' ? $ajisai : $dark;
            {
                local $ENV{TERM_BGCOLOR} = '#282C34';
                is $hl->($n), $default_dark, "$n: dark by TERM_BGCOLOR";
                is $hl->($n, mode => 'light'), $ajisai, "$n: mode => light wins";
                is $hl->($n, style => 'haddock'), $haddock, "$n: a style in dark";
            }
            {
                local $ENV{TERM_BGCOLOR} = '#FFFFFF';
                is $hl->($n), $ajisai, "$n: light: ajisai";
                is $hl->($n, mode => 'dark'), $default_dark, "$n: mode => dark";
                is $hl->($n, mode => 'dark', style => 'hydrangea'), $dark, "$n: hydrangea when it is given";
            }
            is $hl->($n), $ajisai, "$n: no TERM_BGCOLOR: ajisai";
        }
    };
}

# The command
SKIP: {
    skip 'pandoc is not installed', 2 unless grep { $_ eq 'pandoc' } @highlighter;
    require File::Spec;
    require File::Temp;
    my $lib = File::Spec->rel2abs('lib');
    my $cmd = qq{$^X -I"$lib" } . File::Spec->rel2abs('script/ansihighlight');
    my $c = File::Temp->new(SUFFIX => '.c');
    print $c "int x = 1; /* c */\n";
    $c->flush;
    isnt `$cmd -w pandoc --ansicolor=24bit --mode=dark $c`,
         `$cmd -w pandoc --ansicolor=24bit --mode=light $c`, '--mode';
    system("$cmd --mode=gray $c >/dev/null 2>&1");
    is $? >> 8, 2, '--mode=gray is an error';
}

done_testing;
