package Math::RiceMath::Sequences::LinearRecurrence;

use strict;
use warnings;
use Exporter 'import';
use Math::BigInt;
use Math::RiceMath::Sequences::Error ();

our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(linear_recurrence_nth linear_recurrence_nth_mod);

my $I128_MAX = Math::BigInt->new(2)->bpow(127)->bdec;
my $I128_MIN = Math::BigInt->new(2)->bpow(127)->bneg;
my $U64_MAX  = Math::BigInt->new(2)->bpow(64)->bdec;
my $NATIVE   = 4e18;

sub _invalid {
    my ( $name, $reason ) = @_;
    return Math::RiceMath::Sequences::Error::InvalidInput->throw(
        name   => $name,
        reason => $reason
    );
}

sub _overflow {
    return Math::RiceMath::Sequences::Error::Overflow->throw(
        reason => 'a product or a partial sum does not fit i128' );
}

sub _parse {
    my ( $v, $signed ) = @_;
    my $re = $signed ? qr/\A[-+]?[0-9]+\z/xms : qr/\A\+?[0-9]+\z/xms;
    return Math::BigInt->new( defined $v && "$v" =~ $re ? "$v" : 'NaN' );
}

sub _fits {
    my ($v) = @_;
    return $v->bcmp($I128_MIN) >= 0 && $v->bcmp($I128_MAX) <= 0;
}

# One term from the last L terms; every product and partial sum is checked.
sub _step_big {
    my ( $coeffs, $window ) = @_;
    my $top   = $#{$window};
    my $total = Math::BigInt->new(0);
    for my $j ( 0 .. $#{$coeffs} ) {
        my $product = $coeffs->[$j]->copy->bmul( $window->[ $top - $j ] );
        _overflow() if !_fits($product);
        $total->badd($product);
        _overflow() if !_fits($total);
    }
    return $total;
}

sub _step_native {
    my ( $coeffs, $window ) = @_;
    my $top   = $#{$window};
    my $total = 0;
    for my $j ( 0 .. $#{$coeffs} ) {
        $total += $coeffs->[$j] * $window->[ $top - $j ];
    }
    return $total;
}

sub _max_abs {
    my ($list) = @_;
    my $max = 0;
    for my $v ( @{$list} ) {
        my $a = abs $v;
        $max = $a if $a > $max;
    }
    return $max;
}

sub linear_recurrence_nth {
    my ( $coeffs, $init, $n, $work ) = @_;
    _invalid( 'coeffs', 'empty' ) if !@{$coeffs};
    my $order = @{$coeffs};
    _invalid( 'init', 'length differs from the coefficients' ) if @{$init} != $order;
    _invalid( 'work', 'buffer is too short' )                  if @{$work} < $order;
    my @c     = map { _parse( $_, 1 ) } @{$coeffs};
    my @w     = map { _parse( $_, 1 ) } @{$init};
    my $count = _parse( $n, 0 );
    _invalid( 'n', 'not a u64' )
        if $count->is_nan
        || $count->bcmp($U64_MAX) > 0
        || grep { $_->is_nan || !_fits($_) } @c, @w;
    return $w[ $count->numify ]->bstr if $count->bcmp($order) < 0;
    my $steps    = $count->bsub($order)->binc->numify;
    my @native_c = map { $_->bstr } @c;
    my $max_c    = _max_abs( \@native_c );
    my @window   = map { $_->bstr } @w;
    my $native   = 1;

    for ( 1 .. $steps ) {
        my $next;
        if ( $native && $order * $max_c * _max_abs( \@window ) < $NATIVE ) {
            $next = _step_native( \@native_c, \@window );
        }
        else {
            if ($native) {
                $native = 0;
                @c      = map { Math::BigInt->new($_) } @native_c;
            }
            my @big = map { Math::BigInt->new($_) } @window;
            $next = _step_big( \@c, \@big )->bstr;
        }
        push @window, $next;
        shift @window;
    }
    return Math::BigInt->new( $window[-1] )->bstr;
}

sub _mul_reduce {
    my ( $fa, $fb, $coeffs, $p ) = @_;
    my $order = @{$coeffs};
    my @prod  = map { Math::BigInt->new(0) } 1 .. 2 * $order;
    for my $i ( 0 .. $order - 1 ) {
        for my $j ( 0 .. $order - 1 ) {
            $prod[ $i + $j ]->badd( $fa->[$i]->copy->bmul( $fb->[$j] ) )->bmod($p);
        }
    }
    for my $d ( reverse $order .. 2 * $order - 2 ) {
        my $t = $prod[$d];
        next if $t->is_zero;
        for my $j ( 0 .. $order - 1 ) {
            $prod[ $d - $j - 1 ]->badd( $t->copy->bmul( $coeffs->[$j] ) )->bmod($p);
        }
    }
    return [ @prod[ 0 .. $order - 1 ] ];
}

sub _residues {
    my ( $list, $p ) = @_;
    my @out = map { _parse( $_, 0 ) } @{$list};
    return if grep { $_->is_nan || $_->bcmp($p) >= 0 } @out;
    return \@out;
}

sub linear_recurrence_nth_mod {
    my ( $coeffs, $init, $n, $p, $work ) = @_;
    $p = _parse( $p, 0 );
    _invalid( 'p', 'below 2' ) if $p->is_nan || $p->bcmp(2) < 0 || $p->bcmp($U64_MAX) > 0;
    my $c = _residues( $coeffs, $p );
    _invalid( 'coeffs', 'empty or not below the modulus' ) if !@{$coeffs} || !$c;
    my $order = @{$c};
    my $v     = _residues( $init, $p );
    _invalid( 'init', 'length differs from the coefficients or not below the modulus' )
        if @{$init} != $order || !$v;
    _invalid( 'work', 'buffer is too short' ) if @{$work} < 4 * $order;
    my $exponent = _parse( $n, 0 );
    _invalid( 'n', 'not a u64' ) if $exponent->is_nan || $exponent->bcmp($U64_MAX) > 0;
    my @zero   = map { Math::BigInt->new(0) } 1 .. $order;
    my $result = [@zero];
    $result->[0] = Math::BigInt->new(1);
    my $base = [ map { $_->copy } @zero ];
    if   ( $order == 1 ) { $base->[0] = $c->[0]->copy }
    else                 { $base->[1] = Math::BigInt->new(1) }

    while ( !$exponent->is_zero ) {
        $result = _mul_reduce( $result, $base, $c, $p ) if $exponent->is_odd;
        $base   = _mul_reduce( $base,   $base, $c, $p );
        $exponent->brsft(1);
    }
    my $total = Math::BigInt->new(0);
    for my $i ( 0 .. $order - 1 ) {
        $total->badd( $result->[$i]->copy->bmul( $v->[$i] ) )->bmod($p);
    }
    return $total->bstr;
}

1;

__END__

=head1 NAME

Math::RiceMath::Sequences::LinearRecurrence - terms of constant-coefficient recurrences

=head1 SYNOPSIS

    use Math::RiceMath::Sequences::LinearRecurrence ();
    my @work = (0) x 2;
    print Math::RiceMath::Sequences::LinearRecurrence::linear_recurrence_nth( [ 1, 1 ], [ 0, 1 ], 20, \@work ), "\n";

=head1 DESCRIPTION

This module provides terms of constant-coefficient recurrences.
See L<Math::RiceMath::Sequences> for input domains, results and error rules.

=head1 FUNCTIONS

=head2 linear_recurrence_nth(coeffs, init, n, work)

Returns the exact term C<a_n> of C<a_i = sum c_j*a_(i-j)>, where C<init> holds
C<a_0 .. a_(L-1)> and all arguments but C<n> are array references. Checks
C<coeffs> not empty, C<init> length C<L>, then C<work> length at least C<L>;
each failure throws C<InvalidInput> with that name. Each product and partial
sum (C<j> ascending) must fit i128, else it throws C<Overflow>, also when
C<a_n> itself would fit. It takes C<n> steps. Returns a decimal string.

=head2 linear_recurrence_nth_mod(coeffs, init, n, p, work)

Returns C<a_n mod p> by Fiduccia's method (C<x^n> modulo the characteristic
polynomial). C<p> need not be prime. Checks C<p> at least 2, C<coeffs> not
empty and each below C<p>, C<init> length C<L> and each below C<p>, then
C<work> length at least C<4*L>; each failure throws C<InvalidInput> with that
name. Returns a decimal string.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

=cut
