package Math::RiceMath::GraphInvariants::Charpoly;
use strict;
use warnings;
use Math::RiceMath::GraphInvariants::Poly qw(sum mul checked);
use Exporter                              qw(import);
our @EXPORT_OK = qw(characteristic_polynomial laplacian_characteristic_polynomial
    signless_laplacian_characteristic_polynomial distance_characteristic_polynomial
    seidel_characteristic_polynomial walk_count closed_walk_count);

sub matrix {
    my ( $g, $kind ) = @_;
    my $n = $g->order;
    my @m;
    for my $i ( 0 .. $n - 1 ) {
        my @row;
        for my $j ( 0 .. $n - 1 ) {
            my $edge = $g->has_edge( $i, $j ) ? 1 : 0;
            my $v    = $edge;
            $v = $i == $j ? $g->degree($i) : -$edge        if $kind eq 'laplacian';
            $v = $i == $j ? $g->degree($i) : $edge         if $kind eq 'signless';
            $v = $i == $j ? 0              : 1 - 2 * $edge if $kind eq 'seidel';
            push @row, $v;
        }
        if ( $kind eq 'distance' ) {
            @row = (undef) x $n;
            $row[$i] = 0;
            my @queue = ($i);
            for ( my $pos = 0; $pos < @queue; $pos++ ) {
                my $v = $queue[$pos];
                for my $w ( 0 .. $n - 1 ) {
                    next if defined $row[$w] || !$g->has_edge( $v, $w );
                    $row[$w] = $row[$v] + 1;
                    push @queue, $w;
                }
            }
            Math::RiceMath::GraphInvariants::Error::NoValue->throw(
                reason => 'the graph is not connected' )
                if @queue != $n;
        }
        push @m, \@row;
    }
    return \@m;
}

sub dot {
    my ( $a, $prev, $i, $j, $n ) = @_;
    my $sum = 0;
    for my $t ( 0 .. $n - 1 ) {
        next if !$a->[$i][$t] || !$prev->[$t][$j];
        $sum = sum( $sum, mul( $a->[$i][$t], $prev->[$t][$j] ), 0 );
    }
    return $sum;
}

sub poly {
    my ( $g, $kind ) = @_;
    local $Math::RiceMath::GraphInvariants::Poly::CACHE
        = ( grep { $g->degree($_) != $g->degree(0) } 0 .. $g->order - 1 ) ? undef : {};
    my $n    = $g->order;
    my $m    = matrix( $g, $kind );
    my @c    = ( (0) x $n, 1 );
    my $prev = [ map { [ (0) x $n ] } 0 .. $n - 1 ];
    for my $k ( 1 .. $n ) {
        my @prod;
        for my $i ( 0 .. $n - 1 ) {
            my @row = map { dot( $m, $prev, $i, $_, $n ) } 0 .. $n - 1;
            $row[$i] = sum( $row[$i], $c[ $n + 1 - $k ], 0 );
            push @prod, \@row;
        }
        $prev = \@prod;
        my $trace = 0;
        for my $i ( 0 .. $n - 1 ) {
            $trace = sum( $trace, dot( $m, $prev, $i, $i, $n ), 0 );
        }
        my ( $q, $r ) = Math::BigInt->new("$trace")->bdiv($k);
        Math::RiceMath::GraphInvariants::Error::NoValue->overflow if !$r->is_zero;
        $c[ $n - $k ] = checked( $q->bneg, 0 );
    }
    return Math::RiceMath::GraphInvariants::IntPoly->from_coefficients( \@c );
}
sub characteristic_polynomial           { my ($g) = @_; return poly( $g, 'adjacency' ); }
sub laplacian_characteristic_polynomial { my ($g) = @_; return poly( $g, 'laplacian' ); }

sub signless_laplacian_characteristic_polynomial { my ($g) = @_; return poly( $g, 'signless' ); }
sub distance_characteristic_polynomial           { my ($g) = @_; return poly( $g, 'distance' ); }
sub seidel_characteristic_polynomial             { my ($g) = @_; return poly( $g, 'seidel' ); }

sub walks {
    my ( $g, $k, $closed ) = @_;
    local $Math::RiceMath::GraphInvariants::Poly::CACHE
        = ( grep { $g->degree($_) != $g->degree(0) } 0 .. $g->order - 1 ) ? undef : {};
    Math::RiceMath::GraphInvariants::Error::InvalidInput->throw(
        name   => 'k',
        reason => 'walk length must be at most 128'
    ) if $k < 0 || $k > 128 || $k != int $k;
    my $n = $g->order;
    my @neighbors;
    for my $v ( 0 .. $n - 1 ) {
        push @neighbors, [ grep { $g->has_edge( $v, $_ ) } 0 .. $n - 1 ];
    }
    my $total = 0;
    for my $source ( 0 .. ( $closed ? $n - 1 : 0 ) ) {
        my @v = map { $closed ? ( $_ == $source ? 1 : 0 ) : 1 } 0 .. $n - 1;
        for ( 1 .. $k ) {
            my @next;
            for my $i ( 0 .. $n - 1 ) {
                my $sum = 0;
                $sum = sum( $sum, $v[$_], 128 )
                    for @{ $neighbors[$i] };
                push @next, $sum;
            }
            @v = @next;
        }
        for my $i ( $closed ? ($source) : ( 0 .. $n - 1 ) ) {
            $total = sum( $total, $v[$i], 128 );
        }
    }
    return $total;
}
sub walk_count        { my ( $g, $k ) = @_; return walks( $g, $k, 0 ); }
sub closed_walk_count { my ( $g, $k ) = @_; return walks( $g, $k, 1 ); }
1;
__END__

=head1 NAME

Math::RiceMath::GraphInvariants::Charpoly - Exact characteristic polynomials and walks

=head1 SYNOPSIS

    use Math::RiceMath::GraphInvariants::Charpoly qw(characteristic_polynomial);
    use Math::RiceMath::GraphInvariants::Graph ();

    my $poly = characteristic_polynomial( Math::RiceMath::GraphInvariants::Graph->cycle(4) );
    print join( q{ }, @{ $poly->coefficients } ), "\n";

=head1 DESCRIPTION

C<characteristic_polynomial(g)> uses A;
C<laplacian_characteristic_polynomial(g)> /
C<signless_laplacian_characteristic_polynomial(g)> use D-A / D+A.
C<distance_characteristic_polynomial(g)> uses edge distances (NoValue if disconnected).
C<seidel_characteristic_polynomial(g)> uses J-I-2A.
Ascending IntPoly; empty gives one. Rust checked i128 LeVerrier order, O(n^4).
C<walk_count(g,k)> sums A^k; C<closed_walk_count(g,k)> takes its trace, using
checked u128 vectors in O(k(n+m)) and O(nk(n+m)) time respectively.
Length zero gives vertex count. k above 128 throws InvalidInput named C<k>;
intermediate overflow throws NoValue.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright Kevin J. Rice. This software is available under MIT OR Apache-2.0.

=cut
