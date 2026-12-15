package Math::RiceMath::Uncertain::Error;
use strict;
use warnings;
use Carp qw(croak);
use overload '""' => 'message', fallback => 1;
my %messages = (
    InvalidStdDev           => 'standard deviation must be nonnegative and not NaN',
    DimensionMismatch       => 'covariance dimensions do not match nominal values',
    NonFiniteCovariance     => 'covariance entries must be finite',
    NotSymmetric            => 'covariance matrix is not symmetric',
    NotPositiveSemidefinite => 'covariance matrix is not positive semidefinite',
    VarIdExhausted          => 'independent input identities exhausted',
);

sub new {
    my ( $class, $kind ) = @_;
    $kind //= ( split /::/x, $class )[-1];
    return bless { kind => $kind, message => $messages{$kind} }, $class;
}
sub kind    { my ($self) = @_; return $self->{kind} }
sub message { my ($self) = @_; return $self->{message} }
sub throw   { my ( $class, @args ) = @_; croak $class->new(@args) }

@Math::RiceMath::Uncertain::UncertainError::ISA = (__PACKAGE__);

for my $kind ( keys %messages ) {
    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Set only the known variant inheritance slots.
    no strict 'refs';
    @{"Math::RiceMath::Uncertain::Error::${kind}::ISA"}
        = ('Math::RiceMath::Uncertain::UncertainError');
}
1;

=head1 NAME

Math::RiceMath::Uncertain::Error - error objects for uncertainty calculations

=head1 SYNOPSIS

    use Math::RiceMath::Uncertain qw(UncertainError);
    my $err = UncertainError()->new('InvalidStdDev');

=head1 DESCRIPTION

Defines library error objects. See L<Math::RiceMath::Uncertain/ERRORS> for fields and causes.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0

=cut
