package Math::RiceMath::Knots::Homfly;
use strict;
use warnings;
use integer;
use Math::RiceMath::Knots::Pd;
use Math::RiceMath::Knots::Poly;
our $VERSION = 'v0.1.1';

sub first_bad {
    my ($pd) = @_;
    my ( @cross, @under, @seen );
    for my $x ( 0 .. $pd->crossing_count - 1 ) {
        my $r = $pd->roles($x);
        $cross[ $r->{under_in} ] = $x;
        $under[ $r->{under_in} ] = 1;
        $cross[ $r->{over_in} ]  = $x;
    }

    # Labels increase along each component, so this is the prescribed traversal.
    for my $edge ( 1 .. $pd->edge_count ) {
        my $x = $cross[$edge];
        next if !defined $x || $seen[$x];
        $seen[$x] = 1;
        return $x if $under[$edge];
    }
    return;
}

sub binomial {
    my ( $n, $k ) = @_;
    $k = $n - $k if $n - $k < $k;
    my $value = 1;
    for my $i ( 0 .. $k - 1 ) {
        $value = Math::RiceMath::Knots::Poly::mul( $value, $n - $i ) / ( $i + 1 );
    }
    return $value;
}

sub add_unlink {
    my ( $pd, $term, $extra, $acc ) = @_;
    my ( $coeff, $v, $z ) = @{$term};
    my $degree = $pd->component_count + $extra - 1;
    for my $j ( 0 .. $degree ) {
        my $c = Math::RiceMath::Knots::Poly::mul( $coeff, binomial( $degree, $j ) );
        $c = Math::RiceMath::Knots::Poly::mul( $c, $j % 2 ? -1 : 1 );
        $acc->add_term( $c, $v + 2 * $j - $degree, $z - $degree );
    }
    return;
}

sub descend {
    my ( $pd, $term, $extra, $acc ) = @_;
    my ( $coeff, $v, $z ) = @{$term};
    my $x = first_bad($pd);
    return add_unlink( $pd, $term, $extra, $acc ) if !defined $x;
    my $s = $pd->sign($x);
    descend( $pd->switched($x), [ $coeff, $v + 2 * $s, $z ], $extra, $acc );
    my ( $smooth, $circles ) = $pd->smoothed($x);
    descend(
        $smooth,
        [ Math::RiceMath::Knots::Poly::mul( $coeff, $s ), $v + $s, $z + 1 ],
        $extra + $circles, $acc
    );
    return;
}

sub homfly_polynomial {
    my ($pd) = @_;
    Math::RiceMath::Knots::Error::InvalidInput->throw( 'pd', 'too many HOMFLY crossings' )
        if $pd->crossing_count > 20;
    my $out = Math::RiceMath::Knots::Poly::Poly2->zero;
    descend( $pd, [ 1, 0, 0 ], 0, $out );
    return $out;
}

sub braid_index_lower_bound {
    my ($pd) = @_;
    my $range = homfly_polynomial($pd)->v_range;
    Math::RiceMath::Knots::Error::NoValue->throw('HOMFLY polynomial has no v range')
        if !defined $range;
    return ( $range->[1] - $range->[0] ) / 2 + 1;
}
1;
__END__
=head1 NAME

Math::RiceMath::Knots::Homfly - exact HOMFLY-PT invariants

=head1 SYNOPSIS

    use Math::RiceMath::Knots qw(PdCode homfly_polynomial); my $p = homfly_polynomial(PdCode->unknot);

=head1 DESCRIPTION

Exact HOMFLY-PT polynomials and lower bounds for the braid index.

=head1 FUNCTIONS

=head2 homfly_polynomial(pd)

Returns C<Poly2> using descending skein recursion, with unknot value 1 and
C<v^-1 P(L+) - v P(L-) = z P(L0)>. Throws C<InvalidInput:pd> above 20
crossings and C<NoValue> on checked i64 overflow or exponents outside the window.

=head2 braid_index_lower_bound(pd)

Returns half the HOMFLY v span plus one. Shares its input limits and errors.
An empty polynomial range throws C<NoValue>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0, at your option.

=cut
