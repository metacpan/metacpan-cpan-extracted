package Math::RiceMath::Knots::Bracket;
use strict;
use warnings;
use Math::RiceMath::Knots::Poly;
use Math::RiceMath::Knots::Braid;
use Math::RiceMath::Knots::Braids;
use Math::RiceMath::Knots::Diagram;
our $VERSION = 'v0.1.1';
my $P = 'Math::RiceMath::Knots::Poly::LaurentPoly';

sub root { my ( $p, $x ) = @_; $x = $p->[$x] while $p->[$x] != $x; return $x }

sub smoothing_state {
    my ( $pd, $bits ) = @_;
    my @p     = 0 .. $pd->edge_count;
    my $loops = $pd->edge_count;
    for my $r ( @{ $pd->crossings } ) {
        my ( $a, $b, $c, $d ) = @{$r};
        my @pairs = $bits & 1 ? ( [ $a, $d ], [ $b, $c ] ) : ( [ $a, $b ], [ $c, $d ] );
        $bits >>= 1;
        for my $pair (@pairs) {
            my ( $u, $v ) = map { root( \@p, $_ ) } @{$pair};
            if ( $u != $v ) { $p[$u] = $v; $loops-- }
        }
    }
    return ( $loops || 1, \@p );
}

sub extreme {
    my ( $pd,    $b ) = @_;
    my ( $loops, $p ) = smoothing_state( $pd, $b ? -1 : 0 );
    for my $r ( @{ $pd->crossings } ) {
        return ( $loops, 0 ) if root( $p, $r->[0] ) == root( $p, $r->[ $b ? 1 : 2 ] );
    }
    return ( $loops, 1 );
}
sub all_a_state_circles { my ($pd) = @_; return ( extreme( $pd, 0 ) )[0] }
sub all_b_state_circles { my ($pd) = @_; return ( extreme( $pd, 1 ) )[0] }
sub is_plus_adequate    { my ($pd) = @_; return ( extreme( $pd, 0 ) )[1] }
sub is_minus_adequate   { my ($pd) = @_; return ( extreme( $pd, 1 ) )[1] }

sub two_strand {
    my ( $pd, $delta ) = @_;
    my @letters = map { $pd->sign($_) } 0 .. $pd->crossing_count - 1;
    my $b       = Math::RiceMath::Knots::Braid->new( 2, \@letters );
    my $closed  = Math::RiceMath::Knots::Braids::braid_closure($b);
    return
        if join( q{;}, map { @{$_} } @{ $closed->crossings } ) ne
        join( q{;}, map { @{$_} } @{ $pd->crossings } );
    my ( $identity, $joined ) = ( $P->one, $P->zero );
    for my $s (@letters) {
        $joined   = $identity->shifted( -$s )->checked_sub( $joined->shifted( -3 * $s ) );
        $identity = $identity->shifted($s);
    }
    return $identity->checked_mul($delta)->checked_add($joined);
}

sub kauffman_bracket {
    my ($pd) = @_;
    my $n = $pd->crossing_count;
    Math::RiceMath::Knots::Error::InvalidInput->throw( 'pd', 'too many bracket crossings' )
        if $n > 24;
    return $P->one if !$n;
    my $delta = $P->from_coefficients( -2, [ -1, 0, 0, 0, -1 ] );
    my $fast  = two_strand( $pd, $delta );
    return $fast if defined $fast;
    my @counts;
    my $most = 0;

    for my $s ( 0 .. ( 1 << $n ) - 1 ) {
        my ($loops) = smoothing_state( $pd, $s );
        my $a = $n - unpack( '%32b*', pack( 'L', $s ) );
        $counts[$loops][$a]++;
        $most = $loops if $loops > $most;
    }
    my ( $power, $out ) = ( $P->one, $P->zero );
    for my $loops ( 1 .. $most ) {
        for my $a ( 0 .. $n ) {
            next if !$counts[$loops][$a];
            $out = $out->checked_add(
                $power->checked_scale( $counts[$loops][$a] )->shifted( 2 * $a - $n ) );
        }
        $power = $power->checked_mul($delta) if $loops < $most;
    }
    return $out;
}

sub jones_polynomial {
    my ($pd)  = @_;
    my $p     = kauffman_bracket($pd);
    my $w     = Math::RiceMath::Knots::Diagram::writhe($pd);
    my $start = ( 3 * $w - $p->high_exponent ) / 2;
    my @c     = (0) x 128;
    for my $i ( $p->low_exponent .. $p->high_exponent ) {
        my $v = $p->coefficient($i);
        next                                                               if !$v;
        Math::RiceMath::Knots::Error::NoValue->throw('odd Jones exponent') if ( $i - 3 * $w ) % 2;
        $c[ ( 3 * $w - $i ) / 2 - $start ]
            = Math::RiceMath::Knots::Poly::mul( $v, $w % 2 ? -1 : 1 );
    }
    return $P->from_coefficients( $start, \@c );
}
1;
__END__
=head1 NAME

Math::RiceMath::Knots::Bracket - exact bracket functions

=head1 SYNOPSIS

    use Math::RiceMath::Knots qw(PdCode kauffman_bracket); my $p = kauffman_bracket(PdCode->unknot);

=head1 DESCRIPTION

C<kauffman_bracket(pd)> returns the bracket in A; C<jones_polynomial(pd)>
normalizes it in sqrt(t). Both throw C<InvalidInput:pd> above 24 crossings and
C<NoValue> on overflow. C<all_a_state_circles(pd)>, C<all_b_state_circles(pd)>
count circles; C<is_plus_adequate(pd)>, C<is_minus_adequate(pd)> test distinct
smoothing circles. These four accept all valid diagrams.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0, at your option.

=cut
