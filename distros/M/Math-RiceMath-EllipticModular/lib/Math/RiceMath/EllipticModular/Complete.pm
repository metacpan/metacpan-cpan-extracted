package Math::RiceMath::EllipticModular::Complete;

use 5.020;
use strict;
use warnings;
use Exporter qw(import);
use POSIX    ();
use Math::RiceMath::EllipticModular::Error;

our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(ellipk ellipe carlson_rf carlson_rd carlson_rc ellipf ellipe_incomplete
    carlson_rj carlson_rg ellippi ellippi_incomplete);

my $E       = 'Math::RiceMath::EllipticModular::Error';
my $INF     = 9**9**9;
my $EPS     = 2**-52;
my $MAX     = 1.7976931348623157e308;
my $PI      = 4 * atan2 1, 1;
my $HALF_PI = 2 * atan2 1, 1;
my $TOL     = sqrt( sqrt($EPS) ) * 0.25;
my $STEPS   = 40;

sub _finite { my ($v) = @_; return $v == $v && $v != $INF && $v != -$INF }

sub _bad {
    my ( $name, $reason ) = @_;
    return "${E}::InvalidInput"->throw( name => $name, reason => $reason );
}

sub _finite_or_bad {
    my ( $name, $v ) = @_;
    return _finite($v) ? 1 : _bad( $name, 'must be finite' );
}

sub _range {
    my ( $name, $v, $lo, $hi ) = @_;
    return $v >= $lo && $v <= $hi ? 1 : _bad( $name, 'outside the domain of the function' );
}

sub _value {
    my ($v) = @_;
    return $v if _finite($v);
    return "${E}::NoValue"->throw( reason => 'the result is not a finite value of the type' );
}

sub _no_value {
    my ($reason) = @_;
    return "${E}::NoValue"->throw( reason => $reason );
}

sub _no_conv {
    my ($reason) = @_;
    return "${E}::NoConvergence"->throw( reason => $reason );
}

# Rust f64::round: half away from zero.
sub _round {
    my ($v) = @_;
    my $r = POSIX::floor( abs $v );
    $r += 1 if abs($v) - $r >= 0.5;
    return $v < 0 ? -$r : $r;
}

sub _check_m {
    my ($m) = @_;
    _finite_or_bad( 'm', $m );
    return _range( 'm', $m, -$MAX, 1 );
}

sub ellipk {
    my ($m) = @_;
    _check_m($m);
    _no_value('K(1) is infinite') if $m == 1;
    my ( $u, $w ) = ( 1, sqrt( 1 - $m ) );
    for ( 1 .. $STEPS ) {
        if ( abs( $u - $w ) <= $EPS * $u ) {
            return _value( $HALF_PI / ( ( $u + $w ) * 0.5 ) );
        }
        ( $u, $w ) = ( ( $u + $w ) * 0.5, sqrt( $u * $w ) );
    }
    return _no_conv('the arithmetic-geometric mean');
}

sub ellipe {
    my ($m) = @_;
    _check_m($m);
    return 1 if $m == 1;
    my ( $u, $w ) = ( 1, sqrt( 1 - $m ) );
    my ( $csq, $s, $p ) = ( $m, $m * 0.5, 0.5 );
    for ( 1 .. $STEPS ) {
        my $u1 = ( $u + $w ) * 0.5;
        my $c1 = $csq / ( 4 * $u1 );
        ( $w, $u, $csq ) = ( sqrt( $u * $w ), $u1, $c1 * $c1 );
        $p = $p * 2;
        $s = $s + $p * $csq;
        return _value( ( $HALF_PI / $u ) * ( 1 - $s ) ) if abs($c1) <= $EPS * $u;
    }
    return _no_conv('the arithmetic-geometric mean of E(m)');
}

# The series in the deltas; $rd selects the RD weights (3 / (2n + 3)).
sub _series {
    my ( $d, $rd ) = @_;
    my @p = ( 1, 0, 0, 0, 0, 0 );
    for my $i ( 0 .. $#{$d} ) {
        my @next = (0) x 6;
        my $coef = 1;
        for my $k ( 0 .. 5 ) {
            $next[ $k + $_ ] += $p[$_] * $coef for 0 .. 5 - $k;
            my $exp = $i == 3 ? 1.0 : ( $rd && $i == 2 && @{$d} == 3 ) ? 1.5 : 0.5;
            $coef = $coef * $d->[$i] * ( $k + $exp ) / ( $k + 1 );
        }
        @p = @next;
    }
    my $w = $rd ? 3 : 1;
    my $s = 0;
    $s += $p[$_] * $w / ( 2 * $_ + $w ) for 0 .. 5;
    return $s;
}

sub _symmetric {
    my ( $x, $y, $z, $rd ) = @_;
    my @v = ( $x, $y, $z );
    my ( $sum, $weight ) = ( 0, 1 );
    for ( 1 .. 1000 ) {
        my $mean = $v[0] / 3 + $v[1] / 3 + $v[2] / 3;
        my @d    = map { ( $mean - $_ ) / $mean } @v;
        if ( !grep { abs($_) > $TOL } @d ) {
            my $tail = _series( \@d, $rd ) / sqrt($mean);
            return _value( $rd ? 3 * $sum + $weight * ( $tail / $mean ) : $tail );
        }
        my @r  = map {sqrt} @v;
        my $l4 = ( $r[0] * 0.25 ) * $r[1] + ( $r[1] * 0.25 ) * $r[2] + ( $r[2] * 0.25 ) * $r[0];
        if ($rd) {
            $sum    = $sum + ( ( $weight / $r[2] ) * 0.25 ) / ( $v[2] * 0.25 + $l4 );
            $weight = $weight * 0.25;
        }
        @v = map { $_ * 0.25 + $l4 } @v;
    }
    return _no_conv('Carlson duplication after 1000 steps');
}

sub _check_carlson {
    my ( $x, $y, $z, $rd ) = @_;
    my @v = ( $x, $y, $z );
    for my $i ( 0 .. 2 ) {
        my $name = (qw(x y z))[$i];
        _finite_or_bad( $name, $v[$i] );
        _range( $name, $v[$i], 0, $MAX );
    }
    return 1 if ( 1 >= grep { $_ == 0 } @v ) && !( $rd && $z == 0 );
    return _bad( ( $rd && $z == 0 ) ? 'z' : 'x', 'singular Carlson arguments' );
}

sub carlson_rf {
    my ( $x, $y, $z ) = @_;
    _check_carlson( $x, $y, $z, 0 );
    return _symmetric( $x, $y, $z, 0 );
}

sub carlson_rd {
    my ( $x, $y, $z ) = @_;
    _check_carlson( $x, $y, $z, 1 );
    return _symmetric( $x, $y, $z, 1 );
}

sub _rc_negative {
    my ( $x, $y ) = @_;
    return 0 if $x == 0;
    my $big   = $x > -$y          ? $x  : -$y;
    my $scale = $big > $MAX * 0.5 ? 0.5 : 1;
    my $d     = $x * $scale - $y * $scale;
    return _value( ( sqrt($x) / sqrt($d) ) * carlson_rc( $d, -$y * $scale ) * $scale );
}

sub carlson_rc {
    my ( $x, $y ) = @_;
    _finite_or_bad( 'x', $x );
    _range( 'x', $x, 0, $MAX );
    _finite_or_bad( 'y', $y );
    _bad( 'y', 'must be nonzero' ) if $y == 0;
    return _rc_negative( $x, $y )  if $y < 0;
    for ( 1 .. 1000 ) {
        my $mean = $x / 3 + ( $y / 3 ) * 2;
        my ( $dx, $dy ) = ( ( $mean - $x ) / $mean, ( $mean - $y ) / $mean );
        if ( ( abs($dx) > abs($dy) ? abs $dx : abs $dy ) <= $TOL ) {
            return _value( _series( [ $dx, $dy, $dy ], 0 ) / sqrt($mean) );
        }
        my $l4 = ( sqrt($x) * 0.5 ) * sqrt($y) + $y * 0.25;
        ( $x, $y ) = ( $x * 0.25 + $l4, $y * 0.25 + $l4 );
    }
    return _no_conv('RC duplication after 1000 steps');
}

sub _incomplete {
    my ( $phi, $m, $want_e ) = @_;
    _finite_or_bad( 'phi', $phi );
    _check_m($m);
    return $phi if $m == 0;
    my $j = _round( $phi / $PI );
    my $t = $phi - $j * $PI;
    if ( $m == 1 && !$want_e && ( $j != 0 || abs($t) >= $HALF_PI ) ) {
        _no_value('F crosses a singularity at m=1');
    }
    my $s = sin $t;
    return _value( $s + 2 * $j ) if $m == 1 && $want_e;
    my $c     = cos $t;
    my $y     = $m > 0 ? ( 1 - $m ) + $m * $c * $c : 1 - $m * $s * $s;
    my $local = $s * carlson_rf( $c * $c, $y, 1 );
    $local = $local - $m * $s * $s * $s * carlson_rd( $c * $c, $y, 1 ) / 3 if $want_e;
    return _value($local) if $j == 0;
    return _value( $local + 2 * $j * ( $want_e ? ellipe($m) : ellipk($m) ) );
}

sub ellipf {
    my ( $phi, $m ) = @_;
    return _incomplete( $phi, $m, 0 );
}

sub ellipe_incomplete {
    my ( $phi, $m ) = @_;
    return _incomplete( $phi, $m, 1 );
}

sub carlson_rj {
    my ( $x, $y, $z, $p ) = @_;
    _check_carlson( $x, $y, $z, 0 );
    _finite_or_bad( 'p', $p );
    _bad( 'p', 'must be positive' ) if $p <= 0;
    my $scale = ( sort { $b <=> $a } $x, $y, $z, $p )[0];
    my @v     = map { $_ / $scale } $x, $y, $z, $p;
    my ( $sum, $weight ) = ( 0, 1 );
    for ( 1 .. 1000 ) {
        my $mean = 0;
        $mean = $mean + $_ * 0.25 for @v;
        my @d = map { ( $mean - $_ ) / $mean } @v;
        if ( !grep { abs($_) > $TOL } @d ) {
            my $tail = $weight * _series( \@d, 1 ) / sqrt($mean) / $mean;
            return _value( ( 3 * $sum + $tail ) / sqrt($scale) / $scale );
        }
        my ( $rx, $ry, $rz, $rp ) = map {sqrt} @v;
        my $lambda = $rx * $ry + $ry * $rz + $rz * $rx;
        my $alpha  = $v[3] * ( $rx + $ry + $rz ) + $rx * $ry * $rz;
        my $beta   = $rp * ( $v[3] + $lambda );
        $sum    = $sum + $weight * carlson_rc( $alpha * $alpha, $beta * $beta );
        $weight = $weight * 0.25;
        @v      = map { ( $_ + $lambda ) * 0.25 } @v;
    }
    return _no_conv('RJ duplication after 1000 steps');
}

sub carlson_rg {
    my @in = @_;
    for my $i ( 0 .. 2 ) {
        _finite_or_bad( (qw(x y z))[$i], $in[$i] );
        _range( (qw(x y z))[$i], $in[$i], 0, $MAX );
    }
    my ( $x, $y, $z ) = sort { $a <=> $b } @in;
    return sqrt($z) * 0.5 if $y == 0;
    ( $x, $y ) = ( $x / $z, $y / $z );
    return sqrt($z) * 0.5 if $y == 0;
    my $rf = carlson_rf( $x, $y, 1 );
    my $rd = carlson_rd( $x, $y, 1 );
    return _value(
        ( $rf - ( $x - 1 ) * ( $y - 1 ) * $rd / 3 + sqrt($x) * sqrt($y) ) * 0.5 * sqrt($z) );
}

sub _check_n {
    my ($n) = @_;
    _finite_or_bad( 'n', $n );
    return _range( 'n', $n, -$MAX, 1 - $EPS * 0.5 );
}

sub ellippi {
    my ( $n, $m ) = @_;
    _check_n($n);
    _check_m($m);
    _bad( 'm', 'must be less than one' ) if $m == 1;
    my $rf = carlson_rf( 0, 1 - $m, 1 );
    return _value( $rf + $n / 3 * carlson_rj( 0, 1 - $m, 1, 1 - $n ) );
}

sub ellippi_incomplete {
    my ( $n, $phi, $m ) = @_;
    _check_n($n);
    _finite_or_bad( 'phi', $phi );
    _check_m($m);
    my $j = _round( $phi / $PI );
    my $t = $phi - $j * $PI;
    _no_value('Pi crosses a singularity at m=1') if $m == 1 && ( $j != 0 || abs($t) >= $HALF_PI );
    my ( $s, $c ) = ( sin $t, cos $t );
    my $y     = $m > 0 ? ( 1 - $m ) + $m * $c * $c : 1 - $m * $s * $s;
    my $p     = $n > 0 ? ( 1 - $n ) + $n * $c * $c : 1 - $n * $s * $s;
    my $rf    = carlson_rf( $c * $c, $y, 1 );
    my $local = $s * $rf + ( $n / 3 ) * $s * $s * $s * carlson_rj( $c * $c, $y, 1, $p );
    return _value($local) if $j == 0;
    return _value( $local + 2 * $j * ellippi( $n, $m ) );
}

1;

__END__

=head1 NAME

Math::RiceMath::EllipticModular::Complete - Complete and incomplete elliptic integrals

=head1 SYNOPSIS

    use Math::RiceMath::EllipticModular::Complete qw(ellipk);
    my $k = ellipk(0.5);

=head1 DESCRIPTION

The pure-Perl port of C<src/complete.rs>, in the same operation order. The parameter is
C<m = k**2>. An invalid input throws C<Math::RiceMath::EllipticModular::Error::InvalidInput>,
a missing or nonfinite value throws C<NoValue>, and a failed iteration throws C<NoConvergence>.

=head1 FUNCTIONS

=head2 ellipk

C<ellipk(m)>: the complete first-kind integral K(m), by the AGM.

=head2 ellipe

C<ellipe(m)>: the complete second-kind integral E(m), by the AGM.

=head2 carlson_rf

C<carlson_rf(x, y, z)>: Carlson's RF, by duplication.

=head2 carlson_rd

C<carlson_rd(x, y, z)>: Carlson's RD, by duplication.

=head2 carlson_rc

C<carlson_rc(x, y)>: Carlson's RC, with the principal value for negative C<y>.

=head2 ellipf

C<ellipf(phi, m)>: the incomplete first-kind integral F(phi|m).

=head2 ellipe_incomplete

C<ellipe_incomplete(phi, m)>: the incomplete second-kind integral E(phi|m).

=head2 carlson_rj

C<carlson_rj(x, y, z, p)>: Carlson's RJ, by duplication.

=head2 carlson_rg

C<carlson_rg(x, y, z)>: Carlson's RG.

=head2 ellippi

C<ellippi(n, m)>: the complete third-kind integral Pi(n|m).

=head2 ellippi_incomplete

C<ellippi_incomplete(n, phi, m)>: the incomplete third-kind integral Pi(n;phi|m).

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright Kevin J. Rice.

Licensed under MIT OR Apache-2.0, at your option.

=cut
