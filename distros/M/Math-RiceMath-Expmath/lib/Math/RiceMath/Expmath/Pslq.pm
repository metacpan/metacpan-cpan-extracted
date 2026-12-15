package Math::RiceMath::Expmath::Pslq;
use 5.020;
use strict;
use warnings;
use Exporter qw(import);
use POSIX    qw(isfinite round);
use Math::BigInt only => "Calc";
use Math::RiceMath::Expmath::Error;
our @EXPORT_OK = qw(pslq);
our $F32       = 0;          # Internal precision switch for replay of the Rust f32 route.
sub _f { my ($v) = @_; return $F32 ? unpack( "f", pack "f", $v ) : 0.0 + $v; }

sub _invalid {
    my ( $name, $reason ) = @_;
    return Math::RiceMath::Expmath::Error::InvalidInput->throw( name => $name, reason => $reason );
}

sub _no_value {
    my ($reason) = @_;
    return Math::RiceMath::Expmath::Error::NoValue->throw( reason => $reason );
}

sub _checked {
    my ($v) = @_;
    _no_value("integer overflow")
        if $v < -( Math::BigInt->bone()->blsft(63) )
        || $v >= Math::BigInt->bone()->blsft(63);
    return $v->bstr();
}

sub _mul_add {
    my ( $q, $a, $b ) = @_;
    my $v = Math::BigInt->new($q)->bmul($a);
    _checked($v);
    return _checked( $v->badd($b) );
}

sub _column {
    my ($s) = @_;
    my ( $m, $small ) = ( 0, POSIX::HUGE_VAL() );
    for my $j ( 0 .. $s->{n} - 1 ) {
        if ( abs( $s->{y}[$j] ) < $small ) { ( $m, $small ) = ( $j, abs( $s->{y}[$j] ) ); }
    }
    return $small <= $s->{tol} ? $m : undef;
}

sub _reduce {
    my ( $s, $i, $j ) = @_;
    return if defined _column($s);
    my $h = $s->{h};
    _no_value("reduction diagonal below tolerance") if abs( $h->[$j][$j] ) <= $s->{tol};
    my $q = round( _f( $h->[$i][$j] / $h->[$j][$j] ) );
    _no_value("reduction quotient outside i64") if !isfinite($q) || $q < -2**63 || $q >= 2**63;
    return                                      if $q == 0;
    my $qi = sprintf "%.0f", $q;
    $q = _f($q);
    $s->{y}[$j] = _f( $s->{y}[$j] + _f( $q * $s->{y}[$i] ) );
    for my $k ( 0 .. $j ) { $h->[$i][$k] = _f( $h->[$i][$k] - _f( $q * $h->[$j][$k] ) ); }
    for my $row ( @{ $s->{b} } ) { $row->[$j] = _mul_add( $qi, $row->[$i], $row->[$j] ); }
    return;
}

sub _new {
    my ($x) = @_;
    my $n = @{$x};
    my ( @s, @y, @h, @matrix );
    my $acc = 0.0;
    for my $k ( reverse 0 .. $n - 1 ) {
        $acc = _f( $acc + _f( $x->[$k] * $x->[$k] ) );
        $s[$k] = _f( sqrt($acc) );
    }
    my $top = $s[0];
    _no_value("input norm is not finite and positive") if !isfinite($top) || $top <= 0;
    for my $k ( 0 .. $n - 1 ) { $y[$k] = _f( $x->[$k] / $top ); $s[$k] = _f( $s[$k] / $top ); }
    for my $i ( 0 .. $n - 1 ) {
        $matrix[$i]     = [ (0) x $n ];
        $matrix[$i][$i] = 1;
        $h[$i]          = [ (0.0) x ( $n - 1 ) ];
        for my $j ( 0 .. $n - 2 ) {
            $h[$i][$j] = _f( $s[ $j + 1 ] / $s[$j] )                                if $i == $j;
            $h[$i][$j] = -_f( _f( $y[$i] * $y[$j] ) / _f( $s[$j] * $s[ $j + 1 ] ) ) if $i > $j;
        }
    }
    my $state = { n => $n, y => \@y, h => \@h, b => \@matrix, tol => $F32 ? 2**-17 : 2**-39 };
    for my $i ( 1 .. $n - 1 ) {
        for my $j ( reverse 0 .. $i - 1 ) { _reduce( $state, $i, $j ); }
    }
    return $state;
}

sub _diagonal {
    my ( $s, $weighted ) = @_;
    my $gamma = _f(1.1547005383792515);
    my $g     = $weighted ? $gamma : 1.0;
    my ( $r, $largest ) = ( 0, -1.0 );
    for my $j ( 0 .. $s->{n} - 2 ) {
        my $v = _f( $g * abs( $s->{h}[$j][$j] ) );
        ( $r, $largest ) = ( $j, $v ) if $v > $largest;
        $g = _f( $g * $gamma ) if $weighted;
    }
    return ( $r, $largest );
}

sub _step {
    my ($s) = @_;
    my ($r) = _diagonal( $s, 1 );
    for my $row ( $s->{y}, $s->{h}, @{ $s->{b} } ) {
        @{$row}[ $r, $r + 1 ] = @{$row}[ $r + 1, $r ];
    }
    my $h = $s->{h};
    if ( $r < $s->{n} - 2 ) {
        my ( $a, $b ) = @{ $h->[$r] }[ $r, $r + 1 ];
        my $t0 = _f( sqrt( _f( _f( $a * $a ) + _f( $b * $b ) ) ) );
        my ( $t1, $t2 ) = ( _f( $a / $t0 ), _f( $b / $t0 ) );
        for my $i ( $r .. $s->{n} - 1 ) {
            my ( $t3, $t4 ) = @{ $h->[$i] }[ $r, $r + 1 ];
            $h->[$i][$r] = _f( _f( $t1 * $t3 ) + _f( $t2 * $t4 ) );
            $h->[$i][ $r + 1 ] = _f( _f( $t1 * $t4 ) - _f( $t2 * $t3 ) );
        }
    }
    for my $i ( $r + 1 .. $s->{n} - 1 ) {
        my $end = $i < $r + 2 ? $i : $r + 2;
        for my $j ( reverse 0 .. $end - 1 ) { _reduce( $s, $i, $j ); }
    }
    return;
}

sub _relation {
    my ( $s, $max, $rel ) = @_;
    my $m = _column($s);
    return 0 if !defined $m;
    my $sign = 0;
    for my $row ( @{ $s->{b} } ) {
        my $v = $row->[$m];
        _no_value("relation exceeds max_coeff") if Math::BigInt->new($v)->babs() > $max;
        $sign = $v <=> 0                        if !$sign;
    }
    @{$rel} = map { _checked( Math::BigInt->new( $_->[$m] )->bmul($sign) ) } @{ $s->{b} };
    return 1;
}

sub pslq {
    my ( $x, $max_coeff, $max_iter, $rel ) = @_;
    _invalid( "x", "must have 2 to 8 entries" ) if @{$x} < 2 || @{$x} > 8;
    my @x = map { _f($_) } @{$x};
    for my $v (@x) { _invalid( "x", "must be finite" ) if !isfinite($v); }
    _invalid( "rel",       "must have one entry per input" ) if @{$rel} != @x;
    _invalid( "max_coeff", "must be at least 1" )            if $max_coeff < 1;
    for my $i ( 0 .. $#x ) {
        if ( $x[$i] == 0 ) { @{$rel} = (0) x @x; $rel->[$i] = 1; return 0; }
    }
    my $s     = _new( \@x );
    my $bound = _f( _f($max_coeff) * _f( sqrt( scalar @x ) ) );
    return 0 if $max_iter > 0 && _relation( $s, $max_coeff, $rel );
    for my $it ( 1 .. $max_iter ) {
        _step($s);
        return $it if _relation( $s, $max_coeff, $rel );
        my ( undef, $hmax ) = _diagonal( $s, 0 );
        _no_value("no relation within norm bound") if !( $hmax > 0 ) || _f( 1.0 / $hmax ) > $bound;
    }
    return _no_value("iteration limit reached");
}
1;
__END__
=head1 NAME

Math::RiceMath::Expmath::Pslq - Integer relation search

=head1 SYNOPSIS

    use Math::RiceMath::Expmath::Pslq qw(pslq);
    my @rel = (0) x 3;
    pslq( [ log(2), log(3), log(6) ], 100, 1000, \@rel );
    print "@rel\n";

=head1 DESCRIPTION

C<pslq(x, max_coeff, max_iter, rel)> writes a primitive relation for 2..8 finite values into an equally sized array reference; returns iterations. The first nonzero coefficient is positive and bounded by max_coeff. A zero input returns its unit vector with no iterations. Throws InvalidInput or NoValue, checking i64 products and sums. Double tolerance is C<2^-39>; relations are candidates, not proofs.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option.

=cut
