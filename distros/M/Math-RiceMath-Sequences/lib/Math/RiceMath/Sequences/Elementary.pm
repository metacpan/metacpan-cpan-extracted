package Math::RiceMath::Sequences::Elementary;

use strict;
use warnings;
use Exporter 'import';
use Math::BigInt;
use Math::RiceMath::Sequences::Error ();
use Math::RiceMath::Sequences::Uint  ();
our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(factorial double_factorial subfactorial polygonal pyramidal polygonal_index);
my $TYPE = Math::RiceMath::Sequences::Uint->u128;
sub _fit { my ($v) = @_; return $TYPE->fit( $v, 'the term does not fit the output type' ) }

sub _arg {
    my ( $v, $name, $bits ) = @_;
    my $n = Math::BigInt->new( defined $v && "$v" =~ /\A\+?[0-9]+\z/xms ? "$v" : 'NaN' );
    Math::RiceMath::Sequences::Error::InvalidInput->throw(
        name   => $name,
        reason => 'unsigned integer required'
    ) if $n->is_nan || $n->is_neg || $n->bcmp( Math::BigInt->new(2)->bpow($bits) ) >= 0;
    return $n;
}

# Multiply in ascending order, checking the product before the derangement correction.
sub _product {
    my ( $n, $step, $derange ) = @_;
    $n = _arg( $n, 'n', 32 )->numify;
    my $v = Math::BigInt->bone;
    for ( my $k = $step == 2 ? 2 - $n % 2 : 1; $k <= $n; $k += $step ) {
        $v = _fit( $v->bmul($k) );
        $v = _fit( $v->badd( $k % 2 ? -1 : 1 ) ) if $derange;
    }
    return $v->bstr;
}
sub factorial        { my ($n) = @_; return _product( $n, 1, 0 ) }
sub double_factorial { my ($n) = @_; return _product( $n, 2, 0 ) }
sub subfactorial     { my ($n) = @_; return _product( $n, 1, 1 ) }

sub _sides {
    my ($s) = @_;
    $s = _arg( $s, 's', 32 );
    Math::RiceMath::Sequences::Error::InvalidInput->throw(
        name   => 's',
        reason => 'must be at least 3'
    ) if $s->bcmp(3) < 0;
    return $s;
}

sub polygonal {
    my ( $s, $n ) = @_;
    $s = _sides($s);
    $n = _arg( $n, 'n', 64 );
    return _fit( $n->copy->bdec->bmul($n)->bdiv(2)->bmul( $s->bsub(2) )->badd($n) )->bstr;
}

sub pyramidal {
    my ( $s, $n ) = @_;
    $s = _sides($s);
    $n = _arg( $n, 'n', 64 );
    my $base   = $n->copy->binc->bmul($n)->bdiv(2);
    my $triple = $n->copy->binc->bmul($n)->bmul( $n->copy->bdec )->bdiv(6);
    return _fit( $triple->bmul( $s->bsub(2) )->badd($base) )->bstr;
}

sub polygonal_index {
    my ( $s, $x ) = @_;
    $s = _sides($s);
    $x = _arg( $x, 'x', 64 );
    return '0' if $x->is_zero;
    my $offset = $s->copy->bsub(4);
    my $den    = $s->copy->bsub(2)->bmul(2);
    my $d      = $offset->copy->bpow(2)->badd( $den->copy->bmul(4)->bmul($x) );
    my $r      = $d->copy->bsqrt;
    return if $r->copy->bmul($r)->bcmp($d) != 0;
    my $num = $r->badd($offset);
    return if !$num->copy->bmod($den)->is_zero;
    return $num->bdiv($den)->bstr;
}
1;

__END__

=head1 NAME

Math::RiceMath::Sequences::Elementary - factorial and figurate numbers

=head1 SYNOPSIS

    use Math::RiceMath::Sequences::Elementary ();
    print Math::RiceMath::Sequences::Elementary::factorial(10), "\n";

=head1 DESCRIPTION

This module provides factorial and figurate numbers.
See L<Math::RiceMath::Sequences> for input domains, results and error rules.

=head1 FUNCTIONS

C<factorial(n)>, C<double_factorial(n)> and C<subfactorial(n)> take u32 indices. Empty products and the empty derangement count are one. C<polygonal(s, n)> computes a layer and C<pyramidal(s, n)> sums layers through the u64 index C<n>. C<polygonal_index(s, x)> returns the index of a u64 value, or undef for a nonmember. Zero has index zero. Sides C<s> must be a u32 of at least three, checked before arithmetic. Results are exact decimal strings; results above 2**128-1 throw C<Overflow>. Arguments outside their unsigned domain throw C<InvalidInput>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

=cut
