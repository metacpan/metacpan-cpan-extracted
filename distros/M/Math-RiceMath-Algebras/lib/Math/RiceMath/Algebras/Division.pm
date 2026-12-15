package Math::RiceMath::Algebras::Division;
use 5.020;
use strict;
use warnings;
use Exporter                         qw(import);
use Math::RiceMath::Algebras::Error  qw(invalid no_value fit);
use Math::RiceMath::Algebras::Scalar qw(scalar_type);
use Math::RiceMath::Algebras::Cd     qw(mul norm);
our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(inverse div_right div_left commutator associator
    moufang_left moufang_right moufang_middle);

sub _check {
    my ( $sig, $args, $names, $out, $type ) = @_;
    for my $i ( 0 .. $#{$args} ) {
        my $a = $args->[$i];
        invalid( $names->[$i], 'the length must be the dimension of the signature' )->throw
            if ref $a ne 'ARRAY' || @{$a} != $sig->dim;
        for my $v ( @{$a} ) {
            invalid( $names->[$i], 'a coefficient is NaN or infinite' )->throw
                if !$type->is_valid($v);
        }
    }
    invalid( 'out', 'the output length must be at least the dimension of the signature' )->throw
        if ref $out ne 'ARRAY' || @{$out} < $sig->dim;
    return;
}

sub inverse {
    my ( $sig, $a, $out, $type ) = @_;
    $type //= scalar_type('f64');
    _check( $sig, [$a], ['a'], $out, $type );
    my $m = 0;
    for my $v ( @{$a} ) { $m = abs $v if abs $v > $m }
    no_value('the element is 0')->throw if !$m;
    my $e = -$type->exponent($m);
    my @y = map { $type->elementary( 'scale2', $_, $e ) } @{$a};
    my $n = norm( $sig, \@y, $type );
    no_value('the norm is 0')->throw if !$n;

    for my $i ( 0 .. $#y ) {
        my $v = $i == 0 ? $y[$i] : fit( $type->checked_neg( $y[$i] ) );
        my $q = _finite( $type, $type->from_f64( $v / $n ) );
        $out->[$i] = _finite( $type, $type->elementary( 'scale2', $q, $e ) );
    }
    return;
}

sub _finite {
    my ( $type, $v ) = @_;
    return fit( $type->is_finite($v) ? $v : undef );
}

sub div_right {
    my ( $sig, $a, $b, $out, $type ) = @_;
    return _quotient( $sig, [ $a, $b ], $out, $type, 0 );
}

sub div_left {
    my ( $sig, $a, $b, $out, $type ) = @_;
    return _quotient( $sig, [ $a, $b ], $out, $type, 1 );
}

sub _quotient {
    my ( $sig, $args, $out, $type, $is_left ) = @_;
    my ( $a, $b ) = @{$args};
    $type //= scalar_type('f64');
    _check( $sig, [ $a, $b ], [ 'a', 'b' ], $out, $type );
    my @inv = ( $type->zero ) x $sig->dim;
    inverse( $sig, $b, \@inv, $type );
    return $is_left ? mul( $sig, \@inv, $a, $out, $type ) : mul( $sig, $a, \@inv, $out, $type );
}

# Product indices refer to the inputs followed by products in Rust evaluation order.
sub _defect {
    my ( $sig, $args, $out, $type, $formula ) = @_;
    my ( $names, $product_index, @pairs ) = @{$formula};
    $type //= scalar_type('f64');
    _check( $sig, $args, [ split /\s+/xms, $names ], $out, $type );
    my @operands = @{$args};
    my @products;
    for my $pair (@pairs) {
        my @p = ( $type->zero ) x $sig->dim;
        mul( $sig, $operands[ $pair->[0] ], $operands[ $pair->[1] ], \@p, $type );
        push @products, \@p;
        push @operands, \@p;
    }
    for my $i ( 0 .. $sig->dim - 1 ) {
        $out->[$i] = fit( $type->checked_sub( $products[$product_index][$i], $products[-1][$i] ) );
    }
    return;
}

sub commutator {
    my ( $sig, $a, $b, $out, $type ) = @_;
    return _defect( $sig, [ $a, $b ], $out, $type, [ 'a b', 0, [ 0, 1 ], [ 1, 0 ] ] );
}

## no critic (Subroutines::ProhibitManyArgs) -- retains Rust argument order and optional scalar type
sub associator {
    my ( $sig, $a, $b, $c, $out, $type ) = @_;
    return _defect( $sig, [ $a, $b, $c ],
        $out, $type, [ 'a b c', 1, [ 0, 1 ], [ 3, 2 ], [ 1, 2 ], [ 0, 5 ] ] );
}

## no critic (Subroutines::ProhibitManyArgs) -- retains Rust argument order and optional scalar type
sub moufang_left {
    my ( $sig, $x, $y, $z, $out, $type ) = @_;
    return _defect( $sig, [ $x, $y, $z ],
        $out, $type, [ 'x y z', 2, [ 2, 1 ], [ 0, 3 ], [ 2, 4 ], [ 2, 0 ], [ 6, 2 ], [ 7, 1 ] ] );
}

## no critic (Subroutines::ProhibitManyArgs) -- retains Rust argument order and optional scalar type
sub moufang_right {
    my ( $sig, $x, $y, $z, $out, $type ) = @_;
    return _defect( $sig, [ $x, $y, $z ],
        $out, $type, [ 'x y z', 2, [ 1, 2 ], [ 2, 3 ], [ 0, 4 ], [ 0, 2 ], [ 6, 1 ], [ 7, 2 ] ] );
}

## no critic (Subroutines::ProhibitManyArgs) -- retains Rust argument order and optional scalar type
sub moufang_middle {
    my ( $sig, $x, $y, $z, $out, $type ) = @_;
    return _defect( $sig, [ $x, $y, $z ],
        $out, $type, [ 'x y z', 2, [ 2, 0 ], [ 1, 2 ], [ 3, 4 ], [ 0, 1 ], [ 2, 6 ], [ 7, 2 ] ] );
}
1;
__END__

=head1 NAME

Math::RiceMath::Algebras::Division - checked division and identity defects

=head1 SYNOPSIS

    use Math::RiceMath::Algebras qw(Signature inverse); my @out = (0) x 2;
    inverse( Signature()->COMPLEX, [ 1, 0 ], \@out );

=head1 DESCRIPTION

C<inverse($sig,\@a,\@out)> writes the conjugate divided by the norm, using power-of-two scaling to avoid overflow and underflow in the norm. C<div_right($sig,\@a,\@b,\@out)> writes C<a inverse(b)>. C<div_left($sig,\@a,\@b,\@out)> writes C<inverse(b) a>. These functions accept floating coefficient types; zero elements, zero norms, and nonfinite intermediate values or results throw C<NoValue>. C<commutator($sig,\@a,\@b,\@out)> writes C<a b - b a>. C<associator($sig,\@a,\@b,\@c,\@out)> writes C<(a b) c - a (b c)>. C<moufang_left($sig,\@x,\@y,\@z,\@out)> writes C<z (x (z y)) - ((z x) z) y>. C<moufang_right($sig,\@x,\@y,\@z,\@out)> writes C<x (z (y z)) - ((x z) y) z>. C<moufang_middle($sig,\@x,\@y,\@z,\@out)> writes C<(z x) (y z) - (z (x y)) z>. These defects also support checked exact i64 coefficients, including all intermediate products and differences. Overflow throws C<NoValue>. All functions accept an optional final C<scalar_type> object, defaulting to f64. Use f32 to round each operation or i64 for exact defects. Supply inputs already converted to the chosen type. Elements have exactly C<dim> finite coefficients; outputs have at least C<dim> slots. Validation follows argument order, then checks the output, throwing C<InvalidInput> with the argument name. Extra output slots remain intact. Products follow Rust's evaluation order.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 LICENSE

Copyright Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option.

=cut
