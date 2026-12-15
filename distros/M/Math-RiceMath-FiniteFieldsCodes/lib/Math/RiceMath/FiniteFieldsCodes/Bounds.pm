package Math::RiceMath::FiniteFieldsCodes::Bounds;
use strict;
use warnings;
use Exporter qw(import);
use Math::BigInt;
use List::Util qw(min);
use Math::RiceMath::FiniteFieldsCodes::Error;
our $VERSION = 'v0.1.1';
our @EXPORT_OK
    = qw(sphere_volume singleton_bound hamming_bound gilbert_varshamov_bound plotkin_bound griesmer_length);
my $ERROR   = 'Math::RiceMath::FiniteFieldsCodes::Error::';
my $INVALID = $ERROR . 'InvalidInput';
sub _big { my ($n) = @_; return Math::BigInt->new($n) }
sub _invalid { my ( $n, $r ) = @_; return $INVALID->throw( name => $n, reason => $r ) }

sub _check {
    my ( $q, $n, $d ) = @_;
    _invalid( 'q', 'must be at least 2' ) if $q < 2;
    return                                if !defined $n;
    _invalid( 'n', 'must be at least 1' ) if !$n;
    _invalid( 'd', 'must be in 1..=n' )   if !$d || $d > $n;
    return;
}

sub _limit {
    my ( $v, $bits, $why ) = @_;
    ( $ERROR . 'Overflow' )->throw( reason => $why ) if $v >= _big(2)->bpow($bits);
    return $v;
}

sub _pow { my ( $q, $n ) = @_; return _limit( _big($q)->bpow( min( $n, 128 ) ), 128, 'bound' ) }

sub sphere_volume {
    my ( $q, $n, $r ) = @_;
    _check($q);
    _invalid( 'r', 'must be at most n' ) if $r > $n;
    my ( $choose, $term, $sum ) = map { Math::BigInt->bone } 1 .. 3;
    for my $i ( 1 .. $r ) {
        $choose->bmul( $n - $i + 1 )->bdiv($i);
        $term->bmul( $q - 1 );
        _limit( $sum->badd( $choose->copy->bmul($term) ), 128, 'sphere volume' );
    }
    return $sum;
}

sub _packing {
    my ( $q, $n, $d, $lower ) = @_;
    _check( $q, $n, $d );
    return _pow( $q, $n - $d + 1 ) if $lower < 0;
    my $v      = _pow( $q, $n );
    my $volume = sphere_volume( $q, $n, $lower ? $d - 1 : int( ( $d - 1 ) / 2 ) );
    $v->badd($volume)->bdec if $lower;
    return scalar $v->bdiv($volume);
}
sub singleton_bound         { my @v = @_; return _packing( @v, -1 ) }
sub hamming_bound           { my @v = @_; return _packing( @v,  0 ) }
sub gilbert_varshamov_bound { my @v = @_; return _packing( @v,  1 ) }

sub plotkin_bound {
    my ( $n, $d ) = @_;
    _check( 2, $n, $d );
    _limit( _big($d)->bmul(2), 32, 'bound' ) if $d % 2 == 0;
    my ( $top, $edge ) = ( $d + $d % 2, 2 * $d + $d % 2 );
    return _big(4)->bmul($top) if $n == $edge;
    ( $ERROR . 'NoValue' )->throw( reason => 'Plotkin bound condition does not hold' )
        if $n > $edge;
    return _big($top)->bdiv( $edge - $n )->bmul(2);
}

sub griesmer_length {
    my ( $q, $k, $d ) = @_;
    _check($q);
    _invalid( 'k', 'must be at least 1' ) if !$k;
    _invalid( 'd', 'must be at least 1' ) if !$d;
    my ( $v, $sum ) = ( _big($d), Math::BigInt->bzero );
    for my $i ( 1 .. $k ) {
        _limit( $sum->badd($v), 64, 'length' );
        return _limit( $sum->badd( $k - $i ), 64, 'length' ) if $v == 1;
        $v->badd( $q - 1 )->bdiv($q);
    }
    return $sum;
}
1;

=head1 NAME

Math::RiceMath::FiniteFieldsCodes::Bounds - Exact code bounds

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes::Bounds qw(sphere_volume singleton_bound hamming_bound gilbert_varshamov_bound plotkin_bound griesmer_length);

See L<Math::RiceMath::FiniteFieldsCodes> for the call forms, limits and examples.

=head1 DESCRIPTION

Exact code bounds.
This module is part of L<Math::RiceMath::FiniteFieldsCodes>.
It is pure Perl and needs no module outside the Perl core.

=head1 FUNCTIONS

C<sphere_volume(q,n,r)> sums the Hamming ball (q>=2, 0<=r<=n). C<singleton_bound(q,n,d)>,
C<hamming_bound(q,n,d)> and C<gilbert_varshamov_bound(q,n,d)> give Singleton and packing upper
bounds and the Gilbert-Varshamov lower bound. Require q>=2, n>=1, 1<=d<=n. C<plotkin_bound(n,d)> is
binary, requiring n<=2d for even d, n<=2d+1 for odd d; otherwise throws C<NoValue>. Results are core
C<Math::BigInt> objects fitting u128. C<griesmer_length(q,k,d)> sums ceil(d/q^i), q>=2, k,d>=1;
result fits u64. Invalid inputs throw C<InvalidInput>; checked arithmetic throws C<Overflow>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

Copyright (c) Kevin J. Rice.

=cut
