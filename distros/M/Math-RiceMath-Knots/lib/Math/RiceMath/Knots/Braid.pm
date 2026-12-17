package Math::RiceMath::Knots::Braid;

use strict;
use warnings;

use Math::RiceMath::Knots::Error;

our $VERSION = 'v0.1.2';

my $MAX_STRANDS = 16;
my $MAX_LETTERS = 64;

my $INVALID = 'Math::RiceMath::Knots::Error::InvalidInput';

sub new {
    my ( $class, $strands, $letters ) = @_;
    $letters //= [];
    if ( !defined $strands || $strands !~ m{\A\d+\z}xms || $strands < 2 || $strands > $MAX_STRANDS )
    {
        $INVALID->throw( 'strands', 'must be in 2..=MAX_STRANDS' );
    }
    if ( @{$letters} > $MAX_LETTERS ) {
        $INVALID->throw( 'letters', 'more than MAX_LETTERS letters' );
    }
    for my $l ( @{$letters} ) {
        if ( !defined $l || $l !~ m{\A-?\d+\z}xms || $l == 0 || abs $l >= $strands ) {
            $INVALID->throw( 'letters', 'each letter is +-1 ..= +-(strands - 1)' );
        }
    }
    return bless { strands => $strands + 0, len => scalar @{$letters}, letters => [ @{$letters} ] },
        $class;
}

sub strands  { my ($s) = @_; return $s->{strands} }
sub letters  { my ($s) = @_; return $s->{letters} }
sub len      { my ($s) = @_; return $s->{len} }
sub is_empty { my ($s) = @_; return $s->{len} == 0 ? 1 : 0 }

sub inverse {
    my ($self) = @_;
    my @rev = map { -$_ } reverse @{ $self->{letters} };
    return ref($self)->new( $self->{strands}, \@rev );
}

1;

__END__

=head1 NAME

Math::RiceMath::Knots::Braid - the braid word type

=head1 SYNOPSIS

    my $b = Math::RiceMath::Knots::Braid->new( 3, [ 1, -2 ] );
    my $i = $b->inverse;    # letters 2, -1

=head1 DESCRIPTION

A word in the Artin generators on 2 to 16 strands with at most 64 letters.
The fields are C<strands>, C<len> and C<letters>.

=head1 METHODS

=head2 new

C<new( $strands, \@letters )> checks the word and throws an C<InvalidInput> error
with the name C<strands> or C<letters>.

=head2 strands

The number of strands.

=head2 letters

The letters as an array reference.

=head2 len

The number of letters.

=head2 is_empty

True for the empty word.

=head2 inverse

The letters in reverse order, each negated.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0, at your option.

=cut
