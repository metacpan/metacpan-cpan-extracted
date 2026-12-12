package SimpleDNSPlus::Error::HTTP;

use 5.014;
use strict;
use warnings;

use parent 'SimpleDNSPlus::Error';

our $VERSION = '4.00';

sub status { return $_[0]{status} }
sub body   { return $_[0]{body} }

# Named as in HTTP::Request. It only clashes with the "method" keyword of the class feature,
# which this distribution cannot use.
sub method { return $_[0]{method} }    ## no critic (Subroutines::ProhibitBuiltinHomonyms)
sub url    { return $_[0]{url} }

sub _default_message {
  my ($self) = @_;
  return defined $self->{status}
    ? "The server answered with status $self->{status}"
    : 'The server answered with an error';
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::Error::HTTP - The server answered with an error status

=head1 SYNOPSIS

  if ($error->isa('SimpleDNSPlus::Error::HTTP') && $error->status == 404) {
    warn "There is no such zone\n";
  }

=head1 DESCRIPTION

Thrown when the server answered a request with an HTTP status that means failure, such as
401 for a wrong user name or password, 404 for something that does not exist, or 400 for
data the server refuses.

It is a L<SimpleDNSPlus::Error> and has its methods too.

=head1 METHODS

=head2 status

The HTTP status code of the answer, such as C<404>.

=head2 body

The text of the answer, which is where the server explains the problem when it does. It may
be empty.

=head2 method

The HTTP method of the request, such as C<GET>.

=head2 url

The address the request was sent to.

=head1 SEE ALSO

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
