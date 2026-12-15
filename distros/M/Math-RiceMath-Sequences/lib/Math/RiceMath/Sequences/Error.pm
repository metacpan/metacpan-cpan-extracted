package Math::RiceMath::Sequences::Error;

use strict;
use warnings;
use Carp ();

use overload
    q{""}    => sub { $_[0]->message },
    fallback => 1;

our $VERSION = 'v0.1.1';

sub new {
    my ( $class, %arg ) = @_;
    my $self = { name => $arg{name}, reason => $arg{reason} };
    return bless $self, $class;
}

sub throw {
    my ( $class, %arg ) = @_;
    return Carp::croak( $class->new(%arg) );
}

sub kind    { my ($self) = @_; return ( ref $self ) =~ /([^:]+)\z/xms ? $1 : q{} }
sub name    { my ($self) = @_; return $self->{name} }
sub reason  { my ($self) = @_; return $self->{reason} }
sub message { my ($self) = @_; return $self->kind . q{: } . $self->reason }

use Math::RiceMath::Sequences::Error::InvalidInput ();
use Math::RiceMath::Sequences::Error::Overflow     ();
use Math::RiceMath::Sequences::Error::NoValue      ();

1;

__END__

=head1 NAME

Math::RiceMath::Sequences::Error - the error classes

=head1 SYNOPSIS

    use Math::RiceMath::Sequences::Error;
    eval { Math::RiceMath::Sequences::Error::Overflow->throw( reason => 'x' ) };
    print "$@\n";    # overflow: x

=head1 DESCRIPTION

The base class has the methods C<kind>, C<name>, C<reason>, C<message> and
C<throw>. The subclasses C<InvalidInput> (fields C<name>, C<reason>),
C<Overflow> and C<NoValue> (field C<reason>) match the Rust variants. An
object gives the text of the Rust C<Display> when used as a string.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

=cut
