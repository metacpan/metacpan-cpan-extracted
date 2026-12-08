package SPVM::UV::Request::Write;



1;

=encoding utf8

=head1 Name

SPVM::UV::Request::Write - Write Request for libuv

=head1 Description

C<UV::Request::Write> in L<SPVM> represents the write request for L<libuv|https://libuv.org/>, corresponding to the C<uv_write_t> structure. 

=head1 Usage

  use UV::Request::Write;
  
  my $req_write = UV::Request::Write->new;

=head1 Super Class

L<UV::Request|SPVM::UV::Request>.

=head1 Fields

=head2 write_cb

C<has write_cb : ro L<UV::Callback::Write|SPVM::UV::Callback::Write>;>

The callback called when the write request has completed.

=head2 write_buffer

C<has write_buffer : ro string;>

The buffer associated with the write request.

=head1 Class Methods

=head2 new

C<static method new : L<UV::Request::Write|SPVM::UV::Request::Write> ();>

Creates a new L<UV::Request::Write|SPVM::UV::Request::Write> object, and returns it.

=head1 Instance Methods

=head2 write

C<method write : void ($uv_stream : L<UV::Handle::Stream|SPVM::UV::Handle::Stream>, $buffer : string, $buffer_length : int, $cb : L<UV::Callback::Write|SPVM::UV::Callback::Write>, $buffer_offset : int = 0);>

Writes data from $buffer with length $buffer_length and offset $buffer_offset to the stream $uv_stream. 

The callback $cb is stored in L</"write_cb"> field. The buffer $buffer is stored in L</"write_buffer"> field.

The callback $cb is invoked when the write operation completes. After the callback is invoked, the callback in L</"write_cb"> field is set to C<undef>.

Exceptions:

If $uv_stream is not defined, an exception is thrown.

If $buffer is not defined, an exception is thrown.

If $buffer_length is not a positive number, an exception is thrown.

If $buffer_offset + $buffer_length is greater than the length of $buffer, an exception is thrown.

If $cb is not defined, an exception is thrown.

If uv_write fails, an exception is thrown.

=head1 Copyright & License

Copyright (c) 2026 Yuki Kimoto

MIT License
