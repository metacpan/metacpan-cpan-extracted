package SPVM::UV::Request::Connect;



1;

=encoding utf8

=head1 Name

SPVM::UV::Request::Connect - Connect Request for libuv

=head1 Description

C<UV::Request::Connect> in L<SPVM> represents a connect request for L<libuv|https://libuv.org/>, corresponding to the C<uv_connect_t> structure.

=head1 Usage

  use UV::Request::Connect;

=head1 Super Class

L<UV::Request|SPVM::UV::Request>

=head1 Fields

=head2 connect_cb

C<has connect_cb : ro L<UV::Callback::Connect|SPVM::UV::Callback::Connect>;>

The callback called when a connection attempt finishes.

=head1 Class Methods

=head2 new

C<native static method new : L<UV::Request::Connect|SPVM::UV::Request::Connect> ();>

Creates a new L<UV::Request::Connect|SPVM::UV::Request::Connect> object.

=head1 Copyright & License

Copyright (c) 2026 Yuki Kimoto

MIT License
