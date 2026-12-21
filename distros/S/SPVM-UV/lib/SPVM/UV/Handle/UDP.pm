package SPVM::UV::Handle::UDP;



1;

=encoding utf8

=head1 Name

SPVM::UV::Handle::UDP - UDP Handle for libuv

=head1 Description

C<UV::Handle::UDP> in L<SPVM> represents the UDP handle for L<libuv|https://libuv.org/>, corresponding to the C<uv_udp_t> structure.

=head1 Super Class

L<UV::Handle|SPVM::UV::Handle>

=head1 Usage

  use UV::Handle::UDP;
  
  my $udp = UV::Handle::UDP->new;

=head1 Class Methods

=head2 new

C<static method new : L<UV::Handle::UDP|SPVM::UV::Handle::UDP> ();>

Creates a new L<UV::Handle::UDP|SPVM::UV::Handle::UDP> object, and returns it.

=head1 Fields

=head2 recv_buffer

C<has recv_buffer : mutable string;>

The buffer used to receive datagrams.

=head2 recv_cb

C<has recv_cb : L<UV::Callback::Recv|SPVM::UV::Callback::Recv>;>

The callback called when a datagram is received.

=head1 Instance Methods

=head2 open

C<method open : void ($fd : int);>

Associates an existing file descriptor C<$fd> with the UDP handle.

This method calls the L<uv_udp_open|https://docs.libuv.org/en/v1.x/udp.html#c.uv_udp_open> function.

Exceptions:

If uv_udp_open fails, an exception is thrown.

=head2 send

C<method send : L<UV::Request::Send|SPVM::UV::Request::Send> ($data : string, $addr : L<Sys::Socket::Sockaddr|SPVM::Sys::Socket::Sockaddr>, $send_cb : L<UV::Callback::Send|SPVM::UV::Callback::Send>);>

Sends a datagram over the UDP handle using L<uv_udp_send|https://docs.libuv.org/en/v1.x/udp.html#c.uv_udp_send>.

Exceptions:

If uv_udp_send fails, an exception is thrown.

=head2 recv_start

C<method recv_start : void ($recv_cb : L<UV::Callback::Recv|SPVM::UV::Callback::Recv>);>

Prepares for receiving data using L<uv_udp_recv_start|https://docs.libuv.org/en/v1.x/udp.html#c.uv_udp_recv_start>.

Exceptions:

If uv_udp_recv_start fails, an exception is thrown.

=head2 recv_stop

C<method recv_stop : void ();>

Stops listening for incoming datagrams using L<uv_udp_recv_stop|https://docs.libuv.org/en/v1.x/udp.html#c.uv_udp_recv_stop>.

Exceptions:

If uv_udp_recv_stop fails, an exception is thrown.

=head2 connect

C<method connect : void ($addr : L<Sys::Socket::Sockaddr|SPVM::Sys::Socket::Sockaddr>);>

Associates the UDP handle with a remote address C<$addr> using L<uv_udp_connect|https://docs.libuv.org/en/v1.x/udp.html#c.uv_udp_connect>.

Exceptions:

If uv_udp_connect fails, an exception is thrown.

=head1 Copyright & License

Copyright (c) 2026 Yuki Kimoto

MIT License
