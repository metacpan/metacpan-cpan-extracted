package Math::RiceMath::EllipticModular::Error;

use 5.020;
use strict;
use warnings;
## no critic (Subroutines::RequireArgUnpacking) -- one-line accessors read $_[0] directly
## no critic (Modules::ProhibitMultiplePackages) -- subclasses are one-line stubs of the base class
use Carp         qw(croak);
use Scalar::Util qw(blessed);

use overload
    q{""}    => \&to_string,
    'bool'   => sub {1},
    fallback => 1;

our $VERSION = 'v0.1.1';

my %TEXT = (
    InvalidInput  => sub {"invalid input $_[0]{name}: $_[0]{reason}"},
    Unsupported   => sub {"unsupported input $_[0]{name}: $_[0]{reason}"},
    NoValue       => sub {"no value: $_[0]{reason}"},
    NoConvergence => sub {"no convergence: $_[0]{reason}"},
);

sub new {
    my ( $class, %field ) = @_;
    my $self = bless {%field}, $class;
    $self->{kind} //= ( split /::/x, $class )[-1];
    $self->{message} = $TEXT{ $self->{kind} } ? $TEXT{ $self->{kind} }->($self) : q{};
    return $self;
}

sub throw {
    my ( $class, %field ) = @_;
    croak $class->new(%field);
}

sub kind    { return $_[0]{kind} }
sub message { return $_[0]{message} }
sub name    { return $_[0]{name} }
sub reason  { return $_[0]{reason} }

sub to_string { return $_[0]{message} }

sub is_error {
    my ( $class, $value ) = @_;
    return blessed($value) && $value->isa(__PACKAGE__) ? 1 : 0;
}

package Math::RiceMath::EllipticModular::Error::InvalidInput;
use parent -norequire, 'Math::RiceMath::EllipticModular::Error';

package Math::RiceMath::EllipticModular::Error::Unsupported;
use parent -norequire, 'Math::RiceMath::EllipticModular::Error';

package Math::RiceMath::EllipticModular::Error::NoValue;
use parent -norequire, 'Math::RiceMath::EllipticModular::Error';

package Math::RiceMath::EllipticModular::Error::NoConvergence;
use parent -norequire, 'Math::RiceMath::EllipticModular::Error';

1;

__END__

=head1 NAME

Math::RiceMath::EllipticModular::Error - Error classes of the elliptic and modular functions

=head1 SYNOPSIS

    use Math::RiceMath::EllipticModular::Error ();
    eval { Math::RiceMath::EllipticModular::Error::InvalidInput->throw(
        name => 'm', reason => 'm is NaN' ); 1 } or print "$@";

=head1 DESCRIPTION

The base class holds C<kind>, C<message> and the fields of the Rust variant (C<name> and
C<reason>). An object stringifies to the text of the Rust C<Display>. The subclasses are
C<InvalidInput>, C<Unsupported>, C<NoValue> and C<NoConvergence>.

=head1 METHODS

=head2 new

Builds an error from the named fields.

=head2 throw

Builds an error and dies with it.

=head2 kind

The name of the variant.

=head2 message

The text of the Rust C<Display>.

=head2 name

The name of the input (C<InvalidInput> and C<Unsupported>).

=head2 reason

What is wrong.

=head2 to_string

The same as C<message>.

=head2 is_error

True when the value is an object of this error class.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright Kevin J. Rice.

Licensed under MIT OR Apache-2.0, at your option.

=cut
