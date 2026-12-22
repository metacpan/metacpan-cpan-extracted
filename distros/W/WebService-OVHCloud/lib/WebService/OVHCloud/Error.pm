package WebService::OVHCloud::Error;
$WebService::OVHCloud::Error::VERSION = '0.001';
use v5.38;
use Object::Pad;

# ABSTRACT: Exception thrown by WebService::OVHCloud on API errors
# VERSION

class WebService::OVHCloud::Error 0.001;

use overload '""' => sub ($self, @) { $self->as_string }, fallback => 1;

field $code     :param :reader = undef;   # HTTP status, undef if there was no response
field $method   :param :reader;
field $path     :param :reader;
field $class    :param :reader = undef;   # OVH error class, e.g. Client::Forbidden
field $message  :param :reader = '';
field $query_id :param :reader = undef;   # X-Ovh-QueryID, useful for OVH support

method throw { die $self }

method as_string {
    sprintf "OVH %s %s -> %s%s: %s%s\n", $method, $path,
        (defined $code ? "HTTP $code" : 'connection error'),
        ($class ? " [$class]" : ''), $message,
        ($query_id ? " (QueryID $query_id)" : '');
}

method is_not_found        { ($code // 0) == 404 }
method is_forbidden        { ($code // 0) == 403 }
method is_connection_error { !defined $code }

1;

__END__

=head1 NAME

WebService::OVHCloud::Error - Exception thrown by WebService::OVHCloud on API errors

=head1 SYNOPSIS

  use Scalar::Util 'blessed';
  my $ok = eval { $ovh->get('/me'); 1 };
  if (!$ok && blessed $@ && $@->isa('WebService::OVHCloud::Error')) {
      warn $@->message if $@->is_forbidden;
  }

=head1 DESCRIPTION

Error object for a failed call. It stringifies to a single readable line.

=head1 METHODS

=head2 code

HTTP status, or C<undef> if no response was received.

=head2 method, path

The request that failed.

=head2 class

OVH error class, such as C<Client::Forbidden>, if there is one.

=head2 message

Error message from OVH, or the HTTP or network error.

=head2 query_id

Value of C<X-Ovh-QueryID>, useful when contacting OVH support.

=head2 is_not_found, is_forbidden

True for HTTP 404 and 403.

=head2 is_connection_error

True if no response was received, for example on a timeout or a refused
connection. The request may still have reached OVH.

=head2 throw

Dies with the object.

=head2 as_string

The text used when the object is stringified.

=head1 AUTHOR

SeHarrys <listas@nurmol.com>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by SeHarrys.

This is free software, licensed under The Artistic License 2.0 (GPL Compatible).

=cut
