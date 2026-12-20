package PDL::ML::A2A;

use 5.016;
use strict;
use warnings;
use PDL::ML::A2A::AgentCard;
use PDL::ML::A2A::Server;
use PDL::ML::A2A::Client;
use PDL::ML::A2A::Transport::GRPC;

our $VERSION = '0.001';

1;

__END__

=head1 NAME

PDL::ML::A2A - Pure-Perl Agent-to-Agent (A2A) protocol (JSON-RPC 2.0 and gRPC) for PDL::ML

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
