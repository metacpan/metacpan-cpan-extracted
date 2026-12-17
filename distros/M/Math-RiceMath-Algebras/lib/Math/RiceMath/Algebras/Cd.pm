package Math::RiceMath::Algebras::Cd;
use 5.020;
use strict;
use warnings;
use Exporter                         qw(import);
use Math::RiceMath::Algebras::Error  qw(invalid fit);
use Math::RiceMath::Algebras::Scalar qw(scalar_type);
our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(basis_product mul conj norm);

sub basis_product {
    my ( $sig, $i, $j ) = @_;
    for my $pair ( [ 'i', $i ], [ 'j', $j ] ) {
        invalid( $pair->[0], 'must be below the dimension of the signature' )->throw
            if !defined $pair->[1] || $pair->[1] !~ /\A[0-9]+\z/xms || $pair->[1] >= $sig->dim;
    }
    return [ _sign( $sig, $i, $j ), $i ^ $j ];
}

sub _sign {
    my ( $sig, $x, $y ) = @_;
    my $s = 1;
    for my $k ( reverse 1 .. $sig->levels ) {
        my $h = 1 << ( $k - 1 );
        my ( $xh, $yh ) = ( $x & $h, $y & $h );
        $x &= $h - 1;
        $y &= $h - 1;
        if ($xh) {
            $s *= $sig->gamma($k) if $yh;
            $s = -$s              if $y;
        }
        ( $x, $y ) = ( $y, $x ) if $yh;
        return 0 if !$s;
    }
    return $s;
}

sub _element {
    my ( $sig, $name, $a, $type ) = @_;
    invalid( $name, 'the length must be the dimension of the signature' )->throw
        if ref $a ne 'ARRAY' || @{$a} != $sig->dim;
    for my $v ( @{$a} ) {
        invalid( $name, 'a coefficient is NaN or infinite' )->throw if !$type->is_valid($v);
    }
    return;
}

sub _out {
    my ( $sig, $out ) = @_;
    invalid( 'out', 'the output length must be at least the dimension of the signature' )->throw
        if ref $out ne 'ARRAY' || @{$out} < $sig->dim;
    return;
}

sub _add_signed {
    my ( $type, $acc, $s, $v ) = @_;
    return $s == 1 ? fit( $type->checked_add( $acc, $v ) ) : fit( $type->checked_sub( $acc, $v ) );
}

sub mul {
    my ( $sig, $a, $b, $out, $type ) = @_;
    $type //= scalar_type('f64');
    _element( $sig, 'a', $a, $type );
    _element( $sig, 'b', $b, $type );
    _out( $sig, $out );
    my @acc = ( $type->zero ) x $sig->dim;
    for my $i ( 0 .. $#{$a} ) {
        for my $j ( 0 .. $#{$b} ) {
            my $s = _sign( $sig, $i, $j );
            next if !$s;
            my $p = fit( $type->checked_mul( $a->[$i], $b->[$j] ) );
            $acc[ $i ^ $j ] = _add_signed( $type, $acc[ $i ^ $j ], $s, $p );
        }
    }
    @{$out}[ 0 .. $#acc ] = @acc;
    return;
}

sub conj {
    my ( $sig, $a, $out, $type ) = @_;
    $type //= scalar_type('f64');
    _element( $sig, 'a', $a, $type );
    _out( $sig, $out );
    for my $i ( 0 .. $#{$a} ) {
        $out->[$i] = $i == 0 ? $a->[$i] : fit( $type->checked_neg( $a->[$i] ) );
    }
    return;
}

sub norm {
    my ( $sig, $a, $type ) = @_;
    $type //= scalar_type('f64');
    _element( $sig, 'a', $a, $type );
    my $acc = $type->zero;
    for my $i ( 0 .. $#{$a} ) {
        my $w = $sig->weight($i);
        $acc = _add_signed( $type, $acc, $w, fit( $type->checked_mul( $a->[$i], $a->[$i] ) ) )
            if $w;
    }
    return $acc;
}
1;
__END__

=head1 NAME

Math::RiceMath::Algebras::Cd - checked Cayley-Dickson arithmetic

=head1 SYNOPSIS

    use Math::RiceMath::Algebras qw(Signature norm); print norm( Signature()->COMPLEX, [ 3, 4 ] ), "\n";

=head1 DESCRIPTION

C<basis_product($sig,$i,$j)> returns C<[$sign,$index]> for two basis indices. C<mul($sig,\@a,\@b,\@out)> writes their product in ascending i, j order. C<conj($sig,\@a,\@out)> retains the real coefficient and negates the rest. C<norm($sig,\@a)> returns the weighted sum of squares (not its square root). Inputs have exactly C<dim> coefficients; outputs have at least C<dim> slots. Extra output slots remain intact. Invalid inputs throw C<InvalidInput>; intermediate overflow throws C<NoValue>. C<mul>, C<conj> and C<norm> accept an optional final C<scalar_type> object, defaulting to f64. Use C<scalar_type('i64')> for checked exact integers or C<scalar_type('f32')> for rounding after each operation. Supply coefficients already converted to that type. Degenerate zero-sign terms are skipped.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 LICENSE

Copyright Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option.

=cut
