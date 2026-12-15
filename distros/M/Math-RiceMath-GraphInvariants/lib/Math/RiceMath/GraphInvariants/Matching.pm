package Math::RiceMath::GraphInvariants::Matching;
use strict;
use warnings;
use Exporter                               qw(import);
use Math::RiceMath::GraphInvariants::Error ();
use Math::RiceMath::GraphInvariants::Graph ();
use Math::RiceMath::GraphInvariants::Poly  qw(sum);
our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(
    matching_polynomial perfect_matching_count matching_number
    maximum_matching hosoya_index edge_cover_number
);
my $bit    = \&Math::RiceMath::GraphInvariants::Graph::bit;
my $lowest = \&Math::RiceMath::GraphInvariants::Graph::lowest;

# Coefficient lists hold plain integers or Math::BigInt (sum checks the i128 range).
sub _polynomial_on {
    my ( $g, $vertices ) = @_;
    return [1] if !$vertices;
    my $v      = $lowest->($vertices);
    my $rest   = $vertices & ~$bit->($v);
    my @result = ( 0, @{ _polynomial_on( $g, $rest ) } );
    my $nb     = $g->neighbors($v) & $rest;
    while ($nb) {
        my $u = $lowest->($nb);
        $nb &= ~$bit->($u);
        my $paired = _polynomial_on( $g, $rest & ~$bit->($u) );
        for my $d ( 0 .. $#{$paired} ) {
            $result[$d] = sum( $result[$d] // 0, -$paired->[$d], 0 );
        }
    }
    return \@result;
}

sub matching_polynomial {
    my ($g) = @_;
    return Math::RiceMath::GraphInvariants::IntPoly->from_coefficients(
        _polynomial_on( $g, $g->vertex_set ) );
}

sub _perfect_on {
    my ( $g, $vertices ) = @_;
    return 1 if !$vertices;
    my $v     = $lowest->($vertices);
    my $rest  = $vertices & ~$bit->($v);
    my $nb    = $g->neighbors($v) & $rest;
    my $count = 0;
    while ($nb) {
        my $u = $lowest->($nb);
        $nb &= ~$bit->($u);
        $count = sum( $count, _perfect_on( $g, $rest & ~$bit->($u) ), 128 );
    }
    return $count;
}

sub perfect_matching_count {
    my ($g) = @_;
    return $g->order % 2 ? 0 : _perfect_on( $g, $g->vertex_set );
}

sub _nu_on {
    my ( $g, $vertices ) = @_;
    return 0 if !$vertices;
    my $v     = $lowest->($vertices);
    my $rest  = $vertices & ~$bit->($v);
    my $bound = int( ( unpack '%32b*', pack 'L', $vertices ) / 2 );
    my $best  = 0;
    my $nb    = $g->neighbors($v) & $rest;
    while ( $nb && $best < $bound ) {
        my $u = $lowest->($nb);
        $nb &= ~$bit->($u);
        my $try = 1 + _nu_on( $g, $rest & ~$bit->($u) );
        $best = $try if $try > $best;
    }
    if ( $best < $bound ) {
        my $skip = _nu_on( $g, $rest );
        $best = $skip if $skip > $best;
    }
    return $best;
}

sub matching_number { my ($g) = @_; return _nu_on( $g, $g->vertex_set ); }

sub maximum_matching {
    my ( $g, $out ) = @_;
    Math::RiceMath::GraphInvariants::Error::InvalidInput->throw(
        name   => 'out',
        reason => 'must hold at least order / 2 pairs'
    ) if @{$out} < int( $g->order / 2 );
    my $vertices = $g->vertex_set;
    my $target   = _nu_on( $g, $vertices );
    my $count    = 0;
    while ( $target > 0 ) {
        my $v    = $lowest->($vertices);
        my $rest = $vertices & ~$bit->($v);
        if ( _nu_on( $g, $rest ) == $target ) { $vertices = $rest; next; }
        my $nb = $g->neighbors($v) & $rest;
        while ($nb) {
            my $u = $lowest->($nb);
            $nb &= ~$bit->($u);
            next if 1 + _nu_on( $g, $rest & ~$bit->($u) ) != $target;
            $out->[ $count++ ] = [ $v, $u ];
            $target--;
            $vertices = $rest & ~$bit->($u);
            last;
        }
    }
    return $count;
}

sub hosoya_index {
    my ($g) = @_;
    my $total = 0;
    for my $c ( @{ matching_polynomial($g)->coefficients } ) {
        ( my $magnitude = $c ) =~ s/\A-//xms;
        $total = sum( $total, $magnitude, 128 );
    }
    return $total;
}

sub edge_cover_number {
    my ($g) = @_;
    if ( grep { $g->degree($_) == 0 } 0 .. $g->order - 1 ) {
        Math::RiceMath::GraphInvariants::Error::NoValue->throw(
            reason => 'a graph with an isolated vertex has no edge cover' );
    }
    return $g->order - matching_number($g);
}
1;

__END__

=head1 NAME

Math::RiceMath::GraphInvariants::Matching - Graph invariants

=head1 SYNOPSIS

    use Math::RiceMath::GraphInvariants::Matching qw(matching_number);
    use Math::RiceMath::GraphInvariants::Graph ();

    print matching_number( Math::RiceMath::GraphInvariants::Graph->path(4) ), "\n";

=head1 DESCRIPTION

All functions take a Graph; exponential vertex recursion has depth at most 32.
C<matching_polynomial(g)> returns an IntPoly with C<(-1)^k m_k> at degree C<n-2k>.
C<perfect_matching_count(g)> counts perfect matchings (zero for odd order).
C<matching_number(g)> gives the maximum size; C<hosoya_index(g)> counts all matchings.
C<maximum_matching(g, out)> writes ordered pairs to an array reference, returns their
count and preserves later slots. Fewer than C<int(n/2)> slots throws InvalidInput C<out>
before writing. C<edge_cover_number(g)> gives C<n - matching_number(g)>; isolates throw NoValue.
For no vertices the polynomial is C<1>, both counts are one and both sizes are zero.
Checked exact arithmetic uses Math::BigInt when needed; overflow throws NoValue.

Copyright Kevin J. Rice. Available under MIT OR Apache-2.0.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright Kevin J. Rice. This software is available under MIT OR Apache-2.0.

=cut
