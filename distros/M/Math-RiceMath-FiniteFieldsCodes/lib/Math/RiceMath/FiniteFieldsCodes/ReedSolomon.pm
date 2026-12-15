package Math::RiceMath::FiniteFieldsCodes::ReedSolomon;
use strict;
use warnings;
use Exporter qw(import);
use Math::BigInt;
use Math::RiceMath::FiniteFieldsCodes::Poly ();
my ( $write, $mul, $div )
    = map { Math::RiceMath::FiniteFieldsCodes::Poly->can($_) } qw(_write _mul _div);
my $ERROR   = 'Math::RiceMath::FiniteFieldsCodes::Error::';
my $INVALID = $ERROR . 'InvalidInput';
our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(rs_generator rs_encode rs_syndromes);

sub invalid { my ($n) = @_; return $INVALID->throw( name => $n, reason => 'out of range' ) }

sub product { my ( $p, $a, $b ) = @_; return 0 + Math::BigInt->new($a)->bmul($b)->bmod($p)->bstr }
sub power   { my ( $p, $a, $e ) = @_; return 0 + Math::BigInt->new($a)->bmodpow( $e, $p )->bstr }

sub check_code {
    my ( $f, $n, $k, $a ) = @_;
    invalid('n') if $n < 2 || $n > 64;
    invalid('k') if $k < 1 || $k >= $n;
    my ( $p, $v ) = ( $f->modulus, 1 );
    for my $i ( 1 .. $n ) {
        $v = product( $p, $v, $a % $p );
        if ( $v == 1 ) { invalid('alpha') if $i != $n; return $p }
    }
    return invalid('alpha');
}

sub symbols {
    my ( $p, $v, $len, $name ) = @_;
    invalid($name) if @{$v} != $len || grep { $_ < 0 || $_ >= $p } @{$v};
    return;
}

sub room {
    my ( $v, $n ) = @_;
    ( $ERROR . 'BufferTooSmall' )->throw( name => 'out', needed => $n ) if @{$v} < $n;
    return;
}

sub write_out { my ( $v, $out ) = @_; return $write->( $v, $out, 'out' ) }

sub multiply {
    my ( $p, $a, $b ) = @_;
    return [ map { 0 + ( q{} . $_ ) }
            @{ $mul->( $p, [ map { Math::BigInt->new($_) } @{$a} ], $b ) } ];
}

sub evaluate {
    my ( $p, $a, $x ) = @_;
    my $v = 0;
    for ( reverse @{$a} ) { $v = ( product( $p, $v, $x ) + $_ ) % $p }
    return $v;
}

sub _run {    ## no critic (Subroutines::ProhibitManyArgs) -- shared public Rust signatures
    my ( $op, $f, $n, $k, $a, @rest ) = @_;
    my ( $out, $p, $v ) = ( pop @rest, check_code( $f, $n, $k, $a ), $rest[0] );
    symbols( $p, $v, $op eq 'encode' ? $k : $n, $op eq 'encode' ? 'message' : 'word' )
        if $op ne 'generator';
    room( $out, $op eq 'generator' ? $n - $k + 1 : $op eq 'encode' ? $n : $n - $k );
    if ( $op eq 'syndromes' ) {
        write_out( [ map { evaluate( $p, $v, power( $p, $a, $_ ) ) } 1 .. $n - $k ], $out );
        return;
    }
    my $g = [1];
    for ( 1 .. $n - $k ) { $g = multiply( $p, $g, [ ( $p - power( $p, $a, $_ ) ) % $p, 1 ] ) }
    return write_out( $g, $out ) if $op eq 'generator';
    my ( undef, $r )
        = $div->( $p, [ map { Math::BigInt->new($_) } ( (0) x ( $n - $k ), @{$v} ) ], $g );
    write_out(
        [ ( map { 0 + ( ( $p - ( $r->[$_] // 0 ) ) % $p ) . q{} } 0 .. $n - $k - 1 ), @{$v} ],
        $out );
    return;
}
sub rs_generator { my @v = @_; return _run( 'generator', @v ) }
sub rs_encode    { my @v = @_; return _run( 'encode',    @v ) }
sub rs_syndromes { my @v = @_; return _run( 'syndromes', @v ) }
1;

=head1 NAME

Math::RiceMath::FiniteFieldsCodes::ReedSolomon - Prime-field Reed-Solomon codes

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes::ReedSolomon qw(rs_generator rs_encode rs_syndromes);

See L<Math::RiceMath::FiniteFieldsCodes> for the call forms, limits and examples.

=head1 DESCRIPTION

Prime-field Reed-Solomon codes.
This module is part of L<Math::RiceMath::FiniteFieldsCodes>.
It is pure Perl and needs no module outside the Perl core.

C<rs_generator(field,n,k,alpha,out)> returns n-k+1 generator coefficients;
C<rs_encode(field,n,k,alpha,message,out)> writes n symbols, parity first;
C<rs_syndromes(field,n,k,alpha,word,out)> writes n-k syndromes. Array buffers have zero tails.
Fp field, n=2..64, k=1..n-1, alpha of order n, symbols<p. Exact; throws C<InvalidInput>, C<BufferTooSmall>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

Copyright (c) Kevin J. Rice.

=cut
