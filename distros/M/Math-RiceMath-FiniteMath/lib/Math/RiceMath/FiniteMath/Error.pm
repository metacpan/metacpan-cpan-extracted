package Math::RiceMath::FiniteMath::Error;

use strict;
use warnings;
use Carp ();

our $VERSION = 'v0.1.2';

use overload
    q{""}    => sub { $_[0]->message },
    fallback => 1;

# The field names of each subclass, in the order of the Rust variant.
my %FIELDS = (
    InvalidInput   => [qw(name reason)],
    LengthMismatch => [qw(name expected found)],
    Singular       => [],
    NoValue        => [qw(reason)],
    NoSolution     => [qw(reason)],
);

sub new {
    my ( $class, %args ) = @_;
    my $self = bless {%args}, $class;
    return $self;
}

sub throw {
    my ( $class, %args ) = @_;
    my $self = ref $class ? $class : $class->new(%args);
    Carp::croak($self);
}

sub kind {
    my ($self) = @_;
    my $class = ref $self || $self;
    $class =~ s{\A.*::}{}msx;
    return $class;
}

sub message {
    my ($self) = @_;
    my $kind = $self->kind;
    if ( $kind eq 'InvalidInput' ) {
        return "invalid input $self->{name}: $self->{reason}";
    }
    if ( $kind eq 'LengthMismatch' ) {
        return "slice $self->{name} has length $self->{found}, "
            . "the dimensions need $self->{expected}";
    }
    return 'the matrix is singular'       if $kind eq 'Singular';
    return "no value: $self->{reason}"    if $kind eq 'NoValue';
    return "no solution: $self->{reason}" if $kind eq 'NoSolution';
    return 'error';
}

for my $sub ( sort keys %FIELDS ) {
    my $pkg = "Math::RiceMath::FiniteMath::Error::$sub";
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- builds the subclasses
    @{"${pkg}::ISA"}     = ('Math::RiceMath::FiniteMath::Error');
    *{"${pkg}::VERSION"} = \$VERSION;
}

1;

__END__

=head1 NAME

Math::RiceMath::FiniteMath::Error - the error classes of the finite-math port

=head1 SYNOPSIS

    use Math::RiceMath::FiniteMath::Error ();

=head1 DESCRIPTION

The base error class and its five subclasses: C<InvalidInput>, C<LengthMismatch>, C<Singular>, C<NoValue> and C<NoSolution>. C<new(%fields)> creates an object. C<throw(%fields)> dies with that object. C<kind> gives the variant name. C<message> and string conversion give the error text. See L<Math::RiceMath::FiniteMath/FUNCTIONS> for call forms, input limits, results and examples. See L<Math::RiceMath::FiniteMath/ERRORS> for error classes, fields and methods.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0.

=cut
