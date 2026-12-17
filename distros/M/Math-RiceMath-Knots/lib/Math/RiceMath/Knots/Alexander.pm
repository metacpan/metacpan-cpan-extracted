package Math::RiceMath::Knots::Alexander;

use strict;
use warnings;
use Math::BigInt;
use Math::RiceMath::Knots::Error;
use Math::RiceMath::Knots::Pd;
use Math::RiceMath::Knots::Poly;

our $VERSION = 'v0.1.2';

my $MAX         = 20;
my $INVALID     = 'Math::RiceMath::Knots::Error::InvalidInput';
my $NO          = 'Math::RiceMath::Knots::Error::NoValue';
my $SMALL       = 2**31;
my $LaurentPoly = 'Math::RiceMath::Knots::Poly::LaurentPoly';

# A value is a native integer while it is small, else a Math::BigInt inside the i128 range.
sub _norm {
    my ($v) = @_;
    return $v if !ref $v;
    Math::RiceMath::Knots::Poly::checked( $v, 128 );
    return abs $v < $SMALL ? $v->numify : $v;
}

sub _mul {
    my ( $x, $y ) = @_;
    return $x * $y if !ref $x && !ref $y && abs $x < $SMALL && abs $y < $SMALL;
    return _norm( Math::BigInt->new($x)->bmul($y) );
}

sub _sub {
    my ( $x, $y ) = @_;
    return $x - $y if !ref $x && !ref $y && abs $x < $SMALL * $SMALL && abs $y < $SMALL * $SMALL;
    return _norm( Math::BigInt->new($x)->bsub($y) );
}

sub _add {
    my ( $x, $y ) = @_;
    return _sub( $x, _mul( $y, -1 ) );
}

sub _div {
    my ( $n, $d ) = @_;
    my ( $q, $r ) = Math::BigInt->new($n)->bdiv($d);
    $NO->throw('the determinant division is not exact') if $r != 0;
    return _norm($q);
}

# Fraction-free Bareiss determinant of a square matrix (array of rows).
sub _determinant {
    my ( $m, $size ) = @_;
    return 1 if $size == 0;
    my ( $previous, $sign ) = ( 1, 1 );
    for my $k ( 0 .. $size - 2 ) {
        my ($pivot_row) = grep { $m->[$_][$k] != 0 } $k .. $size - 1;
        return 0 if !defined $pivot_row;
        if ( $pivot_row != $k ) {
            @{$m}[ $k, $pivot_row ] = @{$m}[ $pivot_row, $k ];
            $sign = -$sign;
        }
        my $pivot = $m->[$k][$k];
        for my $i ( $k + 1 .. $size - 1 ) {
            my $lead = $m->[$i][$k];
            for my $j ( $k + 1 .. $size - 1 ) {
                my $diff = _sub( _mul( $m->[$i][$j], $pivot ), _mul( $lead, $m->[$k][$j] ) );
                $m->[$i][$j] = _div( $diff, $previous );
            }
            $m->[$i][$k] = 0;
        }
        $previous = $pivot;
    }
    return _mul( $m->[ $size - 1 ][ $size - 1 ], $sign );
}

# The arc number of each edge; an arc starts at each under_out edge.
sub _arcs {
    my ($pd) = @_;
    my %start = map { $pd->roles($_)->{under_out} => 1 } 0 .. $pd->crossing_count - 1;
    my ( %arc, $number );
    $number = 0;
    for my $first ( grep { $start{$_} } 1 .. 2 * $pd->crossing_count ) {
        my $edge = $first;
        do {
            $arc{$edge} = $number;
            $edge = $pd->next_edge($edge);
        } while ( !$start{$edge} );
        $number++;
    }
    return \%arc;
}

sub _sample {
    my ( $pd, $arc, $t ) = @_;
    my $size = $pd->crossing_count - 1;
    my @m    = map { [ (0) x $size ] } 1 .. $size;
    for my $x ( 0 .. $size - 1 ) {
        my $r     = $pd->roles($x);
        my @under = $r->{positive} ? ( $t, -1 ) : ( -1, $t );
        for my $pair (
            [ $r->{over_in},   1 - $t ],
            [ $r->{under_in},  $under[0] ],
            [ $r->{under_out}, $under[1] ]
            )
        {
            my $column = $arc->{ $pair->[0] };
            $m[$x][$column] = _add( $m[$x][$column], $pair->[1] ) if $column < $size;
        }
    }
    return _determinant( \@m, $size );
}

# Newton divided differences on the nodes 0..$size, then the coefficients of t^0 .. t^$size.
sub _interpolate {
    my ( $d, $size ) = @_;
    for my $order ( 1 .. $size ) {
        for my $j ( reverse $order .. $size ) {
            $d->[$j] = _div( _sub( $d->[$j], $d->[ $j - 1 ] ), $order );
        }
    }
    my @c = ( $d->[$size], (0) x ( $MAX - 1 ) );
    for my $k ( reverse 0 .. $size - 1 ) {
        my $previous = 0;
        for my $i ( 0 .. $MAX - 1 ) {
            my $old = $c[$i];
            $c[$i] = _sub( $previous, _mul( $old, $k ) );
            $previous = $old;
        }
        $c[0] = _add( $c[0], $d->[$k] );
    }
    return \@c;
}

sub _normalize {
    my ($c) = @_;
    my @nz = grep { $c->[$_] != 0 } 0 .. $#{$c};
    $NO->throw('integer overflow') if !@nz;
    my ( $first, $final ) = ( $nz[0], $nz[-1] );
    my $sum = 0;
    $sum = _add( $sum, $_ ) for @{$c};
    $NO->throw('the Alexander minor cannot be normalized')
        if ( $sum != 1 && $sum != -1 ) || ( $final - $first ) % 2;
    my @out
        = map { Math::RiceMath::Knots::Poly::checked( Math::BigInt->new( _mul( $_, $sum ) ), 64 ) }
        @{$c}[ $first .. $final ];
    return $LaurentPoly->from_coefficients( -( $final - $first ) / 2, \@out );
}

sub alexander_polynomial {
    my ($pd) = @_;
    $INVALID->throw( 'pd', 'the diagram must be a knot' ) if $pd->component_count != 1;
    $INVALID->throw( 'pd', 'too many crossings for the Alexander polynomial' )
        if $pd->crossing_count > $MAX;
    return $LaurentPoly->one if $pd->crossing_count == 0;
    my $size = $pd->crossing_count - 1;
    my $arc  = _arcs($pd);
    my @d    = map { _sample( $pd, $arc, $_ ) } 0 .. $size;
    return _normalize( _interpolate( \@d, $size ) );
}

sub conway_polynomial {
    my ($pd)     = @_;
    my $delta    = alexander_polynomial($pd);
    my $u        = $LaurentPoly->from_coefficients( 0, [ 2, 0, 1 ] );
    my $previous = $LaurentPoly->monomial( 2, 0 );
    my $current  = $u;
    my $result   = $LaurentPoly->monomial( $delta->coefficient(0), 0 );
    for my $k ( 1 .. ( $delta->high_exponent // 0 ) ) {
        $result = $result->checked_add( $current->checked_scale( $delta->coefficient($k) ) );
        my $next = $u->checked_mul($current)->checked_sub($previous);
        ( $previous, $current ) = ( $current, $next );
    }
    return $result;
}

sub knot_determinant {
    my ($pd) = @_;
    my $value = Math::BigInt->new( alexander_polynomial($pd)->evaluate(-1) )->babs;
    $NO->throw('integer overflow') if $value >= Math::BigInt->new(2)->bpow(64);
    return $value->bstr;
}

sub arf_invariant {
    my ($pd) = @_;
    return Math::BigInt->new( conway_polynomial($pd)->coefficient(2) )->bmod(2)->bstr;
}

1;

__END__

=head1 NAME

Math::RiceMath::Knots::Alexander - Alexander and Conway polynomials, determinant, Arf invariant

=head1 SYNOPSIS

    use Math::RiceMath::Knots qw(PdCode alexander_polynomial); my $p = alexander_polynomial(PdCode->unknot);

=head1 DESCRIPTION

Port of the Rust module C<alexander>. A diagram must be a knot with at most 20 crossings,
else an C<InvalidInput> error named C<pd> is thrown. An overflow is a C<NoValue> error.

=head2 alexander_polynomial

The normalized Alexander polynomial as a C<LaurentPoly>.

=head2 conway_polynomial

The Conway polynomial in C<z> as a C<LaurentPoly>.

=head2 knot_determinant

The absolute value of the Alexander polynomial at C<t = -1>, as a digit string.

=head2 arf_invariant

The Arf invariant, 0 or 1.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0, at your option.

=cut
