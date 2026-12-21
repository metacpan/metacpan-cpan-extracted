package SPVM::UV::Request::Send;



1;

=encoding utf8

=head1 Name

SPVM::UV::Request::Send - Send Request for libuv

=head1 Description

C<UV::Request::Send> in L<SPVM> represents the UDP send request for L<libuv|https://libuv.org/>, corresponding to the C<uv_udp_send_t> structure.

=head1 Super Class

L<UV::Request|SPVM::UV::Request>.

=head1 Usage

  use UV::Request::Send;
  
  my $req_send = UV::Request::Send->new;

=head1 Fields

=head2 send_cb

C<has send_cb : ro L<UV::Callback::Send|SPVM::UV::Callback::Send>;>

The callback called when the send request has completed.

=head2 send_buffer

C<has send_buffer : ro string;>

The buffer associated with the send request.

=head1 Class Methods

=head2 new

C<static method new : L<UV::Request::Send|SPVM::UV::Request::Send> ();>

Creates a new L<UV::Request::Send|SPVM::UV::Request::Send> object, and returns it.

=head1 Instance Methods

=head2 send

C<method send : void ($uv_udp : L<UV::Handle::UDP|SPVM::UV::Handle::UDP>, $buffer : string, $buffer_length : int, $addr : L<Sys::Socket::Sockaddr|SPVM::Sys::Socket::Sockaddr>, $cb : L<UV::Callback::Send|SPVM::UV::Callback::Send>, $buffer_offset : int = 0);>

Sends data from C<$buffer> with length C<$buffer_length> and offset C<$buffer_offset> to C<$addr> over the UDP handle C<$uv_udp>.

The callback C<$cb> is stored in L</"send_cb"> field. The buffer C<$buffer> is stored in L</"send_buffer"> field.

The callback C<$cb> is invoked when the send operation completes. After the callback is invoked, the callback in L</"send_cb"> field and the buffer in L</"send_buffer"> field are set to C<undef>.

Exceptions:

If C<$uv_udp> is not defined, an exception is thrown.

If C<$buffer> is not defined, an exception is thrown.

If C<$buffer_length> is negative, an exception is thrown.

If C<$buffer_offset + $buffer_length> is greater than the length of C<$buffer>, an exception is thrown.

If C<$cb> is not defined, an exception is thrown.

If C<uv_udp_send> fails, an exception is thrown.

If the loop of C<$uv_udp> is not defined, an exception is thrown.

=head1 Copyright & License

Copyright (c) 2026 Yuki Kimoto

MIT License
