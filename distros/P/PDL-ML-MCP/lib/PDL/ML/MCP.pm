package PDL::ML::MCP;

use 5.016;
use strict;
use warnings;

our $VERSION = '0.002';

1;

__END__

=head1 NAME

PDL::ML::MCP - Model Context Protocol (MCP) server, client, and gRPC transport for PDL::ML

=head1 SYNOPSIS

    use PDL::ML::MCP::Server;
    use PDL::ML::MCP::Client;
    use PDL::ML::MCP::Transport::GRPC;

=head1 DESCRIPTION

Top-level namespace package for the C<PDL-ML-MCP> distribution. See
L<PDL::ML::MCP::Server>, L<PDL::ML::MCP::Client>, and
L<PDL::ML::MCP::Transport::GRPC> for the public API.

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
