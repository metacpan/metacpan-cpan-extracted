package Math::RiceMath::FiniteFieldsCodes::Factor;
use strict;
use warnings;
use Exporter qw(import);
use Math::BigInt;
use Math::RiceMath::FiniteFieldsCodes::Error;
use Math::RiceMath::FiniteFieldsCodes::Poly;
use Math::RiceMath::FiniteFieldsCodes::Sqfree
    qw(squarefree_factorization distinct_degree_factorization);
our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(equal_degree_factorization factor);
my $ERROR = 'Math::RiceMath::FiniteFieldsCodes::Error::';
my ( $check, $trim, $mul, $div, $mod, $gcd, $pow, $sum, $inverse )
    = map { Math::RiceMath::FiniteFieldsCodes::Poly->can($_) }
    qw(_check _trim _mul _div _mod _gcd _power _sum _inverse);
my $write = Math::RiceMath::FiniteFieldsCodes::Sqfree->can('_write_parts');
my ( $GAMMA, $M1, $M2, $MASK )
    = map { Math::BigInt->from_hex($_) }
    qw(0x9E3779B97F4A7C15 0xBF58476D1CE4E5B9 0x94D049BB133111EB 0xFFFFFFFFFFFFFFFF);

sub _next {
    my ($state) = @_;
    ${$state} = ( ${$state} + $GAMMA )->band($MASK);
    my $z = ${$state}->copy;
    $z = $z->copy->bxor( $z->copy->brsft(30) )->bmul($M1)->band($MASK);
    $z = $z->copy->bxor( $z->copy->brsft(27) )->bmul($M2)->band($MASK);
    return $z->copy->bxor( $z->copy->brsft(31) );
}

sub _trial {
    my ( $p, $u, $d, $state ) = @_;
    my $trial = $trim->( [ map { _next($state)->bmod($p)->numify } 1 .. $#{$u} ] );
    my $acc   = $p == 2 ? [] : [1];
    for my $i ( 0 .. $d - 1 ) {
        $acc
            = $p == 2
            ? $sum->( $p, $acc, $trial, 1 )
            : $mod->( $p, $mul->( $p, $acc, $trial ), $u );
        $trial = $pow->( $p, $trial, $p, $u ) if $i + 1 < $d;
    }
    $acc = $sum->( $p, $pow->( $p, $acc, ( $p - 1 ) / 2, $u ), [1], -1 ) if $p != 2;
    return $gcd->( $p, $acc, $u );
}

sub _split {
    my ( $p, $h, $group, $state, $parts ) = @_;
    my ( $d, $multiplicity ) = @{$group};
    my @stack = ($h);
    while (@stack) {
        my $u = pop @stack;
        if ( $#{$u} == $d ) { push @{$parts}, [ $multiplicity, $u ]; next }
        my $g = _trial( $p, $u, $d, $state );
        if ( @{$g} > 1 && @{$g} < @{$u} ) { my ($q) = $div->( $p, $u, $g ); push @stack, $g, $q }
        else                              { push @stack, $u }
    }
    return;
}

sub _compare {
    my ( $x, $y ) = @_;
    my ($i) = grep { $x->[$_] != $y->[$_] } reverse 0 .. $#{$x};
    return defined $i ? $x->[$i] <=> $y->[$i] : 0;
}

sub _finish {
    my ( $parts, $out ) = @_;
    return $write->(
        [ sort { @{ $a->[1] } <=> @{ $b->[1] } or _compare( $a->[1], $b->[1] ) } @{$parts} ], $out
    );
}

sub _invalid {
    my ( $name, $reason ) = @_;
    return ( $ERROR . 'InvalidInput' )->throw( name => $name, reason => $reason );
}

sub equal_degree_factorization {
    my ( $field, $f, $d, $out ) = @_;
    my $p      = $field->modulus;
    my $t      = $check->( $p, $f, 'f', 1 );
    my $degree = $#{$t};
    _invalid( 'f', 'must be nonconstant' )         if $degree == 0;
    _invalid( 'd', 'must divide the degree of f' ) if $d == 0 || $d > $degree || $degree % $d;
    my @groups = (undef) x 11;
    my $count  = distinct_degree_factorization( $field, $t, \@groups );
    _invalid( 'f', 'all irreducible factors must have degree d' )
        if $count != 1 || $groups[0]{multiplicity} != $d;
    ( $ERROR . 'BufferTooSmall' )->throw( name => 'out', needed => $degree / $d )
        if @{$out} < $degree / $d;
    my @parts;
    my $state = Math::BigInt->bzero;
    _split( $p, $mul->( $p, $t, [ $inverse->( $p, $t->[-1] ) ] ), [ $d, 1 ], \$state, \@parts );
    return _finish( \@parts, $out );
}

sub factor {
    my ( $field, $f, $out ) = @_;
    my $p     = $field->modulus;
    my $t     = $check->( $p, $f, 'f', 1 );
    my @free  = (undef) x 11;
    my $count = squarefree_factorization( $field, $t, \@free );
    my @parts;
    my $state = Math::BigInt->bzero;
    for my $g ( @free[ 0 .. $count - 1 ] ) {
        my @groups = (undef) x 11;
        my $n      = distinct_degree_factorization( $field, $g->{poly}, \@groups );
        _split( $p, $_->{poly}, [ $_->{multiplicity}, $g->{multiplicity} ], \$state, \@parts )
            for @groups[ 0 .. $n - 1 ];
    }
    return _finish( \@parts, $out );
}
1;

__END__

=head1 NAME

Math::RiceMath::FiniteFieldsCodes::Factor - Complete factorization over GF(p)

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes::Factor qw(equal_degree_factorization factor);

See L<Math::RiceMath::FiniteFieldsCodes> for the call forms, limits and examples.

=head1 DESCRIPTION

Port of C<src/factor.rs>: C<factor(field, f, out)> and
C<equal_degree_factorization(field, f, d, out)> fill C<out> with C<{ poly, multiplicity }>
hash refs and return the count. Errors: C<InvalidInput>, C<BufferTooSmall>.


=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

Copyright (c) Kevin J. Rice.

=cut
