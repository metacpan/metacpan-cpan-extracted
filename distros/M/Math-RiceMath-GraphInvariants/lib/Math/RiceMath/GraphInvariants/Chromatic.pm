package Math::RiceMath::GraphInvariants::Chromatic;

use strict;
use warnings;

use Exporter                               qw(import);
use Math::RiceMath::GraphInvariants::Error ();
use Math::RiceMath::GraphInvariants::Graph ();
use Math::RiceMath::GraphInvariants::Poly  qw(sum mul);

our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(
    chromatic_polynomial chromatic_number line_graph chromatic_index
    acyclic_orientation_count proper_colouring_count
);

my $G   = 'Math::RiceMath::GraphInvariants::Graph';
my $bit = \&Math::RiceMath::GraphInvariants::Graph::bit;

# The coefficient list (ascending) of k^n.
sub _power_poly {
    my ($n) = @_;
    return [ (0) x $n, 1 ];
}

# The coefficient list of k (k - 1) ... (k - n + 1).
sub _falling {
    my ($n) = @_;
    my @cur = (1);
    for my $step ( 0 .. $n - 1 ) {
        my @next;
        for my $k ( 0 .. $step + 1 ) {
            my $shifted = $k > 0 ? $cur[ $k - 1 ] // 0 : 0;
            push @next, sum( $shifted, -mul( $cur[$k] // 0, $step ), 0 );
        }
        @cur = @next;
    }
    return \@cur;
}

sub _is_complete {
    my ($g) = @_;
    my $n = $g->order;
    return 1 if $n == 0;
    return !grep { $g->degree($_) != $n - 1 } 0 .. $n - 1;
}

# Deletion-contraction on the first edge; coefficients are plain integers or Math::BigInt.
sub _coefficients {
    my ( $g, $cache ) = @_;
    my $n   = $g->order;
    my $key = join q{,}, $n, map { $g->neighbors($_) } 0 .. $n - 1;
    return $cache->{$key}  if exists $cache->{$key};
    return _power_poly($n) if $g->size == 0;
    return _falling($n)    if _is_complete($g);
    my ( $u, $v ) = @{ $g->edges->next_edge };
    my $deleted    = _coefficients( $g->without_edge( $u, $v ), $cache );
    my $contracted = _coefficients( $g->contract( $u, $v ),     $cache );
    my $degree     = @{$deleted} > @{$contracted} ? $#{$deleted} : $#{$contracted};
    return $cache->{$key}
        = [ map { sum( $deleted->[$_] // 0, -( $contracted->[$_] // 0 ), 0 ) } 0 .. $degree ];
}

sub chromatic_polynomial {
    my ($g) = @_;
    no warnings 'recursion';    ## no critic (TestingAndDebugging::ProhibitNoWarnings) -- depth is the edge count
    return Math::RiceMath::GraphInvariants::IntPoly->from_coefficients( _coefficients( $g, {} ) );
}

# Test colourability with k colours: colour classes as vertex masks, saturation order.
sub _colourable {
    my ( $g, $k, $classes, $used ) = @_;
    my $occupied = 0;
    $occupied |= $_ for @{$classes};
    my ( $vertex, $best );
    for my $v ( 0 .. $g->order - 1 ) {
        next if $occupied & $bit->($v);
        my $nb  = $g->neighbors($v);
        my $key = [ scalar( grep { $_ & $nb } @{$classes} ), $g->degree($v) ];
        next if $best && ( $key->[0] <=> $best->[0] || $key->[1] <=> $best->[1] ) < 0;
        ( $vertex, $best ) = ( $v, $key );
    }
    return 1 if !defined $vertex;
    my $top = $k < $used + 1 ? $k : $used + 1;
    for my $c ( 0 .. $top - 1 ) {
        next if $classes->[$c] & $g->neighbors($vertex);
        $classes->[$c] |= $bit->($vertex);
        return 1 if _colourable( $g, $k, $classes, $used > $c + 1 ? $used : $c + 1 );
        $classes->[$c] &= ~$bit->($vertex);
    }
    return 0;
}

sub chromatic_number {
    my ($g) = @_;
    no warnings 'recursion';    ## no critic (TestingAndDebugging::ProhibitNoWarnings) -- depth is the vertex count
    for my $k ( 0 .. $g->order ) {
        return $k if _colourable( $g, $k, [ (0) x $G->MAX_VERTICES ], 0 );
    }
    return $g->order;
}

sub _edge_list {
    my ($g) = @_;
    my ( $it, @edge ) = ( $g->edges );
    while ( my $e = $it->next_edge ) { push @edge, $e; }
    return @edge;
}

sub line_graph {
    my ($g) = @_;
    Math::RiceMath::GraphInvariants::Error::InvalidInput->throw(
        name   => 'g',
        reason => 'the line graph exceeds MAX_VERTICES'
    ) if $g->size > $G->MAX_VERTICES;
    my @edge = _edge_list($g);
    my $out  = $G->empty( scalar @edge );
    for my $i ( 0 .. $#edge ) {
        for my $j ( $i + 1 .. $#edge ) {
            my ( $u, $v, $a, $b ) = ( @{ $edge[$i] }, @{ $edge[$j] } );
            $out = $out->with_edge( $i, $j ) if $u == $a || $u == $b || $v == $a || $v == $b;
        }
    }
    return $out;
}

sub chromatic_index { my ($g) = @_; return chromatic_number( line_graph($g) ); }

sub acyclic_orientation_count {
    my ($g) = @_;
    my $value = chromatic_polynomial($g)->evaluate(-1);
    return $value < 0 ? -$value : $value;
}

sub proper_colouring_count {
    my ( $g, $k ) = @_;
    my $value = chromatic_polynomial($g)->evaluate($k);
    Math::RiceMath::GraphInvariants::Error::NoValue->overflow if $value < 0;
    return $value;
}

1;

__END__

=head1 NAME

Math::RiceMath::GraphInvariants::Chromatic - Chromatic polynomial, number and index

=head1 SYNOPSIS

    use Math::RiceMath::GraphInvariants::Chromatic qw(chromatic_number);
    use Math::RiceMath::GraphInvariants::Graph ();

    print chromatic_number( Math::RiceMath::GraphInvariants::Graph->cycle(5) ), "\n";

=head1 DESCRIPTION

C<chromatic_polynomial(g)> gives an IntPoly by deletion and contraction on the
first edge, with C<k^n> for an edgeless graph and the falling factorial for a
complete graph. C<chromatic_number(g)> is the smallest C<k> that colours C<g>.
C<line_graph(g)> has the edges of C<g> as vertices and throws InvalidInput
named C<g> above 32 edges. C<chromatic_index(g)> is the chromatic number of the
line graph. C<acyclic_orientation_count(g)> is C<|P(G, -1)|> and
C<proper_colouring_count(g, k)> is C<P(G, k)>; a value outside the C<i128>
range throws NoValue, and so does a negative colouring count.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright Kevin J. Rice. This software is available under MIT OR Apache-2.0.

=cut
