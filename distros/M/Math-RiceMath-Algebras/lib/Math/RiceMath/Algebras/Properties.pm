package Math::RiceMath::Algebras::Properties;
use 5.020;
use strict;
use warnings;
use Exporter qw(import);

use Math::RiceMath::Algebras::Cd qw(basis_product);
our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(is_commutative is_associative is_alternative is_flexible is_composition);

sub _table {
    my ($sig) = @_;
    my $n = $sig->dim;
    my @rows;
    for my $i ( 0 .. $n - 1 ) {
        push @rows, [ map { basis_product( $sig, $i, $_ )->[0] } 0 .. $n - 1 ];
    }
    return \@rows;
}

sub _assoc {
    my ( $s, $i, $j, $k ) = @_;
    return $s->[$i][$j] * $s->[ $i ^ $j ][$k] - $s->[$j][$k] * $s->[$i][ $j ^ $k ];
}

sub _every_triple {
    my ( $sig, $bad ) = @_;
    my $s = _table($sig);
    my $n = $sig->dim;
    for my $i ( 0 .. $n - 1 ) {
        for my $j ( 0 .. $n - 1 ) {
            for my $k ( 0 .. $n - 1 ) {
                return 0 if $bad->( $s, $i, $j, $k );
            }
        }
    }
    return 1;
}

sub is_commutative {
    my ($sig) = @_;
    my $s     = _table($sig);
    my $n     = $sig->dim;
    for my $i ( 0 .. $n - 1 ) {
        for my $j ( 0 .. $n - 1 ) {
            return 0 if $s->[$i][$j] != $s->[$j][$i];
        }
    }
    return 1;
}

sub is_associative {
    my ($sig) = @_;
    return _every_triple( $sig, sub { return _assoc(@_) != 0 } );
}

sub is_alternative {
    my ($sig) = @_;
    return _every_triple(
        $sig,
        sub {
            my ( $s, $i, $j, $k ) = @_;
            return _assoc( $s, $i, $j, $k ) + _assoc( $s, $j, $i, $k ) != 0
                && _assoc( $s, $k, $i, $j ) + _assoc( $s, $k, $j, $i ) != 0;
        }
    );
}

sub is_flexible {
    my ($sig) = @_;
    return _every_triple(
        $sig,
        sub {
            my ( $s, $i, $j, $k ) = @_;
            return _assoc( $s, $i, $j, $k ) + _assoc( $s, $k, $j, $i ) != 0;
        }
    );
}

sub _weights_ok {
    my ( $sig, $s ) = @_;
    my $n = $sig->dim;
    for my $i ( 0 .. $n - 1 ) {
        for my $j ( 0 .. $n - 1 ) {
            my $lhs = $sig->weight( $i ^ $j ) * $s->[$i][$j]**2;
            return 0 if $lhs != $sig->weight($i) * $sig->weight($j);
        }
    }
    return 1;
}

sub is_composition {
    my ($sig) = @_;
    my $s     = _table($sig);
    my $n     = $sig->dim;
    return 0 if !_weights_ok( $sig, $s );
    for my $i ( 0 .. $n - 1 ) {
        for my $i2 ( $i + 1 .. $n - 1 ) {
            for my $j ( 0 .. $n - 1 ) {
                my $j2 = $i ^ $i2 ^ $j;
                next if $j >= $j2;
                my $sum = $sig->weight( $i ^ $j ) * $s->[$i][$j] * $s->[$i2][$j2]
                    + $sig->weight( $i ^ $j2 ) * $s->[$i][$j2] * $s->[$i2][$j];
                return 0 if $sum != 0;
            }
        }
    }
    return 1;
}
1;
__END__

=head1 NAME

Math::RiceMath::Algebras::Properties - exact properties of the algebra of a signature

=head1 SYNOPSIS

    use Math::RiceMath::Algebras qw(Signature is_associative); print is_associative( Signature()->QUATERNION ), "\n";

=head1 DESCRIPTION

Each function takes a signature object and returns 1 or 0. The checks run on the basis with integer signs, so they are exact and unitless, and they stop at the first failure. C<is_commutative($sig)> tests C<xy = yx>. C<is_associative($sig)> tests C<(xy)z = x(yz)>. C<is_alternative($sig)> tests both repeated-factor identities. C<is_flexible($sig)> tests C<(xy)x = x(yx)>. C<is_composition($sig)> tests C<N(xy) = N(x)N(y)> for the norm weights of the signature.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 LICENSE

Copyright Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option.

=cut
