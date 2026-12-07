package Linux::Event::WebSocket;
use v5.36;
use strict;
use warnings;

our $VERSION = '0.004';

1;

__END__

=head1 NAME

Linux::Event::WebSocket - WebSocket client and server for Linux::Event

=head1 SYNOPSIS

    use Linux::Event::WebSocket::Server;
    use Linux::Event::WebSocket::Client;

=head1 DESCRIPTION

C<Linux::Event::WebSocket> provides callback-first WebSocket client and server
support on top of Linux::Event.

Linux::Event owns the live socket, TLS transport, ordered byte buffering,
backpressure, and protocol transition. Unblock::HTTP1 owns the opening
HTTP/1.1 Upgrade exchange, independently of Linux::Event::HTTP. Private modules in this distribution own RFC 6455
handshake validation, framing, masking, fragmentation, text validation, and
control semantics.

The production frame/message path uses a small vendored C protocol core through
a private XS adapter. No external WebSocket C library is required at install
time. Linux::Event still owns the socket and event loop; the native code is
limited to WebSocket-specific protocol work.

The protocol engine is intentionally kept behind private classes so it can
evolve without changing the public Linux::Event API.

=head1 STATUS

Version 0.003 uses the standalone Unblock::HTTP1 opening handshake
and works alongside Linux::Event::HTTP 0.004 without its removed classes.
Applications use the same public WebSocket client/server API.

=head1 LICENSE

Copyright (C) 2026 Joshua S. Day.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

Perl 5 is distributed under either the GNU General Public License or
the Artistic License. The complete license texts are available with
the Perl 5 source distribution and at https://dev.perl.org/licenses/.

The vendored bq_websocket code is distributed under the MIT license
as described in vendor/bq_websocket/LICENSE. Its original copyright
and license notices remain in place.

=cut
