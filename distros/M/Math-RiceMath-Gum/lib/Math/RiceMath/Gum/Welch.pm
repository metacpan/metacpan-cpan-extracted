package Math::RiceMath::Gum::Welch;
use strict;
use warnings;
use Math::RiceMath::Gum::Combine;
use Math::RiceMath::Gum::Scalar;
our $VERSION = 'v0.1.1';
my ( $R, $BAD, $VAL, $CU, $LEN, $FINITE )
    = map { Math::RiceMath::Gum::Combine->can($_) }
    qw(_round _bad _value _check_c_u _check_len _finite);
my $DIV = Math::RiceMath::Gum::Scalar->can('_divide');

sub _nu {
    my ( $nu, $n ) = @_;
    $LEN->( 'nu', $nu, $n );
    $BAD->( 'nu', 'must be positive' ) if grep { !( $_ > 0 ) } @{$nu};
    return;
}

sub effective_degrees_of_freedom {
    my ( $c, $u, $nu ) = @_;
    my $n = $CU->( $c, $u );
    _nu( $nu, $n );
    my @t = map { $R->( abs( $c->[$_] ) * $u->[$_] ) } 0 .. $n - 1;
    my $m = 0;
    for (@t) { $m = $_ if $_ > $m }
    $m = $VAL->($m);
    Math::RiceMath::Gum::Error::NoValue->throw('zero combined uncertainty') if $m <= 0;
    my ( $s, $d ) = ( 0, 0 );

    for my $i ( 0 .. $#t ) {
        my $w = $R->( $t[$i] / $m );
        my $q = $R->( $w * $w );
        $s = $R->( $s + $q );
        $d = $R->( $d + $R->( $R->( $q * $q ) / $nu->[$i] ) ) if $FINITE->( $nu->[$i] );
    }
    return $d <= 0 ? 9**9**9 : $VAL->( $R->( $s * $s ) / $d );
}

sub _width {
    my ( $a, $name ) = @_;
    $BAD->( $name, 'must be finite and nonnegative' ) if !$FINITE->($a) || $a < 0;
    return;
}

sub type_b_degrees_of_freedom {
    my ($a) = @_;
    _width( $a, 'relative_uncertainty' );
    return $a <= 0 ? 9**9**9 : $VAL->( $DIV->( 1, $R->( 2 * $R->( $a * $a ) ) ) );
}

sub type_b_rectangular {
    my ($a) = @_;
    _width( $a, 'half_width' );
    return $R->( $a / $R->( sqrt(3) ) );
}

sub type_b_triangular {
    my ($a) = @_;
    _width( $a, 'half_width' );
    return $R->( $a / $R->( sqrt(6) ) );
}
sub type_b_arcsine { my ($a) = @_; _width( $a, 'half_width' ); return $R->( $a / $R->( sqrt(2) ) ) }

sub type_b_trapezoidal {
    my ( $a, $b ) = @_;
    _width( $a, 'half_width' );
    $BAD->( 'beta', 'must be in [0,1]' ) if !$FINITE->($b) || $b < 0 || $b > 1;
    return $R->( $a * $R->( sqrt( $R->( $R->( 1 + $R->( $b * $b ) ) / 6 ) ) ) );
}

sub type_b_curvilinear_trapezoidal {
    my ( $a, $d ) = @_;
    _width( $a, 'half_width' );
    $BAD->( 'd', 'must be in [0,half_width]' ) if !$FINITE->($d) || $d < 0 || $d > $a;
    return 0                                   if $a <= 0;
    my $r = $R->( $d / $a );
    return $R->( $a * $R->( sqrt( $R->( $R->( 1 / 3 ) + $R->( $R->( $r * $r ) / 9 ) ) ) ) );
}
1;
__END__

=head1 NAME

Math::RiceMath::Gum::Welch - degrees of freedom and Type B bounds; see L<Math::RiceMath::Gum>.

=cut
