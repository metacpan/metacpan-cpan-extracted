package Text::ANSI::Highlight::skylighting;

use v5.16;
use warnings;
use Text::ANSI::Highlight ();
use File::Share ();
use JSON::PP ();
use Term::ANSIColor::Concise ();

# skylighting, the highlighter of pandoc, as a command.  The number of
# colors, the style and the language are given after it (-C, -S or -t,
# and -s).
our @COMMAND = qw(skylighting -f ansi -r);

# The number of colors: 16, 256 or 24bit, or undef for 256, or 24bit
# when Term::ANSIColor::Concise gives them.  Set by
# Text::ANSI::Highlight for a call.
our $ANSICOLOR;

sub color_option {
    my $n = $ANSICOLOR
        // ($Term::ANSIColor::Concise::RGB24 ? '24bit' : 256);
    ('-C', $n eq '24bit' ? 'true' : $n);
}

# The style: the name of one of skylighting (pygments, haddock, ...),
# one of this module (ajisai), or a theme file of KDE.  Set by
# Text::ANSI::Highlight for a call.
our $STYLE;
our $DEFAULT_STYLE = 'ajisai';

# The background: light or dark.  The default style of pandoc and
# skylighting is hydrangea on a dark one.  Set by
# Text::ANSI::Highlight for a call.
our $MODE;
our $DEFAULT_DARK_STYLE = 'hydrangea';

# The styles of this module are the theme files in the directory theme
# of its share directory: ajisai is pygments without the colors which
# are yellow in the 16 colors of the terminal.  hydrangea, the English
# name of ajisai, is ajisai in light colors, for a dark background: the
# luminance of each color is 80, the hue kept (=y80 of
# Term::ANSIColor::Concise).  The theme file of a style of this module,
# or undef
sub theme {
    my $name = shift;
    return undef if $name =~ m{[/.]};
    my $file = eval {
        File::Share::dist_file('Text-ANSI-Highlight', "theme/$name.theme");
    };
    defined $file && -f $file ? $file : undef;
}

# The style to give to the command: the default one of the mode (light
# or dark) without a style, and the theme file for a style of this
# module.  In 16 colors, the default is that of light on either: they
# are the colors of the terminal, which are for its background, and the
# light colors of the style for dark are all gray in them.
sub style {
    my($style, $mode, $ansicolor) = @_;
    $style //= (($mode // '') eq 'dark' and ($ansicolor // '') ne '16')
        ? $DEFAULT_DARK_STYLE : $DEFAULT_STYLE;
    theme($style) // $style;
}

# A style is a file when it has a slash or a dot, or is one
sub style_is_file { $_[0] =~ m{[/.]} or -f $_[0] }

sub style_option {
    my $style = style($STYLE, $MODE, $ANSICOLOR);
    style_is_file($style) ? ('-t', $style) : ('-S', $style);
}

# The classes of the tokens in the HTML of skylighting, and their names
# in a theme
our %TOKEN = qw(
    kw Keyword      dt DataType     dv DecVal       bn BaseN
    fl Float        ch Char         st String       co Comment
    ot Other        al Alert        fu Function     er Error
    wa Warning      cn Constant     sc SpecialChar  vs VerbatimString
    ss SpecialString im Import      va Variable     cf ControlFlow
    op Operator     bu BuiltIn      ex Extension    pp Preprocessor
    at Attribute    do Documentation an Annotation  cv CommentVar
    in Information
);

# The colors of a style for each token, in the specs of
# Term::ANSIColor::Concise, by the class of the token: #rrggbb, with
# /#rrggbb for the background, and D, I and U for bold, italic and
# underline.  A token of no color is not there.  "default" is the color
# of the text out of the tokens, and "background" that of the theme,
# which is the background of every token which has none of its own, as
# pandoc does.  undef for a style which is not there.
#
# A theme file is read, and a style of pandoc is printed by it.
my %SPEC;
sub theme_spec {
    my $style = style(@_);
    $SPEC{$style} //= do {
        my $json = style_is_file($style)
            # not by <>: ARGV is that of the program
            ? do { my $fh; open($fh, '<', $style) ? do { local $/; <$fh> } : undef }
            : Text::ANSI::Highlight::run(
                [ qw(pandoc), "--print-highlight-style=$style" ], '');
        my $theme = defined $json && eval { JSON::PP::decode_json($json) };
        ref $theme eq 'HASH' ? _spec($theme) : 0;
    } || undef;
}

# A color of a theme: #RRGGBB, or #AARRGGBB as KDE writes it, whose
# alpha is not used, as by pandoc.  undef for another.
sub _rgb {
    my $c = shift // return undef;
    $c =~ s/\A#[0-9a-f]{2}(?=[0-9a-f]{6}\z)/#/i;
    $c =~ /\A#[0-9a-f]{6}\z/i ? $c : undef;
}

sub _spec {
    my $theme = shift;
    my $bg = _rgb($theme->{'background-color'});
    my $spec = sub {
        my($s, $bg) = @_;
        my $fg = _rgb($s->{'text-color'}) // '';
        $bg = _rgb($s->{'background-color'}) // $bg // '';
        my $attr = join '', map { $s->{$_->[0]} ? $_->[1] : () }
            [ bold => 'D' ], [ italic => 'I' ], [ underline => 'U' ];
        my $spec = $fg . ($bg ne '' ? "/$bg" : '') . $attr;
        $spec ne '' ? $spec : undef;
    };
    my $styles = $theme->{'text-styles'};
    $styles = {} unless ref $styles eq 'HASH';
    my %spec = (
        background => $bg,
        default => $spec->({ 'text-color' => $theme->{'text-color'} }, $bg),
    );
    for my $class (keys %TOKEN) {
        my $s = $styles->{$TOKEN{$class}};
        ref $s eq 'HASH' or next;
        $spec{$class} = $spec->($s, $bg) // next;
    }
    \%spec;
}

# The languages of skylighting 0.15 (pandoc --list-highlight-languages,
# pandoc 3.14).  A language is given to the command only when it is
# here: the command takes time to look for one it does not know.
my %LANGUAGE = map { $_ => 1 } qw(
    abc abnf actionscript ada agda apache asciidoc asn1 asp ats awk bash
    bibtex boo c cabal changelog clojure cmake cobol coffee coldfusion
    comments commonlisp context cpp crystal cs css csv curry d dart
    debiancontrol default desktop diff djangotemplate dockerfile dosbat
    dot doxygen doxygenlua dtd eiffel elixir elixireex elixirheex elm
    email erlang fasm fortranfixed fortranfree fsharp gap gcc gdscript
    gleam glsl gnuassembler go gpr graphql groovy haml hamlet haskell
    haxe html idl idris ini isocpp j java javadoc javascript
    javascriptreact jinja jira json jsp julia k kotlin latex lex
    lilypond literatecurry literatehaskell llvm logfile lua m4 makefile
    mandoc mathematica matlab maxima mediawiki mermaid meson metafont
    mips modelines modula2 modula3 monobasic mustache nasm nginx nim
    ninja nix noweb objectivec objectivecpp ocaml ocamllex ocamlyacc
    octave odin opencl orgmode pascal perl php pike postscript povray
    powershell prolog protobuf pure purebasic purescript python q qml
    quarto r racket raku rdoc relaxng relaxngcompact rest rhtml
    rmarkdown roff rtf ruby rust sas sass scala scheme sci scss sed sgml
    sml sparql spdxcomments sql sqlmysql sqlpostgresql stan stata swift
    systemverilog tcl tcsh terraform texinfo textile tlaplus todo toml
    typescript typst verilog vhdl vue xml xorg xslt xul yacc yaml zig
    zsh
);

sub language { $LANGUAGE{$_[0]} ? $_[0] : undef }

# The text around the code of a Markdown text is colored
sub markdown { 1 }

# The sequences of skylighting which do nothing: \e[22;23;24m after
# every reset, and a reset where there is no color to reset, at the
# top of a line or after another reset, with text between them or not.
# skylighting resets after every word, colored or not.  The sequences
# next to each other are put in one, as skylighting gives them in 24bit
# colors: in 256 colors, the color and the attributes are in sequences
# of their own.  A reset is not put in the next one: it ends a token.
sub clean {
    local $_ = shift;
    s/\e\[0m\K\e\[22;23;24m//g;
    1 while s/(?:^|\e\[0m)[^\e\n]*\K\e\[0m//mg;
    1 while s/\e\[(?!0m)([\d;]+)m\e\[([\d;]+)m/\e[$1;$2m/g;
    $_;
}

# The command runs once for each text.
sub highlight {
    map {
        my($lang, $text) = @$_;
        my $out = Text::ANSI::Highlight::run(
            [ @COMMAND, color_option(), style_option(), '-s', $lang ], $text);
        defined $out ? clean($out) : undef;
    } @_;
}

1;
