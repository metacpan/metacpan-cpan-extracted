package Math::RiceMath::Helmholtz::Error;
use strict;
use warnings;
use Carp qw(croak);
use overload q{""} => 'message', fallback => 1;
sub throw { my ( $class, %fields ) = @_; croak bless \%fields, $class; }

sub message {
    my ($self) = @_;
    return $self->{message} // join q{: }, $self->{kind_name}, $self->{field}, $self->{reason};
}
sub status    { my ($self) = @_; return $self->{status}; }
sub kind      { my ($self) = @_; return $self->{kind}; }
sub kind_name { my ($self) = @_; return $self->{kind_name}; }
## no critic (Subroutines::ProhibitBuiltinHomonyms) -- Match the C detail field accessor.
sub field    { my ($self) = @_; return $self->{field}; }
sub reason   { my ($self) = @_; return $self->{reason}; }
sub position { my ($self) = @_; return $self->{position}; }
sub expected { my ($self) = @_; return $self->{expected}; }
sub found    { my ($self) = @_; return $self->{found}; }
## no critic (Subroutines::ProhibitBuiltinHomonyms) -- Match the C detail index accessor.
sub index          { my ($self) = @_; return $self->{index}; }
sub expected_value { my ($self) = @_; return $self->{expected_value}; }
sub found_value    { my ($self) = @_; return $self->{found_value}; }

for my $name (qw(InvalidInput NoValue NoConvergence NullPointer Panic UnknownError LibraryNotFound))
{
    my $class = __PACKAGE__ . q{::} . $name;
    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Register the fixed exception subclasses in this file.
    no strict 'refs';
    @{ $class . '::ISA' } = (__PACKAGE__);
}
1;
__END__
=head1 NAME

Math::RiceMath::Helmholtz::Error - Structured C library errors

=head1 DESCRIPTION

Exceptions inherit from this class and stringify to their message. Accessors are
C<status>, C<kind>, C<kind_name>, C<field>, C<reason> and zero-based C<position>
(undefined when absent). Numeric C<expected>, C<found>, C<index>,
C<expected_value> and C<found_value> are undefined unless the C detail set bit
is present. C<throw> takes named fields. Each call owns its detail record.

Subclasses are C<InvalidInput>, C<NoValue>, C<NoConvergence>, C<NullPointer>,
C<Panic>, C<UnknownError> and C<LibraryNotFound> under this package.

=cut
