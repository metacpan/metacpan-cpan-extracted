package Text::ANSI::Highlight::pandoc;

use v5.16;
use warnings;
use Text::ANSI::Highlight ();
use Text::ANSI::Highlight::skylighting ();
use Term::ANSIColor::Concise ();

# pandoc reads a Markdown text which has the code in fences, and writes
# it with the code in the colors of its language.  It has skylighting
# in it, and does not run the command.
#
# For the terminal (-t ansi), pandoc gives the 16 colors of it, the
# nearest ones to those of the style, and nothing else.  So the code is
# written in HTML, whose tokens have their classes, and is colored here
# by the colors of the style, in 256 or 24bit colors, by
# Term::ANSIColor::Concise.  The colors of pandoc are used for 16.
our @COMMAND = qw(pandoc -f markdown --wrap=none --preserve-tabs);

# The languages are those of skylighting
*language = \&Text::ANSI::Highlight::skylighting::language;

sub markdown { 1 }

# The style: the name of one of pandoc (pygments, haddock, ...), one of
# this module (ajisai), or a theme file of KDE, as those of skylighting.
# Set by Text::ANSI::Highlight for a call.  Without it, the default of
# this module, ajisai, not that of pandoc, pygments.
#
# The option is --syntax-highlighting in a new pandoc, and
# --highlight-style in an older one, which a new one still takes with a
# warning.  The one which worked is used again.
our $STYLE;
my @STYLE_OPTION = qw(--syntax-highlighting --highlight-style);

# The number of colors: 16, 256 or 24bit, or undef for those which
# Term::ANSIColor::Concise gives.  Set by Text::ANSI::Highlight for a
# call.
our $ANSICOLOR;

# The background: light or dark, which tells the default style.  Set
# by Text::ANSI::Highlight for a call.
our $MODE;

# Run pandoc for the terminal (ansi), with the style, or for HTML,
# whose colors are not those of pandoc
sub run {
    my($input, $format) = @_;
    $format //= 'ansi';
    $format eq 'ansi'
        or return Text::ANSI::Highlight::run([ @COMMAND, -t => $format ], $input);
    my $style = Text::ANSI::Highlight::skylighting::style($STYLE, $MODE, $ANSICOLOR);
    for my $option (@STYLE_OPTION) {
        my $out = Text::ANSI::Highlight::run(
            [ @COMMAND, -t => 'ansi', "$option=$style" ], $input) // next;
        @STYLE_OPTION = ($option);
        return $out;
    }
    undef;
}

# The paragraph between the code blocks.  A line of the code never
# looks like this in what pandoc writes: the code is indented.
my $SEPARATOR = 'TextANSIHighlightPandocSeparator';

# All the texts are given to pandoc at once, each in a fence of its
# own.  pandoc reads the fences by its parser of Markdown, so the code
# of one fence has nothing to do with that of the next.
sub highlight {
    my @code = @_;
    my @block = map {
        my($lang, $text) = @$_;
        # a fence longer than any in the text
        my $len = 3;
        $len < length($1) + 1 and $len = length($1) + 1 while $text =~ /(`{3,})/g;
        my $fence = '`' x $len;
        "$fence$lang\n$text" . ($text =~ /\n\z/ ? '' : "\n") . "$fence\n";
    } @code;
    my $input = join "\n$SEPARATOR\n\n", @block;
    ($ANSICOLOR // '') eq '16' ? _ansi($input, scalar @block)
                               : _html($input, scalar @block);
}

# The colors of pandoc for the terminal
sub _ansi {
    my($input, $n) = @_;
    my @none = (undef) x $n;
    my $out = run($input) // return @none;
    # the end of a hyperlink, which pandoc puts at the end
    $out =~ s/\e\]8;;\e\\//g;
    my @out = split /^\Q$SEPARATOR\E\n/m, $out, -1;
    @out == $n or return @none;
    # the code is indented by four columns
    map { Text::ANSI::Highlight::skylighting::clean(s/^ {4}//mgr) } @out;
}

# The colors of the style for the tokens of the HTML
sub _html {
    my($input, $n) = @_;
    my @none = (undef) x $n;
    my $spec = Text::ANSI::Highlight::skylighting::theme_spec($STYLE, $MODE)
        // return @none;
    my $out = run($input, 'html') // return @none;
    my @code = $out =~ m{<code\b[^>]*>(.*?)</code>}sg;
    @code == $n or return @none;
    local $Term::ANSIColor::Concise::RGB24 = $ANSICOLOR eq '24bit' ? 1 : 0
        if defined $ANSICOLOR;
    # a color which Concise does not take is no color of the block
    map { scalar eval { _color($_, $spec) } } @code;
}

# The colors which are made by Term::ANSIColor::Concise, for each of
# 256 and 24bit colors: its own cache is for one of them
my %CACHE;

my %ENTITY = (lt => '<', gt => '>', amp => '&', quot => '"', apos => "'");

sub _text {
    $_[0] =~ s{&(?:(\w+)|#(\d+)|#x([0-9a-fA-F]+));}{
        defined $1 ? $ENTITY{$1} // "&$1;" : chr(defined $2 ? $2 : hex $3)
    }ger;
}

# A code of the HTML in colors: each line is in a span of its own,
# with an anchor at the top, and the tokens of a line are spans of
# their classes.  undef when it has something else.
sub _color {
    my($html, $spec) = @_;
    my $cache = $CACHE{$Term::ANSIColor::Concise::RGB24 ? 1 : 0} //= {};
    local $Term::ANSIColor::Concise::NO_RESET_EL = 1;
    # the colors are asked for: NO_COLOR is for the program, as in 16
    # colors and by skylighting
    local $Term::ANSIColor::Concise::NO_COLOR = 0;
    # A token is put between the sequences of the color of its class,
    # which are made once for each, in the cache of Concise.  Concise
    # colors a text which has what ends a line for it, as a form feed,
    # by the line.
    my $paint = sub {
        my($s, $text) = @_;
        return $text if $text eq '' or not defined $s;
        return Term::ANSIColor::Concise::cached_ansi_color($cache, $s, $text)
            if $text =~ /[\e\0\n\x0b-\x0d\x{2028}\x{2029}]/;
        my($start, $end) = @{ $cache->{$s} //= [ Term::ANSIColor::Concise::ansi_pair($s) ] };
        $start . $text . $end;
    };
    my @line = map {
        s{\A<span id="[^"]*"><a [^>]*></a>(.*)</span>\z}{$1}s;
        my $line = '';
        while (/\G(?:<span class="(\w+)">([^<]*)<\/span>|([^<]+))/gc) {
            $line .= defined $1 ? $paint->($spec->{$1}, _text($2))
                                : $paint->($spec->{default}, _text($3));
        }
        (pos // 0) == length or return undef;
        $line;
    } split /\n/, $html, -1;
    join "\n", @line;
}

1;
