package Math::RiceMath::Algebras::ExpLog;
use 5.020;
use strict;
use warnings;
use Exporter                         qw(import);
use List::Util                       qw(max);
use Math::RiceMath::Algebras::Error  qw(invalid no_value fit);
use Math::RiceMath::Algebras::Scalar qw(scalar_type);
use Math::RiceMath::Algebras::Cd     ();
## no critic (Subroutines::ProtectPrivateSubs) -- Reuse the port's checked input validation.
our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(exp ln powf sin cos sinh cosh);

sub _real {
    my ( $t, $v ) = @_;
    $v = $t->from_f64($v);
    return fit( $t->is_finite($v) ? $v : undef );
}
sub _fun { my ( $t, $f, @a ) = @_; return _real( $t, $t->elementary( $f, @a ) ) }
sub _quot { my ( $t, $a, $b ) = @_; return fit(undef) if $b == 0; return _real( $t, $a / $b ) }

sub _check {
    my ( $sig, $a, $out, $t ) = @_;
    Math::RiceMath::Algebras::Cd::_element( $sig, 'a', $a, $t );
    Math::RiceMath::Algebras::Cd::_out( $sig, $out );
    return;
}

sub _norms {
    my ( $sig, $a, $e, $t, $whole ) = @_;
    my ( $q, $pos, $neg ) = ( 0, 0, 0 );
    for my $i ( ( $whole ? 0 : 1 ) .. $#{$a} ) {
        my $u      = _fun( $t, 'scale2', $a->[$i], -$e );
        my $square = $t->mul( $u, $u );
        my $w      = $sig->weight($i);
        $q   = $t->add( $q,   $t->mul( $w, $square ) ) if !$whole;
        $pos = $t->add( $pos, $square )                if $whole && $w == 1;
        $neg = $t->add( $neg, $square )                if $whole && $w == -1;
    }
    return $whole ? $pos > $neg : $q;
}

sub _factors {
    my ( $sig, $a, $t, $hyper ) = @_;
    my $m = max( 0, map { abs $_ } @{$a}[ 1 .. $#{$a} ] );
    return ( 1, 1 ) if !$m;
    my $e = $t->exponent($m);
    my $q = _norms( $sig, $a, $e, $t, 0 );
    return ( 1, 1 ) if !$q;
    my $v = _fun( $t, 'scale2', _fun( $t, 'sqrt', abs $q ), $e );
    my ( $c, $s ) = ( $q > 0 ) == $hyper ? ( 'cos', 'sin' ) : ( 'cosh', 'sinh' );
    return ( _fun( $t, $c, $v ), _quot( $t, _fun( $t, $s, $v ), $v ) );
}

sub exp {    ## no critic (Subroutines::ProhibitBuiltinHomonyms) -- Preserve the Rust API name.
    my ( $sig, $a, $out, $t ) = @_;
    $t //= scalar_type('f64');
    _check( $sig, $a, $out, $t );
    my ( $c, $s ) = _factors( $sig, $a, $t, 1 );
    my $scale = _fun( $t, 'exp', $a->[0] );
    $out->[0] = $t->mul( $scale, $c );
    for my $i ( 1 .. $#{$a} ) { $out->[$i] = $t->mul( $scale, $t->mul( $s, $a->[$i] ) ) }
    return;
}

sub _parts {
    my ( $sig, $a, $t, $parts ) = @_;
    my ( $e, $r, $q ) = @{$parts};
    if ( $q > 0 ) {
        my $v = _fun( $t, 'sqrt', $q );
        return ( $t->mul( 0.5, _fun( $t, 'ln', $t->add( $t->mul( $r, $r ), $q ) ) ),
            _quot( $t, _fun( $t, 'atan2', $v, $r ), $v ) );
    }
    if ( $q < 0 ) {
        my $v = _fun( $t, 'sqrt', fit( $t->checked_neg($q) ) );
        no_value('outside the logarithm cone')->throw
            if $r <= $v || !_norms( $sig, $a, $e, $t, 1 );
        my $minus = _fun( $t, 'ln', $t->sub_( $r, $v ) );
        my $plus  = _fun( $t, 'ln', $t->add( $r, $v ) );
        return ( $t->mul( 0.5, $t->add( $minus, $plus ) ),
            _quot( $t, _fun( $t, 'atanh', _quot( $t, $v, $r ) ), $v ) );
    }
    no_value('a null vector requires a positive real part')->throw if $r <= 0;
    return ( _fun( $t, 'ln', $r ), _quot( $t, 1, $r ) );
}

sub ln {
    my ( $sig, $a, $out, $t ) = @_;
    $t //= scalar_type('f64');
    _check( $sig, $a, $out, $t );
    my $m = max( 0, map { abs $_ } @{$a} );
    no_value('zero has no logarithm')->throw if !$m;
    my $e     = $t->exponent($m);
    my $r     = _fun( $t, 'scale2', $a->[0], -$e );
    my $q     = _norms( $sig, $a, $e, $t, 0 );
    my $shift = $t->mul( $t->from_f64($e), $t->from_f64( CORE::log(2) ) );
    my ( $real, $factor ) = _parts( $sig, $a, $t, [ $e, $r, $q ] );
    $out->[0] = $t->add( $real, $shift );

    for my $i ( 1 .. $#{$a} ) {
        $out->[$i] = $t->mul( $factor, _fun( $t, 'scale2', $a->[$i], -$e ) );
    }
    return;
}

sub powf {
    my ( $sig, $a, $p, $out, $t ) = @_;
    $t //= scalar_type('f64');
    Math::RiceMath::Algebras::Cd::_element( $sig, 'a', $a, $t );
    invalid( 'p', 'must be finite' )->throw if !defined $p || !$t->is_valid($p);
    Math::RiceMath::Algebras::Cd::_out( $sig, $out );
    my @work = (0) x $sig->dim;
    ln( $sig, $a, \@work, $t );
    @work = map { $t->mul( $p, $_ ) } @work;
    return Math::RiceMath::Algebras::ExpLog::exp( $sig, \@work, $out, $t );
}

sub _trig {
    my ( $flags, $sig, $a, $out, $t ) = @_;
    my ( $hyper, $odd ) = @{$flags};
    $t //= scalar_type('f64');
    _check( $sig, $a, $out, $t );
    my $sr = _fun( $t, $hyper ? 'sinh' : 'sin', $a->[0] );
    my $cr = _fun( $t, $hyper ? 'cosh' : 'cos', $a->[0] );
    my ( $real, $derivative )
        = $odd ? ( $sr, $cr ) : ( $cr, $hyper ? $sr : fit( $t->checked_neg($sr) ) );
    my ( $c, $s ) = _factors( $sig, $a, $t, $hyper );
    $out->[0] = $t->mul( $real, $c );
    for my $i ( 1 .. $#{$a} ) { $out->[$i] = $t->mul( $derivative, $t->mul( $s, $a->[$i] ) ) }
    return;
}

## no critic (Subroutines::ProhibitBuiltinHomonyms) -- Preserve the Rust API names.
sub sin { my (@args) = @_; return _trig( [ 0, 1 ], @args ) }

sub cos { my (@args) = @_; return _trig( [ 0, 0 ], @args ) }
## use critic (Subroutines::ProhibitBuiltinHomonyms)
sub sinh { my (@args) = @_; return _trig( [ 1, 1 ], @args ) }
sub cosh { my (@args) = @_; return _trig( [ 1, 0 ], @args ) }
1;
__END__

=head1 NAME

Math::RiceMath::Algebras::ExpLog - checked element elementary functions

=head1 SYNOPSIS

    use Math::RiceMath::Algebras qw(Signature exp); my @out = (0) x 2;
    exp( Signature()->COMPLEX, [ 0, 0 ], \@out );

=head1 DESCRIPTION

C<exp(sig,a,out)>, C<ln(sig,a,out)>, C<powf(sig,a,p,out)>, C<sin(sig,a,out)>, C<cos(sig,a,out)>, C<sinh(sig,a,out)> and C<cosh(sig,a,out)> write dimensionless coefficients with Rust's scaled quadratic formulas (angles in radians). An optional final scalar type defaults to f64; f32 rounds each operation. Inputs need dim coefficients, outputs at least dim slots; tails stay intact. InvalidInput names a, then p (powf), then out. Nonfinite arithmetic is NoValue. ln rejects zero, negative reals and points outside the positive hyperbolic cone; null vectors need a positive real part. powf keeps this domain even at p=0.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 LICENSE

Copyright Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option.

=cut
