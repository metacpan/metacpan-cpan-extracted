package Math::RiceMath::Padic::Hensel;
use strict;
use warnings;
use integer;
use Exporter 'import';
use Math::BigInt ();
use Math::RiceMath::Padic::Padic;
use Math::RiceMath::Padic::Error;
our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(roots_mod_p hensel_lift hensel_lift_general simple_roots
    newton_polygon root_valuations roots_in_zp);
my $P = 'Math::RiceMath::Padic::Padic';

sub _invalid {
    my ($name) = @_;
    return Math::RiceMath::Padic::Error::InvalidInput->throw(
        name   => $name,
        reason => 'outside supported range'
    );
}

sub _no_value {
    return Math::RiceMath::Padic::Error::NoValue->throw( reason => 'root cannot be resolved' );
}

sub _power {
    my ( $p, $n, $name ) = @_;
    return $P->can('_prime_power')->( $p, $n ) // _invalid($name);
}

sub _check {
    my ( $p, $c, $trial ) = @_;
    $P->can('_check_prime')->( 'p', $p );
    _invalid('p')      if $trial && $p > 1 << 20;
    _invalid('coeffs') if !@{$c} || @{$c} > 33;
    return;
}

sub _precision {
    my ( $p, $prec ) = @_;
    _invalid('prec') if $prec < 1;
    return _power( $p, $prec, 'prec' );
}

sub _evaluate {
    my ( $c, $x, $m ) = @_;
    my ( $v, $d ) = ( 0, 0 );
    $x = Math::BigInt->new("$x") if $m > 1 << 30;
    for my $a ( reverse @{$c} ) {
        $d = ( $d * $x + $v ) % $m;
        my $r = ( $a % $m + $m ) % $m;
        $v = ( $v * $x + $r ) % $m;
    }
    return ( 0 + $v, 0 + $d );
}

sub _valuation {
    my ( $p, $n ) = @_;
    my $v = 0;
    while ( $n != 0 && $n % $p == 0 ) { $n /= $p; $v++ }
    return $v;
}

sub _largest {
    my ($p) = @_;
    my $m = 1;
    $m *= $p while $m <= ( 1 << 62 ) / $p;
    return $m;
}

sub _derivative {
    my ( $p, $c, $a ) = @_;
    my $d = ( _evaluate( $c, $a % _largest($p), _largest($p) ) )[1];
    return _valuation( $p, $d ) if $d;
    my ( $v, $der ) = ( Math::BigInt->new(0), Math::BigInt->new(0) );
    my $limit = Math::BigInt->new(2)->bpow(127);
    for my $co ( reverse @{$c} ) {
        $der *= $a;
        _no_value() if $der < -$limit || $der >= $limit;
        $der += $v;
        _no_value() if $der < -$limit || $der >= $limit;
        $v *= $a;
        _no_value() if $v < -$limit || $v >= $limit;
        $v += $co;
        _no_value() if $v < -$limit || $v >= $limit;
    }
    _no_value() if !$der;
    return _valuation( $p, $der->babs );
}

sub _normalized {
    my ( $p, $root, $prec ) = @_;
    my $val = $root ? _valuation( $p, $root ) : 0;
    $root /= $p for 1 .. $val;
    return $P->normalized( $p, $val, $root, $prec - $val );
}

sub _correct {
    my ( $c, $root, $m, $divisor ) = @_;
    my ( $v, $d ) = _evaluate( $c, $root, $m );
    my $q   = $m / $divisor;
    my $inv = Math::BigInt->new( $d / $divisor )->bmodinv($q);
    _no_value() if $inv->is_nan;
    my $correction = Math::BigInt->new( $v / $divisor )->bmul($inv)->bmod($q);
    return 0 + Math::BigInt->new($root)->badd($q)->bsub($correction)->bmod($q)->bstr;
}

sub hensel_lift {
    my ( $p, $c, $a0, $prec ) = @_;
    _check( $p, $c, 0 );
    _invalid('a0') if $a0 >= $p;
    my $m = _precision( $p, $prec );
    my ( $v, $d ) = _evaluate( $c, $a0, $p );
    _no_value() if $v || !$d;
    my $root = $a0;
    for ( my $digits = 1; $digits < $prec; $digits *= 2 ) {
        $root = _correct( $c, $root, $m, 1 );
    }
    return _normalized( $p, $root, $prec );
}

sub hensel_lift_general {
    my ( $p, $c, $a0, $k, $prec ) = @_;
    _check( $p, $c, 0 );
    my $bound = _power( $p, $k, 'k' );
    _invalid('a0') if $a0 >= $bound;
    my $output  = _precision( $p, $prec );
    my $d       = _derivative( $p, $c, $a0 );
    my $m       = _precision( $p, $prec + 2 * $d );
    my $divisor = _power( $p, $d, 'prec' );
    my $v       = ( _evaluate( $c, $a0 % $m, $m ) )[0];
    _no_value() if $v % Math::BigInt->new($divisor)->bpow(2)->bmul($p) != 0;
    my $root = $a0 % ( $m / $divisor );

    for ( my $digits = $d + 1; $digits < $prec + $d; $digits = 2 * $digits - $d ) {
        $root = _correct( $c, $root, $m, $divisor );
    }
    return _normalized( $p, $root % $output, $prec );
}

sub _trial {
    my ( $p, $c, $prec, $out ) = @_;
    _check( $p, $c, 1 );
    _precision( $p, $prec ) if $prec;
    _invalid('out')         if @{$out} < @{$c} - 1;
    _no_value()             if !grep { $_ % $p != 0 } @{$c};
    my $n = 0;
    for my $t ( 0 .. $p - 1 ) {
        my ( $v, $d ) = _evaluate( $c, $t, $p );
        next            if $v || ( $prec && !$d );
        _invalid('out') if $n >= @{$out};
        $out->[ $n++ ] = $prec ? hensel_lift( $p, $c, $t, $prec ) : $t;
    }
    return $n;
}
sub roots_mod_p { my ( $p, $c, $out ) = @_; return _trial( $p, $c, 0, $out ) }

sub simple_roots {
    my ( $p, $c, $prec, $out ) = @_;
    _check( $p, $c, 1 );
    _precision( $p, $prec );
    return _trial( $p, $c, $prec, $out );
}

sub newton_polygon {
    my ( $p, $c, $out ) = @_;
    _check( $p, $c, 0 );
    _invalid('coeffs') if !grep { $_ != 0 } @{$c};
    _invalid('out')    if @{$out} < @{$c};
    my $n = 0;
    for my $i ( 0 .. $#{$c} ) {
        next if !$c->[$i];
        my $point = [ $i, _valuation( $p, Math::BigInt->new( $c->[$i] )->babs ) ];
        while ( $n >= 2 ) {
            my ( $a, $b ) = @{$out}[ $n - 2, $n - 1 ];
            last
                if ( $b->[0] - $a->[0] ) * ( $point->[1] - $a->[1] )
                - ( $b->[1] - $a->[1] ) * ( $point->[0] - $a->[0] ) > 0;
            $n--;
        }
        $out->[ $n++ ] = $point;
    }
    return $n;
}

sub root_valuations {
    my ( $p, $c, $out ) = @_;
    my @hull  = (0) x @{$out};
    my $n     = newton_polygon( $p, $c, \@hull );
    my $count = 0;
    for my $i ( reverse 1 .. $n - 1 ) {
        my ( $a, $b ) = @hull[ $i - 1, $i ];
        my ( $num, $width ) = ( $a->[1] - $b->[1], $b->[0] - $a->[0] );
        my ( $g, $r ) = ( abs $num, $width );
        while ($r) { ( $g, $r ) = ( $r, $g % $r ) }
        $out->[ $count++ ] = [ $num / $g, $width / $g, $width ];
    }
    return $count;
}

sub roots_in_zp {
    my ( $p, $c, $prec, $out ) = @_;
    _check( $p, $c, 1 );
    _precision( $p, $prec );
    _invalid('out') if @{$out} < @{$c} - 1;
    _no_value()     if !grep { $_ % $p != 0 } @{$c};
    my $m     = _largest($p);
    my @stack = ( [ 0, 1, 0 ] );
    my $n     = 0;

    while (@stack) {
        my $frame = $stack[-1];
        if ( $frame->[2] == $p ) { pop @stack; next }
        my ( $parent, $step, $digit ) = @{$frame};
        $frame->[2]++;
        _no_value() if $step > $m / $p;
        my $next = $step * $p;
        my $a    = $parent + $digit * $step;
        my ( $v, $der ) = _evaluate( $c, $a, $m );
        next if $v % $next;
        my $j = @stack;
        my $d = !$der && $v ? 64 : _derivative( $p, $c, $a );

        if ( $j > $d ) {
            my $divisor = _power( $p, $d, 'prec' );
            next            if $v % ( Math::BigInt->new($next)->bmul($divisor) );
            _invalid('out') if $n >= @{$out};
            $out->[ $n++ ] = hensel_lift_general( $p, $c, $a, $j, $prec );
        }
        else {
            _no_value() if $j >= 2 * $prec + 64;
            push @stack, [ $a, $next, 0 ];
        }
    }
    return $n;
}
1;
__END__

=head1 NAME

Math::RiceMath::Padic::Hensel - exact polynomial roots and Newton polygons

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Padic::Hensel qw(hensel_lift);
    my $root = hensel_lift( 5, [ -1, 0, 1 ], 1, 4 );
    print $root->precision, "\n";

=head1 DESCRIPTION

The functions of this module find polynomial roots by Hensel lifting and find Newton polygons. See L<Math::RiceMath::Padic> for the full guide.

=head1 FUNCTIONS

Constant-first coefficients: 1 to 33 entries. Array-reference buffers hold at
least the degree (coefficient count for polygons). Returns the count written.
Throws C<InvalidInput> or C<NoValue>. Absolute precision: C<p^prec E<lt>= 2^62>.

C<roots_mod_p($p,\@coeffs,\@out)> finds residues in ascending order.
C<hensel_lift($p,\@coeffs,$a0,$prec)> lifts a simple root with C<a0 E<lt> p>.
C<hensel_lift_general($p,\@coeffs,$a0,$k,$prec)> requires C<a0 E<lt> p^k>
and C<v_p(f(a0)) E<gt> 2v_p(f'(a0))>, using C<p^(prec+2d) E<lt>= 2^62>.
C<simple_roots($p,\@coeffs,$prec,\@out)> lifts all simple residue roots.
C<newton_polygon($p,\@coeffs,\@out)> gives lower-hull C<[index,valuation]> pairs.
C<root_valuations($p,\@coeffs,\@out)> gives ascending reduced
C<[numerator,denominator,multiplicity]> triples, omitting zero roots.
C<roots_in_zp($p,\@coeffs,$prec,\@out)> includes nonunit derivatives, ordered
by successive digits. Repeated roots are unresolved. Trial functions require
C<p E<lt>= 2^20>. Single lifts return normalized p-adic values.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 LICENSE

MIT OR Apache-2.0

=cut
