package Math::RiceMath::GraphInvariants::Metric;
use strict;
use warnings;
use integer;
use Exporter                               qw(import);
use Math::RiceMath::GraphInvariants::Error ();
our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(component_count diameter radius wiener_index girth triangle_count
    eccentricity center periphery is_bipartite odd_girth hyper_wiener_index degree_distance gutman_index);

sub _no_value {
    my ($reason) = @_;
    return Math::RiceMath::GraphInvariants::Error::NoValue->throw( reason => $reason );
}

sub _distances {
    my ( $g, $s ) = @_;
    my @ds = (-1) x $g->order;
    $ds[$s] = 0;
    my @queue = ($s);
    for ( my $i = 0; $i < @queue; $i++ ) {
        my $u = $queue[$i];
        for my $v ( 0 .. $g->order - 1 ) {
            next if $ds[$v] >= 0 || !$g->has_edge( $u, $v );
            $ds[$v] = $ds[$u] + 1;
            push @queue, $v;
        }
    }
    return \@ds;
}

sub component_count {
    my ($g) = @_;
    my ( $seen, $count ) = ( 0, 0 );
    for my $u ( 0 .. $g->order - 1 ) {
        next if $seen & ( 1 << $u );
        my $ds = _distances( $g, $u );
        $seen |= 1 << $_ for grep { $ds->[$_] >= 0 } 0 .. $g->order - 1;
        $count++;
    }
    return $count;
}

sub eccentricity {
    my ( $g, $v ) = @_;
    Math::RiceMath::GraphInvariants::Error::InvalidInput->throw(
        name   => 'v',
        reason => 'must be less than the graph order'
    ) if !defined $v || $v !~ /\A\d+\z/xms || $v >= $g->order;
    my $best = 0;
    for my $d ( @{ _distances( $g, $v ) } ) {
        _no_value('the graph is not connected') if $d < 0;
        $best = $d                              if $d > $best;
    }
    return $best;
}

sub _extreme {
    my ( $g, $minimum, $vertices ) = @_;
    _no_value('the graph has no vertices') if !$g->order;
    my @ecc  = map { eccentricity( $g, $_ ) } 0 .. $g->order - 1;
    my $best = $ecc[0];
    for my $e (@ecc) { $best = $e if $minimum ? $e < $best : $e > $best; }
    return $best if !$vertices;
    my $mask = 0;
    $mask |= 1 << $_ for grep { $ecc[$_] == $best } 0 .. $#ecc;
    return $mask;
}
sub diameter  { my ($g) = @_; return _extreme( $g, 0, 0 ); }
sub radius    { my ($g) = @_; return _extreme( $g, 1, 0 ); }
sub center    { my ($g) = @_; return _extreme( $g, 1, 1 ); }
sub periphery { my ($g) = @_; return _extreme( $g, 0, 1 ); }

sub girth {
    my ($g)   = @_;
    my $best  = 33;
    my $edges = $g->edges;
    while ( my $edge = $edges->next_edge ) {
        my ( $u, $v ) = @{$edge};
        my $d = _distances( $g->without_edge( $u, $v ), $u )->[$v];
        $best = $d + 1 if $d >= 0 && $d + 1 < $best;
    }
    return $best < 33 ? $best : _no_value('the graph has no cycle');
}

sub triangle_count {
    my ($g)   = @_;
    my $count = 0;
    my $edges = $g->edges;
    while ( my $edge = $edges->next_edge ) {
        my ( $u, $v ) = @{$edge};
        $count += $g->has_edge( $u, $_ ) && $g->has_edge( $v, $_ ) ? 1 : 0
            for $v + 1 .. $g->order - 1;
    }
    return $count;
}

sub _odd_cycle {
    my ($g) = @_;
    my $best = 65;
    for my $s ( 0 .. $g->order - 1 ) {
        my $ds    = _distances( $g, $s );
        my $edges = $g->edges;
        while ( my $edge = $edges->next_edge ) {
            my ( $a, $b ) = @{$ds}[ @{$edge} ];
            $best = 2 * $a + 1 if $a >= 0 && $a == $b && 2 * $a + 1 < $best;
        }
    }
    return $best;
}

sub odd_girth {
    my ($g) = @_;
    my $b = _odd_cycle($g);
    return $b < 65 ? $b : _no_value('the graph has no odd cycle');
}
sub is_bipartite { my ($g) = @_; return _odd_cycle($g) == 65 ? 1 : 0; }

# n <= 32, d <= 31 and degrees <= 31 bound every sum below 2**24; no u64 overflow is possible.
sub _weighted {
    my ( $g, $kind ) = @_;
    _no_value('the graph has no vertices') if !$g->order;
    my $sum = 0;
    for my $u ( 0 .. $g->order - 1 ) {
        my $ds = _distances( $g, $u );
        _no_value('the graph is not connected') if grep { $_ < 0 } @{$ds};
        for my $v ( $u + 1 .. $g->order - 1 ) {
            my ( $d, $a, $b ) = ( $ds->[$v], $g->degree($u), $g->degree($v) );
            my @terms = ( $d, ( $d * $d + $d ) / 2, ( $a + $b ) * $d, $a * $b * $d );
            $sum += $terms[$kind];
        }
    }
    return $sum;
}
sub wiener_index       { my ($g) = @_; return _weighted( $g, 0 ); }
sub hyper_wiener_index { my ($g) = @_; return _weighted( $g, 1 ); }
sub degree_distance    { my ($g) = @_; return _weighted( $g, 2 ); }
sub gutman_index       { my ($g) = @_; return _weighted( $g, 3 ); }
1;
__END__

=head1 NAME

Math::RiceMath::GraphInvariants::Metric - Exact distance and cycle invariants

=head1 SYNOPSIS

    use Math::RiceMath::GraphInvariants::Metric qw(diameter);
    use Math::RiceMath::GraphInvariants::Graph ();

    print diameter( Math::RiceMath::GraphInvariants::Graph->cycle(4) ), "\n";

=head1 DESCRIPTION

All functions take a Graph, with unit edge distances. C<component_count(g)> counts components;
C<triangle_count(g)> counts unordered triangles, including zero on an empty graph.
C<eccentricity(g, v)> returns the greatest distance from C<v>; invalid C<v> throws InvalidInput.
C<diameter(g)> and C<radius(g)> return the greatest and least eccentricities.
C<center(g)> and C<periphery(g)> return bitsets selecting those extremal vertices.
C<wiener_index(g)> sums unordered pair distances; C<hyper_wiener_index(g)> sums C<(d*d+d)/2>.
C<degree_distance(g)> sums C<(deg(u)+deg(v))*d>; C<gutman_index(g)> sums C<deg(u)*deg(v)*d>.
These distance functions throw NoValue for empty or disconnected graphs (after checking C<v>).
C<girth(g)> and C<odd_girth(g)> give shortest cycle lengths; absent cycles throw NoValue.
C<is_bipartite(g)> tests for no odd cycle. BFS uses exact integers; sums fit at order 32.

Copyright Kevin J. Rice. Available under MIT OR Apache-2.0.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright Kevin J. Rice. This software is available under MIT OR Apache-2.0.

=cut
