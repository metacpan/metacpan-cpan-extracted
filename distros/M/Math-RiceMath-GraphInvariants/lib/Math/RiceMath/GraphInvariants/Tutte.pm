package Math::RiceMath::GraphInvariants::Tutte;
use strict;
use warnings;
use Exporter                                qw(import);
use Math::RiceMath::GraphInvariants::Poly   qw(sum mul);
use Math::RiceMath::GraphInvariants::Metric qw(component_count);
our @EXPORT_OK = qw(tutte_polynomial flow_polynomial reliability_polynomial);

# Swap-remove the selected edge; contraction also renames its second endpoint.
sub _without {
    my ( $edges, $idx, $contract_edge ) = @_;
    my ( $u, $v ) = @{ $edges->[$idx] };
    my @out = @{$edges};
    $out[$idx] = $out[-1];
    pop @out;
    return \@out if !$contract_edge;
    return [
        map {
            [ map { $_ == $v ? $u : $_ } @{$_} ]
        } @out
    ];
}

sub _bridge {
    my ( $edges, $idx ) = @_;
    my ( $u,     $v )   = @{ $edges->[$idx] };
    return 0 if $u == $v;
    my %seen  = ( $u => 1 );
    my @stack = ($u);
    while (@stack) {
        my $x = pop @stack;
        for my $i ( 0 .. $#{$edges} ) {
            next if $i == $idx;
            my ( $a, $b ) = @{ $edges->[$i] };
            next if $a == $b;
            my $y = $a == $x ? $b : $b == $x ? $a : undef;
            next if !defined $y || $seen{$y};
            $seen{$y} = 1;
            push @stack, $y;
        }
    }
    return !$seen{$v};
}

# Rust reduction order: strip loops, contract the first bridge, repeat.
sub _reduce {
    my ($edges) = @_;
    my ( $dx, $dy ) = ( 0, 0 );
    while (1) {
        my $i = 0;
        while ( $i < @{$edges} ) {
            if ( $edges->[$i][0] == $edges->[$i][1] ) {
                $edges = _without( $edges, $i, 0 );
                $dy++;
            }
            else { $i++; }
        }
        my ($bridge) = grep { _bridge( $edges, $_ ) } 0 .. $#{$edges};
        last if !defined $bridge;
        $edges = _without( $edges, $bridge, 1 );
        $dx++;
    }
    return ( $edges, $dx, $dy );
}

# Sparse terms have bounded coefficients (at most 2^24); shifts retain exact native integers.
sub _terms {
    my ($edges) = @_;
    my ( $reduced, $dx, $dy ) = _reduce($edges);
    return { "$dx,$dy" => 1 } if !@{$reduced};
    my $a = _terms( _without( $reduced, 0, 0 ) );
    my $b = _terms( _without( $reduced, 0, 1 ) );
    $a->{$_} += $b->{$_} for keys %{$b};
    my %shifted;
    for my $key ( keys %{$a} ) {
        my ( $i, $j ) = split /,/xms, $key;
        $shifted{ ( $i + $dx ) . q{,} . ( $j + $dy ) } = $a->{$key};
    }
    return \%shifted;
}

sub tutte_polynomial {
    my ($g) = @_;
    Math::RiceMath::GraphInvariants::Error::InvalidInput->throw(
        name   => 'g',
        reason => 'must have at most MAX_TUTTE_EDGES edges'
    ) if $g->size > 24;
    my ( $it, @edges ) = ( $g->edges );
    while ( my $edge = $it->next_edge ) { push @edges, $edge; }
    my $terms = _terms( \@edges );
    my $out   = Math::RiceMath::GraphInvariants::TuttePoly->new;
    for my $key ( keys %{$terms} ) {
        my ( $i, $j ) = split /,/xms, $key;
        $out->add( $i, $j, $terms->{$key} );
    }
    return $out;
}

sub _expand {
    my ( $out, $offset, $power, $scale ) = @_;
    use integer;
    my $term = $scale;
    for my $k ( 0 .. $power ) {
        my $d = $offset + $k;
        $out->[$d] = sum( $out->[$d] // 0, $term, 0 );
        $term = mul( $term, -( $power - $k ) ) / ( $k + 1 ) if $k < $power;
    }
    return;
}

sub flow_polynomial {
    my ($g)  = @_;
    my $t    = tutte_polynomial($g);
    my $sign = ( $g->size + component_count($g) - $g->order ) % 2 ? -1 : 1;
    my @out;
    for my $j ( 0 .. $t->y_degree ) {
        _expand( \@out, 0, $j, $sign * $t->coefficient( 0, $j ) );
    }
    return Math::RiceMath::GraphInvariants::IntPoly->from_coefficients( \@out );
}

sub reliability_polynomial {
    my ($g) = @_;
    my $t = tutte_polynomial($g);
    return Math::RiceMath::GraphInvariants::IntPoly->from_coefficients( [1] ) if $g->order <= 1;
    return Math::RiceMath::GraphInvariants::IntPoly->from_coefficients( [0] )
        if component_count($g) != 1;
    my $nullity = $g->size + 1 - $g->order;
    my @out     = (0) x ( $g->size + 1 );
    for my $j ( 0 .. $t->y_degree ) {
        my $scale = 0;
        $scale = sum( $scale, $t->coefficient( $_, $j ), 0 ) for 0 .. $t->x_degree;
        _expand( \@out, $g->order - 1, $nullity - $j, $scale );
    }
    return Math::RiceMath::GraphInvariants::IntPoly->from_coefficients( \@out );
}
1;
__END__

=head1 NAME

Math::RiceMath::GraphInvariants::Tutte - Tutte, flow and reliability polynomials

=head1 SYNOPSIS

    use Math::RiceMath::GraphInvariants::Tutte qw(tutte_polynomial);
    use Math::RiceMath::GraphInvariants::Graph ();

    my $t = tutte_polynomial( Math::RiceMath::GraphInvariants::Graph->cycle(4) );
    print $t->x_degree, "\n";

=head1 DESCRIPTION

C<tutte_polynomial(g)> returns a TuttePoly by loop and bridge reduction and
then deletion/contraction, in exponential time. An edgeless graph gives one.
C<flow_polynomial(g)> returns the IntPoly specialization
C<(-1)^(m-n+c) T(0,1-x)> by checked binomial expansion.
C<reliability_polynomial(g)> returns the all-terminal reliability IntPoly in
edge survival probability: disconnected graphs give zero, order at most one
gives one. All three functions reject more than 24 edges with InvalidInput
named C<g>, before computing results. Overflow throws NoValue.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright Kevin J. Rice. This software is available under MIT OR Apache-2.0.

=cut
