package Math::RiceMath::Expmath::Error;
use 5.020;
use strict;
use warnings;
use Carp qw(croak);
use overload q{""} => 'message', fallback => 1;

sub new {
    my ( $class, %fields ) = @_;
    return bless \%fields, $class;
}

sub kind {
    my ($self) = @_;
    my ($kind) = ref($self) =~ /([^:]+)\z/xms;
    return $kind;
}
sub name   { my ($self) = @_; return $self->{name}; }
sub reason { my ($self) = @_; return $self->{reason}; }

sub message {
    my ($self) = @_;
    return $self->kind eq 'InvalidInput'
        ? "invalid input $self->{name}: $self->{reason}"
        : "no value: $self->{reason}";
}

sub throw {
    my ( $class, %fields ) = @_;
    croak $class->new(%fields);
}

package Math::RiceMath::Expmath::Error::InvalidInput;    ## no critic (Modules::ProhibitMultiplePackages) -- Variants share the authorized error module.
use parent -norequire, 'Math::RiceMath::Expmath::Error';

package Math::RiceMath::Expmath::Error::NoValue;         ## no critic (Modules::ProhibitMultiplePackages) -- Variants share the authorized error module.
use parent -norequire, 'Math::RiceMath::Expmath::Error';
1;
__END__
=head1 NAME

Math::RiceMath::Expmath::Error - Structured Rust-compatible errors

=head1 SYNOPSIS

    use Math::RiceMath::Expmath::Error;
    my $error = Math::RiceMath::Expmath::Error::InvalidInput->new(
        name => 'x', reason => 'must be finite'
    );
    print $error->message, "\n";

=head1 DESCRIPTION

C<InvalidInput> and C<NoValue> subclasses expose C<kind>, C<message>, C<reason> and (for invalid inputs) C<name>. C<new> accepts named fields; C<throw> constructs and throws the object. Stringification gives Rust Display text.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option.

=cut
