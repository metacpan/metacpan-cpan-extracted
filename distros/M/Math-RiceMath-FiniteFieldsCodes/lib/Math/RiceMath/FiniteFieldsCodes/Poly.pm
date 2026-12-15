package Math::RiceMath::FiniteFieldsCodes::Poly;
use strict;
use warnings;
use Exporter qw(import);
use Math::BigInt;
use List::Util qw(first max);
use Math::RiceMath::FiniteFieldsCodes::Error;
my $ERROR   = 'Math::RiceMath::FiniteFieldsCodes::Error::';
my $INVALID = $ERROR . 'InvalidInput';
our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(degree add sub scale mul div_rem rem monic gcd eval derivative mul_mod pow_mod);
sub _invalid { my ( $n, $r ) = @_; return $INVALID->throw( name => $n, reason => $r ) }

sub degree {
    my ($v) = @_;
    return first { $v->[$_] } reverse 0 .. $#{$v};
}
sub _trim { my ($v) = @_; pop @{$v} while @{$v} && $v->[-1] == 0; return $v }

sub _check {
    my ( $p, $v, $name, $nz ) = @_;
    _invalid( $name, "each coefficient must be below p" ) if grep { $_ >= $p } @{$v};
    my $d = degree($v);
    _invalid( $name, "degree above MAX_DEGREE" ) if defined $d && $d > 64;
    _invalid( $name, "is the zero polynomial" )  if $nz        && !defined $d;
    return _trim( [ @{$v} ] );
}

sub _write {
    my ( $v, $out, $name ) = @_;
    my $needed = @{$v};
    ( $ERROR . 'BufferTooSmall' )->throw( name => $name, needed => $needed ) if @{$out} < $needed;
    @{$out} = ( @{$v}, (0) x ( @{$out} - @{$v} ) );
    return scalar @{$v};
}
sub _inverse { my ( $p, $v ) = @_; return 0 + Math::BigInt->new($v)->bmodinv($p)->bstr }

sub _sum {
    my ( $p, $v, $w, $sign ) = @_;
    my @r = map { ( ( $v->[$_] // 0 ) + $sign * ( $w->[$_] // 0 ) + $p ) % $p }
        0 .. max( $#{$v}, $#{$w} );
    return _trim( \@r );
}

sub _mul {
    my ( $p, $v, $w ) = @_;
    return [] if !@{$v} || !@{$w};
    my @r = (0) x ( @{$v} + @{$w} - 1 );
    for my $i ( 0 .. $#{$v} ) {
        for my $j ( 0 .. $#{$w} ) {
            $r[ $i + $j ] = ( $r[ $i + $j ] + ( $v->[$i] * $w->[$j] ) % $p ) % $p;
        }
    }
    return _trim( \@r );
}

sub _div {
    my ( $p, $v, $w ) = @_;
    my @q;
    my @r   = @{$v};
    my $inv = _inverse( $p, $w->[-1] );
    while ( @r >= @{$w} ) {
        my $shift = @r - @{$w};
        my $t     = $q[$shift] = ( $r[-1] * $inv ) % $p;
        @r = @{ _sum( $p, \@r, [ (0) x $shift, @{ _mul( $p, $w, [$t] ) } ], -1 ) };
    }
    return ( [ map { $_ // 0 } @q ], \@r );
}
sub _mod { my @v = @_; my ( undef, $r ) = _div(@v); return $r }

sub _gcd {
    my ( $p, $v, $w ) = @_;
    while ( @{$w} ) { ( $v, $w ) = ( $w, _mod( $p, $v, $w ) ) }
    return @{$v} ? _mul( $p, $v, [ _inverse( $p, $v->[-1] ) ] ) : [];
}

sub _power {
    my ( $p, $v, $e, $m ) = @_;
    my ( $base, $r ) = ( _mod( $p, $v, $m ), _mod( $p, [1], $m ) );
    for my $bit ( split m{}xms, sprintf '%b', $e ) {
        $r = _mod( $p, _mul( $p, $r, $r ),    $m );
        $r = _mod( $p, _mul( $p, $r, $base ), $m ) if $bit eq "1";
    }
    return $r;
}

sub _run {
    my ( $op, $field, $v, @rest ) = @_;
    my ( $out, $p ) = ( pop @rest, $field->modulus );
    $v = _check( $p, $v, "a", $op eq "monic" );
    for my $i ( 0 .. $#rest ) {
        my $name = $i == 1 ? "m" : "b";
        $rest[$i] = _check( $p, $rest[$i], $name, $name eq "m" || $op eq "rem" ) if ref $rest[$i];
    }
    my ( $w, $m ) = @rest;
    my %ops = (
        add        => sub { _sum( $p, $v, $w,  1 ) },
        sub        => sub { _sum( $p, $v, $w, -1 ) },
        mul        => sub { _mul( $p, $v, $w ) },
        gcd        => sub { _gcd( $p, $v, $w ) },
        rem        => sub { _mod( $p, $v, $w ) },
        scale      => sub { _mul( $p, $v, [$w] ) },
        monic      => sub { _mul( $p, $v, [ _inverse( $p, $v->[-1] ) ] ) },
        derivative => sub {
            _trim( [ map { ( $_ * $v->[$_] ) % $p } 1 .. $#{$v} ] );
        },
        mul_mod => sub { _mod( $p, _mul( $p, $v, $w ), $m ) },
        pow_mod => sub { _power( $p, $v, $w, $m ) }
    );
    return _write( $ops{$op}->(), $out, "out" );
}
sub add { my @args = @_; return _run( "add", @args ) }
## no critic (Subroutines::ProhibitBuiltinHomonyms) -- public Rust API name
sub sub        { my @args = @_; return _run( "sub",        @args ) }
sub mul        { my @args = @_; return _run( "mul",        @args ) }
sub gcd        { my @args = @_; return _run( "gcd",        @args ) }
sub rem        { my @args = @_; return _run( "rem",        @args ) }
sub scale      { my @args = @_; return _run( "scale",      @args ) }
sub monic      { my @args = @_; return _run( "monic",      @args ) }
sub derivative { my @args = @_; return _run( "derivative", @args ) }
sub mul_mod    { my @args = @_; return _run( "mul_mod",    @args ) }
sub pow_mod    { my @args = @_; return _run( "pow_mod",    @args ) }

sub div_rem {
    my ( $f, $v, $w, $q, $r ) = @_;
    my $p = $f->modulus;
    $v = _check( $p, $v, "a", 0 );
    $w = _check( $p, $w, "b", 1 );
    my ( $qb, $rb ) = _div( $p, $v, $w );
    return ( _write( $qb, $q, "q" ), _write( $rb, $r, "r" ) );
}
## no critic (Subroutines::ProhibitBuiltinHomonyms, ErrorHandling::RequireCheckingReturnValueOfEval) -- public Rust API name, not an eval block
sub eval {
    my ( $f, $v, $x ) = @_;
    my $p = $f->modulus;
    $v = _check( $p, $v, "a", 0 );
    my $r = 0;
    for my $c ( reverse @{$v} ) { $r = ( ( $r * ( $x % $p ) ) % $p + $c ) % $p }
    return $r;
}
1;
__END__

=head1 NAME

Math::RiceMath::FiniteFieldsCodes::Poly - Exact dense polynomials over GF(p)

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes::Poly qw(degree add sub scale mul div_rem rem monic gcd eval derivative mul_mod pow_mod);

See L<Math::RiceMath::FiniteFieldsCodes> for the call forms, limits and examples.

=head1 DESCRIPTION

Exact dense polynomials over GF(p).
This module is part of L<Math::RiceMath::FiniteFieldsCodes>.
It is pure Perl and needs no module outside the Perl core.

=head1 FUNCTIONS

C<Fp> fields; arrays in increasing coefficient order, degree <= 64, coefficients < p.
C<degree(a)>: undef for zero; C<eval(field,a,x)>: value. Errors: C<InvalidInput>, C<BufferTooSmall>.
C<add>, C<sub>, C<mul>, C<rem>, C<gcd> take (field,a,b,out); C<scale(field,a,c,out)>,
C<monic(field,a,out)>, C<derivative(field,a,out)>, C<mul_mod(field,a,b,m,out)> and
C<pow_mod(field,a,e,m,out)> return lengths and clear fixed-size output tails.
C<div_rem(field,a,b,q,r)> returns both lengths. Divisors, moduli, C<monic> inputs are nonzero; e spans u64.


=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

Copyright (c) Kevin J. Rice.

=cut
