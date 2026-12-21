package SPVM::UV::Callback::Send;



1;

=encoding utf8

=head1 Name

SPVM::UV::Callback::Send - Callback for UDP Send Request

=head1 Description

C<UV::Callback::Send> in L<SPVM> is the interface for the callback passed to L<uv_udp_send|https://docs.libuv.org/en/v1.x/udp.html#c.uv_udp_send>.

=head1 Usage

  use UV::Callback::Send;

=head1 Interface Methods

=head2 Anonymous method

C<required method : void ($uv_req_send : L<UV::Request::Send|SPVM::UV::Request::Send>, $status : int);>

The callback method called when the UDP send request has completed.

See L<UV::Handle::UDP#send|SPVM::UV::Handle::UDP/"send"> method for usage.

=head1 Copyright & License

Copyright (c) 2026 Yuki Kimoto

MIT License
