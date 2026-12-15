package Math::RiceMath::EllipticModular::Eta;
use 5.020;
use strict;
use warnings;
use Exporter qw(import);
use Math::RiceMath::EllipticModular::Complex;
use Math::RiceMath::EllipticModular::ModularGroup qw(reduce_tau value_c);
our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(dedekind_eta eisenstein_e2);
my $E   = 'Math::RiceMath::EllipticModular::Error';
my $C   = 'Math::RiceMath::EllipticModular::Complex';
my $PI  = 4 * atan2( 1, 1 );
my $EPS = 2**-52;

sub _nome {
    my ($tp) = @_;
    return $C->new( -( 2 * $PI * $tp->im ), 2 * $PI * $tp->re )->exp;
}

sub dedekind_eta {
    my ($tau) = @_;
    my $r     = reduce_tau($tau);
    my $tp    = $r->tau;
    my $s     = $r->automorphy_factor($tau);
    my $q     = _nome($tp);
    my ( $p, $qn, $stopped ) = ( $C->one, $C->one, 0 );
    for ( 1 .. 64 ) {
        $qn = $qn->mul($q);
        $p  = $p->mul( $C->one->sub($qn) );
        if ( $qn->abs <= $EPS / 64 ) { $stopped = 1; last }
    }
    "${E}::NoConvergence"->throw( reason => 'the Dedekind eta product' ) if !$stopped;
    my $pre  = $C->new( -( $PI * $tp->im / 12 ), $PI * $tp->re / 12 )->exp;
    my $root = $C->new( 0,                       $PI * $r->eta_root / 12 )->exp;
    return value_c( $pre->mul($p)->div( $root->mul( $s->sqrt ) ) );
}

sub eisenstein_e2 {
    my ($tau) = @_;
    my $r     = reduce_tau($tau);
    my $s     = $r->automorphy_factor($tau);
    my $c     = $r->automorphy_factor( $C->new( 0, 1 ) )->im;
    my $q     = _nome( $r->tau );
    my ( $e, $qn ) = ( $C->one, $C->one );
    for my $n ( 1 .. 64 ) {
        $qn = $qn->mul($q);
        $e  = $e->sub( $qn->scale($n)->div( $C->one->sub($qn) )->scale(24) );
        if ( $n * $qn->abs <= $EPS / 64 ) {
            my $corr = $C->new( 0, 6 * $c / $PI )->mul($s);
            return value_c( $e->add($corr)->div( $s->mul($s) ) );
        }
    }
    return "${E}::NoConvergence"->throw( reason => 'the Eisenstein E2 series' );
}

1;

__END__

=head1 NAME

Math::RiceMath::EllipticModular::Eta - Dedekind eta function and Eisenstein E2

=head1 SYNOPSIS

    use Math::RiceMath::EllipticModular::Eta qw(dedekind_eta);
    my $eta = dedekind_eta( Math::RiceMath::EllipticModular::Complex->new( 0, 1 ) );

=head1 DESCRIPTION

Port of the Rust C<eta> module, in the same operation order. The argument C<tau> is a
C<Complex> with C<Im tau E<gt> 0>.

=head1 FUNCTIONS

=head2 dedekind_eta

C<dedekind_eta($tau)> gives C<eta(tau)> as a C<Complex>. Errors: C<InvalidInput>,
C<Unsupported> (both on C<tau>), C<NoConvergence>, C<NoValue>.

=head2 eisenstein_e2

C<eisenstein_e2($tau)> gives the quasi-modular series C<E2(tau)>. Same errors.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright Kevin J. Rice.

Licensed under MIT OR Apache-2.0, at your option.

=cut
