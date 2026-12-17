package Math::RiceMath::Algebras::SplitComplex;
use 5.020;
use strict;
use warnings;
use Exporter                         qw(import);
use Math::RiceMath::Algebras::Error  qw(invalid no_value fit);
use Math::RiceMath::Algebras::Scalar qw(scalar_type);
our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(split_polar split_from_polar to_null_basis from_null_basis split_sqrt
    split_sin split_cos);

sub _overflow { return fit(undef) }

sub _pair {
    my ( $name, $z, $type ) = @_;
    invalid( $name, 'the length must be the dimension of the signature' )->throw
        if ref $z ne 'ARRAY' || @{$z} != 2;
    for my $v ( @{$z} ) {
        invalid( $name, 'a coefficient is NaN or infinite' )->throw if !$type->is_valid($v);
    }
    return @{$z};
}

sub split_polar {
    my ( $z, $type ) = @_;
    $type //= scalar_type('f64');
    my ( $real, $hyp ) = _pair( 'z', $z, $type );
    no_value('z must lie in the right sector')->throw if $real <= abs $hyp;
    my $diff  = $type->sub_( $real, $hyp );
    my $sum   = $type->add( $real, $hyp );
    my $rho   = $type->mul( $type->elementary( 'sqrt', $diff ), $type->elementary( 'sqrt', $sum ) );
    my $num   = $type->mul( $type->constant('two'),             $hyp );
    my $ratio = $type->from_f64( $num / $diff );
    _overflow() if !$type->is_finite($ratio);
    my $phi = $type->mul( $type->constant('half'), $type->elementary( 'ln_1p', $ratio ) );
    return [ $rho, $phi ];
}

sub split_from_polar {
    my ( $rho, $phi, $type ) = @_;
    $type //= scalar_type('f64');
    invalid( 'rho', 'must be finite and nonnegative' )->throw
        if !$type->is_valid($rho) || $rho < 0;
    invalid( 'phi', 'must be finite' )->throw if !$type->is_valid($phi);
    return [
        $type->mul( $rho, $type->elementary( 'cosh', $phi ) ),
        $type->mul( $rho, $type->elementary( 'sinh', $phi ) ),
    ];
}

sub to_null_basis {
    my ( $z, $type ) = @_;
    $type //= scalar_type('f64');
    my ( $real, $hyp ) = _pair( 'z', $z, $type );
    return [ $type->add( $real, $hyp ), $type->sub_( $real, $hyp ) ];
}

sub from_null_basis {
    my ( $p, $type ) = @_;
    $type //= scalar_type('f64');
    my ( $plus, $minus ) = _pair( 'p', $p, $type );
    my $sum  = $type->add( $plus, $minus );
    my $diff = $type->sub_( $plus, $minus );
    my $half = $type->constant('half');
    return [ $type->mul( $sum, $half ), $type->mul( $diff, $half ) ];
}

sub split_sqrt {
    my ( $z, $type ) = @_;
    $type //= scalar_type('f64');
    my ( $a, $b ) = _pair( 'z', $z, $type );
    no_value('z must lie in the closed right sector')->throw if $a < abs $b;
    my $r = $type->add(
        $type->elementary( 'sqrt', $type->add( $a, $b ) ),
        $type->elementary( 'sqrt', $type->sub_( $a, $b ) )
    );
    return [ $type->zero, $type->zero ] if $r <= 0;
    my $imaginary = $type->from_f64( $b / $r );
    _overflow() if !$type->is_finite($imaginary);
    return [ $type->mul( $r, $type->constant('half') ), $imaginary ];
}

sub split_sin {
    my ( $z, $type ) = @_;
    $type //= scalar_type('f64');
    my ( $a, $b ) = _pair( 'z', $z, $type );
    return [
        $type->mul( $type->elementary( 'sin', $a ), $type->elementary( 'cos', $b ) ),
        $type->mul( $type->elementary( 'cos', $a ), $type->elementary( 'sin', $b ) ),
    ];
}

sub split_cos {
    my ( $z, $type ) = @_;
    $type //= scalar_type('f64');
    my ( $a, $b ) = _pair( 'z', $z, $type );
    my $product = $type->mul( $type->elementary( 'sin', $a ), $type->elementary( 'sin', $b ) );
    return [
        $type->mul( $type->elementary( 'cos', $a ), $type->elementary( 'cos', $b ) ),
        fit( $type->checked_neg($product) ),
    ];
}
1;
__END__

=head1 NAME

Math::RiceMath::Algebras::SplitComplex - split-complex functions

=head1 SYNOPSIS

    use Math::RiceMath::Algebras::SplitComplex qw(to_null_basis); my $p = to_null_basis( [ 3, 1 ] );
    print "@{$p}\n";

=head1 DESCRIPTION

Each function takes a two-coefficient array reference (C<z> or C<p>) and an optional C<scalar_type> object (default f64), and returns a new array reference. Operations are checked as in the Rust crate: overflow throws C<NoValue>, a NaN or infinite input throws C<InvalidInput>. C<split_polar($z)> returns C<[rho, phi]> for C<z> in the right sector. C<split_from_polar($rho, $phi)> is its inverse. C<to_null_basis($z)> returns C<[a+b, a-b]> and C<from_null_basis($p)> reverses it. C<split_sqrt($z)> is the principal root in the closed right sector. C<split_sin($z)> and C<split_cos($z)> use the null-basis product formulas.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 LICENSE

Copyright Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option.

=cut
