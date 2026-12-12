package SimpleDNSPlus::Error::Transport;

use 5.014;
use strict;
use warnings;

use parent 'SimpleDNSPlus::Error';

our $VERSION = '4.00';

# Named as in HTTP::Request. It only clashes with the "method" keyword of the class feature,
# which this distribution cannot use.
sub method { return $_[0]{method} }    ## no critic (Subroutines::ProhibitBuiltinHomonyms)
sub url    { return $_[0]{url} }

sub _default_message { return 'No answer from the server' }

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::Error::Transport - No answer came from the server

=head1 SYNOPSIS

  if ($error->isa('SimpleDNSPlus::Error::Transport')) {
    warn 'No answer to ' . $error->method . q{ } . $error->url . "\n";
  }

=head1 DESCRIPTION

Thrown when a request got no answer from the server: the name did not resolve, the
connection was refused or broken, or the time allowed ran out. The request may or may not
have reached the server, so a change that was asked for may have been made.

It is a L<SimpleDNSPlus::Error> and has its methods too.

=head1 METHODS

=head2 method

The HTTP method of the request, such as C<GET>.

=head2 url

The address the request was sent to.

=head1 SEE ALSO

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
