package Math::RiceMath::Sequences::Uint;

use strict;
use warnings;

use Math::BigInt                     ();
use Math::RiceMath::Sequences::Error ();

our $VERSION = 'v0.1.1';

sub new {
    my ( $class, $bits ) = @_;
    my $max = Math::BigInt->new(2)->bpow($bits)->bsub(1);
    return bless { BITS => $bits, MAX_U128 => $max }, $class;
}

sub u64  { my ($class) = @_; return $class->new(64) }
sub u128 { my ($class) = @_; return $class->new(128) }

sub bits     { my ($self) = @_; return $self->{BITS} }
sub max_u128 { my ($self) = @_; return $self->{MAX_U128}->copy }

sub from_u128 {
    my ( $self, $v ) = @_;
    my $n = Math::BigInt->new("$v");
    return if $n->is_nan || $n->is_neg || $n->bcmp( $self->{MAX_U128} ) > 0;
    return $n;
}

sub to_u128 { my ( $self, $v ) = @_; return Math::BigInt->new("$v") }

sub fit {
    my ( $self, $v, $reason ) = @_;
    my $n = $self->from_u128($v);
    Math::RiceMath::Sequences::Error::Overflow->throw( reason => $reason ) if !defined $n;
    return $n;
}

1;

__END__

=head1 NAME

Math::RiceMath::Sequences::Uint - the output types u64 and u128

=head1 SYNOPSIS

    use Math::RiceMath::Sequences::Uint ();
    my $t = Math::RiceMath::Sequences::Uint->u64;
    my $v = $t->fit( '18446744073709551615', 'r' );

=head1 DESCRIPTION

A hash based class with the fields C<BITS> and C<MAX_U128>. C<from_u128>
returns a L<Math::BigInt> or undef when the value does not fit. C<fit> throws
C<Overflow> instead.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

=cut
