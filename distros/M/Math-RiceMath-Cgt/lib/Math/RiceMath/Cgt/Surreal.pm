package Math::RiceMath::Cgt::Surreal;

use strict;
use warnings;

use Exporter qw(import);
use Math::BigInt;
use Scalar::Util qw(blessed);

use Math::RiceMath::Cgt::Error;
use Math::RiceMath::Cgt::Dyadic;

our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(birthday simplest_between sign_expansion from_sign_expansion canonical_options);

my $D       = 'Math::RiceMath::Cgt::Dyadic';
my $I64_MIN = Math::BigInt->new('-9223372036854775808');
my $I64_MAX = Math::BigInt->new('9223372036854775807');

sub _invalid {
    my ( $name, $reason ) = @_;
    return Math::RiceMath::Cgt::Error::InvalidInput->throw( name => $name, reason => $reason );
}

sub _overflow {
    return Math::RiceMath::Cgt::Error::NoValue->throw(
        reason => 'the result or an intermediate value does not fit its type' );
}

sub _dyadic {
    my ( $x, $name ) = @_;
    _invalid( $name, 'not a Dyadic' ) if !blessed($x) || !$x->isa($D);
    return $x;
}

# Absolute value of the numerator as an unsigned number.
sub _magnitude {
    my ($x) = @_;
    return 0 + Math::BigInt->new( $x->numerator )->babs->bstr;
}

# An integer (Math::BigInt) as a Dyadic, or an overflow error.
sub _from_big {
    my ($n) = @_;
    _overflow() if $n < $I64_MIN || $n > $I64_MAX;
    return $D->from_int( 0 + $n->bstr );
}

sub birthday {
    my ($x) = @_;
    my $m   = _magnitude( _dyadic( $x, 'x' ) );
    my $k   = $x->exponent;
    return $m if $k == 0;
    return ( $m >> $k ) + 1 + $k;
}

# The integer to try first for an interval that does not hold 0, or undef for none.
sub _integer_guess {
    my ( $lo, $hi ) = @_;
    my $zero = $D->zero;
    if ( defined $lo && $lo >= $zero ) {
        return Math::BigInt->new( $lo->floor )->binc;
    }
    if ( defined $hi ) {
        my $f = Math::BigInt->new( $hi->floor );
        return $hi->is_integer ? $f->bdec : $f;
    }
    return;
}

# The dyadic with exponent $k just above $lo, or undef when it is not below $hi.
sub _step_above {
    my ( $lo, $hi, $k ) = @_;
    my $n = Math::BigInt->new( $lo->numerator );
    my $e = $lo->exponent;
    $n = $k >= $e ? $n->blsft( $k - $e ) : scalar $n->bdiv( Math::BigInt->new(2)->bpow( $e - $k ) );
    $n->binc;
    _overflow() if $n < $I64_MIN || $n > $I64_MAX;
    my $x = $D->new( 0 + $n->bstr, $k );
    return $x < $hi ? $x : undef;
}

sub simplest_between {
    my ( $lo, $hi ) = @_;
    _dyadic( $lo, 'lo' ) if defined $lo;
    _dyadic( $hi, 'hi' ) if defined $hi;
    _invalid( 'hi', 'must be above lo' ) if defined $lo && defined $hi && $lo >= $hi;
    my $zero = $D->zero;
    my $ok   = sub { ( !defined $lo || $lo < $_[0] ) && ( !defined $hi || $_[0] < $hi ) };
    return $zero if $ok->($zero);
    my $guess = _integer_guess( $lo, $hi );
    _overflow() if !defined $guess;
    my $integer = _from_big($guess);
    return $integer if $ok->($integer);
    _overflow()     if !defined $lo || !defined $hi;

    for my $k ( 1 .. $D->MAX_EXP ) {
        my $x = _step_above( $lo, $hi, $k );
        return $x if defined $x;
    }
    return _overflow();
}

sub sign_expansion {
    my ( $x, $out ) = @_;
    my $len = birthday($x);
    _invalid( 'out', 'must be an array reference' )     if ref $out ne 'ARRAY';
    _invalid( 'out', 'shorter than the birthday of x' ) if @{$out} < $len;
    my $sign = $x->numerator < 0 ? -1 : 1;
    my $k    = $x->exponent;
    if ( $k == 0 ) {
        $out->[$_] = $sign for 0 .. $len - 1;
        return $len;
    }
    my $m    = _magnitude($x);
    my $head = $len - $k;
    $out->[$_]    = $sign for 0 .. $head - 1;
    $out->[$head] = -$sign;
    for my $bit ( reverse 1 .. $k - 1 ) {
        $out->[ $len - $bit ] = ( ( $m >> $bit ) & 1 ) ? $sign : -$sign;
    }
    return $len;
}

sub from_sign_expansion {
    my ($signs) = @_;
    _invalid( 'signs', 'must be an array reference' ) if ref $signs ne 'ARRAY';
    my $bad = grep { !defined $_ || $_ !~ m{\A [+-]?1 \z}xms || $_ == 0 } @{$signs};
    _invalid( 'signs', 'each entry must be +1 or -1' ) if $bad;
    my ( $lo, $hi );
    my $x = $D->zero;
    for my $s ( @{$signs} ) {
        if   ( $s > 0 ) { $lo = $x }
        else            { $hi = $x }
        if    ( defined $lo && defined $hi ) { $x = $lo->try_add($hi)->try_half }
        elsif ( defined $lo )                { $x = $lo->try_add( $D->one ) }
        elsif ( defined $hi )                { $x = $hi->try_sub( $D->one ) }
    }
    return $x;
}

sub canonical_options {
    my ($x) = @_;
    _dyadic( $x, 'x' );
    if ( $x->is_integer ) {
        my $n    = $x->numerator;
        my $sign = $n <=> 0;
        my $near = $D->from_int( $n - $sign );
        return ( $near, undef ) if $sign > 0;
        return ( undef, $near ) if $sign < 0;
        return ( undef, undef );
    }
    my $step = $D->new( 1, $x->exponent );
    return ( $x->checked_sub($step), $x->checked_add($step) );
}

1;

__END__

=head1 NAME

Math::RiceMath::Cgt::Surreal - Surreal numbers with a finite birthday

=head1 SYNOPSIS

    use Math::RiceMath::Cgt::Surreal qw(birthday);
    my $b = birthday( Math::RiceMath::Cgt::Dyadic->from_string('3/2') );    # 3

=head1 DESCRIPTION

Port of the Rust module C<surreal>. Numbers are L<Math::RiceMath::Cgt::Dyadic>
objects; an absent bound or option is undef. Signs are 1 or -1. An invalid
argument throws C<Math::RiceMath::Cgt::Error::InvalidInput>; a result that does
not fit throws C<Math::RiceMath::Cgt::Error::NoValue>.

=head1 FUNCTIONS

=head2 birthday( $x )

The birthday of C<$x>.

=head2 simplest_between( $lo, $hi )

The simplest number strictly between the bounds. Throws C<InvalidInput> named
C<hi> when C<$hi> is not above C<$lo>.

=head2 sign_expansion( $x, $out )

Writes the sign expansion into the array reference C<$out> and returns its
length. Throws C<InvalidInput> named C<out> when C<$out> is too short.

=head2 from_sign_expansion( $signs )

The number with the sign expansion in the array reference C<$signs>.

=head2 canonical_options( $x )

The list C<( $left, $right )> of the canonical options of C<$x>.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 LICENSE

Licensed under MIT OR Apache-2.0, at your option.

=cut
