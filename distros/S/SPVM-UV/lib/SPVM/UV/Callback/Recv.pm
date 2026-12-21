package SPVM::UV::Callback::Recv;



1;

=encoding utf8

=head1 Name

SPVM::UV::Callback::Recv - Callback for UDP Receive

=head1 Description

C<UV::Callback::Recv> in L<SPVM> is the interface for the callback passed to L<uv_udp_recv_start|https://docs.libuv.org/en/v1.x/udp.html#c.uv_udp_recv_start>.

=head1 Usage

  use UV::Callback::Recv;

=head1 Interface Methods

=head2 Anonymous method

C<required method : void ($uv_udp : L<UV::Handle::UDP|SPVM::UV::Handle::UDP>, $nread : int, $buffer : mutable string, $addr : L<Sys::Socket::Sockaddr|SPVM::Sys::Socket::Sockaddr>, $flags : int);>

The callback method called when a datagram is received on the UDP handle.

See L<UV::Handle::UDP#recv_start|SPVM::UV::Handle::UDP/"recv_start"> method for usage.

=head1 Copyright & License

Copyright (c) 2026 Yuki Kimoto

MIT License
