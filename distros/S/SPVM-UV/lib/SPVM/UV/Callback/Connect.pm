package SPVM::UV::Callback::Connect;



1;

=encoding utf8

=head1 Name

SPVM::UV::Callback::Connect - Callback for Connect Request

=head1 Description

C<UV::Callback::Connect> in L<SPVM> is the interface for the callback passed to L<uv_tcp_connect|https://docs.libuv.org/en/v1.x/tcp.html#c.uv_tcp_connect>.

=head1 Usage

  use UV::Callback::Connect;

=head1 Interface Methods

=head2 Anonymous method

C<required method : void ($uv_req_connect : L<UV::Request::Connect|SPVM::UV::Request::Connect>, $status : int);>

The callback method called when the connect request has completed.

See L<UV::Handle::TCP#connect|SPVM::UV::Handle::TCP/"connect"> method for usage.

=head1 Copyright & License

Copyright (c) 2026 Yuki Kimoto

MIT License
