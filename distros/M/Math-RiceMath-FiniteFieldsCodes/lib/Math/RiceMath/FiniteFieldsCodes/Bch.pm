package Math::RiceMath::FiniteFieldsCodes::Bch;
use strict;
use warnings;
use Exporter                                 qw(import);
use Math::RiceMath::FiniteFieldsCodes::Field qw(is_prime);
use Math::RiceMath::FiniteFieldsCodes::Error ();
use Math::RiceMath::FiniteFieldsCodes::Poly  ();
use List::Util                               qw(first);
my $ERROR   = 'Math::RiceMath::FiniteFieldsCodes::Error::';
my $INVALID = $ERROR . 'InvalidInput';
our $VERSION = 'v0.1.2';
our @EXPORT_OK
    = qw(bch_generator bch_dimension bch_encode bch_syndromes qr_generators cyclic_encode);
sub _invalid { my ( $n, $r ) = @_; return $INVALID->throw( name => $n, reason => $r ) }
sub _degree { my ($v) = @_; return $v ? length( sprintf "%b", $v ) - 1 : -1 }

sub _gf_mul {
    my ( $v, $w, $prim, $m ) = @_;
    my $r = 0;
    while ($w) {
        $r ^= $v if $w & 1;
        $w >>= 1;
        $v <<= 1;
        $v ^= $prim if $v & ( 1 << $m );
    }
    return $r;
}

sub _generator {
    my ( $n, $prim, $m, $t ) = @_;
    my ( $used, @c ) = ( 0, 1 );
    for my $e ( 1 .. 2 * $t ) {
        next if $used & ( 1 << $e );
        my $beta = 1;
        for ( 1 .. $e ) { $beta = _gf_mul( $beta, 2, $prim, $m ) }
        my $j = $e;
        while ( !( $used & ( 1 << $j ) ) ) {
            $used |= 1 << $j;
            @c = map { _gf_mul( $c[$_] // 0, $beta, $prim, $m ) ^ ( $_ ? $c[ $_ - 1 ] : 0 ) }
                0 .. scalar @c;
            $j    = ( 2 * $j ) % $n;
            $beta = _gf_mul( $beta, $beta, $prim, $m );
        }
    }
    my $g = 0;
    $g |= $c[$_] << $_ for 0 .. $#c;
    return $g;
}

sub _code {
    my ( $m, $prim, $t ) = @_;
    _invalid( "m", "must be in 2..=6" ) if $m < 2 || $m > 6;
    my $n = ( 1 << $m ) - 1;
    _invalid( "prim", "must have degree m" ) if $prim >> $m != 1;
    my $power = 1;
    my $order = first { $power = _gf_mul( $power, 2, $prim, $m ); $power == 1 } 1 .. $n;
    _invalid( "prim", "x must have order 2^m - 1" ) if !defined $order || $order != $n;
    _invalid( "t",    "must be positive with generator degree below n" )
        if $t == 0 || $t > ( $n - 1 ) / 2;
    my $g = _generator( $n, $prim, $m, $t );
    _invalid( "t", "generator degree must be below n" ) if _degree($g) >= $n;
    return ( $n, $g );
}
sub bch_generator { my @args = @_; my ( undef, $g ) = _code(@args); return $g }
sub bch_dimension { my @args = @_; my ( $n,    $g ) = _code(@args); return $n - _degree($g) }

sub _rem {
    my ( $v, $w ) = @_;
    my $db = _degree($w);
    while ( $v && _degree($v) >= $db ) { $v ^= $w << ( _degree($v) - $db ) }
    return $v;
}

sub _encode {
    my ( $n, $g, $message ) = @_;
    my $d = _degree($g);
    _invalid( "message", "must be below 2^k" ) if $message >= 1 << ( $n - $d );
    my $shifted = $message << $d;
    return $shifted ^ _rem( $shifted, $g );
}

sub bch_encode {
    my ( $m, $prim, $t, $message ) = @_;
    return _encode( _code( $m, $prim, $t ), $message );
}

sub bch_syndromes {
    my ( $m, $prim, $t, $word, $out ) = @_;
    my ($n) = _code( $m, $prim, $t );
    _invalid( "word", "must be below 2^n" )                                 if $word >= 1 << $n;
    ( $ERROR . 'BufferTooSmall' )->throw( name => "out", needed => 2 * $t ) if @{$out} < 2 * $t;
    @{$out} = (0) x @{$out};
    my $beta = 1;
    for my $j ( 0 .. 2 * $t - 1 ) {
        $beta = _gf_mul( $beta, 2, $prim, $m );
        for my $i ( reverse 0 .. $n - 1 ) {
            $out->[$j] = _gf_mul( $out->[$j], $beta, $prim, $m ) ^ ( ( $word >> $i ) & 1 );
        }
    }
    return;
}

sub qr_generators {
    my ($n) = @_;
    _invalid( "n", "must be prime in 7..=63 and congruent to 1 or 7 modulo 8" )
        if $n < 7 || $n > 63 || ( $n % 8 != 1 && $n % 8 != 7 ) || !is_prime($n);
    my ( $modulus, $squares ) = ( ( 1 << $n ) | 1, 0 );
    for my $r ( 1 .. $n - 1 ) { $squares |= 1 << ( $r * $r % $n ) }
    my $nonsquares = ( ( 1 << $n ) - 2 ) ^ $squares;
    my @g;
    for my $e ( $squares, $squares ^ 1, $nonsquares, $nonsquares ^ 1 ) {
        my ( $v, $w ) = ( $modulus, $e );
        while ($w) { ( $v, $w ) = ( $w, _rem( $v, $w ) ) }
        push @g, $v if _degree($v) == ( $n - 1 ) / 2;
    }
    ( $ERROR . 'NoValue' )->throw( reason => "expected two QR generators" )
        if @g != 2;
    @g = sort { $a <=> $b } @g;
    return @g;
}

sub cyclic_encode {
    my ( $n, $g, $message ) = @_;
    _invalid( "n", "must be in 2..=63" ) if $n < 2 || $n > 63;
    _invalid( "g", "must have degree in 1..n and divide x^n + 1" )
        if $g < 2 || _degree($g) >= $n || _rem( ( 1 << $n ) | 1, $g ) != 0;
    return _encode( $n, $g, $message );
}
1;
__END__

=head1 NAME

Math::RiceMath::FiniteFieldsCodes::Bch - Binary BCH and quadratic residue codes

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes::Bch qw(bch_generator bch_dimension bch_encode bch_syndromes qr_generators cyclic_encode);

See L<Math::RiceMath::FiniteFieldsCodes> for the call forms, limits and examples.

=head1 DESCRIPTION

Binary BCH and quadratic residue codes.
This module is part of L<Math::RiceMath::FiniteFieldsCodes>.
It is pure Perl and needs no module outside the Perl core.

=head1 FUNCTIONS

C<bch_generator(m,prim,t)> returns bits; C<bch_dimension(m,prim,t)> returns k;
C<bch_encode(m,prim,t,message)> puts parity low. C<bch_syndromes(m,prim,t,word,out)>
writes 2t syndromes, clears tails, returns undef. m=2..6; prim primitive of degree m;
t>0, generator degree<n. C<qr_generators(n)> returns two ascending generators:
n prime, 7..63, n mod 8=1 or 7. C<cyclic_encode(n,g,message)>: n=2..63, g nonconstant,
g divides x^n+1. Messages fit k bits; words n bits. Errors: C<InvalidInput>, C<BufferTooSmall>, C<NoValue>.


=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

Copyright (c) Kevin J. Rice.

=cut
