package Test::FreePort;
# ABSTRACT: Ask the kernel for a free TCP port on 127.0.0.1

# Returns a port nothing listens on: bound, then closed again. For tests that
# point an endpoint at a dead address (connection refused), not for a server to
# bind (another process could take the port in between). karr k435; was copied
# into five test files.

use strict;
use warnings;

use Exporter 'import';
use IO::Socket::INET;

our @EXPORT_OK = qw( free_port );

sub free_port {
  my $socket = IO::Socket::INET->new( Listen => 1, LocalAddr => '127.0.0.1', LocalPort => 0 ) or die $!;
  my $port = $socket->sockport;
  close $socket;
  return $port;
}

1;
