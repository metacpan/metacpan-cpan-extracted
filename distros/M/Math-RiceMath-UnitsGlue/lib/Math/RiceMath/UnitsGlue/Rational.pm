package Math::RiceMath::UnitsGlue::Rational;

use strict;
use warnings;
use Math::BigInt;
use POSIX ();
use Math::RiceMath::UnitsGlue::Error;

my $LIMIT = Math::BigInt->new(2)->bpow(127)->bsub(1);
my $U128  = Math::BigInt->new(2)->bpow(128)->bsub(1);

sub _too_large {
    return Math::RiceMath::UnitsGlue::Error::NoValue->new(
        reason => 'an exact result does not fit in its integer type' )->throw;
}

sub _invalid {
    my ( $name, $reason ) = @_;
    return Math::RiceMath::UnitsGlue::Error::InvalidInput->new( name => $name, reason => $reason )
        ->throw;
}

sub _big { my ($n) = @_; return Math::BigInt->new("$n"); }

# An i128 value: the Rust checked operations fail outside this range.
sub _fit {
    my ($x) = @_;
    _too_large() if $x > $LIMIT || $x < $LIMIT->copy->bneg->bsub(1);
    return $x;
}

sub _parts {
    my ( $class, $negative, $a, $b ) = @_;
    my $g = Math::BigInt::bgcd( $a, $b );
    if ( $g > 1 ) {
        $a->bdiv($g);
        $b->bdiv($g);
    }
    _too_large() if $a > $LIMIT || $b > $LIMIT;
    return bless { num => $negative ? $a->copy->bneg : $a, den => $b }, $class;
}

sub new {
    my ( $class, $num, $den ) = @_;
    ( $num, $den ) = ( _big( $num // 0 ), _big( $den // 1 ) );
    _invalid( 'den', 'must not be 0' ) if $den->is_zero;
    return $class->_parts( ( $num->is_neg != $den->is_neg ) && !$num->is_zero,
        $num->copy->babs, $den->copy->babs );
}

sub from_int    { my ( $class, $n ) = @_; return $class->new( $n, 1 ); }
sub ZERO        { my ($class) = @_; return $class->new( 0, 1 ); }
sub ONE         { my ($class) = @_; return $class->new( 1, 1 ); }
sub numer       { my ($self)  = @_; return $self->{num}->bstr; }
sub denom       { my ($self)  = @_; return $self->{den}->bstr; }
sub is_zero     { my ($self)  = @_; return $self->{num}->is_zero                          ? 1 : 0; }
sub is_positive { my ($self)  = @_; return $self->{num}->is_pos && !$self->{num}->is_zero ? 1 : 0; }
sub to_string   { my ($self)  = @_; return $self->numer . q{/} . $self->denom; }

sub checked_mul {
    my ( $self, $other ) = @_;
    my ( $a, $b ) = ( $self->{num}->copy->babs,  $self->{den} );
    my ( $c, $d ) = ( $other->{num}->copy->babs, $other->{den} );
    return ref($self)->ZERO if $a->is_zero || $c->is_zero;
    my ( $g1, $g2 ) = ( Math::BigInt::bgcd( $a, $d ), Math::BigInt::bgcd( $c, $b ) );
    my $num = $a->copy->bdiv($g1)->bmul( $c->copy->bdiv($g2) );
    my $den = $b->copy->bdiv($g2)->bmul( $d->copy->bdiv($g1) );
    _too_large() if $num > $U128 || $den > $U128;
    return ref($self)->_parts( $self->{num}->is_neg != $other->{num}->is_neg, $num, $den );
}

sub recip {
    my ($self) = @_;
    _invalid( 'divisor', 'must not be 0' ) if $self->{num}->is_zero;
    return ref($self)->_parts( $self->{num}->is_neg, $self->{den}->copy, $self->{num}->copy->babs );
}

sub checked_div { my ( $self, $other ) = @_; return $self->checked_mul( $other->recip ); }

sub checked_sub {
    my ( $self, $other ) = @_;
    my $g = Math::BigInt::bgcd( $self->{den}, $other->{den} );
    my ( $bg, $dg ) = ( scalar $self->{den}->copy->bdiv($g), scalar $other->{den}->copy->bdiv($g) );
    my $scaled_num       = _fit( $self->{num}->copy->bmul($dg) );
    my $scaled_other_num = _fit( $other->{num}->copy->bmul($bg) );
    my $num              = _fit( $scaled_num->copy->bsub($scaled_other_num) );
    my $den              = _fit( $bg->copy->bmul( $other->{den} ) );
    return ref($self)->new( $num, $den );
}

sub checked_powi {
    my ( $self, $k ) = @_;
    my $base = $k < 0 ? $self->recip : $self;
    my $n    = abs $k;
    my $out  = ref($self)->ONE;
    while ( $n > 0 ) {
        $out  = $out->checked_mul($base) if $n % 2 == 1;
        $n    = int( $n / 2 );
        $base = $base->checked_mul($base) if $n > 0;
    }
    return $out;
}

sub _bits { my ($q) = @_; return $q->is_zero ? 0 : length( $q->as_bin ) - 2; }

# Keeps $digits + 2 quotient bits and a sticky flag, as the Rust code does.
sub _quotient {
    my ( $a, $b, $digits ) = @_;
    my $n = $digits + 2;
    my ( $q, $r ) = $a->copy->bdiv($b);
    my $exp  = 0;
    my $bits = _bits($q);
    if ( $bits > $n ) {
        my $shift = $bits - $n;
        my $lost  = $q->copy->band( Math::BigInt->new(1)->blsft($shift)->bsub(1) );
        return ( $q->brsft($shift), $shift, !$lost->is_zero || !$r->is_zero );
    }
    while ( _bits($q) < $n ) {
        $r->blsft(1);
        $q->blsft(1);
        if ( $r >= $b ) { $r->bsub($b); $q->bior(1); }
        $exp--;
    }
    return ( $q, $exp, !$r->is_zero );
}

sub _to_float {
    my ( $self, $digits, $min_exp, $max_exp ) = @_;
    return 0 if $self->{num}->is_zero;
    my ( $q, $exp, $sticky ) = _quotient( $self->{num}->copy->babs, $self->{den}, $digits );
    return if $exp + $digits + 1 < $min_exp;
    my $m    = $q->copy->brsft(2);
    my $half = $q->copy->brsft(1)->band(1)->is_one;
    my $rest = $q->copy->band(1)->is_one || $sticky;
    $m->binc if $half && ( $rest || $m->copy->band(1)->is_one );
    my $e = $exp + 2;
    if ( $m->copy->brsft($digits)->is_one ) { $m->brsft(1); $e++; }
    return if $e + $digits - 1 > $max_exp;
    my $v = POSIX::ldexp( $m->numify, $e );
    return $self->{num}->is_neg ? -$v : $v;
}

sub to_f64 { my ($self) = @_; return $self->_to_float( 53, -1022, 1023 ); }
sub to_f32 { my ($self) = @_; return $self->_to_float( 24, -126,  127 ); }

1;

__END__

=head1 NAME

Math::RiceMath::UnitsGlue::Rational - exact reduced rationals with 128-bit limits

=head1 SYNOPSIS

    my $r = Math::RiceMath::UnitsGlue::Rational->new( 6, -4 );   # -3/2
    my $f = $r->to_f64;

=head1 DESCRIPTION

A port of the Rust C<Rational>. Numerator and denominator are C<Math::BigInt>
values of at most 2**127-1 in magnitude; the denominator is positive and the
fraction is reduced. An operation whose reduced result does not fit throws
C<Math::RiceMath::UnitsGlue::Error::NoValue>; a zero denominator or divisor
throws C<InvalidInput>.

=head1 METHODS

C<new(num, den)>, C<from_int(n)>, C<ZERO>, C<ONE>, C<numer>, C<denom>,
C<is_zero>, C<is_positive>, C<checked_mul(other)>, C<recip>,
C<checked_div(other)>, C<checked_sub(other)>, C<checked_powi(k)>,
C<to_f64> and C<to_f32> (nearest value, ties to even, or undef when it is
out of range) and C<to_string>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0.

=cut
