package Math::RiceMath::Sequences::BerlekampMassey;

use strict;
use warnings;
use Exporter 'import';
use Math::BigInt;
use Math::RiceMath::Sequences::Error ();

our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(berlekamp_massey);

sub _invalid {
    my ( $name, $reason ) = @_;
    return Math::RiceMath::Sequences::Error::InvalidInput->throw(
        name   => $name,
        reason => $reason
    );
}

sub _prime {
    my ($p) = @_;
    return 0 if $p->is_nan || $p->bcmp(2) < 0 || $p->bcmp( Math::BigInt->new(2)->bpow(64) ) >= 0;
    for my $a ( 2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37 ) {
        return 1 if $p->bcmp($a) == 0;
        return 0 if $p->copy->bmod($a)->is_zero;
    }
    my $nm1 = $p->copy->bdec;
    my ( $d, $s ) = ( $nm1->copy, 0 );
    while ( $d->is_even ) { $d->brsft(1); $s++ }
BASE: for my $a ( 2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37 ) {
        my $x = Math::BigInt->new($a)->bmodpow( $d, $p );
        next BASE if $x->is_one || $x->bcmp($nm1) == 0;
        for ( 2 .. $s ) {
            $x->bmul($x)->bmod($p);
            next BASE if $x->bcmp($nm1) == 0;
        }
        return 0;
    }
    return 1;
}

sub berlekamp_massey {
    my ( $seq, $p, $out, $work ) = @_;
    $p = Math::BigInt->new( defined $p && "$p" =~ /\A\+?[0-9]+\z/xms ? "$p" : 'NaN' );
    _invalid( 'p', 'must be prime' ) if !_prime($p);
    for my $v ( @{$seq} ) {
        my $n = Math::BigInt->new( defined $v && "$v" =~ /\A\+?[0-9]+\z/xms ? "$v" : 'NaN' );
        _invalid( 'seq', 'elements must be below p' )
            if $n->is_nan || $n->is_neg || $n->bcmp($p) >= 0;
    }
    my $size = @{$seq};
    _invalid( 'out',  'buffer is too short' ) if @{$out} < $size;
    _invalid( 'work', 'buffer is too short' ) if @{$work} < 2 * $size + 2;
    @{$out} = (0) x @{$out};
    my @previous = ( 1, (0) x $size );
    @{$work}[ 0 .. $size ] = @previous;
    my ( $length, $shift, $last_discrepancy ) = ( 0, 1, 1 );

    for my $n ( 0 .. $size - 1 ) {
        my $d = Math::BigInt->new( $seq->[$n] );
        for my $j ( 0 .. $length - 1 ) {
            $d->badd( Math::BigInt->new( $out->[$j] )->bmul( $seq->[ $n - $j - 1 ] ) )->bmod($p);
        }
        if ( $d->is_zero ) { $shift++; next }
        my $factor
            = Math::BigInt->new($last_discrepancy)
            ->bmodpow( $p->copy->bsub(2), $p )
            ->bmul($d)
            ->bmod($p);
        my @copy = ( 1, @{$out}[ 0 .. $size - 1 ] );
        @{$work}[ $size + 1 .. 2 * $size + 1 ] = @copy;
        for my $j ( $shift - 1 .. $size - 1 ) {
            $out->[$j]
                = Math::BigInt->new( $out->[$j] )
                ->bsub( $factor->copy->bmul( $previous[ $j + 1 - $shift ] ) )
                ->bmod($p)
                ->bstr;
        }
        if ( $length <= int( $n / 2 ) ) {
            $length   = $n + 1 - $length;
            @previous = @copy;
            @{$work}[ 0 .. $size ] = @previous;
            $last_discrepancy = $d->bstr;
            $shift            = 1;
        }
        else { $shift++ }
    }
    for my $j ( 0 .. $length - 1 ) {
        $out->[$j] = Math::BigInt->new( $out->[$j] )->bneg->bmod($p)->bstr;
    }
    return $length;
}

1;

__END__

=head1 NAME

Math::RiceMath::Sequences::BerlekampMassey - shortest recurrence over GF(p)

=head1 SYNOPSIS

    use Math::RiceMath::Sequences::BerlekampMassey ();
    my @seq = ( 0, 1, 1, 2, 3, 5 );
    my @out = (0) x 6;
    my @work = (0) x 14;
    my $order = Math::RiceMath::Sequences::BerlekampMassey::berlekamp_massey( \@seq, 101, \@out, \@work );
    print $order, q{ }, join( q{ }, @out[ 0 .. $order - 1 ] ), "\n";

=head1 DESCRIPTION

This module provides shortest recurrence over GF(p).
See L<Math::RiceMath::Sequences> for input domains, results and error rules.

=head1 FUNCTIONS

=head2 berlekamp_massey(seq, p, out, work)

Takes array references and a prime u64 modulus. Checks C<p> first, then
that each sequence entry is a residue below C<p>, then output length at
least C<N>, then scratch length at least C<2*N+2>, where C<N> is the sequence
length. Throws C<InvalidInput> with the first invalid argument's name.
Returns C<L> and writes exact decimal coefficients into the first C<L>
output entries, so C<a_i = sum c_j*a_(i-j) mod p>. Empty or zero sequences
return zero. Coefficients are unique when C<2*L E<lt>= N>. Scratch is modified.
Pass separate sequence, output and scratch arrays; large integers may be strings.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

=cut
