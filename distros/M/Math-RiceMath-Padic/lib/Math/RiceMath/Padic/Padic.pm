package Math::RiceMath::Padic::Padic;

use strict;
use warnings;

use Carp         qw(croak);
use Math::BigInt ();
use Math::RiceMath::Padic::Error;

our $VERSION = 'v0.1.1';

use constant MAX_MODULUS   => 1 << 62;    ## no critic (ValuesAndExpressions::ProhibitConstantPragma) -- public constant of the API
use constant MAX_VALUATION => 1 << 30;    ## no critic (ValuesAndExpressions::ProhibitConstantPragma) -- public constant of the API

my @BASES = ( 2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37 );

sub _invalid {
    my ( $name, $reason ) = @_;
    return Math::RiceMath::Padic::Error::InvalidInput->throw( name => $name, reason => $reason );
}

sub _no_value {
    my ($reason) = @_;
    return Math::RiceMath::Padic::Error::NoValue->throw( reason => $reason );
}

sub _witness {
    my ( $b, $d, $s, $n ) = @_;
    my $y = Math::BigInt->new($b)->bmodpow( $d, $n );
    return 1 if $y == 1 || $y == $n - 1;
    for ( 1 .. $s - 1 ) {
        $y = ( $y * $y ) % $n;
        return 1 if $y == $n - 1;
    }
    return 0;
}

sub _is_prime {
    my ($p) = @_;
    return 0 if $p < 2;
    for my $b (@BASES) {
        return $p == $b ? 1 : 0 if $p % $b == 0;
    }
    my $n = Math::BigInt->new("$p");
    my ( $d, $s ) = ( $n - 1, 0 );
    while ( $d->is_even ) { $d->brsft(1); $s++ }
    for my $b (@BASES) {
        return 0 if !_witness( $b, $d, $s, $n );
    }
    return 1;
}

sub _check_prime {
    my ( $name, $p ) = @_;
    return 1 if _is_prime($p);
    return _invalid( $name, 'must be a prime' );
}

# p^n when it is at most MAX_MODULUS, else undef.
sub _prime_power {
    my ( $p, $n ) = @_;
    my $acc = 1;
    return $acc if $n == 0;
    return      if $p > MAX_MODULUS;
    for ( 1 .. $n ) {
        use integer;
        return if $acc > MAX_MODULUS / $p;
        $acc *= $p;
    }
    return $acc;
}

sub new {
    my ( $class, $p, $val, $unit, $prec ) = @_;
    _check_prime( 'p', $p );
    if ( abs $val > MAX_VALUATION ) {
        _invalid( 'val', 'must be at most MAX_VALUATION in absolute value' );
    }
    if ( $unit == 0 ) {
        _invalid( 'prec', 'must be 0 for a zero' ) if $prec != 0;
        return bless { p => $p, val => $val, unit => $unit, prec => $prec }, $class;
    }
    my $m = $prec >= 1 ? _prime_power( $p, $prec ) : undef;
    _invalid( 'prec', 'must be at least 1 with p^prec <= 2^62' ) if !defined $m;
    if ( $unit >= $m || $unit % $p == 0 ) {
        _invalid( 'unit', 'must be below p^prec and not divisible by p' );
    }
    return bless { p => $p, val => $val, unit => $unit, prec => $prec }, $class;
}

sub zero {
    my ( $class, $p, $absolute_precision ) = @_;
    my $x = eval { $class->new( $p, $absolute_precision, 0, 0 ) };
    if ( my $e = $@ ) {
        if ( ref $e && $e->kind eq 'InvalidInput' && $e->name eq 'val' ) {
            _invalid( 'absolute_precision', $e->reason );
        }
        croak $e;
    }
    return $x;
}

sub normalized {
    my ( $class, $p, $val, $residue, $prec ) = @_;
    my $m    = _prime_power( $p, $prec ) // _no_value('p^prec is above 2^62');
    my $unit = $residue % $m;
    if ( $unit == 0 ) {
        $val += $prec;
        $prec = 0;
    }
    else {
        while ( $unit % $p == 0 ) {
            $unit = ( $unit - $unit % $p ) / $p;
            $val++;
            $prec--;
        }
    }
    if ( abs $val > MAX_VALUATION ) {
        _no_value('the valuation is outside +-MAX_VALUATION');
    }
    return bless { p => $p, val => $val, unit => $unit, prec => $prec }, $class;
}

sub prime              { my ($self) = @_; return $self->{p} }
sub valuation          { my ($self) = @_; return $self->{val} }
sub unit               { my ($self) = @_; return $self->{unit} }
sub precision          { my ($self) = @_; return $self->{prec} }
sub absolute_precision { my ($self) = @_; return $self->{val} + $self->{prec} }
sub is_zero            { my ($self) = @_; return $self->{unit} == 0 ? 1 : 0 }

1;

__END__

=head1 NAME

Math::RiceMath::Padic::Padic - the p-adic value type

=head1 SYNOPSIS

    use Math::RiceMath::Padic::Padic;
    my $x = Math::RiceMath::Padic::Padic->new( 5, -1, 417, 4 );
    print $x->valuation, "\n";    # -1

=head1 DESCRIPTION

A p-adic number C<p^val * unit + O(p^(val + prec))> in normal form, a port of
the Rust C<Padic>. The object is a hash with the keys C<p>, C<val>, C<unit> and
C<prec>. A zero C<O(p^a)> has C<unit> 0, C<prec> 0 and C<val> C<a>.

=head1 CONSTANTS

C<MAX_MODULUS> is C<2**62>. C<MAX_VALUATION> is C<2**30>.

=head1 METHODS

=head2 new

C<new( $p, $val, $unit, $prec )> checks the inputs in this order and throws
C<InvalidInput> with the name of the first that fails.

=head2 zero

C<zero( $p, $absolute_precision )> gives the zero C<O(p^absolute_precision)>.

=head2 normalized

C<normalized( $p, $val, $residue, $prec )> moves the factors C<p> of the residue
into the valuation. It throws C<NoValue> when the valuation leaves the range.

=head2 prime

The prime.

=head2 valuation

The valuation, or the exponent of a zero.

=head2 unit

The unit, 0 for a zero.

=head2 precision

The relative precision.

=head2 absolute_precision

The sum of valuation and precision.

=head2 is_zero

1 for a zero, else 0.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 LICENSE

MIT OR Apache-2.0

=cut
