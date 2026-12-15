package Math::RiceMath::Gum::Combine;

use strict;
use warnings;

our $VERSION = 'v0.1.1';

use Math::RiceMath::Gum::Error;
use POSIX qw(DBL_EPSILON ldexp frexp);
use Exporter 'import';
our @EXPORT_OK = qw(
    combined_standard_uncertainty combined_standard_uncertainty_correlated
    combined_standard_uncertainty_covariance output_covariance output_correlation
);

my $INF = 9**9**9;
our $PRECISION = 64;

sub _round {
    my ($v) = @_;
    return $PRECISION == 32 ? unpack( 'f', pack( 'f', $v ) ) : $v;
}

sub _epsilon { return $PRECISION == 32 ? 2**(-23) : DBL_EPSILON }

sub _bad {
    my ( $name, $reason ) = @_;
    return Math::RiceMath::Gum::Error::InvalidInput->throw( $name, $reason );
}

sub _finite { my ($v) = @_; return $v == $v && abs($v) != $INF }

sub _max { my ( $x, $y ) = @_; return $x > $y ? $x : $y }

sub _value {
    my ($v) = @_;
    $v = _round($v);
    return $v if _finite($v);
    return Math::RiceMath::Gum::Error::NoValue->throw(
        'the result is not a finite value of the type');
}

sub _all_finite {
    my ( $name, $s ) = @_;
    for my $v ( @{$s} ) { _bad( $name, 'each value must be finite' ) if !_finite($v) }
    return 1;
}

sub _check_len {
    my ( $name, $s, $len ) = @_;
    return @{$s} == $len ? 1 : _bad( $name, 'has the wrong length' );
}

sub _check_c_u {
    my ( $c, $u ) = @_;
    _bad( 'c', 'must hold at least one value' ) if !@{$c};
    _all_finite( 'c', $c );
    _check_len( 'u', $u, scalar @{$c} );
    for my $v ( @{$u} ) {
        _bad( 'u', 'each value must be finite and at least 0' ) if !_finite($v) || $v < 0;
    }
    return scalar @{$c};
}

sub _check_matrix {
    my ( $name, $m, $n, $diag, $reason ) = @_;
    _bad( $name, 'the matrix is too large' ) if $n > 4_294_967_295;
    _check_len( $name, $m, $n * $n );
    _all_finite( $name, $m );
    for my $i ( 0 .. $n - 1 ) {
        _bad( $name, $reason ) if !$diag->( $m->[ $i * $n + $i ] );
        for my $j ( $i + 1 .. $n - 1 ) {
            _bad( $name, 'the matrix must be symmetric' )
                if $m->[ $j * $n + $i ] != $m->[ $i * $n + $j ];
        }
    }
    return 1;
}

sub _quadratic_form {
    my ( $w, $e, $n ) = @_;
    my ( $s, $absolute ) = ( 0, 0 );
    for my $i ( 0 .. $n - 1 ) {
        my $wi = $w->($i);
        for my $j ( $i .. $n - 1 ) {
            my $g = _round( _round( $wi * $w->($j) ) * $e->( $i, $j ) );
            $g        = _round( 2 * $g ) if $j > $i;
            $s        = _round( $s + $g );
            $absolute = _round( $absolute + abs $g );
        }
    }
    return $s if $s >= 0;
    return 0  if -$s <= _round( _round( _round( $n * $n ) * _epsilon() ) * $absolute );
    return Math::RiceMath::Gum::Error::NoValue->throw(
        'the matrix gives a negative variance (it is not positive semidefinite)');
}

sub combined_standard_uncertainty {
    my ( $c, $u ) = @_;
    my $n = _check_c_u( $c, $u );
    my $m = 0;
    $m = _max( $m, _round( abs( $c->[$_] ) * $u->[$_] ) ) for 0 .. $n - 1;
    $m = _value($m);
    return 0 if $m <= 0;
    my $s = 0;
    for my $i ( 0 .. $n - 1 ) {
        my $t = _round( _round( abs( $c->[$i] ) * $u->[$i] ) / $m );
        $s = _round( $s + _round( $t * $t ) );
    }
    return _value( $m * _round( sqrt $s ) );
}

sub combined_standard_uncertainty_correlated {
    my ( $c, $u, $r ) = @_;
    my $n = _check_c_u( $c, $u );
    _check_matrix( 'r', $r, $n, sub { $_[0] == 1 }, 'each diagonal entry must be 1' );
    for my $v ( @{$r} ) {
        _bad( 'r', 'each entry must be at least -1 and at most 1' ) if abs($v) > 1;
    }
    my $t = sub { _round( $c->[ $_[0] ] * $u->[ $_[0] ] ) };
    my $m = 0;
    $m = _max( $m, abs $t->($_) ) for 0 .. $n - 1;
    $m = _value($m);
    return 0 if $m <= 0;
    my $s = _quadratic_form( sub { _round( $t->( $_[0] ) / $m ) },
        sub { $r->[ $_[0] * $n + $_[1] ] }, $n );
    return _value( $m * _round( sqrt $s ) );
}

sub combined_standard_uncertainty_covariance {
    my ( $c, $v ) = @_;
    _bad( 'c', 'must hold at least one value' ) if !@{$c};
    _all_finite( 'c', $c );
    my $n = @{$c};
    _check_matrix( 'v', $v, $n, sub { $_[0] >= 0 }, 'each diagonal entry must be at least 0' );
    my ( $mc, $mv ) = ( 0, 0 );
    $mc = _max( $mc, abs $_ ) for @{$c};
    $mv = _max( $mv, abs $_ ) for @{$v};
    return 0 if $mc <= 0 || $mv <= 0;
    my $s = _quadratic_form( sub { _round( $c->[ $_[0] ] / $mc ) },
        sub { _round( $v->[ $_[0] * $n + $_[1] ] / $mv ) }, $n );
    return _value( $mc * _round( _round( sqrt $mv ) * _round( sqrt $s ) ) );
}

sub _covariance_product {
    my @factors  = @_;
    my $mantissa = 1;
    my $exponent = 0;
    for my $f (@factors) {
        my ( $fr, $p ) = frexp($f);
        $mantissa *= $fr;
        $exponent += $p;
    }
    return _value( ldexp( $mantissa, $exponent ) );
}

sub _row_max {
    my ($row) = @_;
    my $m = 0;
    $m = _max( $m, abs $_ ) for @{$row};
    return $m;
}

sub _cross_sum {
    my ( $ci, $cj, $mi, $mj, $e ) = @_;
    my $s = 0;
    for my $p ( 0 .. $#{$ci} ) {
        my $inner = 0;
        $inner = _round( $inner + _round( $e->( $p, $_ ) * _round( $cj->[$_] / $mj ) ) )
            for 0 .. $#{$cj};
        $s = _round( $s + _round( _round( $ci->[$p] / $mi ) * $inner ) );
    }
    return $s;
}

sub output_covariance {
    my ( $c, $m, $v, $out ) = @_;
    _bad( 'm', 'must be at least 1' )           if $m == 0;
    _bad( 'c', 'must hold at least one value' ) if !@{$c};
    _bad( 'c', 'must have m complete rows' )    if @{$c} % $m;
    _all_finite( 'c', $c );
    my $n = @{$c} / $m;
    _check_matrix( 'v', $v, $n, sub { $_[0] >= 0 }, 'diagonal must be nonnegative' );
    _check_len( 'out', $out, $m * $m );
    my $mv   = _row_max($v);
    my @rows = map { [ @{$c}[ $_ * $n .. $_ * $n + $n - 1 ] ] } 0 .. $m - 1;
    my $e    = sub { _round( $v->[ $_[0] * $n + $_[1] ] / $mv ) };

    for my $i ( 0 .. $m - 1 ) {
        my ( $ci, $mi ) = ( $rows[$i], _row_max( $rows[$i] ) );
        for my $j ( $i .. $m - 1 ) {
            my ( $cj, $mj ) = ( $rows[$j], _row_max( $rows[$j] ) );
            my $s = 0;
            if ( $mi > 0 && $mj > 0 && $mv > 0 ) {
                $s
                    = $i == $j
                    ? _quadratic_form( sub { _round( $ci->[ $_[0] ] / $mi ) }, $e, $n )
                    : _cross_sum( $ci, $cj, $mi, $mj, $e );
            }
            my $entry = _covariance_product( $s, $mi, $mj, $mv );
            $out->[ $i * $m + $j ] = $out->[ $j * $m + $i ] = $entry;
        }
    }
    return;
}

sub output_correlation {
    my ( $u_y, $m, $out ) = @_;
    _bad( 'm', 'must be at least 1' ) if $m == 0;
    _check_matrix( 'u_y', $u_y, $m, sub {1}, 'finite diagonal required' );
    _check_len( 'out', $out, scalar @{$u_y} );
    for my $i ( 0 .. $m - 1 ) {
        Math::RiceMath::Gum::Error::NoValue->throw('correlation requires positive variances')
            if $u_y->[ $i * $m + $i ] <= 0;
    }
    for my $i ( 0 .. $m - 1 ) {
        my $si = _round( sqrt $u_y->[ $i * $m + $i ] );
        for my $j ( $i .. $m - 1 ) {
            my $sj = _round( sqrt $u_y->[ $j * $m + $j ] );
            my $entry
                = $i == $j
                ? 1
                : _value(
                _round( $u_y->[ $i * $m + $j ] / _max( $si, $sj ) ) / ( $si < $sj ? $si : $sj ) );
            $out->[ $i * $m + $j ] = $out->[ $j * $m + $i ] = $entry;
        }
    }
    return;
}

1;

__END__

=head1 NAME

Math::RiceMath::Gum::Combine - the law of propagation of uncertainty, first order

=head1 SYNOPSIS

    use Math::RiceMath::Gum::Combine qw(combined_standard_uncertainty);
    my $uc = combined_standard_uncertainty( [ 1, 1 ], [ 3, 4 ] );    # 5

=head1 DESCRIPTION

Port of C<src/combine.rs> in the same order of operations. Matrices are array
references in row-major order. Errors are thrown as objects of the classes of
C<Math::RiceMath::Gum::Error>. Precision defaults to 64 bits. For Rust C<f32>
replay, localize C<$Math::RiceMath::Gum::Combine::PRECISION> to C<32> and pass
single-precision inputs. Arithmetic rounds after each operation, including
intermediate results, and uses the selected precision's overflow limit and epsilon.

=head1 FUNCTIONS

=head2 combined_standard_uncertainty( $c, $u )

Independent inputs: sensitivity coefficients C<$c>, standard uncertainties C<$u>.

=head2 combined_standard_uncertainty_correlated( $c, $u, $r )

Inputs with the correlation matrix C<$r>.

=head2 combined_standard_uncertainty_covariance( $c, $v )

Inputs with the covariance matrix C<$v>.

=head2 output_covariance( $c, $m, $v, $out )

Writes C<c v c^T> (C<$c> is C<m x n>) into the array reference C<$out>.

=head2 output_correlation( $u_y, $m, $out )

Writes the correlation matrix of the covariance matrix C<$u_y> into C<$out>.

=cut
