# -*- indent-tabs-mode: nil -*-

package Term::ANSIColor::Concise::Color;

our $VERSION = "3.09";

use v5.14;
use warnings;

our @ISA;

BEGIN {
    my $name = $ENV{TAC_COLOR_PACKAGE} || 'ColorObject';
    $name =~ /\A\w+\z/ or die "$name: invalid TAC_COLOR_PACKAGE\n";
    $name eq 'Color'
        and die "TAC_COLOR_PACKAGE=Color is now Colouring.\n";
    my $impl = "Term::ANSIColor::Concise::$name";
    (my $file = "$impl.pm") =~ s{::}{/}g;
    require $file;
    @ISA = ($impl);
}

1;

__END__

=encoding utf-8

=head1 NAME

Term::ANSIColor::Concise::Color - Color class of Term::ANSIColor::Concise

=head1 SYNOPSIS

    use Term::ANSIColor::Concise qw(color_object);
    my $color = color_object('<RoyalBlue>=y50');

    use Term::ANSIColor::Concise::Color;
    my $color = Term::ANSIColor::Concise::Color->rgb(255, 127, 80);
    my($r, $g, $b) = $color->rgb;
    my $y = $color->luminance;

=head1 DESCRIPTION

This is the color class used by L<Term::ANSIColor::Concise>.  The
calculation is done by an implementation class selected by the
environment variable C<TAC_COLOR_PACKAGE>, and this class inherits it.
Objects are always of this class, whichever implementation is used.

=head1 METHODS

=over 4

=item B<rgb>(I<R>, I<G>, I<B>)

=item B<rgb>()

With arguments (0 to 255), returns a new color.  Without them, returns
the RGB values of the color.

=item B<hsl>(I<H>, I<S>, I<L>)

=item B<hsl>()

With arguments (hue 0 to 360, saturation and lightness 0 to 100),
returns a new color.  Without them, returns the HSL values of the
color.

=item B<luminance>(I<Y>)

=item B<luminance>()

With an argument (0 to 100), returns a new color of the luminance.
Without it, returns the luminance of the color, 0 for black and 100
for white.  How the luminance is calculated depends on the
implementation, so the value for the same color can differ slightly.

=item B<greyscale>()

Returns a gray of the same lightness, that is, the color with the
saturation of 0 in HSL.

=item B<lch>(I<L>, I<C>, I<H>), B<lab>(I<L>, I<a>, I<b>)

Optional.  Available only when the implementation has them.  Check by
C<can>.

=back

=head1 SELECTING THE IMPLEMENTATION

The implementation is selected by C<TAC_COLOR_PACKAGE> when this class
is loaded.  The value is the name under C<Term::ANSIColor::Concise::>.

=over 4

=item C<ColorObject> (default)

L<Term::ANSIColor::Concise::ColorObject>, based on
L<Graphics::ColorObject>.  It has B<lch> and B<lab>, and the
luminance is the L of CIELAB.

=item C<Colouring>

L<Term::ANSIColor::Concise::Colouring>, based on L<Colouring::In>.  It
has no B<lch> and B<lab>, and the luminance is calculated by the CIE
coefficients of RGB.

=back

=head1 IMPLEMENTATION SPEC

An implementation class must provide these methods, with the arguments
and values described in L</METHODS>:

    rgb         make a color from RGB, and return RGB
    hsl         make a color from HSL, and return HSL
    luminance   return the luminance, and make a color of a luminance
    greyscale   make a gray of the same lightness

B<lch>, B<lab> and others are optional.  Callers check them by C<can>.

A method that makes a new color blesses it into C<ref $self || $self>,
so that the color stays of this class.

=head1 SEE ALSO

L<Term::ANSIColor::Concise>

L<Term::ANSIColor::Concise::ColorObject>

L<Term::ANSIColor::Concise::Colouring>

=cut
