package Math::RiceMath::Algebras::Signature;
use 5.020;
use strict;
use warnings;
use Math::RiceMath::Algebras::Error qw(invalid);
our $VERSION = 'v0.1.2';
sub MAX_LEVELS { return 6 }
sub MAX_DIM    { return 64 }

sub new {
    my ( $class, $gammas ) = @_;
    invalid( 'gammas', 'at most MAX_LEVELS (6) values' )->throw
        if ref $gammas ne 'ARRAY' || @{$gammas} > MAX_LEVELS();
    for my $g ( @{$gammas} ) {
        invalid( 'gammas', 'each value must be -1, 0 or 1' )->throw
            if !defined $g || $g !~ /\A(?:-1|0|1)\z/xms;
    }
    return bless {
        gammas => [ @{$gammas}, (0) x ( MAX_LEVELS() - @{$gammas} ) ],
        levels => scalar @{$gammas}
    }, $class;
}

sub standard {
    my ( $class, $levels ) = @_;
    invalid( 'levels', 'at most MAX_LEVELS (6)' )->throw
        if !defined $levels || $levels !~ /\A[0-6]\z/xms;
    return $class->new( [ (-1) x $levels ] );
}
sub gammas { my ($self) = @_; return [ @{ $self->{gammas} }[ 0 .. $self->{levels} - 1 ] ] }
sub levels { my ($self) = @_; return $self->{levels} }
sub dim    { my ($self) = @_; return 1 << $self->{levels} }

sub gamma {
    my ( $self, $k ) = @_;
    return $k >= 1 && $k <= $self->{levels} ? $self->{gammas}[ $k - 1 ] : 0;
}

sub weight {
    my ( $self, $i ) = @_;
    my $w = 1;
    for my $k ( 1 .. $self->{levels} ) { $w *= -$self->gamma($k) if $i & ( 1 << ( $k - 1 ) ) }
    return $w;
}
sub REAL             { return __PACKAGE__->standard(0) }
sub COMPLEX          { return __PACKAGE__->standard(1) }
sub QUATERNION       { return __PACKAGE__->standard(2) }
sub OCTONION         { return __PACKAGE__->standard(3) }
sub SEDENION         { return __PACKAGE__->standard(4) }
sub SPLIT_COMPLEX    { return __PACKAGE__->new( [1] ) }
sub DUAL             { return __PACKAGE__->new( [0] ) }
sub SPLIT_QUATERNION { return __PACKAGE__->new( [ -1, 1 ] ) }
sub SPLIT_OCTONION   { return __PACKAGE__->new( [ -1, -1, 1 ] ) }
1;
__END__

=head1 NAME

Math::RiceMath::Algebras::Signature - Cayley-Dickson doubling parameters

=head1 SYNOPSIS

    use Math::RiceMath::Algebras::Signature (); my $q = Math::RiceMath::Algebras::Signature->QUATERNION;
    print $q->dim, "\n";

=head1 DESCRIPTION

C<new(\@gammas)> copies up to C<MAX_LEVELS> (six) values, each -1, 0 or 1. C<standard($levels)> selects all -1. Invalid inputs throw C<InvalidInput>. C<gammas> returns a copy; C<levels> counts doublings; C<dim> is 2**levels, up to C<MAX_DIM> (64). C<gamma($k)> reads a one-based level (zero outside); C<weight($i)> gives the product of negative gammas over set bits of i. C<REAL>, C<COMPLEX>, C<QUATERNION>, C<OCTONION>, C<SEDENION>, C<SPLIT_COMPLEX>, C<DUAL>, C<SPLIT_QUATERNION> and C<SPLIT_OCTONION> construct the corresponding named signatures.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 LICENSE

Copyright Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option.

=cut
