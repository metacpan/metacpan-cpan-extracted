package Math::RiceMath::Sequences::Guess;

use strict;
use warnings;
use Exporter 'import';
use Math::BigInt;
use Math::RiceMath::Sequences::Error           ();
use Math::RiceMath::Sequences::BerlekampMassey qw(berlekamp_massey);

our @EXPORT_OK = qw(guess_linear_recurrence);
our $VERSION   = 'v0.1.1';

my $P1       = Math::BigInt->new(2)->bpow(61)->bdec;
my $P2       = Math::BigInt->new(2)->bpow(31)->bdec;
my $I128_MAX = Math::BigInt->new(2)->bpow(127)->bdec;
my $I128_MIN = Math::BigInt->new(2)->bpow(127)->bneg;

sub _invalid {
    my ( $name, $reason ) = @_;
    return Math::RiceMath::Sequences::Error::InvalidInput->throw(
        name   => $name,
        reason => $reason
    );
}

sub _fits {
    my ($v) = @_;
    return $v->bcmp($I128_MIN) >= 0 && $v->bcmp($I128_MAX) <= 0;
}

# The first coefficients of the shortest recurrence mod a prime, or undef.
sub _bm {
    my ( $seq, $prime ) = @_;
    my $size    = @{$seq};
    my @reduced = map { $_->copy->bmod($prime)->bstr } @{$seq};
    my @out     = (0) x $size;
    my @scratch = (0) x ( 2 * $size + 2 );
    my $length  = berlekamp_massey( \@reduced, $prime->bstr, \@out, \@scratch );
    return ( $length, [ map { Math::BigInt->new($_) } @out[ 0 .. $length - 1 ] ] );
}

sub _lift {
    my ( $r1, $r2, $inverse ) = @_;
    my $modulus    = $P1->copy->bmul($P2);
    my $difference = $r2->copy->bsub( $r1->copy->bmod($P2) )->bmod($P2);
    my $value      = $r1->copy->badd( $P1->copy->bmul( $difference->bmul($inverse)->bmod($P2) ) );
    return $value->bcmp( $modulus->copy->brsft(1) ) > 0 ? $value->bsub($modulus) : $value;
}

# Every product and partial sum is a checked i128 step.
sub _verify {
    my ( $seq, $coeffs ) = @_;
    my $order = @{$coeffs};
    for my $i ( $order .. $#{$seq} ) {
        my $sum = Math::BigInt->new(0);
        for my $j ( 0 .. $order - 1 ) {
            my $product = $coeffs->[$j]->copy->bmul( $seq->[ $i - $j - 1 ] );
            return _overflow() if !_fits($product);
            $sum->badd($product);
            return _overflow() if !_fits($sum);
        }
        return 0 if $sum->bcmp( $seq->[$i] ) != 0;
    }
    return 1;
}

sub _overflow {
    return Math::RiceMath::Sequences::Error::Overflow->throw(
        reason => 'recurrence check product or partial sum does not fit i128' );
}

sub guess_linear_recurrence {
    my ( $seq, $out, $work ) = @_;
    my $size = @{$seq};
    _invalid( 'out',  'buffer is too short' ) if @{$out} < $size;
    _invalid( 'work', 'buffer is too short' ) if @{$work} < 5 * $size + 2;
    my @terms = map { Math::BigInt->new( "$_" =~ /\A[-+]?[0-9]+\z/xms ? "$_" : 'NaN' ) } @{$seq};
    _invalid( 'seq', 'elements must be i128' ) if grep { $_->is_nan || !_fits($_) } @terms;
    my ( $length, $r1 ) = _bm( \@terms, $P1 );
    return if 2 * $length > $size;
    my ( $length2, $r2 ) = _bm( \@terms, $P2 );
    return if $length2 != $length;
    my $inverse = $P1->copy->bmod($P2)->bmodpow( $P2->copy->bsub(2), $P2 );
    my @found   = map { _lift( $r1->[$_], $r2->[$_], $inverse ) } 0 .. $length - 1;
    return if !_verify( \@terms, \@found );
    @{$out}[ 0 .. $length - 1 ] = map { $_->bstr } @found;
    return $length;
}

1;

__END__

=head1 NAME

Math::RiceMath::Sequences::Guess - guess an integer linear recurrence

=head1 SYNOPSIS

    use Math::RiceMath::Sequences::Guess ();
    my @seq = ( 0, 1, 1, 2, 3, 5 );
    my @out = (0) x 6;
    my @work = (0) x 32;
    my $order = Math::RiceMath::Sequences::Guess::guess_linear_recurrence( \@seq, \@out, \@work );
    print $order, q{ }, join( q{ }, @out[ 0 .. $order - 1 ] ), "\n";

=head1 DESCRIPTION

This module provides guess an integer linear recurrence.
See L<Math::RiceMath::Sequences> for input domains, results and error rules.

=head1 FUNCTIONS

=head2 guess_linear_recurrence(seq, out, work)

Takes array references. Throws C<InvalidInput> named C<out> when C<out> has
fewer than C<N> entries, then named C<work> when C<work> has fewer than
C<5*N+2>, where C<N> is the length of C<seq>. Runs Berlekamp-Massey modulo
2**61-1 and 2**31-1, lifts the coefficients by the symmetric Chinese
remainder, and checks the recurrence over all terms in exact arithmetic.
Returns the length C<L> and writes C<c_1 .. c_L> as decimal strings into
C<out>, or returns undef when no integer recurrence with C<2*L E<lt>= N>
exists. Empty and zero sequences return zero. A product or partial sum of
the check that leaves the i128 range throws C<Overflow>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

=cut
