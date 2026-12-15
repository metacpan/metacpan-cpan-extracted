package Math::RiceMath::FiniteFieldsCodes::Ext;
use strict;
use warnings;
our $VERSION = 'v0.1.1';

package Math::RiceMath::FiniteFieldsCodes::ExtField;    ## no critic (Modules::ProhibitMultiplePackages) -- public quotient-algebra class belongs to Ext
use Math::BigInt;
use List::Util                               qw(first sum);
use Math::RiceMath::FiniteFieldsCodes::Poly  ();
use Math::RiceMath::FiniteFieldsCodes::Field ();
my $ERROR   = 'Math::RiceMath::FiniteFieldsCodes::Error::';
my $INVALID = $ERROR . 'InvalidInput';
sub _invalid { my ( $n, $r ) = @_; return $INVALID->throw( name => $n, reason => $r ) }
my ( $trim, $sum, $mul, $mod, $power, $write, $inverse )
    = map { Math::RiceMath::FiniteFieldsCodes::Poly->can($_) }
    qw(_trim _sum _mul _mod _power _write _inverse);

sub new {
    my ( $class, $field, $modulus ) = @_;
    _invalid( 'modulus', 'each coefficient must be below p' )
        if grep { $_ >= $field->modulus } @{$modulus};
    my $v = $trim->( [ @{$modulus} ] );
    _invalid( 'modulus', 'must be monic of degree 1..=32' )
        if @{$v} < 2 || @{$v} > 33 || $v->[-1] != 1;
    return bless { field => $field, m => $#{$v}, modulus => $v }, $class;
}
sub degree { my ($s) = @_; return $s->{m} }

sub _check {
    my ( $s, $element, $name ) = @_;
    _invalid( $name, 'must have m coefficients below p' )
        if @{$element} != $s->{m} || grep { $_ >= $s->{field}->modulus } @{$element};
    return $trim->( [ @{$element} ] );
}

sub _room {
    my ( $s, $out, $extra ) = @_;
    my $needed = $s->{m} + $extra;
    ( $ERROR . 'BufferTooSmall' )->throw( name => 'out', needed => $needed ) if @{$out} < $needed;
    return;
}

sub _inv {
    my ( $s, $element ) = @_;
    my $p = $s->{field}->modulus;
    my ( $r, $next, $v, $w ) = ( $s->{modulus}, $element, [], [1] );
    while ( @{$next} ) {
        ## no critic (Subroutines::ProtectPrivateSubs) -- Euclidean division from preceding port
        my ( $q, $rest ) = Math::RiceMath::FiniteFieldsCodes::Poly::_div( $p, $r, $next );
        ( $r, $next, $v, $w ) = ( $next, $rest, $w, $sum->( $p, $v, $mul->( $p, $q, $w ), -1 ) );
    }
    ( $ERROR . 'NoInverse' )->throw if @{$r} != 1;
    return $mul->( $p, $v, [ $inverse->( $p, $r->[0] ) ] );
}

sub _run {
    my ( $s, $op, $element, @rest ) = @_;
    my $out = pop @rest;
    $element = $s->_check( $element, 'a' );
    $rest[0] = $s->_check( $rest[0], 'b' ) if $op =~ m{\A (?:add|sub|mul) \z}xms;
    $s->_room( $out, 0 );
    if ( $op eq 'inv' ) { $write->( $s->_inv($element), $out, 'out' ); return }
    push @rest, $s->{field}->modulus if $op eq 'frobenius';
    push @rest, $s->{modulus}        if $op =~ m{\A (?:mul|pow|frobenius) \z}xms;
    my $method = { mul => 'mul_mod', pow => 'pow_mod', frobenius => 'pow_mod' }->{$op} // $op;
    Math::RiceMath::FiniteFieldsCodes::Poly->can($method)->( $s->{field}, $element, @rest, $out );
    return;
}
sub add { my ( $s, @v ) = @_; return $s->_run( 'add', @v ) }
## no critic (Subroutines::ProhibitBuiltinHomonyms) -- public Rust API name
sub sub       { my ( $s, @v ) = @_; return $s->_run( 'sub',       @v ) }
sub mul       { my ( $s, @v ) = @_; return $s->_run( 'mul',       @v ) }
sub inv       { my ( $s, @v ) = @_; return $s->_run( 'inv',       @v ) }
sub pow       { my ( $s, @v ) = @_; return $s->_run( 'pow',       @v ) }
sub frobenius { my ( $s, @v ) = @_; return $s->_run( 'frobenius', @v ) }

sub _matrix {
    my ( $s, $element, $powers, $out ) = @_;
    $element = $s->_check( $element, 'a' );
    $s->_room( $out, 1 ) if $out;
    my ( $p, $v ) = ( $s->{field}->modulus, $powers ? [1] : $element );
    my @rows = map { [] } 1 .. $s->{m};
    for my $j ( 0 .. $s->{m} - 1 + $powers ) {
        $rows[$_][$j] = $v->[$_] // 0 for 0 .. $s->{m} - 1;
        $v = $mod->( $p, $mul->( $p, $v, $powers ? $element : [ 0, 1 ] ), $s->{modulus} );
    }
    return \@rows;
}

sub trace {
    my ( $s, $a ) = @_;
    my $r = $s->_matrix( $a, 0 );
    return sum( map { $r->[$_][$_] } 0 .. $#{$r} ) % $s->{field}->modulus;
}

sub _reduce {
    my ( $s, $r, $out ) = @_;
    my ( $det, $p ) = ( 1, $s->{field}->modulus );
    for my $k ( 0 .. ( $out ? $s->{m} : $#{$r} ) ) {
        my $pivot = first { $r->[$_][$k] } $k .. $#{$r};
        if ( !defined $pivot ) {
            return 0 if !$out;
            my @v = map { ( $p - $r->[$_][$k] ) % $p } 0 .. $k - 1;
            return $write->( [ @v, 1 ], $out, 'out' );
        }
        $det = ( $p - $det ) % $p if $pivot != $k;
        @{$r}[ $k, $pivot ] = @{$r}[ $pivot, $k ];
        my $lead = $r->[$k][$k];
        $det = $mul->( $p, [$det], [$lead] )->[0] // 0;
        $write->( $mul->( $p, $r->[$k], [ $inverse->( $p, $lead ) ] ), $r->[$k], 'out' );
        for my $i ( 0 .. $#{$r} ) {
            next if $i == $k;
            my $scaled = $mul->( $p, $r->[$k], [ $r->[$i][$k] ] );
            $write->( $sum->( $p, $r->[$i], $scaled, -1 ), $r->[$i], 'out' );
        }
    }
    return $det;
}
sub norm { my ( $s, $a ) = @_; return $s->_reduce( $s->_matrix( $a, 0 ) ) }

sub min_poly { my ( $s, $a, $o ) = @_; return $s->_reduce( $s->_matrix( $a, 1, $o ), $o ) }

sub order {
    my ( $s, $element ) = @_;
    $element = $s->_check( $element, 'a' );
    my $p = $s->{field}->modulus;
    my $e = Math::BigInt->new($p)->bpow( $s->{m} )->bdec;
    ( $ERROR . 'Overflow' )->throw( reason => 'p^m - 1 exceeds u64' )
        if $e >= Math::BigInt->new(2)->bpow(64);
    my $one = sub {
        my ($v) = @_;
        return join( ',', @{ $power->( $p, $element, $v->bstr, $s->{modulus} ) } ) eq '1';
    };
    ( $ERROR . 'NoValue' )->throw( reason => 'a^(p^m - 1) must equal one' ) if !$one->($e);
    my $remaining = $e->copy;
    for ( my $q = 2; $remaining > 1; $q += $q == 2 ? 1 : 2 ) {
        $q = 0 + $remaining->bstr if $q * $q > $remaining;
        next                      if !$remaining->copy->bmod($q)->is_zero;
        $remaining->bdiv($q) while $remaining->copy->bmod($q)->is_zero;
        $e->bdiv($q)         while $e->copy->bmod($q)->is_zero && $one->( $e->copy->bdiv($q) );
    }
    return $e;
}
1;

=head1 NAME

Math::RiceMath::FiniteFieldsCodes::Ext - Quotient algebras over prime fields

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes::Ext ();

See L<Math::RiceMath::FiniteFieldsCodes> for the call forms, limits and examples.

=head1 DESCRIPTION

Quotient algebras over prime fields.
This module is part of L<Math::RiceMath::FiniteFieldsCodes>.
It is pure Perl and needs no module outside the Perl core.

=head1 CLASS

C<Math::RiceMath::FiniteFieldsCodes::ExtField->new(field,modulus)> stores field, m, modulus:
monic degree 1..32, coefficients lowest first and below p; reducible allowed. C<degree> returns m.
C<add(a,b,out)>, C<sub(a,b,out)>, C<mul(a,b,out)>, C<inv(a,out)>, C<pow(a,e,out)> (e: u64),
C<frobenius(a,out)> take/write m coefficients, clearing tails. C<trace(a)>, C<norm(a)> use matrices.
C<min_poly(a,out)> writes the least monic annihilator into m+1 entries, returns its length.
C<order(a)> divides p^m-1 (u64). Errors: C<InvalidInput>, C<BufferTooSmall>, C<NoInverse>
(zero divisors), C<Overflow>, C<NoValue> (undefined order).

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

Copyright (c) Kevin J. Rice.

=cut
