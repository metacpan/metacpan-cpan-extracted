package Math::RiceMath::Sequences::Combinatorial;

use strict;
use warnings;
use Exporter 'import';
use Math::BigInt;
use Math::RiceMath::Sequences::Error ();
use Math::RiceMath::Sequences::Uint  ();

our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(binomial catalan bell stirling2 stirling1);
my $TYPE   = Math::RiceMath::Sequences::Uint->u128;
my $REASON = 'the number does not fit the output type';

sub _arg {
    my ( $v, $name, $bits ) = @_;
    my $n = Math::BigInt->new( defined $v && "$v" =~ /\A\+?[0-9]+\z/xms ? "$v" : 'NaN' );
    if ( $n->is_nan || $n->is_neg || $n->bcmp( Math::BigInt->new(2)->bpow($bits) ) >= 0 ) {
        Math::RiceMath::Sequences::Error::InvalidInput->throw(
            name   => $name,
            reason => 'must be an unsigned integer in range'
        );
    }
    return $n;
}
sub _fit      { my ($v) = @_; return $TYPE->fit( $v, $REASON ) }
sub _overflow { return Math::RiceMath::Sequences::Error::Overflow->throw( reason => $REASON ) }

sub binomial {
    my ( $n, $k ) = @_;
    $n = _arg( $n, 'n', 64 );
    $k = _arg( $k, 'k', 64 );
    return '0' if $k->bcmp($n) > 0;
    my $other = $n->copy->bsub($k);
    $k = $other if $other->bcmp($k) < 0;
    my $base = $n->copy->bsub($k);
    my $r    = Math::BigInt->bone;

    for ( my $i = Math::BigInt->bone; $i->bcmp($k) <= 0; $i->binc ) {
        $r->bmul( $base->copy->badd($i) )->bdiv($i);
        $r = _fit($r);
    }
    return $r->bstr;
}

sub catalan {
    my ($n) = @_;
    $n = _arg( $n, 'n', 32 )->numify;
    _overflow() if $n > 1000;
    my $c = Math::BigInt->bone;
    for my $m ( 1 .. $n ) { $c = _fit( $c->bmul( 4 * $m - 2 )->bdiv( $m + 1 ) ) }
    return $c->bstr;
}

sub bell {
    my ($n) = @_;
    $n = _arg( $n, 'n', 32 )->numify;
    _overflow() if $n >= 64;
    my @row = ( Math::BigInt->bone );
    for my $m ( 1 .. $n - 1 ) {
        my $entry = $row[-1]->copy;
        for my $i ( 0 .. $m - 1 ) {
            my $above = $row[$i];
            $row[$i] = $entry->copy;
            $entry = _fit( $entry->badd($above) );
        }
        push @row, $entry;
    }
    return $row[-1]->bstr;
}
sub stirling2 { my ( $n, $k ) = @_; return _band( $n, $k, 0 ) }
sub stirling1 { my ( $n, $k ) = @_; return _band( $n, $k, 1 ) }

sub _band {
    my ( $n, $k, $first ) = @_;
    $n = _arg( $n, 'n', 32 )->numify;
    $k = _arg( $k, 'k', 32 )->numify;
    Math::RiceMath::Sequences::Error::InvalidInput->throw(
        name   => 'n',
        reason => 'must be at most 65535'
    ) if $n > 65_535;
    return '0'                 if $k > $n;
    return $n == 0 ? '1' : '0' if $k == 0;
    return '1'                 if !$first && $k == 1;
    my $width = $n - $k;
    _overflow() if $width >= ( $first ? 35 : 128 );
    my @work   = map { Math::BigInt->bzero } 1 .. $width;
    my $result = Math::BigInt->bone;

    for my $j ( 1 .. $k ) {
        my $previous = Math::BigInt->bone;
        for my $d ( 1 .. $width ) {
            my $coefficient = $first ? $j + $d - 1 : $j;
            $work[ $d - 1 ] = _fit( $work[ $d - 1 ]->badd( $previous->copy->bmul($coefficient) ) );
            $previous = $work[ $d - 1 ];
        }
        $result = $previous;
    }
    return $result->bstr;
}

1;

__END__

=head1 NAME

Math::RiceMath::Sequences::Combinatorial - exact combinatorial numbers

=head1 SYNOPSIS

    use Math::RiceMath::Sequences::Combinatorial ();
    print Math::RiceMath::Sequences::Combinatorial::binomial(12, 5), "\n";

=head1 DESCRIPTION

This module provides exact combinatorial numbers.
See L<Math::RiceMath::Sequences> for input domains, results and error rules.

=head1 FUNCTIONS

=head2 binomial(n, k)

The binomial coefficient, zero for C<k E<gt> n>. Both arguments are u64.

=head2 catalan(n)

The Catalan number at the u32 index C<n>, including C<C(0) = 1>.

=head2 bell(n)

The number of set partitions at the u32 index C<n>, including C<B(0) = 1>.

=head2 stirling2(n, k)

Set partitions into C<k> nonempty subsets.

=head2 stirling1(n, k)

Unsigned permutations with C<k> cycles. Both Stirling functions take u32
arguments, require C<n E<lt>= 65535>, and return zero for C<k E<gt> n>.

Results are exact decimal strings. C<Overflow> means the result exceeds
2**128-1. C<InvalidInput> names an argument outside its Rust input domain.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

=cut
