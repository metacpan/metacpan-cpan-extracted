package Math::RiceMath::Expmath::Quadratic;
use 5.020;
use strict;
use warnings;
use Exporter qw(import);
use Math::BigInt;
use Math::RiceMath::Expmath::Error;
our @EXPORT_OK
    = qw(sqrt_cf pell quadratic_cf pell_negative pell_nth pell_general pell_general_next);

my $U64_MAX = Math::BigInt->new('18446744073709551615');
my $I64_MAX = Math::BigInt->new('9223372036854775807');
my $I64_MIN = Math::BigInt->new('-9223372036854775808');

sub _invalid {
    my ( $name, $reason ) = @_;
    return Math::RiceMath::Expmath::Error::InvalidInput->throw( name => $name, reason => $reason );
}

sub _no_value {
    my ($reason) = @_;
    return Math::RiceMath::Expmath::Error::NoValue->throw( reason => $reason );
}

sub _big { my ($v) = @_; return Math::BigInt->new("$v"); }

sub _is_square {
    my ($n) = @_;
    my $r = $n->copy->bsqrt;
    return $r->copy->bmul($r)->bcmp($n) == 0;
}

# Complete-quotient step: returns (a, p', q') with floor division by |q|.
sub _step {
    my ( $p, $q, $d, $s ) = @_;
    my $num = $p->copy->badd($s);
    $num->binc if $q->is_neg;
    my $a  = $q->is_neg ? $num->bneg->bdiv( $q->copy->bneg ) : $num->bdiv($q);
    my $np = $a->copy->bmul($q)->bsub($p);
    my $nq = $d->copy->bsub( $np->copy->bmul($np) )->bdiv($q);
    return ( $a, $np, $nq );
}

sub _pair {
    my ( $x, $y ) = @_;
    _no_value("x is outside u64") if $x->bcmp($U64_MAX) > 0;
    _no_value("y is outside u64") if $y->bcmp($U64_MAX) > 0;
    return ( $x->bstr, $y->bstr );
}

sub sqrt_cf {
    my ( $n, $terms ) = @_;
    $n = _big($n);
    my $root = $n->copy->bsqrt;
    return ( $root->bstr, 0 ) if _is_square($n);
    my ( $m, $d, $term ) = ( Math::BigInt->bzero, Math::BigInt->bone, $root->copy );
    my $period = 0;
    my $twice  = $root->copy->bmul(2);
    while (1) {
        $m                = $d->copy->bmul($term)->bsub($m);
        $d                = $n->copy->bsub( $m->copy->bmul($m) )->bdiv($d);
        $term             = $root->copy->badd($m)->bdiv($d);
        $terms->[$period] = $term->bstr if $period < @{$terms};
        $period++;
        return ( $root->bstr, $period ) if $term->bcmp($twice) == 0;
    }
    return;
}

# Shared checked convergent for one or two square-root periods.
sub _convergent {
    my ( $n, $count ) = @_;
    my $root = $n->copy->bsqrt;
    my ( $p, $q ) = ( Math::BigInt->bzero, Math::BigInt->bone );
    my ( $p2, $q2, $p1, $q1 )
        = ( Math::BigInt->bzero, Math::BigInt->bone, Math::BigInt->bone, Math::BigInt->bzero );
    for ( 1 .. $count ) {
        my ( $a, $np, $nq ) = _step( $p, $q, $n, $root );
        _no_value("negative term") if $a->is_neg;
        my $x = $a->copy->bmul($p1)->badd($p2);
        my $y = $a->copy->bmul($q1)->badd($q2);
        _pair( $x, $y );
        ( $p2, $q2, $p1, $q1 ) = ( $p1, $q1, $x, $y );
        ( $p, $q ) = ( $np, $nq );
    }
    return _pair( $p1, $q1 );
}

sub pell {
    my ($n) = @_;
    $n = _big($n);
    _invalid( "n", "must not be a perfect square" ) if _is_square($n);
    my ( undef, $period ) = sqrt_cf( $n, [] );
    return _convergent( $n, $period % 2 == 0 ? $period : 2 * $period );
}

sub pell_negative {
    my ($n) = @_;
    $n = _big($n);
    _invalid( "n", "must not be a perfect square" ) if _is_square($n);
    my ( undef, $period ) = sqrt_cf( $n, [] );
    _no_value("an even period has no negative Pell solution") if $period % 2 == 0;
    return _convergent( $n, $period );
}

sub _step_state {
    my ( $state, $d, $s ) = @_;
    my ( undef,  $p, $q ) = _step( @{$state}, $d, $s );
    return [ $p, $q ];
}

sub _same {
    my ( $x, $y ) = @_;
    return $x->[0]->bcmp( $y->[0] ) == 0 && $x->[1]->bcmp( $y->[1] ) == 0;
}

# Floyd cycle detection; returns (preperiod, period).
sub _lengths {
    my ( $start, $d, $s ) = @_;
    my $next = sub { return _step_state( $_[0], $d, $s ); };
    my ( $slow, $fast ) = ( $next->($start), $next->( $next->($start) ) );
    while ( !_same( $slow, $fast ) ) {
        ( $slow, $fast ) = ( $next->($slow), $next->( $next->($fast) ) );
    }
    my $pre = 0;
    $slow = $start;
    while ( !_same( $slow, $fast ) ) {
        ( $slow, $fast ) = ( $next->($slow), $next->($fast) );
        $pre++;
    }
    my $period = 1;
    $fast = $next->($slow);
    while ( !_same( $slow, $fast ) ) { $fast = $next->($fast); $period++; }
    return ( $pre, $period );
}

sub quadratic_cf {
    my ( $p, $q, $d, $terms ) = @_;
    ( $p, $q, $d ) = map { _big($_) } ( $p, $q, $d );
    _invalid( "d", "must be nonsquare and at most 2^40" )
        if _is_square($d) || $d->bcmp( 2**40 ) > 0;
    _invalid( "q", "must be nonzero with magnitude at most 2^20" )
        if $q->is_zero || $q->copy->babs->bcmp( 2**20 ) > 0;
    _invalid( "p", "must have magnitude at most 2^20" ) if $p->copy->babs->bcmp( 2**20 ) > 0;
    my $s = $d->copy->bsqrt;
    _invalid( "q", "must divide d - p*p" )
        if !$d->copy->bsub( $p->copy->bmul($p) )->bmod($q)->is_zero;
    my $start = [ $p, $q ];
    my ( $pre, $period ) = _lengths( $start, $d, $s );
    my $state = $start;

    for my $i ( 0 .. $pre + $period - 1 ) {
        last if $i >= @{$terms};
        my ( $a, $np, $nq ) = _step( @{$state}, $d, $s );
        _no_value("a term is outside i64") if $a->bcmp($I64_MAX) > 0 || $a->bcmp($I64_MIN) < 0;
        $terms->[$i] = $a->bstr;
        $state = [ $np, $nq ];
    }
    return ( $pre, $period );
}

sub _check_n {
    my ($n) = @_;
    _invalid( "n", "must be nonsquare and at least two" ) if $n->bcmp(2) < 0 || _is_square($n);
    return;
}

sub pell_nth {
    my ( $n, $k ) = @_;
    ( $n, $k ) = ( _big($n), _big($k) );
    _invalid( "n", "must not be a perfect square" ) if _is_square($n);
    _invalid( "k", "must be positive" )             if $k->is_zero;
    my ( $x1, $y1 ) = map { _big($_) } pell($n);
    my ( $x,  $y )  = ( Math::BigInt->bone, Math::BigInt->bzero );
    for ( 1 .. $k->numify ) {
        my $nx = $n->copy->bmul($y1)->bmul($y)->badd( $x1->copy->bmul($x) );
        my $ny = $x1->copy->bmul($y)->badd( $y1->copy->bmul($x) );
        _pair( $nx, $ny );
        ( $x, $y ) = ( $nx, $ny );
    }
    return ( $x->bstr, $y->bstr );
}

sub pell_general {
    my ( $n, $c, $out ) = @_;
    ( $n, $c ) = ( _big($n), _big($c) );
    _check_n($n);
    my $mag = $c->copy->babs;
    _invalid( "c", "requires 0 < c*c < n" ) if $c->is_zero || $mag->copy->bmul($mag)->bcmp($n) >= 0;
    my ( $fx, $fy ) = pell($n);
    my $root = $n->copy->bsqrt;
    my ( $p, $q ) = ( Math::BigInt->bzero, Math::BigInt->bone );
    my ( $p2, $q2, $p1, $q1 )
        = ( Math::BigInt->bzero, Math::BigInt->bone, Math::BigInt->bone, Math::BigInt->bzero );
    my $count = 0;

    while (1) {
        my ( $a, $np, $nq ) = _step( $p, $q, $n, $root );
        my $x    = $a->copy->bmul($p1)->badd($p2);
        my $y    = $a->copy->bmul($q1)->badd($q2);
        my @pair = _pair( $x, $y );
        my $pp   = $x->copy->bmul($x);
        my $nqq  = $y->copy->bmul($y)->bmul($n);
        my $diff = $pp->copy->bsub($nqq)->babs;
        if ( $diff->bcmp($mag) == 0 && ( $pp->bcmp($nqq) > 0 ) == ( $c->is_pos ? 1 : 0 ) ) {
            $out->[$count] = [@pair] if $count < @{$out};
            $count++;
        }
        return $count if $pair[0] eq $fx && $pair[1] eq $fy;
        ( $p2, $q2, $p1, $q1 ) = ( $p1, $q1, $x, $y );
        ( $p, $q ) = ( $np, $nq );
    }
    return;
}

sub pell_general_next {
    my ( $n, $x, $y ) = @_;
    ( $n, $x, $y ) = map { _big($_) } ( $n, $x, $y );
    _check_n($n);
    _invalid( "y", "must be positive" ) if $y->is_zero;
    my ( $x1, $y1 ) = map { _big($_) } pell($n);
    my $nx = $n->copy->bmul($y)->bmul($y1)->badd( $x->copy->bmul($x1) );
    my $ny = $x->copy->bmul($y1)->badd( $y->copy->bmul($x1) );
    return _pair( $nx, $ny );
}
1;
__END__
=head1 NAME

Math::RiceMath::Expmath::Quadratic - Quadratic irrationals and Pell equations

=head1 SYNOPSIS

    use Math::RiceMath::Expmath::Quadratic qw(pell);
    my ( $x, $y ) = pell(61);
    print "$x $y\n";

=head1 DESCRIPTION

C<sqrt_cf(n, terms)> returns C<(a0, period)> and fills the period into the array reference. C<pell(n)>, C<pell_negative(n)> and C<pell_nth(n, k)> return C<(x, y)> as decimal strings. C<quadratic_cf(p, q, d, terms)> returns C<(preperiod, period)> and fills the terms. C<pell_general(n, c, out)> returns the solution count and fills C<[x, y]> pairs. C<pell_general_next(n, x, y)> returns the next solution of the class. Integers are exact decimal strings; errors use L<Math::RiceMath::Expmath::Error>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option.

=cut
