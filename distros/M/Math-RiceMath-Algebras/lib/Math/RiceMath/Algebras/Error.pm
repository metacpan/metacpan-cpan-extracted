package Math::RiceMath::Algebras::Error;
use 5.020;
use strict;
use warnings;
use Exporter qw(import);
use overload
    q{""}    => sub { return $_[0]->message },
    fallback => 1;
our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(invalid no_value fit);
sub new { my ( $class, %fields ) = @_; return bless {%fields}, $class }

sub throw {
    my ( $class, %fields ) = @_;
    my $error = ref $class ? $class : $class->new(%fields);
    die $error;    ## no critic (ErrorHandling::RequireCarping) -- throws an error object
}
sub kind    { return 'Error' }
sub message { my ($self) = @_; return $self->kind }

sub invalid {
    my ( $name, $reason ) = @_;
    return Math::RiceMath::Algebras::Error::InvalidInput->new( name => $name, reason => $reason );
}

sub no_value {
    my ($reason) = @_;
    return Math::RiceMath::Algebras::Error::NoValue->new( reason => $reason );
}

sub fit {
    my ($value) = @_;
    return $value if defined $value;
    return no_value('the result or an intermediate value does not fit the scalar type')->throw;
}
## no critic (Modules::ProhibitMultiplePackages) -- one file holds the error classes
package Math::RiceMath::Algebras::Error::InvalidInput;
use parent -norequire, 'Math::RiceMath::Algebras::Error';
sub kind    { return 'InvalidInput' }
sub name    { my ($self) = @_; return $self->{name} }
sub message { my ($self) = @_; return "invalid input $self->{name}: $self->{reason}" }
## no critic (Modules::ProhibitMultiplePackages) -- one file holds the error classes
package Math::RiceMath::Algebras::Error::NoValue;
use parent -norequire, 'Math::RiceMath::Algebras::Error';
sub kind    { return 'NoValue' }
sub message { my ($self) = @_; return "no value: $self->{reason}" }
1;
__END__

=head1 NAME

Math::RiceMath::Algebras::Error - Rust-compatible error classes

=head1 SYNOPSIS

    use Math::RiceMath::Algebras::Error qw(no_value); print no_value("zero norm"), "\n";

=head1 DESCRIPTION

C<new> stores variant fields; C<kind>, C<message> and stringification expose the Rust variant and Display text. C<InvalidInput> adds C<name>. C<throw> dies with the object. C<invalid> and C<no_value> construct the variants; C<fit> returns a defined value or throws C<NoValue> on overflow.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 LICENSE

Copyright Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option.

=cut
