package Math::RiceMath::Expmath::Contfrac;
use 5.020;
use strict;
use warnings;
use POSIX    qw(isfinite frexp ldexp);
use Exporter qw(import);
our @EXPORT_OK = qw(cf_terms convergents cf_value);
use Math::BigInt only => 'Calc';
use Math::RiceMath::Expmath::Error;

sub _invalid {
    my ( $name, $reason ) = @_;
    return Math::RiceMath::Expmath::Error::InvalidInput->throw( name => $name, reason => $reason );
}

sub _no_value {
    my ($reason) = @_;
    return Math::RiceMath::Expmath::Error::NoValue->throw( reason => $reason );
}

sub _i64 {
    my ( $v, $reason ) = @_;
    _no_value($reason)
        if $v < -( Math::BigInt->bone()->blsft(63) )
        || $v > Math::BigInt->bone()->blsft(63)->bdec();
    return $v->bstr();
}

sub _check_terms {
    my ($terms) = @_;
    _invalid( 'terms', 'must hold at least one term' ) if !@{$terms};
    for my $i ( 1 .. $#{$terms} ) {
        _invalid( 'terms', 'each term after the first must be at least 1' ) if $terms->[$i] < 1;
    }
    return;
}

sub cf_terms {
    my ( $x, $terms ) = @_;
    _invalid( 'x',     'must be finite' )              if !isfinite($x);
    _invalid( 'terms', 'must hold at least one term' ) if !@{$terms};
    my $a = abs($x);
    _no_value('x is outside the range 2^-62 <= |x| < 2^62')
        if $a > 0 && ( $a < 2**-62 || $a >= 2**62 );
    my ( $m, $e ) = frexp($x);
    my $p = Math::BigInt->new( sprintf '%.0f', ldexp( $m, 53 ) );
    my $q = Math::BigInt->bone();
    $e -= 53;
    if   ( $e >= 0 ) { $p->blsft($e); }
    else             { $q->blsft( -$e ); }
    my $n = 0;

    for my $slot ( @{$terms} ) {
        my $t = $p->copy()->bdiv($q);
        $slot = _i64( $t, 'a term is outside i64' );
        $n++;
        my $r = $p->copy()->bsub( $t->copy()->bmul($q) );
        ( $p, $q ) = ( $q, $r );
        return ( $n, 1 ) if $q->is_zero();
    }
    return ( $n, 0 );
}

sub _mul_add {
    my ( $a, $b, $c ) = @_;
    my $v = Math::BigInt->new($a)->bmul($b);
    _i64( $v, 'an integer result is outside i64' );
    $v->badd($c);
    return _i64( $v, 'an integer result is outside i64' );
}

sub convergents {
    my ( $terms, $p, $q ) = @_;
    _check_terms($terms);
    _invalid( 'p', 'must have one entry for each term' ) if @{$p} != @{$terms};
    _invalid( 'q', 'must have one entry for each term' ) if @{$q} != @{$terms};
    my ( $p2, $q2, $p1, $q1 ) = ( 0, 1, 1, 0 );
    for my $i ( 0 .. $#{$terms} ) {
        my $pn = _mul_add( $terms->[$i], $p1, $p2 );
        my $qn = _mul_add( $terms->[$i], $q1, $q2 );
        ( $p->[$i], $q->[$i] ) = ( $pn, $qn );
        ( $p2, $q2, $p1, $q1 ) = ( $p1, $q1, $pn, $qn );
    }
    return;
}

sub cf_value {
    my ($terms) = @_;
    _check_terms($terms);
    my ( $tail, @rest ) = reverse @{$terms};
    my $v = 0.0 + $tail;
    for my $a (@rest) { $v = ( 0.0 + $a ) + 1.0 / $v; }
    _no_value('the value is not finite') if !isfinite($v);
    return $v;
}
1;
__END__
=head1 NAME

Math::RiceMath::Expmath::Contfrac - Exact binary continued fractions

=head1 SYNOPSIS

    use Math::RiceMath::Expmath::Contfrac qw(cf_value);
    print cf_value( [ 1, 2, 2, 2 ] ), "\n";

=head1 DESCRIPTION

Implements Euclid on the exact binary fraction, checked i64 convergent recurrences, and backwards float evaluation. The public functions are documented and exported by Math::RiceMath::Expmath. Buffers are caller-owned array references. Only their written prefix changes. Errors preserve already written entries.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option.

=cut
