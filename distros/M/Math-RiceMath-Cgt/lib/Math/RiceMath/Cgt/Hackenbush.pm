package Math::RiceMath::Cgt::Hackenbush;

use strict;
use warnings;
use integer;

use Exporter qw(import);
use Math::RiceMath::Cgt::Dyadic;
use Math::RiceMath::Cgt::Error;

our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(blue_red_string_value green_tree_value green_graph_value);

sub _bad {
    my ( $name, $reason ) = @_;
    return Math::RiceMath::Cgt::Error::InvalidInput->throw( name => $name, reason => $reason );
}

sub _overflow {
    return Math::RiceMath::Cgt::Error::NoValue->throw(
        reason => 'the result or an intermediate value does not fit its type' );
}

sub blue_red_string_value {
    my ($blue) = @_;
    my $D = 'Math::RiceMath::Cgt::Dyadic';
    return $D->zero if !@{$blue};
    my $run = 1;
    $run++ while $run < @{$blue} && !$blue->[$run] == !$blue->[0];
    my $value = $D->from_int( $blue->[0] ? $run : -$run );
    for my $i ( $run .. $#{$blue} ) {
        my $exp = $i + 1 - $run;
        return _overflow() if $exp > 62;
        my $term = $D->new( $blue->[$i] ? 1 : -1, $exp );
        $value = $value->try_add($term);
    }
    return $value;
}

sub green_tree_value {
    my ($parent) = @_;
    return _bad( 'parent', 'a green Hackenbush tree has at most 256 edges' ) if @{$parent} > 256;
    for my $i ( 0 .. $#{$parent} ) {
        return _bad( 'parent', 'a parent index is at or above its vertex' )
            if !defined $parent->[$i] || $parent->[$i] !~ m{\A [0-9]+ \z}xms || $parent->[$i] > $i;
    }
    my @values = (0) x ( @{$parent} + 1 );
    for my $vertex ( reverse 1 .. @{$parent} ) {
        $values[ $parent->[ $vertex - 1 ] ] ^= $values[$vertex] + 1;
    }
    return $values[0];
}

sub _check_edges {
    my ($edges) = @_;
    my $reason = 'at most 256 edges with vertex labels at most 256';
    return _bad( 'edges', $reason ) if @{$edges} > 256;
    for my $edge ( @{$edges} ) {
        return _bad( 'edges', $reason ) if ref($edge) ne 'ARRAY' || @{$edge} != 2;
        for my $v ( @{$edge} ) {
            return _bad( 'edges', $reason )
                if !defined $v || $v !~ m{\A [0-9]+ \z}xms || $v > 256;
        }
    }
    return;
}

# Edge-indexed low-link walk: skip the incoming edge, including in multigraphs.
sub _bridges {
    my ($edges) = @_;
    my @adj = map { [] } 0 .. 256;
    for my $i ( 0 .. $#{$edges} ) {
        my ( $u, $v ) = @{ $edges->[$i] };
        push @{ $adj[$u] }, [ $i, $v ];
        push @{ $adj[$v] }, [ $i, $u ];
    }
    my @nodes = map { { time => 0, low => 0, next => 0, incoming => -1 } } 0 .. 256;
    my ( @bridges, @order );
    my ( $current, $clock ) = ( 0, 1 );
    $nodes[0]->{time} = $nodes[0]->{low} = 1;
    while (1) {
        my $node = $nodes[$current];
        if ( $node->{next} < @{ $adj[$current] } ) {
            my ( $edge, $other ) = @{ $adj[$current]->[ $node->{next}++ ] };
            next if $edge == $node->{incoming};
            my $target = $nodes[$other];
            if ( !$target->{time} ) {
                $target->{time}     = $target->{low} = ++$clock;
                $target->{parent}   = $current;
                $target->{incoming} = $edge;
                push @order, $other;
                $current = $other;
            }
            elsif ( $target->{time} < $node->{low} ) {
                $node->{low} = $target->{time};
            }
        }
        else {
            last if !$current;
            my $parent = $nodes[ $node->{parent} ];
            $bridges[ $node->{incoming} ] = $node->{low} > $parent->{time};
            $parent->{low}                = $node->{low} if $node->{low} < $parent->{low};
            $current                      = $node->{parent};
        }
    }
    return ( \@nodes, \@bridges, \@order );
}

sub _class {
    my ( $classes, $vertex ) = @_;
    $vertex = $classes->[$vertex] while $classes->[$vertex] != $vertex;
    return $vertex;
}

sub green_graph_value {
    my ($edges) = @_;
    _check_edges($edges);
    my ( $nodes, $bridges, $order ) = _bridges($edges);
    my @classes = 0 .. 256;
    for my $i ( 0 .. $#{$edges} ) {
        my ( $u, $v ) = @{ $edges->[$i] };
        next if $bridges->[$i] || !$nodes->[$u]->{time};
        $classes[ _class( \@classes, $u ) ] = _class( \@classes, $v );
    }
    my @values = (0) x 257;
    for my $i ( 0 .. $#{$edges} ) {
        my $u = $edges->[$i]->[0];
        next if $bridges->[$i] || !$nodes->[$u]->{time};
        $values[ _class( \@classes, $u ) ] ^= 1;
    }
    for my $vertex ( reverse @{$order} ) {
        my $node = $nodes->[$vertex];
        next if !$bridges->[ $node->{incoming} ];
        my $child  = _class( \@classes, $vertex );
        my $parent = _class( \@classes, $node->{parent} );
        $values[$parent] ^= $values[$child] + 1;
    }
    return $values[ _class( \@classes, 0 ) ];
}

1;

__END__

=head1 NAME

Math::RiceMath::Cgt::Hackenbush - Exact Blue-Red strings and Green trees and graphs

=head1 SYNOPSIS

    use Math::RiceMath::Cgt::Hackenbush qw(blue_red_string_value green_tree_value green_graph_value);
    my $value = blue_red_string_value([1, 0]);
    my $nimber = green_graph_value([[0, 1], [1, 2], [2, 0]]);

=head1 DESCRIPTION

This module gives exact values of Hackenbush positions. It has Blue-Red
strings and Green trees and graphs.

=head1 FUNCTIONS

=head2 blue_red_string_value( $blue )

An array reference of booleans, from ground upward: true is blue, false is red.
Returns a L<Math::RiceMath::Cgt::Dyadic> using Berlekamp's rule in Rust operation
order. Throws C<Math::RiceMath::Cgt::Error::NoValue> if an intermediate numerator
or exponent does not fit. Empty input returns zero.

=head2 green_tree_value( $parent )

An array reference giving the parent of each successive vertex, starting at
vertex 1; vertex 0 is ground. Each parent must be smaller than its child.
At most 256 edges are allowed. Returns the integer nimber by the colon principle;
empty input returns zero. Invalid input throws C<InvalidInput> with C<name> parent.

=head2 green_graph_value( $edges )

An array reference of two-element arrays of vertex labels in 0 through 256,
with at most 256 undirected edges. Vertex 0 is ground. Loops and parallel edges
are allowed; floating components contribute nothing. Returns the integer nimber
by bridge detection and fusion; empty input returns zero. Invalid input throws
C<InvalidInput> with C<name> edges, including invalid floating labels.
The two green functions have values at most 256, so integer arithmetic is exact.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 LICENSE

Copyright Kevin J. Rice.

Licensed under MIT OR Apache-2.0, at your option.

=cut
