package Math::RiceMath::Sequences::Transform;

use strict;
use warnings;
use Exporter 'import';
use Math::BigInt;
use Math::RiceMath::Sequences::Error ();
our $VERSION = 'v0.1.1';
our @EXPORT_OK
    = qw(binomial_transform inverse_binomial_transform mobius_transform inverse_mobius_transform);
my $MIN = Math::BigInt->new(2)->bpow(127)->bneg;
my $MAX = $MIN->copy->bneg->bdec;

sub _mu {
    my ($n) = @_;
    my $sign = 1;
    for ( my $p = 2; $p * $p <= $n; $p++ ) {
        next if $n % $p;
        $n /= $p;
        return 0 if $n % $p == 0;
        $sign = -$sign;
    }
    return $n > 1 ? -$sign : $sign;
}

sub _check {
    my ($v) = @_;
    Math::RiceMath::Sequences::Error::Overflow->throw(
        reason => 'a term or a partial sum does not fit i128' )
        if $v->bcmp($MIN) < 0 || $v->bcmp($MAX) > 0;
    return $v;
}

sub _write {
    my ( $a, $out, $binomial, $inverse ) = @_;
    Math::RiceMath::Sequences::Error::InvalidInput->throw(
        name   => 'a',
        reason => 'more than 128 terms'
    ) if $binomial && @{$a} > 128;
    Math::RiceMath::Sequences::Error::InvalidInput->throw(
        name   => 'out',
        reason => 'buffer too short'
    ) if @{$out} < @{$a};
    for my $n ( 0 .. $#{$a} ) {
        my $sum   = Math::BigInt->bzero;
        my $coeff = Math::BigInt->bone;
        for my $k ( 0 .. $n ) {
            my $sign = 1;
            if ($binomial) { $sign = -1 if $inverse && ( $n - $k ) % 2 }
            else {
                next if ( $n + 1 ) % ( $k + 1 );
                $sign = _mu( ( $n + 1 ) / ( $k + 1 ) )
                    if !$inverse;
            }
            next if !$sign;
            my $term = _check( Math::BigInt->new("$a->[$k]")->bmul($coeff) );
            _check( $term->bneg ) if $sign < 0;
            _check( $sum->badd($term) );
            $coeff->bmul( $n - $k )->bdiv( $k + 1 ) if $binomial && $k < $n;
        }
        $out->[$n] = $sum->bstr;
    }
    return;
}
sub binomial_transform         { my ( $a, $out ) = @_; return _write( $a, $out, 1, 0 ) }
sub inverse_binomial_transform { my ( $a, $out ) = @_; return _write( $a, $out, 1, 1 ) }
sub mobius_transform           { my ( $a, $out ) = @_; return _write( $a, $out, 0, 0 ) }
sub inverse_mobius_transform   { my ( $a, $out ) = @_; return _write( $a, $out, 0, 1 ) }
1;

__END__

=head1 NAME

Math::RiceMath::Sequences::Transform - binomial and divisor transforms

=head1 SYNOPSIS

    use Math::RiceMath::Sequences::Transform ();
    my @out = (0) x 4;
    Math::RiceMath::Sequences::Transform::binomial_transform( [ 1, 1, 1, 1 ], \@out );
    print join( q{ }, @out ), "\n";

=head1 DESCRIPTION

This module provides binomial and divisor transforms.
See L<Math::RiceMath::Sequences> for input domains, results and error rules.

=head1 FUNCTIONS

C<binomial_transform(a, out)> and C<inverse_binomial_transform(a, out)>
use zero-based indices and refuse more than 128 terms (C<InvalidInput:a>).
C<mobius_transform(a, out)> applies Moebius weights over ascending divisors;
C<inverse_mobius_transform(a, out)> sums over ascending divisors, starting
at index one mathematically. All arguments are disjoint array references
of i128 integers; short outputs throw C<InvalidInput:out>. Products,
negations and partial sums are checked in Rust order, throwing C<Overflow>.
Only the input-length prefix is written as exact decimal strings.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

=cut
