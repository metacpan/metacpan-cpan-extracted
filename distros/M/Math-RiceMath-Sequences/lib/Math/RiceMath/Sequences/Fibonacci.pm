package Math::RiceMath::Sequences::Fibonacci;

use strict;
use warnings;
use Exporter 'import';
use Math::BigInt;
use Math::RiceMath::Sequences::Uint  ();
use Math::RiceMath::Sequences::Error ();
my $TYPE = Math::RiceMath::Sequences::Uint->u128;
sub _fit { my ($v) = @_; return $TYPE->fit( $v, 'the term does not fit the output type' ) }

sub _arg {
    my ( $v, $name, $bits ) = @_;
    my $n
        = defined $v && "$v" =~ /\A\+?[0-9]+\z/xms
        ? Math::RiceMath::Sequences::Uint->new($bits)->from_u128($v)
        : undef;
    Math::RiceMath::Sequences::Error::InvalidInput->throw(
        name   => $name,
        reason => 'unsigned integer required'
    ) if !defined $n;
    return $n;
}
our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(fibonacci lucas fibonacci_into fibonacci_index);

sub _term {
    my ( $n, $first ) = @_;
    $n = _arg( $n, 'n', 32 )->numify;
    my ( $previous, $current ) = ( Math::BigInt->new($first), Math::BigInt->bone );
    return $previous->bstr if !$n;
    for ( my $i = 1; $i < $n; $i++ ) {
        ( $previous, $current ) = ( $current, _fit( $previous->copy->badd($current) ) );
    }
    return $current->bstr;
}
sub fibonacci { my ($n) = @_; return _term( $n, 0 ) }
sub lucas     { my ($n) = @_; return _term( $n, 2 ) }

sub fibonacci_into {
    my ($out) = @_;
    my ( $previous, $current ) = ( Math::BigInt->bzero, Math::BigInt->bone );
    for my $slot ( @{$out} ) {
        $slot = _fit($previous)->bstr;
        ( $previous, $current ) = ( $current, $previous->copy->badd($current) );
    }
    return;
}

sub fibonacci_index {
    my ($x) = @_;
    $x = _arg( $x, 'x', 128 );
    my ( $previous, $current, $n ) = ( Math::BigInt->bzero, Math::BigInt->bone, 0 );
    while ( $previous->bcmp($x) <= 0 ) {
        return $n if $previous->bcmp($x) == 0;
        ( $previous, $current ) = ( $current, $previous->copy->badd($current) );
        $n++;
    }
    return;
}
1;

__END__

=head1 NAME

Math::RiceMath::Sequences::Fibonacci - exact Fibonacci and Lucas numbers

=head1 SYNOPSIS

    use Math::RiceMath::Sequences::Fibonacci ();
    print Math::RiceMath::Sequences::Fibonacci::fibonacci(20), "\n";

=head1 DESCRIPTION

This module provides exact Fibonacci and Lucas numbers.
See L<Math::RiceMath::Sequences> for input domains, results and error rules.

=head1 FUNCTIONS

C<fibonacci(n)> and C<lucas(n)> take u32 indices and return exact decimal strings, starting at (0, 1) and (2, 1) respectively. C<fibonacci_into(out)> fills an array reference from F(0); an empty array succeeds. A term above 2**128-1 throws C<Overflow>. C<fibonacci_index(x)> takes a u128 value and returns its first index, or undef for a nonmember; one has index one. Out of range arguments throw C<InvalidInput>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

=cut
