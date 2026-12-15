package Math::RiceMath::GraphInvariants::Trees;
use strict;
use warnings;
use Exporter qw(import);
use Math::BigInt lib => 'FastCalc';
use Math::RiceMath::GraphInvariants::Poly qw(checked);
our @EXPORT_OK = qw(spanning_tree_count);
my @PRIMES
    = map { Math::BigInt->new($_) } qw(4611686018427387847 4611686018427387817 4611686018427387787);

# Reduced Laplacian elimination modulo p, with the Rust pivot and update order.
sub _det_mod {
    my ( $g, $p ) = @_;
    my $k = $g->order - 1;
    my @m;
    for my $i ( 0 .. $k - 1 ) {
        push @m, [
            map {
                Math::BigInt->new(
                      $i == $_                       ? $g->degree( $i + 1 )
                    : $g->has_edge( $i + 1, $_ + 1 ) ? -1
                    : 0
                )->bmod($p)
            } 0 .. $k - 1
        ];
    }
    my $det = Math::BigInt->bone;
    for my $c ( 0 .. $k - 1 ) {
        my $r = $c;
        $r++ while $r < $k && $m[$r][$c]->is_zero;
        return Math::BigInt->bzero if $r == $k;
        if ( $r != $c ) {
            @m[ $r, $c ] = @m[ $c, $r ];
            $det->bneg->bmod($p);
        }
        my @pivot = @{ $m[$c] };
        $det->bmul( $pivot[$c] )->bmod($p);
        my $inv = $pivot[$c]->copy->bmodpow( $p->copy->bsub(2), $p );
        for my $row ( $c + 1 .. $k - 1 ) {
            my $f = $m[$row][$c]->copy->bmul($inv)->bmod($p);
            next if $f->is_zero;
            for my $j ( $c .. $k - 1 ) {
                $m[$row][$j]->badd($p)->bsub( $f->copy->bmul( $pivot[$j] )->bmod($p) )->bmod($p);
            }
        }
    }
    return $det;
}

sub spanning_tree_count {
    my ($g) = @_;
    return 0 if !$g->order;
    my ( $p1, $p2, $p3 ) = @PRIMES;
    my ( $a1, $a2, $a3 ) = map { _det_mod( $g, $_ ) } @PRIMES;
    my $t2
        = $a2->copy->badd($p2)
        ->bsub( $a1->copy->bmod($p2) )
        ->bmod($p2)
        ->bmul( $p1->copy->bmod($p2)->bmodpow( $p2->copy->bsub(2), $p2 ) )->bmod($p2);
    my $x12 = $p1->copy->bmul($t2)->badd($a1);
    my $p12 = $p1->copy->bmul($p2);
    my $t3
        = $a3->copy->badd($p3)
        ->bsub( $x12->copy->bmod($p3) )
        ->bmod($p3)
        ->bmul( $p12->copy->bmod($p3)->bmodpow( $p3->copy->bsub(2), $p3 ) )->bmod($p3);
    return checked( $p12->bmul($t3)->badd($x12), 128 );
}
1;
__END__

=head1 NAME

Math::RiceMath::GraphInvariants::Trees - Exact spanning tree count

=head1 SYNOPSIS

    use Math::RiceMath::GraphInvariants::Trees qw(spanning_tree_count);
    use Math::RiceMath::GraphInvariants::Graph ();

    print spanning_tree_count( Math::RiceMath::GraphInvariants::Graph->cycle(4) ), "\n";

=head1 DESCRIPTION

C<spanning_tree_count(g)> returns the reduced Laplacian determinant using
three prime moduli and Chinese remainder reconstruction, in the Rust order.
Empty and disconnected graphs give zero; one vertex gives one.
Core Math::BigInt preserves every digit; a count above u128 throws NoValue.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright Kevin J. Rice. This software is available under MIT OR Apache-2.0.

=cut
