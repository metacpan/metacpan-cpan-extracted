package Math::RiceMath::GraphInvariants::Independence;
use strict;
use warnings;
use Exporter                               qw(import);
use Math::RiceMath::GraphInvariants::Error ();
use Math::RiceMath::GraphInvariants::Graph ();
use Math::RiceMath::GraphInvariants::Poly  ();
our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(
    independence_polynomial clique_polynomial independence_number clique_number
    domination_polynomial domination_number independent_domination_number
    vertex_cover_number
);
my $MAX_DOMINATION_VERTICES = 24;
my $P                       = 'Math::RiceMath::GraphInvariants::IntPoly';
my $bit                     = \&Math::RiceMath::GraphInvariants::Graph::bit;
my $lowest                  = \&Math::RiceMath::GraphInvariants::Graph::lowest;

# a + x b on coefficient lists (counts stay below 2**32, so plain integers).
sub _add_times_x {
    my ( $a, $b ) = @_;
    my $highest = @{$a} > @{$b} + 1 ? $#{$a} : scalar @{$b};
    return [ map { ( $a->[$_] // 0 ) + ( $_ ? $b->[ $_ - 1 ] // 0 : 0 ) } 0 .. $highest ];
}

sub _independence_of {
    my ( $g, $vertices ) = @_;
    return [1] if !$vertices;
    my $v    = $lowest->($vertices);
    my $rest = $vertices & ~$bit->($v);
    my $far  = $vertices & ~( $bit->($v) | $g->neighbors($v) );
    my $skip = _independence_of( $g, $rest );
    return _add_times_x( $skip, $skip ) if $far == $rest;
    return _add_times_x( $skip, _independence_of( $g, $far ) );
}

sub independence_polynomial {
    my ($g) = @_;
    return $P->from_coefficients( _independence_of( $g, $g->vertex_set ) );
}
sub clique_polynomial { my ($g) = @_; return independence_polynomial( $g->complement ); }

sub independence_number { my ($g) = @_; return independence_polynomial($g)->degree; }

sub clique_number { my ($g) = @_; return clique_polynomial($g)->degree; }

sub _domination_terms {
    my ( $g, $remaining, $covered, $sign, $terms ) = @_;
    if ( !$remaining ) {
        $terms->[ $g->order - ( unpack '%32b*', pack 'L', $covered ) ] += $sign;
    }
    elsif ( $covered != $g->vertex_set ) {
        my $v    = $lowest->($remaining);
        my $rest = $remaining & ~$bit->($v);
        _domination_terms( $g, $rest, $covered,                                  $sign,  $terms );
        _domination_terms( $g, $rest, $covered | $bit->($v) | $g->neighbors($v), -$sign, $terms );
    }
    return;
}

sub domination_polynomial {
    my ($g) = @_;
    Math::RiceMath::GraphInvariants::Error::InvalidInput->throw(
        name   => 'g',
        reason => 'order exceeds MAX_DOMINATION_VERTICES'
    ) if $g->order > $MAX_DOMINATION_VERTICES;
    use integer;
    my @terms = (0) x ( $MAX_DOMINATION_VERTICES + 1 );
    _domination_terms( $g, $g->vertex_set, 0, 1, \@terms );
    my @out = (0) x ( $g->order + 1 );
    for my $m ( 0 .. $g->order ) {
        my $choose = 1;
        for my $k ( 0 .. $m ) {
            $out[$k] += $terms[$m] * $choose;
            $choose = $choose * ( $m - $k ) / ( $k + 1 );
        }
    }
    return $P->from_coefficients( \@out );
}

sub domination_number {
    my ($g) = @_;
    my @c = @{ domination_polynomial($g)->coefficients };
    for my $k ( 0 .. $#c ) {
        return $k if $c[$k] =~ /\A[1-9]/xms;
    }
    return 0;
}

sub _independent_dominating {
    my ( $g, $available, $undominated ) = @_;
    return 0             if !$undominated;
    return $g->order + 1 if !$available;
    my $v      = $lowest->($available);
    my $rest   = $available & ~$bit->($v);
    my $closed = $bit->($v) | $g->neighbors($v);
    my $take   = 1 + _independent_dominating( $g, $available & ~$closed, $undominated & ~$closed );
    return $take if ( $undominated & $bit->($v) ) && !( $g->neighbors($v) & $rest );
    my $skip = _independent_dominating( $g, $rest, $undominated );
    return $take < $skip ? $take : $skip;
}

sub independent_domination_number {
    my ($g) = @_;
    return _independent_dominating( $g, $g->vertex_set, $g->vertex_set );
}

sub vertex_cover_number { my ($g) = @_; return $g->order - independence_number($g); }
1;

__END__

=head1 NAME

Math::RiceMath::GraphInvariants::Independence - Graph invariants

=head1 SYNOPSIS

    use Math::RiceMath::GraphInvariants::Independence qw(independence_number);
    use Math::RiceMath::GraphInvariants::Graph ();

    print independence_number( Math::RiceMath::GraphInvariants::Graph->cycle(4) ), "\n";

=head1 DESCRIPTION

All functions take a Graph; exponential vertex recursion has depth at most 32.
C<independence_polynomial(g)> and C<clique_polynomial(g)> return IntPoly counts by size,
including the empty set. C<independence_number(g)> and C<clique_number(g)> give their degrees.
C<domination_polynomial(g)> counts dominating sets; C<domination_number(g)> gives their
least size. Both throw InvalidInput named C<g> above 24 vertices; arithmetic is exact.
C<independent_domination_number(g)> gives the least size of a maximal independent set.
C<vertex_cover_number(g)> gives order minus independence number.
For no vertices, polynomials are C<1> and numbers are zero.

Copyright Kevin J. Rice. Available under MIT OR Apache-2.0.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright Kevin J. Rice. This software is available under MIT OR Apache-2.0.

=cut
