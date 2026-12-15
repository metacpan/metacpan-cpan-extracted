package Math::RiceMath::FiniteFieldsCodes::Irreducible;
use strict;
use warnings;
use Exporter qw(import);
use Math::BigInt;
use List::Util                               qw(max);
use Math::RiceMath::FiniteFieldsCodes::Poly  ();
use Math::RiceMath::FiniteFieldsCodes::Field qw(is_prime);
our $VERSION = 'v0.1.1';
our @EXPORT_OK
    = qw(is_irreducible order_of_x is_primitive first_irreducible first_primitive count_irreducible count_primitive);
my $ERROR = "Math::RiceMath::FiniteFieldsCodes::Error::";
my ( $check, $mul, $inverse, $mod, $power, $sum, $gcd, $write )
    = map { Math::RiceMath::FiniteFieldsCodes::Poly->can($_) }
    qw(_check _mul _inverse _mod _power _sum _gcd _write);

sub _invalid {
    my ($n) = @_;
    return ( $ERROR . "InvalidInput" )->throw( name => $n, reason => "degree outside 1..=64" );
}

sub _overflow {
    return ( $ERROR . "Overflow" )->throw( reason => "integer arithmetic exceeds result range" );
}
sub _degree { my ($m) = @_; _invalid("m") if $m < 1 || $m > 64; return }

sub _f {
    my ( $p, $f ) = @_;
    $f = $check->( $p, $f, "f", 1 );
    _invalid("f")                                if @{$f} < 2;
    $f = [ map { Math::BigInt->new($_) } @{$f} ] if $p > 65_535;
    return $mul->( $p, $f, [ $inverse->( $p, $f->[-1] ) ] );
}

sub _factors {
    my ($n) = @_;
    my @q;
    for ( my $q = 2; $q <= $n / $q; $q += $q == 2 ? 1 : 2 ) {
        next if $n % $q;
        push @q, $q;
        $n = 0 + Math::BigInt->new($n)->bdiv($q)->bstr while $n % $q == 0;
        last if is_prime($n);
    }
    push @q, $n if $n > 1;
    return @q;
}

sub _rabin {
    my ( $p, $f ) = @_;
    my $n     = $#{$f};
    my $x     = $mod->( $p, [ 0, 1 ], $f );
    my $h     = $x;
    my %steps = map { $n / $_ => 1 } _factors($n);
    for my $k ( 1 .. $n ) {
        $h = $power->( $p, $h, $p, $f );
        return 0 if $steps{$k} && @{ $gcd->( $p, $sum->( $p, $h, $x, -1 ), $f ) } != 1;
    }
    return join( ",", @{$h} ) eq join( ",", @{$x} ) ? 1 : 0;
}

sub _size {
    my ( $p, $m ) = @_;
    my $n = Math::BigInt->new($p)->bpow($m)->bdec;
    _overflow() if $n > Math::BigInt->new(2)->bpow(64)->bdec;
    return 0 + $n->bstr;
}

sub _order {
    my ( $p, $f, $e ) = @_;
    for my $q ( _factors($e) ) {
        while ( $e % $q == 0 ) {
            my $d = 0 + Math::BigInt->new($e)->bdiv($q)->bstr;
            my $v = $power->( $p, [ 0, 1 ], $d, $f );
            last if @{$v} != 1 || $v->[0] != 1;
            $e = $d;
        }
    }
    return $e;
}

sub is_irreducible {
    my ( $field, $f ) = @_;
    my $p = $field->modulus;
    return _rabin( $p, _f( $p, $f ) );
}

sub _test {
    my ( $field, $f, $primitive ) = @_;
    my $p = $field->modulus;
    $f = _f( $p, $f );
    if ( !$f->[0] || !_rabin( $p, $f ) ) { return 0 if $primitive; _invalid("f") }
    my $size  = _size( $p, $#{$f} );
    my $order = _order( $p, $f, $size );
    return $primitive ? ( $order == $size ? 1 : 0 ) : $order;
}
sub order_of_x   { my @v = @_; return _test( @v, 0 ) }
sub is_primitive { my @v = @_; return _test( @v, 1 ) }

sub _search {
    my ( $field, $m, $out, $primitive ) = @_;
    _degree($m);
    ( $ERROR . "BufferTooSmall" )->throw( name => "out", needed => $m + 1 ) if @{$out} < $m + 1;
    my $p    = $field->modulus;
    my $size = $primitive ? _size( $p, $m ) : 0;
    for my $height ( 0 .. $p - 1 ) {
        my @f = ( (0) x $m, 1 );
        while (1) {
            if ( max( @f[ 0 .. $m - 1 ] ) == $height && ( !$primitive || $f[0] ) ) {
                my $f = _f( $p, \@f );
                return $write->( \@f, $out, "out" )
                    if _rabin( $p, $f ) && ( !$primitive || _order( $p, $f, $size ) == $size );
            }
            my $i = 0;
            while ( $i < $m && $f[$i] == $height ) { $f[ $i++ ] = 0 }
            last if $i == $m;
            $f[$i]++;
        }
    }
    return ( $ERROR . "NoValue" )->throw( reason => "no polynomial passed the search" );
}
sub first_irreducible { my @v = @_; return _search( @v, 0 ) }
sub first_primitive   { my @v = @_; return _search( @v, 1 ) }

sub count_irreducible {
    my ( $field, $m ) = @_;
    _degree($m);
    my @q     = _factors($m);
    my @s     = ( Math::BigInt->new(0), Math::BigInt->new(0) );
    my $limit = Math::BigInt->new(2)->bpow(128)->bdec;
    for my $d ( 1 .. $m ) {
        next if $m % $d;
        my $sign = 1;
        for my $q (@q) { next if $d % $q; $sign = $d % ( $q * $q ) ? -$sign : 0 }
        next if !$sign;
        my $v = Math::BigInt->new( $field->modulus )->bpow( $m / $d );
        _overflow() if $v > $limit;
        my $s = $s[ $sign > 0 ? 0 : 1 ]->badd($v);
        _overflow() if $s > $limit;
    }
    return $s[0]->bsub( $s[1] )->bdiv($m)->bstr;
}

sub count_primitive {
    my ( $field, $m ) = @_;
    _degree($m);
    my $n   = _size( $field->modulus, $m );
    my $phi = Math::BigInt->new($n);
    for my $q ( _factors($n) ) { $phi->bdiv($q)->bmul( $q - 1 ) }
    return $phi->bdiv($m)->bstr;
}
1;
__END__

=head1 NAME

Math::RiceMath::FiniteFieldsCodes::Irreducible - Irreducible and primitive polynomials

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes::Irreducible qw(is_irreducible order_of_x is_primitive first_irreducible first_primitive count_irreducible count_primitive);

See L<Math::RiceMath::FiniteFieldsCodes> for the call forms, limits and examples.

=head1 DESCRIPTION

Irreducible and primitive polynomials.
This module is part of L<Math::RiceMath::FiniteFieldsCodes>.
It is pure Perl and needs no module outside the Perl core.

=head1 FUNCTIONS

C<is_irreducible(field,f)> uses Rabin; C<order_of_x(field,f)> returns the
multiplicative order; C<is_primitive(field,f)> tests maximal order. Inputs have
coefficients below p and degree 1..64. Scaling and trailing zeros are allowed.
Order requires irreducibility and nonzero constant; primitive returns false otherwise.
C<first_irreducible(field,m,out)> and C<first_primitive(field,m,out)> search
by height then lower-coefficient integer, write m+1 coefficients, clear tails,
and return m+1. m=1..64; out needs m+1 slots. Degree one includes x.
C<count_irreducible(field,m)> uses the Mobius sum, checked at u128;
C<count_primitive(field,m)> returns phi(p^m-1)/m. Group sizes must fit u64.
Errors: C<InvalidInput>, C<BufferTooSmall>, C<Overflow>, C<NoValue>.
Only core modules are required; large counts are exact decimal strings.


=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

Copyright (c) Kevin J. Rice.

=cut
