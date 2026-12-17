package Math::RiceMath::Knots::Colorings;

use strict;
use warnings;
use Math::BigInt;
use Math::RiceMath::Knots::Error;
use Math::RiceMath::Knots::Pd;

our $VERSION = 'v0.1.2';

my $INVALID = 'Math::RiceMath::Knots::Error::InvalidInput';
my $NO      = 'Math::RiceMath::Knots::Error::NoValue';
my $LIMIT   = 65_536;
my $SMALL   = 2**31;
my $U128    = Math::BigInt->new(2)->bpow(128)->bdec;

# A count is a native integer while it is small, else a Math::BigInt; above u128 it is NoValue.
sub _checked {
    my ($v) = @_;
    $NO->throw('integer overflow') if $v > $U128;
    return $v < $SMALL ? $v->numify : $v;
}

sub _pow {
    my ( $base, $exp ) = @_;
    return Math::BigInt->new($base)->bpow($exp);
}

sub _is_prime {
    my ($p) = @_;
    return 0 if !_in_range($p);
    return 1 if $p == 2;
    return 0 if $p % 2 == 0;
    for ( my $d = 3; $d * $d <= $p; $d += 2 ) {
        return 0 if $p % $d == 0;
    }
    return 1;
}

sub _in_range {
    my ($n) = @_;
    return defined $n && $n =~ m{\A\d+\z}xms && $n >= 2 && $n < $LIMIT;
}

# The arc number of each edge: an arc starts at each under_out edge; a component with no
# under pass is an arc of its own. Returns the owner map and the arc count.
sub _arc_columns {
    my ($pd)  = @_;
    my $count = $pd->crossing_count;
    my %open  = map { $pd->roles($_)->{under_out} => 1 } 0 .. $count - 1;
    my %owner;
    for my $index ( 0 .. $count - 1 ) {
        my $edge = $pd->roles($index)->{under_out};
        while ( !defined $owner{$edge} ) {
            $owner{$edge} = $index;
            $edge = $pd->next_edge($edge);
            last if !defined $edge || $open{$edge};
        }
    }
    return ( \%owner, _paint_free( $pd, \%owner, $count ) );
}

sub _paint_free {
    my ( $pd, $owner, $count ) = @_;
    for my $start ( 1 .. $pd->edge_count ) {
        next if defined $owner->{$start};
        my $edge = $start;
        while ( defined $edge ) {
            $owner->{$edge} = $count;
            $edge = $pd->next_edge($edge);
            last if defined $edge && $edge == $start;
        }
        $count++;
    }
    return $count;
}

sub _write_rows {
    my ( $pd, $owner, $width, $q ) = @_;
    my @m = map { [ (0) x $width ] } 1 .. $pd->crossing_count;
    for my $index ( 0 .. $pd->crossing_count - 1 ) {
        my $r = $pd->roles($index);
        for my $pair ( [ $r->{over_in}, 2 ], [ $r->{under_in}, $q - 1 ],
            [ $r->{under_out}, $q - 1 ] )
        {
            my $column = $owner->{ $pair->[0] };
            $m[$index][$column] = ( $m[$index][$column] + $pair->[1] ) % $q;
        }
    }
    return \@m;
}

sub _inverse_mod {
    my ( $value, $q ) = @_;
    my ( $r0, $r1, $x0, $x1 ) = ( $value, $q, 1, 0 );
    while ( $r1 != 0 ) {
        my $quotient = int( $r0 / $r1 );
        ( $r0, $r1 ) = ( $r1, $r0 % $r1 );
        ( $x0, $x1 ) = ( $x1, $x0 - $quotient * $x1 );
    }
    return $x0 % $q;
}

# Gauss-Jordan rank over GF(p).
sub _rank {
    my ( $m, $height, $width, $p ) = @_;
    my $found = 0;
    for my $column ( 0 .. $width - 1 ) {
        my ($at) = grep { $m->[$_][$column] != 0 } $found .. $height - 1;
        next if !defined $at;
        @{$m}[ $found, $at ] = @{$m}[ $at, $found ];
        my $inverse = _mod_pow( $m->[$found][$column], $p - 2, $p );
        $m->[$found] = [ map { ( $_ * $inverse ) % $p } @{ $m->[$found] } ];
        _clear_column( $m, $found, $height, $column, $p );
        $found++;
    }
    return $found;
}

sub _mod_pow {
    my ( $base, $exp, $modulus ) = @_;
    my $acc = 1;
    while ( $exp > 0 ) {
        $acc = ( $acc * $base ) % $modulus if $exp & 1;
        $exp >>= 1;
        $base = ( $base * $base ) % $modulus;
    }
    return $acc;
}

sub _clear_column {
    my ( $m, $pivot_at, $height, $column, $p ) = @_;
    my $pivot_row = $m->[$pivot_at];
    for my $index ( grep { $_ != $pivot_at } 0 .. $height - 1 ) {
        my $factor = $m->[$index][$column] or next;
        my $row    = $m->[$index];
        $row->[$_] = ( $row->[$_] + $p - ( $factor * $pivot_row->[$_] ) % $p ) % $p
            for 0 .. $#{$row};
    }
    return;
}

sub _nullity {
    my ( $pd, $p ) = @_;
    return 1 if $pd->crossing_count == 0;
    my ( $owner, $width ) = _arc_columns($pd);
    my $m     = _write_rows( $pd, $owner, $width, $p );
    my $found = _rank( $m, $pd->crossing_count, $width, $p );
    return $width > $found ? $width - $found : 0;
}

sub fox_coloring_count {
    my ( $pd, $p ) = @_;
    $INVALID->throw( 'p', 'must be a prime below 2^16' ) if !_is_prime($p);
    return _checked( _pow( $p, _nullity( $pd, $p ) ) );
}

sub is_tricolorable {
    my ($pd) = @_;
    return _nullity( $pd, 3 ) >= 2 ? 1 : 0;
}

sub _valuation {
    my ( $value, $prime ) = @_;
    my $exponent = 0;
    while ( $value != 0 && $value % $prime == 0 ) {
        $value = int( $value / $prime );
        $exponent++;
    }
    return $exponent;
}

# The first entry (row-major) of least p-valuation in the trailing block, or nothing.
sub _pivot {
    my ( $m, $rank, $height, $width, $prime ) = @_;
    my ( $best, $key );
    for my $r ( $rank .. $height - 1 ) {
        for my $c ( $rank .. $width - 1 ) {
            next if $m->[$r][$c] == 0;
            my $v = _valuation( $m->[$r][$c], $prime );
            ( $best, $key ) = ( [ $r, $c ], $v ) if !defined $key || $v < $key;
        }
    }
    return $best;
}

sub _eliminate {
    my ( $m, $rank, $q, $divisor ) = @_;
    my ( $height, $width ) = ( scalar @{$m}, scalar @{ $m->[0] } );
    my $pivot_row = $m->[$rank];
    for my $line ( @{$m}[ $rank + 1 .. $height - 1 ] ) {
        my $factor = int( $line->[$rank] / $divisor );
        $line->[$_] = ( $line->[$_] + $q - ( $factor * $pivot_row->[$_] ) % $q ) % $q
            for $rank .. $width - 1;
    }
    $pivot_row->[$_] = 0 for $rank + 1 .. $width - 1;
    return;
}

# The exponent of the prime in the kernel size of the Fox matrix modulo q = prime^exponent.
sub _kernel_exponent {
    my ( $pd, $prime, $q, $exponent ) = @_;
    my $height = $pd->crossing_count;
    return $exponent if $height == 0;
    my ( $owner, $width ) = _arc_columns($pd);
    my $m = _write_rows( $pd, $owner, $width, $q );
    my ( $rank, $total ) = ( 0, 0 );
    while ( $rank < ( $height < $width ? $height : $width ) ) {
        my $at = _pivot( $m, $rank, $height, $width, $prime ) or last;
        @{$m}[ $rank, $at->[0] ] = @{$m}[ $at->[0], $rank ];
        @{$_}[ $rank, $at->[1] ] = @{$_}[ $at->[1], $rank ] for @{$m};
        my $v       = _valuation( $m->[$rank][$rank], $prime );
        my $divisor = $prime**$v;
        my $inverse = _inverse_mod( int( $m->[$rank][$rank] / $divisor ), $q );
        $m->[$rank][$_] = ( $m->[$rank][$_] * $inverse ) % $q for $rank .. $width - 1;
        _eliminate( $m, $rank, $q, $divisor );
        $total += $v;
        $rank++;
    }
    return $total + $exponent * ( $width - $rank );
}

# The kernel exponent of each prime power of n: the product of counts, or the colorable flag.
sub _coloring_mod {
    my ( $pd, $n, $count ) = @_;
    $INVALID->throw( 'n', 'must satisfy 2 <= n < 2^16' ) if !_in_range($n);
    my ( $remaining, $prime, $result ) = ( $n, 2, Math::BigInt->new(1) );
    while ( $remaining > 1 ) {
        $prime = $remaining if $prime * $prime > $remaining;
        my ( $power, $exponent ) = ( 1, 0 );
        while ( $remaining % $prime == 0 ) {
            $remaining = int( $remaining / $prime );
            $power *= $prime;
            $exponent++;
        }
        if ($exponent) {
            my $kernel = _kernel_exponent( $pd, $prime, $power, $exponent );
            return 1                                 if !$count && $kernel > $exponent;
            $result->bmul( _pow( $prime, $kernel ) ) if $count;
            _checked($result);
        }
        $prime++;
    }
    return $count ? _checked($result) : 0;
}

sub fox_coloring_count_mod {
    my ( $pd, $n ) = @_;
    return _coloring_mod( $pd, $n, 1 );
}

sub is_fox_colorable {
    my ( $pd, $n ) = @_;
    return _coloring_mod( $pd, $n, 0 );
}

1;

__END__

=head1 NAME

Math::RiceMath::Knots::Colorings - Fox colorings of a PD code

=head1 SYNOPSIS

    use Math::RiceMath::Knots::Colorings;
    my $count = Math::RiceMath::Knots::Colorings::fox_coloring_count( $pd, 3 );

=head1 DESCRIPTION

Counts Fox colourings and tests for nonconstant colourings of checked diagrams.

=head1 FUNCTIONS

=head2 fox_coloring_count

C<fox_coloring_count($pd, $p)> is the number of Fox colorings modulo the prime C<$p>
below 2^16. C<InvalidInput> (C<p>) when C<$p> is not such a prime; C<NoValue> when the
count does not fit in 128 bits. A count above 2^31 is a L<Math::BigInt>.

=head2 is_tricolorable

C<is_tricolorable($pd)> is 1 when a Fox 3-coloring uses more than one color, else 0.

=head2 fox_coloring_count_mod

C<fox_coloring_count_mod($pd, $n)> is the number of Fox colorings modulo C<$n>,
C<2 E<lt>= $n E<lt> 2^16>. C<InvalidInput> (C<n>) outside the range; C<NoValue> on overflow.

=head2 is_fox_colorable

C<is_fox_colorable($pd, $n)> is 1 when a Fox coloring modulo C<$n> uses more than one
color, else 0. C<InvalidInput> (C<n>) outside the range.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0, at your option.

=cut
