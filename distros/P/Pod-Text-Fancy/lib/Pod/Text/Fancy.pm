package Pod::Text::Fancy;
use v5.14;
use warnings;

our $VERSION = "0.03";

use parent 'Pod::Text';

use Carp;
use List::Util qw(max min);
use Text::ANSI::Fold qw(:constants);
use Text::VisualWidth::PP ();
use Term::ANSIColor::Concise qw(ansi_color ansi_color_24 ansi_code color_object);

# quotes: keep the quotes around C<> text.  An empty or missing spec
# means not decorated.
# adjust: added to the base color given by name.  wall: used only with
# option wall.  tint: background of C<> text and verbatim paragraphs.
# Saturation is multiplied, so that gray is kept as gray.
# color256: used when 24bit color is not available.  =s100=l93 always
# becomes the palest color of 6x6x6 other than white.  tint_gray is for
# a gray base color, which has no hue.
# A theme other than none has a table for each mode, light and dark,
# and each of them has one without base (plain) and one with it (base).
our %THEME = (
    none => {
        quotes   => 1,
    },
    quiet => {
        light => {
            # Attributes and gray only.
            plain => {
                head1    => q(D),
                head2    => q(D),
                head3    => q(I),
                head4    => q(I),
                bold     => q(D),
                italic   => q(I),
                tint     => q(L24),
                code     => q(K/${tint}),
                verbatim => q(K/${tint};E),
                link     => q(U),
                wall     => q(K/<gray97>),
                color256 => {
                    wall     => q(K/L25),
                },
            },
            base => {
                adjust   => q(=y45),
                head1    => q(${base}D),
                head2    => q(${base}D),
                head3    => q(${base}),
                head4    => q(${base}I),
                bold     => q(D),
                italic   => q(I),
                tint     => q(${base}*s50=l93),
                code     => q(L00/${tint}),
                file     => q(I),
                verbatim => q(/${tint};E),
                link     => q(U_${base}),
                wall     => q(/${base}*s50=l97),
                color256 => {
                    tint      => q(${base}=s100=l93),
                    tint_gray => q(L24),
                    wall      => q(/L25),
                },
            },
        },
        dark => {
            plain => {
                head1    => q(D),
                head2    => q(D),
                head3    => q(I),
                head4    => q(I),
                bold     => q(D),
                italic   => q(I),
                tint     => q(L04),
                code     => q(L25/${tint}),
                verbatim => q(/${tint};E),
                link     => q(U),
                wall     => q(/L00),
            },
            base => {
                adjust   => q(=y65),
                head1    => q(${base}D),
                head2    => q(${base}D),
                head3    => q(${base}),
                head4    => q(${base}I),
                bold     => q(D),
                italic   => q(I),
                tint     => q(${base}*s25=l19),
                code     => q(L25/${tint}),
                file     => q(I),
                verbatim => q(/${tint};E),
                link     => q(U_${base}),
                wall     => q(/${base}*s25=l10),
                color256 => {
                    tint     => q(L04),
                    wall     => q(/L00),
                },
            },
        },
    },
);

my %FANCY_OPTION = map { $_ => 1 } qw(theme mode colormap base wall);

my %LABEL = map { $_ => 1 }
    qw(head1 head2 head3 head4 bold italic code file verbatim link wall);

# The default theme is quiet.  Theme none does not decorate.  The mode
# is that of the background of the terminal, unless it is given.
sub new {
    my $class = shift;
    my %opt = @_;
    my %fancy = map { $_ => delete $opt{$_} } grep { exists $opt{$_} } keys %FANCY_OPTION;
    $fancy{colormap} //= {};
    $fancy{theme} //= q(quiet);
    $fancy{mode} //= background_mode();
    croak "Unknown mode: $fancy{mode}" unless $fancy{mode} =~ /\A(?:light|dark)\z/;
    my $theme = $THEME{$fancy{theme}} or croak "Unknown theme: $fancy{theme}";
    $theme = $theme->{$fancy{mode}}{defined $fancy{base} ? q(base) : q(plain)}
        if $theme->{$fancy{mode}};
    for my $label (keys %{$fancy{colormap}}) {
        croak "Unknown color label: $label" unless $LABEL{$label};
    }
    if (defined $fancy{base}) {
        $fancy{base} = "<$fancy{base}>" . ($theme->{adjust} // q())
            if $fancy{base} =~ /\A[A-Za-z]\w*\z/;
        # It has to take modifiers to make a tint.  Not in void context,
        # where ansi_color of Term::ANSIColor::Concise 3.07 dies on
        # Perl 5.38.
        eval { my $s = ansi_color("$fancy{base}=l50", q(x)); 1 }
            or croak "Invalid base color: $fancy{base}";
    } else {
        $fancy{base} = q();
    }
    $fancy{spec} = $theme;
    $fancy{gray} = $fancy{base} ne q() && _is_gray($fancy{base});
    $fancy{color} = $fancy{theme} ne q(none);
    $opt{quotes} //= q(none) unless $theme->{quotes};
    my $self = $class->SUPER::new(%opt);
    $self->{FANCY} = \%fancy;
    return $self;
}

# Mode of the background of the terminal, by TERM_BGCOLOR: dark when
# its luminance is less than 50; light otherwise, and when it is not set
# or not a full color of Term::ANSIColor::Concise.
sub background_mode {
    my $bg = $ENV{TERM_BGCOLOR} // return q(light);
    my $color = eval { color_object($bg) } or return q(light);
    $color->luminance < 50 ? q(dark) : q(light);
}

sub _is_gray {
    my ($r, $g, $b) = ansi_color_24(shift, q(x)) =~ /38;2;(\d+);(\d+);(\d+)/
        or return 1;
    return $r == $g && $g == $b;
}

# Color spec of $label in Term::ANSIColor::Concise notation, with
# ${base} and ${tint} expanded.  Empty if $label is not decorated.
sub color_spec {
    my ($self, $label) = @_;
    my $fancy = $self->{FANCY};
    my %spec = %{$fancy->{spec}};
    if (!$Term::ANSIColor::Concise::RGB24) {
        %spec = (%spec, %{$spec{color256} // {}});
        $spec{tint} = $spec{tint_gray} if $fancy->{gray} && defined $spec{tint_gray};
    }
    delete $spec{wall} unless $fancy->{wall};
    my $spec = $fancy->{colormap}{$label} // $spec{$label} // q();
    $spec =~ s/\$\{tint\}/$spec{tint} \/\/ q()/ge;
    $spec =~ s/\$\{base\}/$fancy->{base}/g;
    return $spec;
}

sub _decorates {
    my ($self, $label) = @_;
    return $self->{FANCY}{color} && $self->color_spec($label) ne q();
}

sub _paint {
    my ($self, $label, $text) = @_;
    return $text unless $self->_decorates($label);
    return ansi_color($self->color_spec($label), $text);
}

for my $n (1 .. 4) {
    my $method = "cmd_head$n";
    my $super = Pod::Text->can($method);
    no strict q(refs);
    *{$method} = sub {
        my ($self, $attrs, $text) = @_;
        $text =~ s/\s+\z//;
        $super->($self, $attrs, $self->_paint("head$n", $text));
    };
}

# Without color, fall back to Pod::Text (e.g. *italic*).
for my $pair ([ b => 'bold' ], [ i => 'italic' ], [ f => 'file' ]) {
    my ($code, $label) = @$pair;
    my $method = "cmd_$code";
    my $super = Pod::Text->can($method);
    no strict 'refs';
    *{$method} = sub {
        my $self = shift;
        return $super->($self, @_) unless $self->_decorates($label);
        return $self->_paint($label => $_[1]);
    };
}

sub cmd_c {
    my $self = shift;
    return $self->_paint(code => $self->SUPER::cmd_c(@_));
}

sub cmd_l {
    my $self = shift;
    return $self->_paint(link => $self->SUPER::cmd_l(@_));
}

sub cmd_verbatim {
    my ($self, $attrs, $text) = @_;
    return $self->SUPER::cmd_verbatim($attrs, $text) unless $self->_decorates(q(verbatim));
    $self->item if defined $$self{ITEM};
    return if $text =~ /^\s*$/;
    $text =~ s/\s*$//;
    # Paint from a column before the smallest indent of the paragraph.
    # A verbatim paragraph is indented by at least a column, so there is
    # always room for it.  Paint blank lines too, not to break the
    # background.
    my $indent = max(0, min(map { length } $text =~ /^(?!\h*$)( *)/mg) - 1);
    my $margin = q( ) x ($$self{MARGIN} + $indent);
    $text =~ s{^ {0,$indent}(.*)$}{$margin . $self->_paint(verbatim => $1)}mge;
    $self->output($text . "\n\n");
    return q();
}

# Width of run-in (and run-out) for Japanese line breaking.  A line may
# exceed the folding width by this much when prohibited characters are
# hung at its end.
# Paint the background of the whole page.  It has to be given again
# after every reset.  A line already filled to the right edge, that is
# verbatim, is left as it is there.
sub output {
    my $self = shift;
    return $self->SUPER::output(@_) unless $self->_decorates(q(wall));
    my $bg = ansi_code($self->color_spec(q(wall)));
    my $text = join q(), @_;
    $text =~ s{([^\n]*)\n}{
        my $line = $1;
        $line =~ s/\e\[K\e\[m\z//;
        $line =~ s/\e\[m(?:\e\[K)?/\e[m$bg/g;
        "$bg$line\e[K\e[m\n";
    }ge;
    return $self->SUPER::output($text);
}

sub runin { 4 }

# Wide characters written without spaces between words
sub InConcatScript {
    return <<"END";
+utf8::East_Asian_Width=Wide
+utf8::East_Asian_Width=Fullwidth
-utf8::Script=Hangul
END
}

sub InFullwidthPunctuation {
    return <<"END";
+utf8::East_Asian_Width=Wide
+utf8::East_Asian_Width=Fullwidth
&utf8::Punctuation
END
}

my $esc = qr/\e\[[\d;:]*[mK]/;

# Remove line breaks in the source in the same way as ansifold --refill,
# before Pod::Text turns them into spaces.  Escape sequences of
# decoration may sit next to the line break.
sub reformat {
    my $self = shift;
    local $_ = shift;
    s/\p{InFullwidthPunctuation}$esc*\K\h*\n\h*//g;
    s/\p{InConcatScript}$esc*\K\h*\n\h*(?=$esc*\p{InConcatScript})//g;
    return $self->SUPER::reformat($_);
}

sub wrap {
    my $self = shift;
    local $_ = shift;
    my $spaces = ' ' x $$self{MARGIN};
    my $width = $$self{opt_width} - $$self{MARGIN};
    if ($width <= 0) {
        $self->whine($self->line_count(), 'Margin is wider than the output width');
        $spaces = '';
        $width = $$self{opt_width};
    }
    state $fold = Text::ANSI::Fold->new(
        boundary  => 'space',
        linebreak => LINEBREAK_ALL,
        runin     => runin(),
        runout    => runin(),
    );
    my @lines = $fold->configure(width => $width)->text($_)->chops;
    # Spaces can be followed by escape sequences to close decoration.
    s/[ \t]+(?=(?:$esc|[ \t])*$)//g for @lines;
    my $output = join '', map { $spaces . $_ . "\n" } @lines;
    $output = $spaces unless @lines;
    $output =~ s/\s+$/\n\n/;
    return $output;
}

sub strip_format {
    my ($self, $text) = @_;
    $text =~ s/\e\[[\d;:]*[mK]//g;
    return $text;
}

# Copied from Pod::Text 6.1.1 item(), changing only how the length of
# the tag is measured: use the display width instead of length().
sub item {
    my ($self, $text) = @_;
    my $tag = $$self{ITEM};
    unless (defined $tag) {
        carp "Item called without tag";
        return;
    }
    undef $$self{ITEM};

    my $indent = $$self{INDENTS}[-1] // $$self{opt_indent};
    my $margin = ' ' x $$self{opt_margin};
    my $tag_length = Text::VisualWidth::PP::width($self->strip_format($tag));
    my $fits = ($$self{MARGIN} - $indent >= $tag_length + 1);

    if (!$text || $text =~ /^\s+$/ || !$fits) {
        my $realindent = $$self{MARGIN};
        $$self{MARGIN} = $indent;
        my $output = $self->reformat($tag);
        $output =~ s/^$margin /$margin:/ if ($$self{opt_alt} && $indent > 0);
        $output =~ s/\n*$/\n/;
        $output .= "\n" if $text && $text =~ /^\s*$/;
        $self->output($output);
        $$self{MARGIN} = $realindent;
        $self->output($self->reformat($text)) if ($text && $text =~ /\S/);
    } else {
        my $space = ' ' x $indent;
        $space =~ s/^$margin /$margin:/ if $$self{opt_alt};
        $text = $self->reformat($text);
        $text =~ s/^$margin /$margin:/ if ($$self{opt_alt} && $indent > 0);
        my $tagspace = ' ' x $tag_length;
        $text =~ s/^($space)$tagspace/$1$tag/ or warn "Bizarre space in item";
        $self->output($text);
    }
}

1;
__END__

=encoding utf-8

=head1 NAME

Pod::Text::Fancy - Format POD for the terminal, with Japanese line breaking and decoration

=head1 SYNOPSIS

    perldoc -o fancy Some::Module
    perldoc -o fancy -w base:RebeccaPurple Some::Module

    # in multiple columns
    MANWIDTH=80 MANPAGER=nup PERLDOC=-ofancy perldoc perljp

    use Pod::Text::Fancy;
    my $parser = Pod::Text::Fancy->new(width => 80, mode => 'dark');
    $parser->parse_from_file('file.pod');

=head1 DESCRIPTION

B<Pod::Text::Fancy> is a subclass of L<Pod::Text> for reading POD
written in Japanese and other languages with wide characters.

=begin html

<p><img width="1000" src="https://raw.githubusercontent.com/tecolicom/Pod-Text-Fancy/main/images/perldoc.png"></p>

=end html

It differs from Pod::Text in the following.

=over 4

=item Folding by display width

Text is folded by L<Text::ANSI::Fold>, which counts the display width of
wide characters (Japanese, Chinese, Korean) as two columns.  Japanese
text is broken according to its line breaking rules: prohibited
characters such as C<。> and C<」> are not placed at the start of a
line, but hung at the end of the previous line.  A hung line may exceed
the given width by up to 4 columns.  The width is the desired length of
a line, and the hung characters stick out of it like a period written in
the margin of manuscript paper.

=item Line breaks between wide characters

Line breaks in the source between two wide characters, and after wide
punctuation such as C<。>, are removed, instead of being turned into a
space.  Other line breaks next to Hangul are turned into a space, because
Korean words are separated by spaces.

=item Width of item tags

The tag of C<=item> is measured by display width.

=item Decoration

The output is decorated by a theme.  The default theme C<quiet> uses
no color: C<=head1>, C<=head2> and C<BE<lt>E<gt>> text are bold,
C<=head3>, C<=head4> and C<IE<lt>E<gt>> text are italic,
C<CE<lt>E<gt>> text and verbatim paragraphs are on gray, and links
are underlined.  When option B<base> is given, it uses the color for
headings, like L<App::mdee>, and its tint for backgrounds.  Theme
C<none> does not decorate, and the output looks the same as that of
Pod::Text except for the above.

The colors are for a light or a dark terminal, by option B<mode>, which
follows the background of the terminal by default.

The background of a verbatim paragraph starts one column before the
smallest indent of its lines.  The text is not moved.

=back

=head1 MULTI-COLUMN VIEW

Use L<nup|App::nup> as the pager to read a long document in multiple
columns on a wide terminal.  These settings give a display like the
screenshot above:

    export PERLDOC='-o fancy -w base:RebeccaPurple'
    export MANWIDTH=80
    export MANPAGER='nup -AL --runlen=0'
    perldoc perljp

C<MANWIDTH> and C<MANPAGER> are used by L<man(1)> too.  Option B<-L>
puts all the pages in one row, which is scrolled sideways, and B<-A>
disables pages when the terminal has room for only one column.
B<--runlen=0> is given because lines are already folded by this module.

C<MANWIDTH> is necessary, because the default is the width of the whole
terminal, not of a column.  A line may exceed it by up to 4 columns.  If
some lines are folded again in a column, use a smaller value such as 78.

The keys to move by columns, which B<-L> sets up, need L<less(1)> 661 or
later.  On macOS and Linux, C<brew install tecolicom/tap/app-nup>
installs B<nup> together with a version of B<less> customized for it,
which keeps the columns aligned with the edge of the screen when
scrolled sideways, and shows the whole page that has a match when
searched.  See L<App::nup/LESS INTEGRATION>.

=head1 OPTIONS

In addition to the options of L<Pod::Text>, the following are accepted.
With L<perldoc>, give them by the B<-w> option, as in C<-w mode:dark>.

=over 4

=item B<theme> => C<quiet> | C<none>

Theme of decoration.  Default is C<quiet>.  An unknown theme is an
error.

=item B<mode> => C<light> | C<dark>

Colors for a light or a dark terminal.  By default, it is C<dark> when
the luminance of C<TERM_BGCOLOR> is less than 50, and C<light>
otherwise, or when C<TERM_BGCOLOR> is not set or not understood.
C<TERM_BGCOLOR> is a full color of L<Term::ANSIColor::Concise>, such as
C<#RRGGBB>, C<#RGB> or C<rgb(R,G,B)>, and the luminance is that of
L<Term::ANSIColor::Concise::Color>.  It can be set by
L<Getopt::EX::termcolor>:

    export TERM_BGCOLOR=`perl -MGetopt::EX::termcolor=bgcolor -e bgcolor`

An unknown mode is an error.

=item B<base> => I<color>

Base color.  Headings are in this color, and C<CE<lt>E<gt>> text and
verbatim paragraphs have the same background of its tint.  Links have an
underline of this color, if the terminal supports it.  Default is none.
Without it, the background of C<CE<lt>E<gt>> text and verbatim
paragraphs is light gray, or dark gray in mode C<dark>.

On a terminal without 24bit color, the tint is the palest of the 256
colors other than white, or dark gray in mode C<dark>.  24bit color is
used when C<COLORTERM> is C<truecolor>; see
L<Term::ANSIColor::Concise/ENVIRONMENT>.

A color name, such as C<RebeccaPurple>, is adjusted to the brightness
for the mode (C<=y45> for light and C<=y65> for dark).  Anything else,
such as C<< <RebeccaPurple>=y40 >>, is used as is in
L<Term::ANSIColor::Concise> notation.  An invalid color is an error.

=item B<wall> => I<bool>

Paint the background of the whole page with a tint of the base color,
or with gray without B<base>.  Default is false.  With perldoc, give
C<-w wall>.  Label C<wall> in B<colormap> works without this option.

=item B<colormap> => { I<label> => I<spec>, ... }

Override the decoration of each label.  I<spec> is explained in
L</COLOR SPEC>.  With perldoc, give C<-w colormap:I<label>=I<spec>>,
which can be repeated.  An empty spec means no decoration.  An unknown
label is an error.  Theme C<none> ignores the colormap.

These are the specs of theme C<quiet>.  Without B<base>:

    label      light          dark
    -----      -----          ----
    head1      D              D
    head2      D              D
    head3      I              I
    head4      I              I
    bold       D              D
    italic     I              I
    code       K/${tint}      L25/${tint}
    file
    verbatim   K/${tint};E    /${tint};E
    link       U              U
    wall       K/<gray97>     /L00

    ${tint}    L24            L04

With B<base>:

    label      light                dark
    -----      -----                ----
    head1      ${base}D             ${base}D
    head2      ${base}D             ${base}D
    head3      ${base}              ${base}
    head4      ${base}I             ${base}I
    bold       D                    D
    italic     I                    I
    code       L00/${tint}          L25/${tint}
    file       I                    I
    verbatim   /${tint};E           /${tint};E
    link       U_${base}            U_${base}
    wall       /${base}*s50=l97     /${base}*s25=l10

    ${tint}    ${base}*s50=l93      ${base}*s25=l19

C<link> is the text of C<LE<lt>E<gt>>.

=item B<quotes>

Same as Pod::Text, but the default is C<none> with the themes other
than C<none>, which decorate C<CE<lt>E<gt>> text.

=back

=head1 COLOR SPEC

Decoration is written in the notation of L<Term::ANSIColor::Concise>.
This is the part of it used in the themes:

    D  I  U         bold, italic, underline
    R  G  B  K ...  red, green, blue, black ...
    L00 .. L25      gray scale from black to white
    <Coral>         color name
    /               the color after it is for the background
    _               the color after it is for the underline
    E               paint the background to the end of line
    ;               separator, does nothing

In addition, these are replaced by the colors of the theme:

    ${base}         base color
    ${tint}         background color made from the base color

A color name and C<${base}> can be adjusted by modifiers after it:

    =y50            set luminance (perceived brightness) to 50
    =l97            set lightness to 97; 0 is black and 100 is white
    =s100           set saturation to 100; 0 is gray
    *s50            multiply saturation by 50%

Modifiers are applied from left to right.  So these specs are read as:

    ${base}D            bold, in the base color
    U_${base}           underline in the base color
    /${tint};E          on the tint, painted to the end of line
    /${base}*s50=l97    on the base color with a half of saturation
                        and the lightness of 97, that is almost
                        white with a slight hue of it

On the command line, quote them from the shell:

    perldoc -o fancy -w 'colormap:head1=${base}DU' Some::Module
    perldoc -o fancy -w 'colormap:wall=K/<Coral>*s50=l95' Some::Module

=head1 METHODS

=over 4

=item B<color_spec>(I<label>)

Returns the color spec of I<label>, with C<${base}> and C<${tint}>
expanded.

=item B<runin>

Returns the width of run-in, 4.  A line can exceed the width by this
much.

=back

=head1 BUGS

All text is folded by L<Text::ANSI::Fold>, and Japanese line breaking
rules also apply to ASCII punctuation, so C<%hash> or C<:name> may be
split, and a line may exceed the width, which Pod::Text does not do.

Verbatim paragraphs are not folded, as in Pod::Text.

=head1 SEE ALSO

L<Pod::Perldoc::ToFancy>,
L<Pod::Text>, L<Pod::Text::Termcap>, L<Pod::Text::Color>,
L<Pod::Perldoc::ToTerm>,
L<Text::ANSI::Fold>, L<Term::ANSIColor::Concise>,
L<App::nup>, L<App::mdee>

=head1 AUTHOR

Kazumasa Utashiro

=head1 LICENSE

Copyright © 2026 Kazumasa Utashiro.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=cut
