package Math::RiceMath::UnitsGlue::Format;

use strict;
use warnings;
use Math::RiceMath::UnitsGlue::Error;
use Math::RiceMath::UnitsGlue::Dimension;
use Math::RiceMath::UnitsGlue::Lookup;

my $ERR = 'Math::RiceMath::UnitsGlue::Error';
my $DIM = 'Math::RiceMath::UnitsGlue::Dimension';

sub _invalid {
    my ( $name, $reason ) = @_;
    return "${ERR}::InvalidInput"->new( name => $name, reason => $reason )->throw;
}

# $buf is a reference to a byte string; its length is the capacity.
sub format_base {
    my ( $d, $buf ) = @_;
    my @symbols = @{ $DIM->BASE_UNITS };
    my @parts;
    for my $i ( 0 .. $#symbols ) {
        my $e = $d->{exponents}[$i];
        next if $e == 0;
        push @parts, $e == 1 ? $symbols[$i] : "$symbols[$i]^$e";
    }
    my $text = @parts ? join( q{*}, @parts ) : '1';
    _invalid( 'buf', 'is too short for the text' ) if length( ${$buf} ) < length $text;
    substr( ${$buf}, 0, length $text, $text );
    return $text;
}

sub _same {
    my ( $x, $y ) = @_;
    return 0
        if join( q{,}, @{ $x->dimension->{exponents} } ) ne join q{,},
        @{ $y->dimension->{exponents} };
    return
           $x->factor->to_string eq $y->factor->to_string
        && $x->pi == $y->pi
        && $x->offset->to_string eq $y->offset->to_string
        && $x->value == $y->value;
}

sub symbol_of {
    my ($u)   = @_;
    my ($row) = grep { _same( $_->unit, $u ) } @{ Math::RiceMath::UnitsGlue::Lookup::units() };
    return $row->symbol if $row;
    return _invalid( 'u', 'no unit of the table is equal' );
}

1;

__END__

=head1 NAME

Math::RiceMath::UnitsGlue::Format - the SI base form of a dimension and the table symbol of a unit

=head1 SYNOPSIS

    my $buf  = "\0" x 32;
    my $text = Math::RiceMath::UnitsGlue::Format::format_base( $dimension, \$buf );

=head1 DESCRIPTION

A port of the Rust module C<format>. C<format_base(d, buf)> joins the SI base
symbols with exponent other than 0 by C<*> (C<^> and the exponent unless it is
1); the dimensionless dimension gives C<1>. C<buf> is a reference to a byte
string whose length is the capacity; the text is written to it and returned.
It throws C<InvalidInput> (C<buf>) when the text does not fit. C<symbol_of(u)>
gives the symbol of the first table row equal to C<u> or throws C<InvalidInput>
(C<u>).

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0.

=cut
