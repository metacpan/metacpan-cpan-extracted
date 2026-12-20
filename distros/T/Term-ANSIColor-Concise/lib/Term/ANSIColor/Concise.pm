# -*- indent-tabs-mode: nil -*-

package Term::ANSIColor::Concise;

our $VERSION = "3.09";

use v5.14;
use warnings;
use utf8;

use Exporter 'import';
our @EXPORT      = qw();
our @EXPORT_OK   = qw(
    ansi_color ansi_color_24 ansi_code ansi_pair csi_code csi_report
    cached_ansi_color color_object
    map_256_to_6 map_to_256
    );
our %EXPORT_TAGS = (all => [ @EXPORT_OK ]);

use Carp;
use Data::Dumper;
$Data::Dumper::Sortkeys = 1;
use List::Util qw(min max first);

use Term::ANSIColor::Concise::Transform qw(transform $mod_re);

use Term::ANSIColor::Concise::Color;
use constant Color => q(Term::ANSIColor::Concise::Color);

our $NO_NO_COLOR   //= $ENV{ANSICOLOR_NO_NO_COLOR};
our $NO_COLOR      //= !$NO_NO_COLOR && defined $ENV{NO_COLOR};
our $RGB24         //= $ENV{ANSICOLOR_RGB24}
    // (($ENV{COLORTERM} // '') =~ /\A(?:truecolor|24bit)\z/ ? 1 : 0);
our $LINEAR_256    //= $ENV{ANSICOLOR_LINEAR_256};
our $LINEAR_GRAY   //= $ENV{ANSICOLOR_LINEAR_GRAY};
our $NO_RESET_EL   //= $ENV{ANSICOLOR_NO_RESET_EL};
our $SPLIT_ANSI    //= $ENV{ANSICOLOR_SPLIT_ANSI};
our $NO_CUMULATIVE //= $ENV{ANSICOLOR_NO_CUMULATIVE};

my @nonlinear = do {
    map { ( $_->[0] ) x $_->[1] } (
        [ 0, 75 ], #   0 ..  74
        [ 1, 40 ], #  75 .. 114
        [ 2, 40 ], # 115 .. 154
        [ 3, 40 ], # 155 .. 194
        [ 4, 40 ], # 195 .. 234
        [ 5, 21 ], # 235 .. 255
    );
};

sub map_256_to_6 {
    use integer;
    my $i = shift;
    if ($LINEAR_256) {
        5 * $i / 255;
    } else {
        # ( $i - 35 ) / 40;
        $nonlinear[$i];
    }
}

sub map_to_256 {
    my($base, $i) = @_;
    if    ($i == 0)     { 0 }
    elsif ($base ==  6) { $i * 40 + 55 }
    elsif ($base == 12) { $i * 20 + 35 }
    elsif ($base == 24) { $i * 10 + 25 }
    else  { die }
}

sub ansi256_number {
    my $code = shift;
    my($r, $g, $b, $gray);
    if ($code =~ /^([0-5])([0-5])([0-5])$/) {
        ($r, $g, $b) = ($1, $2, $3);
    }
    elsif (my($n) = $code =~ /^L(\d+)/i) {
        $n > 25 and croak "Color spec error: $code.";
        if ($n == 0 or $n == 25) {
            $r = $g = $b = $n / 5;
        } else {
            $gray = $n - 1;
        }
    }
    else {
        croak "Color spec error: $code.";
    }
    defined $gray ? ($gray + 232) : ($r*36 + $g*6 + $b + 16);
}

sub rgb24_number {
    use integer;
    my($rx, $gx, $bx) = @_;
    my($r, $g, $b, $gray);
    if ($rx != 0 and $rx != 255 and $rx == $gx and $rx == $bx) {
        if ($LINEAR_GRAY) {
            ##
            ## Divide area into 25 segments, and map to BLACK and 24 GRAYS
            ##
            $gray = $rx * 25 / 255 - 1;
            if ($gray < 0) {
                $r = $g = $b = 0;
                $gray = undef;
            }
        } else {
            ## map to 8, 18, 28, ... 238
            $gray = min(23, ($rx - 3) / 10);
        }
    } else {
        ($r, $g, $b) = map { map_256_to_6 $_ } $rx, $gx, $bx;
    }
    defined $gray ? ($gray + 232) : ($r*36 + $g*6 + $b + 16);
}

sub rgb24 {
    my $rgb = shift;
    $rgb  =~ s/^#//;
    my $len = length $rgb;
    croak "$rgb: Invalid RGB value." if $len == 0 || $len % 3;
    $len /= 3;
    my $max = (2 ** ($len * 4)) - 1;
    map { hex($_) * 255 / $max } $rgb =~ /[0-9a-z]{$len}/gi;
}

sub rgbseq {
    my($mod, @rgb) = @_;
    if ($mod) {
        @rgb  = transform($mod, @rgb);
    }
    if ($RGB24) {
        return (2, @rgb);
    } else {
        return (5, rgb24_number @rgb);
    }
}

my %numbers = (
    ';' => undef,       # ; : NOP
    N   => undef,       # N : None (NOP)
    E => 'EL',          # E : Erase Line
    Z => 0,             # Z : Zero (Reset)
    D => 1,             # D : Double Strike (Bold)
    P => 2,             # P : Pale (Dark)
    I => 3,             # I : Italic
    U => 4,             # U : Underline
    F => 5,             # F : Flash (Blink: Slow)
    Q => 6,             # Q : Quick (Blink: Rapid)
    S => 7,             # S : Stand out (Reverse)
    H => 8,             # H : Hide (Concealed)
    X => 9,             # X : Cross out
    K => 30, k => 90,   # K : Kuro (Black)
    R => 31, r => 91,   # R : Red  
    G => 32, g => 92,   # G : Green
    Y => 33, y => 93,   # Y : Yellow
    B => 34, b => 94,   # B : Blue 
    M => 35, m => 95,   # M : Magenta
    C => 36, c => 96,   # C : Cyan 
    W => 37, w => 97,   # W : White
    T => 39, t => 39,   # T : Terminal (default color)
    );

my $colorspec_re = qr{
    (?<spec>
      (?<slash> /)                       # /
    | (?<reset> \^)                      # ^
    | (?<uline> _)                       # _
    # Fullcolor with modifier
    | ((?<fullcolor>
         (?<hex>     [0-9a-f]{6}         ## RGB 24bit hex
                | \#([0-9a-f]{3})+ )     ## RGB generic hex
       | (?<dec>(rgb)? (?&TRIPLET) )     ## RGB 24bit decimal (0-255, 0-255, 0-255)
       | (?<hsl> hsl   (?&TRIPLET) )     ## HSL   (0-360, 0-100, 0-100)
       | (?<lch> lch   (?&TRIPLET) )     ## LCHab (0-100, 0~130, 0-360)
       | (?<lab> lab   (?&TRIPLET) )     ## Lab   (0-100, -128-127, -128-127)
       | < (?<name> \w+ ) >              ## <colorname>
       )
       (?<mod> $mod_re* )                ## color modifiers
      )
    # Basic 256/16 colors
    | (?<c256>   [0-5][0-5][0-5]         # 216 (6x6x6) colors
             | L([01][0-9]|[2][0-5]) )   # 24 gray levels + B/W
    | (?<c16>  [KRGYBMCWT] )             # 16 colors, and the default
    | (?<value> V (?<values> :[\d:]*\d ) ) # color by the values after it
    # Effects and controls
    | (?<efct>   ~[DPIUFQSHX]            # ~effect
             | [DPIUFQSHX]:[\d:]*        # effect:style
             | [;NZDPIUFQSHX] )          # effect
    | (?<csi>  \{ (?<csi_name>[A-Z]+)    # other CSI
                  (?<P>   \( )?          # optional (
                  (?<csi_param>[\d,:;]*) # 0;1;2
                  (?(<P>) \) )           # closing )
               \}
             | (?<csi_abbr>[E]) )        # abbreviation
    )
    (?(DEFINE)
        (?<DIGIT>   -? \d+ (\.\d+)? )
        (?<TRIPLET> \( (?&DIGIT), (?&DIGIT), (?&DIGIT) \) )
    )
}xi;

# What a color is for: added to 38, the number for foreground.
use constant { FG => 0, BG => 10, UL => 20 };

# RGB of a full color spec, from the captures of $colorspec_re.
sub _fullcolor_rgb {
    my $F = shift;
    if (my $hex = $F->{hex}) {
        return rgb24($hex);
    }
    elsif (my $dec = $F->{dec}) {
        my @rgb = $dec =~ /\d+/g;
        croak "Unexpected value: $dec." if grep { $_ > 255 } @rgb;
        return @rgb;
    }
    elsif (my $hsl = $F->{hsl}) {
        Color->can('hsl') or die "HSL format is not supported.\n";
        my @hsl = $hsl =~ /\d+/g;
        return Color->hsl(@hsl)->rgb;
    }
    elsif (my $lch = $F->{lch}) {
        Color->can('lch') or die "LCHab format is not supported.\n";
        my($L, $C, $H) = $lch =~ /-?\d+/g;
        return Color->lch($L, $C, $H)->rgb;
    }
    elsif (my $lab = $F->{lab}) {
        Color->can('lab') or die "Lab format is not supported.\n";
        my($L, $a, $b) = $lab =~ /-?\d+/g;
        return Color->lab($L, $a, $b)->rgb;
    }
    elsif (my $name = $F->{name}) {
        require Graphics::ColorNames;
        state $colornames = Graphics::ColorNames->new;
        my @rgb = $colornames->rgb($name) or croak "Unknown color name: $name.";
        return @rgb;
    }
    croak "Not a full color.";
}

sub color_object {
    my $spec = shift;
    defined $spec and $spec =~ /\A$colorspec_re\z/x and $+{fullcolor}
        or croak "Not a full color spec: " . ($spec // 'undef') . ".";
    my %F = %+;
    my @rgb = _fullcolor_rgb(\%F);
    @rgb = transform($F{mod}, @rgb) if $F{mod};
    Color->rgb(@rgb);
}

sub ansi_numbers {
    local $_ = shift // '';
    my @numbers;
    my $target = FG;
    my %F;
    my $color_numbers = sub {
        my($type, @values) = @_;
        my $n = 38 + $target;
        return ($n, $type, @values) if $target != UL;
        # Underline color is not as old as the others, and has no
        # reason to use semicolons.  A terminal which does not know it
        # would take the numbers after 58 as effects.
        #
        # ITU-T T.416: 2:[color space]:R:G:B.  The color space is left
        # empty.
        unshift @values, '' if $type == 2;
        return join ':', $n, $type, @values;
    };
    my $rgb_numbers = sub { $color_numbers->(rgbseq($F{mod}, @_)) };

    while (m{\G (?: $colorspec_re | (?<err> .+ ) ) }xig) {
        %F = %+;
        if ($+{slash}) {
            $target = $target == BG ? FG : BG;
        }
        elsif ($+{reset}) {
            $target = FG;
        }
        elsif ($+{uline}) {
            $target = UL;
        }
        elsif ($+{fullcolor}) {
            push @numbers, $rgb_numbers->(_fullcolor_rgb(\%F));
        }
        elsif ($+{c256}) {
            push @numbers, $color_numbers->(5, ansi256_number $+{c256});
        }
        elsif ($+{c16}) {
            my $n = $numbers{$+{c16}};
            if ($target == UL and $n != 39) {
                # 30-37 and 90-97 have no counterpart for underline
                push @numbers, $color_numbers->(5, $n < 90 ? $n - 30 : $n - 90 + 8);
            } else {
                push @numbers, $n + $target;
            }
        }
        elsif ($+{value}) {
            push @numbers, (38 + $target) . $+{values};
        }
        elsif ($+{efct}) {
            my $efct = uc $+{efct};
            my $offset = $efct =~ s/^~// ? 20 : 0;
            my $style = $efct =~ s/(:[\d:]*)$// ? $1 : '';
            if (defined (my $n = $numbers{$efct})) {
                push @numbers, ($n + $offset) . $style;
            }
        }
        elsif (my $csi = $+{csi}) {
            push @numbers, do {
                if ($+{csi_abbr}) {
                    [ $numbers{uc $+{csi_abbr}} ];
                } else {
                    my($name, $param) = (uc $+{csi_name}, $+{csi_param});
                    croak "Color spec error: \"$csi\" in \"$_\"."
                        if $name ne q(SGR) and $param =~ /:/;
                    [ $name, $param =~ /[\d:]+/g ];
                }
            };
        }
        elsif (my $err = $+{err}) {
            croak "Color spec error: \"$err\" in \"$_\"."
        }
        else {
            croak "$_: Something strange.";
        }
    } continue {
        if ($SPLIT_ANSI) {
            my $index = first { not ref $numbers[$_] } keys @numbers;
            if (defined $index) {
                my @sgr = splice @numbers, $index;
                push @numbers, [ 'SGR', @sgr ];
            }
        }
    }
    @numbers;
}

use constant {
    CSI   => "\e[",     # Control Sequence Introducer
    RESET => "\e[m",    # SGR Reset
    EL    => "\e[K",    # Erase Line
};

my %csi_terminator = (
    ICH => '@',  # Insert Character
    CUU => 'A',  # Cursor up
    CUD => 'B',  # Cursor Down
    CUF => 'C',  # Cursor Forward
    CUB => 'D',  # Cursor Back
    CNL => 'E',  # Cursor Next Line
    CPL => 'F',  # Cursor Previous line
    CHA => 'G',  # Cursor Horizontal Absolute
    CUP => 'H',  # Cursor Position
    ED  => 'J',  # Erase in Display (0 after, 1 before, 2 entire, 3 w/buffer)
    EL  => 'K',  # Erase in Line (0 after, 1 before, 2 entire)
    IL  => 'L',  # Insert Line
    DL  => 'M',  # Delete Line
    DCH => 'P',  # Delete Character
    SU  => 'S',  # Scroll Up
    SD  => 'T',  # Scroll Down
    ECH => 'X',  # Erase Character
    VPA => 'd',  # Vertical Position Absolute
    VPR => 'e',  # Vertical Position Relative
    HVP => 'f',  # Horizontal Vertical Position
    SGR => 'm',  # Select Graphic Rendition
    DSR => 'n',  # Device Status Report (6 cursor position)
    SCP => 's',  # Save Cursor Position
    RCP => 'u',  # Restore Cursor Position

    # Non-standard
    CPR  => 'R', # Cursor Position Report – VT100 to Host
    STBM => 'r', # Set Top and Bottom Margins
    SLRM => 's', # Set Left Right Margins
    );

my %other_sequence = (
    CSI => "\e[",         # Control Sequence Introducer
    OSC => "\e]",         # Operating System Command
    RIS => "\ec",         # Reset to Initial State
    DECSC => "\e7",       # DEC Save Cursor
    DECRC => "\e8",       # DEC Restore Cursor
    DECEC => "\e[?25h",   # DEC Enable Cursor
    DECDC => "\e[?25l",   # DEC Disable Cursor
    DECELRM => "\e[?69h", # DEC Enable Left Right Margin Mode
    DECDLRM => "\e[?69l", # DEC Disable Left Right Margin Mode
    );

sub csi_code {
    my $name = shift;
    if (my $seq = $other_sequence{$name}) {
        return $seq;
    }
    my $c = $csi_terminator{$name} or die "$name: Unknown ANSI name.\n";
    if ($name eq 'SGR' and @_ == 1 and $_[0] =~ /^0+$/) {
        @_ = ();
    }
    CSI . join(';', @_) . $c;
}

sub csi_report {
    my($name, $n, $report) = @_;
    my $c = $csi_terminator{$name} or die "$name: Unknown ANSI name.\n";
    my $format = quotemeta(CSI) . join(';', ('(\d+)') x $n) . $c;
    $report =~ /$format/;
}

sub ansi_code {
    my $spec = shift;
    my @numbers = ansi_numbers $spec;
    my @code;
    while (@numbers) {
        my $item = shift @numbers;
        if (ref($item) eq 'ARRAY') {
            push @code, csi_code @$item;
        } else {
            my @sgr = ($item);
            while (@numbers and not ref $numbers[0]) {
                push @sgr, shift @numbers;
            }
            push @code, csi_code 'SGR', @sgr;
        }
    }
    join '', @code;
}

sub ansi_pair {
    my $spec = shift;
    my $el = 0;
    my $start = ansi_code $spec // '';
    my $end = $start eq '' ? '' : do {
        if ($start =~ /(.*)(\e\[[0;]*K)(.*)/) {
            $el = 1;
            if ($3) {
                $1 . EL . RESET;
            } else {
                EL . RESET;
            }
        } else {
            if ($NO_RESET_EL or not has_background($start)) {
                RESET;
            } else {
                RESET . EL;
            }
        }
    };
    ($start, $end, $el);
}

# Whether the SGR sequences set a background color: 40-47, 100-107
# and 48.  The numbers of a color (38, 48 and 58 with 5;N or 2;R;G;B)
# are not taken for effects.
sub has_background {
    for my $sgr ($_[0] =~ /\e\[([\d;:]*)m/g) {
        my @p = split /;/, $sgr;
        while (defined(my $p = shift @p)) {
            return 1 if $p =~ /^(?:4[0-8]|10[0-7])(?::|$)/;
            if ($p =~ /^(?:38|58)$/) {
                my $type = shift(@p) // '';
                splice @p, 0, $type eq '5' ? 1 : $type eq '2' ? 3 : 0;
            }
        }
    }
    0;
}

# Perl 5.38 drops "state $cache = {}" given as an argument when called
# in void context first, so it is set before the call.
sub ansi_color {
    state $cache = {};
    cached_ansi_color($cache, @_);
}

sub ansi_color_24 {
    local $RGB24 = 1;
    state $cache = {};
    cached_ansi_color($cache, @_);
}

sub cached_ansi_color {
    my $cache = shift;
    my @result;
    while (@_ >= 2) {
        my($spec, $text) = splice @_, 0, 2;
        for my $color (ref $spec eq 'ARRAY' ? @$spec : $spec) {
            $text = apply_color($cache, $color, $text);
        }
        push @result, $text;
    }
    croak "Wrong number of parameters." if @_;
    wantarray ? @result : join('', @result);
}

sub IsEOL {
    <<"END";
0000\t0000
000A\t000D
2028\t2029
END
}

use Scalar::Util qw(blessed);

sub apply_color {
    (my($cache, $color), local($_)) = @_;
    if (ref $color eq 'CODE') {
        return $color->($_);
    }
    elsif (blessed $color and $color->can('call')) {
        return $color->call;
    }
    elsif ($NO_COLOR) {
        return $_;
    }
    elsif ($NO_CUMULATIVE) { # old behavior
        my($s, $e, $el) = @{ $cache->{$color} //= [ ansi_pair($color) ] };
        state $reset = qr{ \e\[[0;]*m (?: \e\[[0;]*[Km] )* }x;
        if ($el) {
            s/(\A|(?<=\p{IsEOL})|$reset)\K(?<x>[^\e\p{IsEOL}]+|(?<!\n))/${s}$+{x}${e}/g;
        } else {
            s/(\A|(?<=\p{IsEOL})|$reset)\K(?<x>[^\e\p{IsEOL}]+)/${s}$+{x}${e}/g;
        }
        return $_;
    }
    else {
        my($s, $e, $el) = @{ $cache->{$color} //= [ ansi_pair($color) ] };
        state $reset = qr{ \e\[[0;]*m (?: \e\[[0;]*[Km] )* }x;
        if ($el) {
            s/(?:\A|(?:\p{IsEOL}(?!\z)|$reset++))\K/${s}/g;
            s/(\p{IsEOL}|(?<!\p{IsEOL})\z)/${e}${1}/g;
        } else {
            s/(?:\A|\p{IsEOL}|$reset++)(?=.)\K/${s}/g;
            s/(?<!\e\[[Km])(\p{IsEOL}|(?<=\P{IsEOL})\z)/${e}${1}/g;
        }
        return $_;
    }
}

1;

__END__


=encoding utf8

=head1 NAME

Term::ANSIColor::Concise - Produce ANSI terminal sequence by concise notation


=head1 SYNOPSIS

  use v5.14;
  use Term::ANSIColor::Concise qw(ansi_color);

  say ansi_color('R', 'This is Red');

  say ansi_color('SDG', 'This is Reverse Bold Green');

  say ansi_color('FUDI<Gold>/L10E',
                 'Flashing Underlined Bold Italic Gold on Gray10 Bar');

  say ansi_color('<red>+l20-s10', 'Lightened desaturated red');
  say ansi_color('hsl(240,100,50)=y70+c', 'Blue set to 70% luminance then complemented');
  say ansi_color('lab(50,20,-30)+h60', 'Lab color with hue shifted 60 degrees');

=begin html

<p><img width="750" src="https://raw.githubusercontent.com/tecolicom/Term-ANSIColor-Concise/main/images/synopsis.png">

=end html


=head1 VERSION

Version 3.09


=head1 DESCRIPTION

This module provides a concise notation to describe colors and effects
for ANSI terminals.  The notation is meant to be used in parameters of
command line options.  A string in this notation is called a I<color
spec> in this document; see L</COLOR SPEC>.

By default, colors are produced as ANSI 256 color sequences: eight
standard colors, eight high intensity colors, 6x6x6 216 colors and 24
gray scales.  Colors given in other forms, such as RGB values or color
names, are converted to the nearest of the 216 colors, or to one of
the gray scales if all RGB values are the same.  For a terminal which
can display 24bit colors, 24bit sequences can be produced instead; see
L</ENVIRONMENT>.

This module used to be a part of L<Getopt::EX::Colormap>, which
provides an interface to handle colors in command line options.


=head1 FUNCTION

=over 4

=item B<ansi_color>(I<spec>, I<text>, ...)

Returns the colorized version of the given text.  Produces 256 or 24bit colors
depending on the setting.

In the result, the given I<text> is enclosed by appropriate open/close
sequences.  The close sequence can vary according to the open sequence.
See L</RESET SEQUENCE>.

If I<text> already contains colored areas, the color spec is applied
accumulatively.  For example, if an underline is given for a string
of red text, both are in effect.

The I<spec> and I<text> pairs can be repeated any number of times.  In
scalar context, the results from each pair are returned as a
concatenated string.  In list context, they are returned as a list.

=item B<ansi_color>([ I<spec1>, I<spec2>, ... ], I<text>)

If the I<spec> parameter is an ARRAYREF, multiple I<spec>s can be given
at once.  This is not useful for text color specs because they can be
simply joined, but may be useful when mixed with L</FUNCTION SPEC>.

=item B<ansi_color_24>(I<spec>, I<text>)

=item B<ansi_color_24>([ I<spec1>, I<spec2>, ... ], I<text>)

Same as B<ansi_color>, but always produces 24bit color sequences for
colors given in RGB, other color spaces or names.

=item B<cached_ansi_color>(I<cache>, I<spec>, I<text>)

Backend interface for B<ansi_color>.  The first parameter is a hash object
used to cache data.  If you are concerned about cache mismatch situations,
use this interface with an original cache.

=item B<ansi_pair>(I<spec>)

Produces introducer and recovery sequences for the given spec.  The
recovery sequence has I<Erase Line> after I<RESET> when the color has
background (see L</RESET SEQUENCE>).

An additional third value indicates if the introducer includes an Erase Line
sequence.  This gives a hint that the sequence is necessary for empty strings.
See L</RESET SEQUENCE>.

=item B<ansi_code>(I<spec>)

Produces introducer sequence for the given spec.  Reset code can be obtained
by B<ansi_code("Z")>.

=item B<csi_code>(I<name>, I<params>)

Produces a CSI (Control Sequence Introducer) sequence by name with
numeric parameters.  I<name> is one of the names listed in L</CSI
SEQUENCES and OTHERS>.

=item B<csi_report>(I<name>, I<n>, I<string>)

Extracts parameters from the response string returned from the
terminal.  I<n> specifies the number of parameters included in the
response.

Currently, only C<CPR> (Cursor Position Report) is effective as
I<name>.  The current cursor position can be obtained from the
response string resulting from the C<DSR> (Device Status Report)
sequence as follows.

    my($line, $column) = csi_report('CPR', 2, $answer);

=item B<color_object>(I<spec>)

Returns a color object of L<Term::ANSIColor::Concise::Color> made from
I<spec>.  I<spec> is one full color in the notation of L</COLOR SPEC>:
RGB hex (C<#FF7F50>, C<ff7f50>, C<#FFF>), RGB decimal
(C<rgb(255,127,80)>, C<(255,127,80)>), C<hsl()>, C<lch()>, C<lab()> or
a color name (C<< <Coral> >>), optionally followed by modifiers
(C<< <Coral>=y30 >>).  The color is the same as B<ansi_color_24>
produces from it.

Anything else, such as the 256 colors (C<505>, C<L00>), the 16 colors,
effects, more than one color, or an unknown color name, is an error.

The object gives the values of the color.  For example, to tell if the
background of the terminal is dark:

    my $dark = color_object($ENV{TERM_BGCOLOR})->luminance < 50;

=back


=head1 COLOR SPEC

A color spec is a combination of the components described below.  Any
number of components can be given in any order, and the sequences are
produced in the order of their presence.  So if they conflict, the
later one overrides the earlier.

A color is taken as foreground at first, and slash (C</>) switches
foreground and background.  So C<R/W> is red text on white.  Underscore
(C<_>) is for the color of underline: C<U_R> is text with a red
underline.  See L</UNDERLINE COLOR>.

Modifiers described in L</COLOR ADJUSTMENT> can follow a color given
in RGB, other color spaces or names.

=head2 BASIC 8+8 (+2)

Single uppercase character representing 8 colors, and alternative
(usually brighter) colors in lowercase:

    R  r  Red
    G  g  Green
    B  b  Blue
    C  c  Cyan
    M  m  Magenta
    Y  y  Yellow
    K  k  Black
    W  w  White
    T     Terminal (default color)
    V     Values (SGR 38, 48 and 58)

C<T> stands for the default color of the Terminal: C<T> sets the
foreground to the default (SGR 39), and C</T> sets the background to
the default (SGR 49).

C<V> is a color given by its Values.  The colon after it, with the
digits and colons that follow, is put after SGR 38, or 48 for the
background: C<V:5:224> produces C<ESC[38:5:224m>, the color 224 of
the 256 colors (a light pink, C<544>), and C</V:2::255:0:0> produces
C<ESC[48:2::255:0:0m>, a background of red in RGB (C</#FF0000>).  The
values are required and are not checked, and the color is not
converted for the terminal.  This letter is here because every number
from 30 to 39 has one; the colors in the following sections are easier
to use.

C<t> and C<v> are the same as C<T> and C<V>.

=head2 6x6x6 216 COLORS

Combination of 0..5 for 216 RGB values:

    Strong         Weak
    <----------------->
    000 111 222 333 444 : Black
    500 511 522 533 544 : Red
    050 151 252 353 454 : Green
    005 115 225 335 445 : Blue
    055 155 255 355 455 : Cyan
    505 515 525 535 545 : Magenta
    550 551 552 553 554 : Yellow
    555 444 333 222 111 : White

=head2 24 GRAY SCALES + 2

24 gray scales are described by C<L01> (dark) to C<L24> (bright).
Black and White can be described as C<L00> and C<L25>, those are
aliases for C<000> and C<555>.

    L00 : Level  0 (Black)
    L01 : Level  1
     :
    L24 : Level 24
    L25 : Level 25 (White)

=head2 RGB

12bit/24bit RGB:

    rgb(255,0,0)       : 24bit decimal RGB (0-255)
    (255,0,0)          : same, rgb can be omitted
    #000000 .. #FFFFFF : 24bit hex RGB
    #000    .. #FFF    : 12bit hex RGB 4096 colors

The leading C<#> can be omitted in 24bit hex RGB notation.  So 6
consecutive digits mean a 24bit color, and 3 digits mean a 6x6x6
color, if they do not begin with C<#>.

=head2 OTHER COLOR SPACES

=over 4

=item HSL (Hue, Saturation, Lightness)

    hsl(0,100,50)     # Red: hue=0°, saturation=100%, lightness=50%
    hsl(120,100,50)   # Green: hue=120°, saturation=100%, lightness=50%
    hsl(240,100,50)   # Blue: hue=240°, saturation=100%, lightness=50%

=item LCH (Lightness, Chroma, Hue) - CIE LCHab

    lch(50,130,0)     # Red: lightness=50, chroma=130, hue=0°
    lch(87,119,136)   # Green: lightness=87, chroma=119, hue=136°
    lch(32,133,306)   # Blue: lightness=32, chroma=133, hue=306°

=item Lab (Lightness, a*, b*) - CIE Lab

    lab(50,68,48)     # Red: L*=50, a*=68, b*=48
    lab(87,-79,80)    # Green: L*=87, a*=-79, b*=80
    lab(32,79,-108)   # Blue: L*=32, a*=79, b*=-108

=back

See L<Graphics::ColorObject> for these color spaces.

=head2 NAMED COLORS

Color names enclosed by angle brackets:

    <red> <blue> <green> <cyan> <magenta> <yellow>
    <aliceblue> <honeydew> <hotpink> <moccasin>
    <medium_aqua_marine> <gray50>

These colors are defined in 24bit RGB.  Names are case insensitive and
underscore (C<_>) is ignored, but space and punctuation are not
allowed.  So C<< <aliceblue> >>, C<< <AliceBlue> >>, C<< <ALICE_BLUE>
>> are all valid but C<< <Alice Blue> >> is not.  See L</COLOR NAMES>
for the list.

=head2 EFFECTS and CONTROLS

Single case-insensitive character for special effects.  Numbers
indicate SGR (Select Graphic Rendition) parameter values:

    N    None
    Z  0 Zero (reset)
    D  1 Double-struck (boldface)
    P  2 Pale (faint/dim)
    I  3 Italic
    U  4 Underline
    F  5 Flash (blink: slow)
    Q  6 Quick (blink: rapid)
    S  7 Stand-out (reverse video)
    H  8 Hide (concealed)
    X  9 Cross-out (strikethrough)

    E    Erase Line (fill by background color)

    ;    No effect
    /    Background (foreground if already in background)
    _    Underline color
    ^    Foreground
    ~    Cancel following effect

C<Z> resets everything.  To reset the color alone, use C<T> (see
L</BASIC 8+8 (+2)>).

Tilde (C<~>) negates the following effect; C<~S> resets the effect of
C<S>.  The negation of C<D> is discussed in the Wikipedia page in
L</SEE ALSO>; at least Apple_Terminal (v2.10 433) does not reset it.

A colon after an effect, with the digits and colons that follow it, is
put into its SGR parameter: C<U:3> produces C<ESC[4:3m>.  This is the
form of a parameter in ECMA-48, and the text is not checked.  Its
meaning comes from the terminals.  The one in common use is the
underline style: terminals that support it commonly take 1 for
straight, 2 for double, 3 for curly, 4 for dotted, 5 for dashed and 0
for none.  A terminal without support may show something quite
different: Apple_Terminal (v2.14 455.1) ignores the colons and shows
C<ESC[4:3m> as C<ESC[43m>, with a yellow background.

Put C<;> before a color that starts with a digit, as in C<U:3;555>.  A
negated effect such as C<~U> takes no colon.

C<E> is an abbreviation for C<{EL}> (Erase Line).  It is not an
attribute of the text, but paints the rest of the line by the
background color.

=head2 UNDERLINE COLOR

A color after underscore (C<_>) is the color of underline (SGR 58).
All kinds of colors can be used, with modifiers if they take them.

    U_R                red underline
    U:3_<red>          red curly underline
    RU/W_B             red text on white with a blue underline
    U_T                underline in the default color (SGR 59)

It does not draw the underline by itself; give C<U> too.

Slash (C</>) after it always goes to background, and C<^> goes to
foreground.  So C<R_B/W> is the same as C<R/W_B>.

Sequences are produced in the form with colons, such as
C<ESC[58:5:196m> and C<ESC[58:2::255:0:0m>.  Underline color is not
supported by all terminals.

=head2 CSI SEQUENCES and OTHERS

Native CSI (Control Sequence Introducer) sequences in the form of
C<{NAME}>.

    ICH n   Insert Character
    CUU n   Cursor up
    CUD n   Cursor Down
    CUF n   Cursor Forward
    CUB n   Cursor Back
    CNL n   Cursor Next Line
    CPL n   Cursor Previous line
    CHA n   Cursor Horizontal Absolute
    CUP n,m Cursor Position
    ED  n   Erase in Display (0 after, 1 before, 2 entire, 3 w/buffer)
    EL  n   Erase in Line (0 after, 1 before, 2 entire)
    IL  n   Insert Line
    DL  n   Delete Line
    DCH n   Delete Character (scroll rest to left)
    SU  n   Scroll Up
    SD  n   Scroll Down
    ECH n   Erase Character
    VPA n   Vertical Position Absolute
    VPR n   Vertical Position Relative
    HVP n,m Horizontal Vertical Position
    SGR n*  Select Graphic Rendition
    DSR n   Device Status Report (6 cursor position)
    SCP     Save Cursor Position
    RCP     Restore Cursor Position

And there are some non-standard CSI sequences.

    CPR  n,m Cursor Position Report – VT100 to Host
    STBM n,m Set Top and Bottom Margins
    SLRM n,m Set Left Right Margins

These names can be followed by optional numerical parameters, using
comma (C<,>) or semicolon (C<;>) to separate multiple ones, with
optional parentheses.  For example, color spec C<DK/544> can be
described as C<{SGR1;30;48;5;224}> or more readable
C<{SGR(1,30,48,5,224)}>.

The parameters of C<SGR> can also have colons, as in C<{SGR4:2}> or
C<{SGR(4:3,58:2::255:0:0)}>, which produces
C<ESC[4:3;58:2::255:0:0m>.  They are passed as they are.  See the
notes on C<U:3> in L</EFFECTS and CONTROLS> for what terminals do with
them.  Other names do not take colons.

Some other escape sequences are supported in the form of C<{NAME}>.
These do not take parameters.  VT100 compatible terminals usually
support C<DECSC> and C<DECRC>, and do not support the C<SCP> and
C<RCP> CSI codes.

    CSI      Control Sequence Introducer
    OSC      Operating System Command
    RIS      Reset to Initial State
    DECSC    DEC Save Cursor
    DECRC    DEC Restore Cursor
    DECEC    DEC Enable Cursor
    DECDC    DEC Disable Cursor
    DECELRM  DEC Enable Left Right Margin Mode
    DECDLRM  DEC Disable Left Right Margin Mode

=head2 EXAMPLES

    8+8  6x6x6    12bit      24bit            names
    ===  =======  =========  =============    ==================
    B    005      #00F       (0,0,255)        <blue>
     /M     /505      /#F0F     /(255,0,255)  /<magenta>
    K/W  000/555  #000/#FFF  #000000/#FFFFFF  <black>/<white>
    R/G  500/050  #F00/#0F0  #FF0000/#00FF00  <red>/<green>
         L05/L21  #333/#CCC  #333333/#CCCCCC  <gray20>/<gray80>


=head1 COLOR ADJUSTMENT

A color given in RGB, other color spaces or names can be adjusted by
modifiers that follow it, such as luminance, lightness, saturation and
hue.  Basic 8+8 colors (C<R>, C<G>, C<B>, etc.), 6x6x6 216 colors
(C<555>, etc.) and gray scales (C<L10>, etc.) do not take modifiers.

    <red>+l20-s10       # lighter and less saturated red
    hsl(240,100,50)=y70 # blue set to luminance 70

=head2 MODIFIER SYNTAX

A modifier is an operation character, a parameter character and an
optional value: C<[OPERATION][PARAMETER][VALUE]>.  The operation is
required even for a parameter that takes no value, as in C<+i>:
C<< <red>i >> is red with the italic effect C<I>.

=over 4

=item C<+> - Add value (relative adjustment)

=item C<-> - Subtract value (relative adjustment)

=item C<=> - Set absolute value

=item C<*> - Multiply by percentage (value/100)

=item C<%> - Add value, and take the result modulo 100

=back

=head2 ADJUSTABLE PARAMETERS

=over 4

=item B<l> - Lightness (HSL lightness: 0-100)

    <red>+l10     # Increase red lightness by 10
    <green>-l15   # Decrease green lightness by 15
    <blue>=l75    # Set blue lightness to 75
    <orange>*l120 # Multiply orange lightness by 1.2

=item B<y> - Luminance (perceived brightness: 0-100)

    <red>+y10     # Increase red luminance by 10
    <blue>-y20    # Decrease blue luminance by 20
    <green>=y50   # Set green luminance to 50

=item B<s> - Saturation (HSL saturation: 0-100)

    <red>+s20     # Increase red saturation by 20
    <yellow>-s30  # Decrease yellow saturation by 30
    <magenta>=s0  # Set magenta saturation to 0 (grayscale)

=item B<h> - Hue (HSL hue shift in degrees)

    <red>+h60     # Shift red hue by 60 degrees
    <cyan>-h120   # Shift cyan hue by -120 degrees

=item B<r> - Rotate Hue (LCH hue rotation, preserving luminance)

    <red>+r60     # Rotate red hue by 60 degrees in LCH space
    <blue>+r180   # Opposite hue with the luminance preserved

=item B<c> - Complement (180 degree hue shift in HSL)

    <red>+c       # Get complement of red (cyan)

=item B<i> - Inverse (RGB inversion)

    <red>+i       # Invert red to cyan
    <blue>+i      # Invert blue to yellow

=item B<g> - Luminance Grayscale (convert to grayscale using luminance)

    <red>+g       # Convert red to luminance-based grayscale

=item B<G> - Lightness Grayscale (convert to grayscale using lightness)

    <red>+G       # Convert red to lightness-based grayscale

=back

The parameters C<h>, C<r> and C<c> shift the hue: C<-> shifts it
backwards, and the other operations shift it forwards.  C<=h180> does
not set the hue to 180, but shifts it by 180 degrees.

The color adjustment is implemented by the
L<Term::ANSIColor::Concise::Transform> module, which uses
L<Term::ANSIColor::Concise::Color> for color space conversions.

See L</LABEL COLOR FOR A BACKGROUND> for an example of modifiers that
make a text color from its background color.

=head1 COLOR NAMES

Color names listed in L<Graphics::ColorNames::X> module can be used in
the form of C<< <NAME> >>.

    aliceblue      antiquewhite   aqua         aquamarine
    azure          beige          bisque       black
    blanchedalmond blue           blueviolet   brown
    burlywood      cadetblue      chartreuse   chocolate
    coral          cornflowerblue cornsilk     crimson
    cyan           darkolivegreen dimgray      dimgrey
    dodgerblue     firebrick      floralwhite  forestgreen
    fuchsia        gainsboro      ghostwhite   gold
    goldenrod      gray           green        greenyellow
    grey           honeydew       hotpink      indianred
    indigo         ivory          khaki        lavender
    lavenderblush  lawngreen      lemonchiffon lightgoldenrodyellow
    lime           limegreen      linen        magenta
    maroon         midnightblue   mintcream    mistyrose
    moccasin       navajowhite    navy         navyblue
    oldlace        olive          olivedrab    orange
    orangered      orchid         papayawhip   peachpuff
    peru           pink           plum         powderblue
    purple         rebeccapurple  red          rosybrown
    royalblue      saddlebrown    salmon       sandybrown
    seagreen       seashell       sienna       silver
    skyblue        slateblue      slategray    slategrey
    snow           springgreen    steelblue    tan
    teal           thistle        tomato       turquoise
    violet         violetred      webgray      webgreen
    webgrey        webmaroon      webpurple    wheat
    white          whitesmoke     x11gray      x11green
    x11grey        x11maroon      x11purple    yellow
    yellowgreen


In the above list, next colors have variants with prefix of C<dark>,
C<light>, C<medium>, C<pale>, C<deep>.

    aquamarine   medium_aquamarine
    blue         dark_blue      light_blue       medium_blue
    coral                       light_coral
    cyan         dark_cyan      light_cyan
    goldenrod    dark_goldenrod light_goldenrod  pale_goldenrod
    gray         dark_gray      light_gray
    green        dark_green     light_green      pale_green
    grey         dark_grey      light_grey
    khaki        dark_khaki
    magenta      dark_magenta
    orange       dark_orange
    orchid       dark_orchid                     medium_orchid
    pink         deep_pink      light_pink
    purple                                       medium_purple
    red          dark_red
    salmon       dark_salmon    light_salmon
    seagreen     dark_seagreen  light_seagreen   medium_seagreen
    skyblue      deep_skyblue   light_skyblue
    slateblue    dark_slateblue light_slateblue  medium_slateblue
    slategray    dark_slategray light_slategray
    slategrey    dark_slategrey light_slategrey
    springgreen                                  medium_springgreen
    steelblue                   light_steelblue
    turquoise    dark_turquoise medium_turquoise pale_turquoise
    violet       dark_violet
    violetred                   medium_violetred pale_violetred
    yellow                      light_yellow

The following colors have four variants.  For example, color C<brown> has
C<brown1>, C<brown2>, C<brown3>, C<brown4>.

    antiquewhite   aquamarine     azure          bisque
    blue           brown          burlywood      cadetblue
    chartreuse     chocolate      coral          cornsilk
    cyan           darkgoldenrod  darkolivegreen darkorange
    darkorchid     darkseagreen   darkslategray  deeppink
    deepskyblue    dodgerblue     firebrick      gold
    goldenrod      green          honeydew       hotpink
    indianred      ivory          khaki          lavenderblush
    lemonchiffon   lightblue      lightcyan      lightgoldenrod
    lightpink      lightsalmon    lightskyblue   lightsteelblue
    lightyellow    magenta        maroon         mediumorchid
    mediumpurple   mistyrose      navajowhite    olivedrab
    orange         orangered      orchid         palegreen
    paleturquoise  palevioletred  peachpuff      pink
    plum           purple         red            rosybrown
    royalblue      salmon         seagreen       seashell
    sienna         skyblue        slateblue      slategray
    snow           springgreen    steelblue      tan
    thistle        tomato         turquoise      violetred
    wheat          yellow

C<gray> and C<grey> have 100 steps of variants.

    gray gray0 .. gray100
    grey grey0 .. grey100

See L<https://en.wikipedia.org/wiki/X11_color_names#Color_variations>
for detail.


=head1 FUNCTION SPEC

Color spec can be a CODEREF or object.  If it is a CODEREF, that code is
called with text as an argument, and returns the result.

If it is an object which has a method C<call>, it is called with the
variable C<$_> set as the target text.


=head1 RESET SEQUENCE

This module produces I<RESET> and I<Erase Line> sequences to recover
from colored text.  The I<Erase Line> clears the background color
that the terminal leaves on the new line when it scrolls in the middle
of colored text at the bottom of the screen.

However, on some terminals, including Apple_Terminal, the I<Erase Line>
sequence clears the text at the cursor position when it is at the
rightmost column of the screen.  In other words, the
rightmost character sometimes mysteriously disappears when it is the
last character in the colored region.

So the I<Erase Line> is produced only when the color has a
background (C<40>-C<47>, C<100>-C<107> or C<48> in the sequence), the
only one the terminal leaves on the new line.  A color without
background, such as C<R> or C<< <red> >>, is followed by the I<RESET>
alone.  To have no I<Erase Line> for a background either, set the
module variable C<$NO_RESET_EL> or the C<ANSICOLOR_NO_RESET_EL>
environment variable.

The I<Erase Line> sequence C<{EL}> clears the line from the cursor position to
the end of the line, which means filling the area with the background color.
When I<Erase Line> is explicitly found in the start sequence, it is
copied to just before (not after) the ending reset sequence, with the
preceding sequence if necessary, to keep the effect of filling the line
even if the text is wrapped to multiple lines.

See L</ENVIRONMENT> section.

=head2 LESS

Because the I<Erase Line> sequence ends with C<K>, it is a good idea to
tell the B<less> command so, if you want to see the output using it.

    LESS=-cR
    LESSANSIENDCHARS=mK


=head1 ENVIRONMENT

If the environment variable C<NO_COLOR> is set, regardless of its
value, the colorization interface in this module will never produce color
sequences.  Primitive functions such as C<ansi_code> are not affected.
See L<https://no-color.org/>.

=for comment
If the module variable C<$NO_NO_COLOR> or C<ANSICOLOR_NO_NO_COLOR>
environment is true, C<NO_COLOR> value is ignored.

Function B<ansi_color> produces 256 or 24bit colors depending on the
value of the C<$RGB24> module variable.  24bit mode is also enabled when
the environment variable C<ANSICOLOR_RGB24> is set or C<COLORTERM> is
C<truecolor> or C<24bit>.

If the module variable C<$NO_RESET_EL> is set, or the
C<ANSICOLOR_NO_RESET_EL> environment variable is set, the I<Erase Line> sequence is not
produced with the RESET code, which is otherwise produced for a color
with background.  See L</RESET SEQUENCE>.

The environment variable C<TAC_COLOR_PACKAGE> selects the
implementation of color calculation, C<ColorObject> (default) or
C<Colouring>.  See L<Term::ANSIColor::Concise::Color>.


=head1 COLOR TABLE

The color table can be shown by the L<Term::ANSIColor::Concise::Table> module.
The following command will show the table of 256 colors.

  $ perl -MTerm::ANSIColor::Concise::Table=:all -e colortable

=begin html

<p><img width="750" src="https://raw.githubusercontent.com/tecolicom/Term-ANSIColor-Concise/main/images/colortable-s.png">

=end html

=begin html

<p><img width="750" src="https://raw.githubusercontent.com/tecolicom/Term-ANSIColor-Concise/main/images/colortable-rev-s.png">

=end html


=head1 LABEL COLOR FOR A BACKGROUND

The modifier C<+r90%y50> makes the color of a label from the color of
its background, as in a table of color samples:

    <color>+r90%y50/<color>

C<%y50> adds 50 to the luminance modulo 100, which puts the text in the
other half of the luminance range.  C<+r90> rotates the hue, and keeps
the luminance that C<%y50> starts from.  The background is the subject
and the label only describes it, so the label should be readable
without standing out, in an even tone over all backgrounds.  The aim is
not the highest contrast.

The tables below show the measurements behind this choice, for 960
background colors: hue 0 to 330 by 30, saturation 20, 50, 80 and 100,
and lightness 0 to 95 by 5, in 24bit mode.  C<Contrast> is the WCAG
contrast ratio between text and background, with the number of
backgrounds below 4.5.  C<Vivid> is the median CIELAB chroma of the
text on backgrounds of saturation 100 and lightness 30 to 70.

The rotation angle has almost no effect on the contrast, so it can be
chosen by appearance.  Vividness is at its lowest at 60 and 90 degrees,
and at its highest at 180 degrees, where saturated text on a saturated
background is hard on the eyes.  With 90 degrees, text on a blue
background has a red tint.

    Modifier       Contrast     Median  <4.5  Vivid
    %y50           4.38 - 5.89    5.24    14   28.0
    +r30%y50       4.39 - 5.92    5.24    14   27.5
    +r60%y50       4.39 - 5.89    5.24    14   24.5
    +r90%y50       4.39 - 5.92    5.25    14   24.5
    +r120%y50      4.38 - 5.91    5.25    15   26.0
    +r150%y50      4.39 - 5.90    5.24    15   34.4
    +r180%y50      4.38 - 5.89    5.25    15   48.0
    +r210%y50      4.38 - 5.92    5.24    14   42.4
    +r240%y50      4.38 - 5.90    5.24    13   42.1
    +r270%y50      4.39 - 5.92    5.24    14   38.3
    +r300%y50      4.38 - 5.91    5.25    15   34.4
    +r330%y50      4.39 - 5.90    5.24    14   31.7

The other candidates do not keep the contrast as even.  Hue rotation in
HSL (C<+c>) changes the luminance, and some text becomes unreadable.
Lower saturation (C<*s50>) changes the luminance after C<%y50> has set
it.  Gray text has no color at all.  Black or white text, whichever is
higher, gives the most contrast but the widest range.

    Modifier        Contrast      Median  <4.5  Vivid
    +c%y50          1.01 - 18.92    4.69   429   28.8
    %y50*s50        3.67 -  7.71    5.35    47   17.3
    +g%y50          4.21 -  5.89    5.16    49    0.0
    black or white  4.59 - 21.00   12.05     0      -

For text to be read for its own sake, this is not enough: it does not
fully meet the WCAG recommendations for normal text.
C<+r90%y50> is below 4.5 (level AA) on 14 of the 960 backgrounds, by at
most 0.11, all of them at luminance 48 to 50, where white text reaches
only 4.5 to 4.8.  It reaches 7 (level AAA) on none, while black or white
reaches it on 762; on the other 198 no color can.  Other offsets are
worse: C<%y48> is below 4.5 on 138 backgrounds and C<%y52> on 65.  Use
black or white text where the recommendations have to be met, though
the text then stands out against the background.

Contrast ratio and chroma are only guides to how the colors look.  To
compare them on your terminal, use F<t/cmap> in the distribution:

    t/cmap -m '%y50' -m '+r90%y50' -m '+r180%y50' -Z 100


=head1 SEE ALSO

=head2 L<Getopt::EX::Colormap>

This module was originally implemented in the L<Getopt::EX::Colormap>
module.  It provides an easy way to maintain labeled and indexed lists
for color handling in command line options.

You can handle user options like this:

    use Getopt::Long;
    my @opt_colormap;
    GetOptions('colormap|cm:s' => @opt_colormap);

    require Getopt::EX::Colormap;
    my %label = ( FILE => 'DR', LINE => 'Y', TEXT => '' );
    my @index = qw( /544 /545 /445 /455 /545 /554 );
    my $cm = Getopt::EX::Colormap
        ->new(HASH => \%label, LIST => \@index)
        ->load_params(@opt_colormap);

And then program can use it in two ways:

    print $cm->color('FILE', $filename);

    print $cm->index_color($index, $pattern);

This interface provides a simple uniform way to handle coloring
options for various tools.

=head2 L<App::ansiecho>

To use this module's functions directly from the command line,
L<App::ansiecho> is a good choice.  You can apply colors and effects to
echoed arguments.

=head2 L<App::Greple>

This code and L<Getopt::EX> were originally implemented as part of
the L<App::Greple> command.  It is still an intensive user of
this module's capabilities and would be a good use case.

=head2 L<Term::ANSIColor::Concise::Color>

The color class used by this module, and the spec of its
implementations.

=head2 L<Graphics::ColorObject>

For detailed information about color spaces other than RGB (such as HSL,
LCH, Lab, YIQ, etc.), refer to L<Graphics::ColorObject> which provides
comprehensive color space conversion capabilities used by this module.

=head2 OTHERS

L<https://en.wikipedia.org/wiki/ANSI_escape_code>

L<Graphics::ColorNames::X>

L<https://en.wikipedia.org/wiki/X11_color_names>

L<https://no-color.org/>

L<https://www.ecma-international.org/wp-content/uploads/ECMA-48_5th_edition_june_1991.pdf>

L<https://vt100.net/docs/vt100-ug/>

=head1 AUTHOR

Kazumasa Utashiro


=head1 COPYRIGHT

The following copyright notice applies to all the files provided in
this distribution, including binary files, unless explicitly noted
otherwise.

Copyright ©︎ 2015-2026 Kazumasa Utashiro


=head1 LICENSE

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=cut

#  LocalWords:  colormap colorize Cyan RGB cyan Wikipedia CSI ansi
#  LocalWords:  SGR
