package SPVM::UV::Loop;



1;

=encoding utf8

=head1 Name

L<SPVM::UV::Loop|SPVM::UV::Loop> - libuv Event Loop

=head1 Description

C<UV::Loop> class in L<SPVM> represents an event loop in L<libuv|https://libuv.org/>.

=head1 Usage

  use UV::Loop;
  use UV::Constant as UV_C;
  
  my $uv_loop = UV::Loop->new;
  
  $uv_loop->run(UV_C->UV_RUN_DEFAULT);

=head1 Fields

=head2 uv_handles_h

C<has uv_handles_h : Hash of L<UV::Handle|SPVM::UV::Handle>;>

A hash that holds active handles associated with this event loop.

=head2 uv_requests_h

C<has uv_requests_h : Hash of L<UV::Request|SPVM::UV::Request>;>

A hash that holds active requests associated with this event loop.

=head1 Class Methods

=head2 new

C<static method new : L<UV::Loop|SPVM::UV::Loop> ();>

Creates a new L<libuv loop|https://docs.libuv.org/en/v1.x/loop.html#c.uv_loop_init>.

Exceptions:

If C<uv_loop_init> fails, an exception is thrown.=head1 Instance Methods

=head2 run

C<method run : int ($uv_run_mode : int);>

Runs the event loop with the specified mode, and returns the return value of L<uv_run|https://docs.libuv.org/en/v1.x/loop.html#c.uv_run>.

See L<UV::Constant|SPVM::UV::Constant> for constants such as C<UV_RUN_XXX> specified at $uv_run_mode.

=head2 idle_init

C<method idle_init : void ($uv_idle : L<UV::Handle::Idle|SPVM::UV::Handle::Idle>);>

Initializes an idle handle $uv_idle associated with the event loop. See L<uv_idle_init|https://docs.libuv.org/en/v1.x/idle.html#c.uv_idle_init>.

Exceptions:

$uv_idle must be defined. Otherwise an exception is thrown.

=head2 timer_init

C<method timer_init : void ($uv_timer : L<UV::Handle::Timer|SPVM::UV::Handle::Timer>);>

Initializes a timer handle $uv_timer associated with the event loop. See L<uv_timer_init|https://docs.libuv.org/en/v1.x/timer.html#c.uv_timer_init>.

Exceptions:

$uv_timer must be defined. Otherwise an exception is thrown.

If C<uv_timer_init> fails, an exception is thrown.

=head2 poll_init

C<method poll_init : void ($uv_poll : L<UV::Handle::Poll|SPVM::UV::Handle::Poll>, $fd : int);>

Initializes a poll handle $uv_poll for the given file descriptor $fd associated with the event loop. See L<uv_poll_init|https://docs.libuv.org/en/v1.x/poll.html#c.uv_poll_init>.

Exceptions:

$uv_poll must be defined. Otherwise an exception is thrown.

If C<uv_poll_init> fails, an exception is thrown.

Exceptions:

$uv_async must be defined. Otherwise an exception is thrown.

$cb must be defined. Otherwise an exception is thrown.

If C<uv_async_init> fails, an exception is thrown.

=head2 async_init

C<method async_init : void ($uv_async : L<UV::Handle::Async|SPVM::UV::Handle::Async>, $cb : L<UV::Callback::Async|SPVM::UV::Callback::Async>);>

Initializes an async handle $uv_async associated with the event loop with a callback $cb. L<UV::Handle::Async#async_cb|SPVM::UV::Handle::Async/"async_cb"> field is set to $cb. See L<uv_async_init|https://docs.libuv.org/en/v1.x/async.html#c.uv_async_init>.

Exceptions:

$uv_pipe must be defined. Otherwise an exception is thrown.

If C<uv_pipe_init> fails, an exception is thrown.

=head2 pipe_init

C<method pipe_init : void ($uv_pipe : L<UV::Handle::Pipe|SPVM::UV::Handle::Pipe>, $ipc : int);>

Initializes a pipe handle $uv_pipe associated with the event loop with $ipc. See L<uv_pipe_init|https://docs.libuv.org/en/v1.x/pipe.html#c.uv_pipe_init>.

=head2 spawn

C<method spawn : int ($uv_process : L<UV::Handle::Process|SPVM::UV::Handle::Process>, $options : L<UV::ProcessOptions|SPVM::UV::ProcessOptions>);>

Spawns a process with the specified options associated with the event loop, and returns the return value of L<uv_spawn|https://docs.libuv.org/en/v1.x/process.html#c.uv_spawn>.

The callback in L<UV::Handle::Process|SPVM::UV::Handle::Process> C<on_exit_cb> field is set to the callback specified in C<$options>. After the exit callback is invoked, the callback in C<on_exit_cb> field is set to C<undef>.

Exceptions:

$uv_process must be defined. Otherwise an exception is thrown.

$options must be defined. Otherwise an exception is thrown.

If C<uv_spawn> fails, an exception is thrown.

=head2 signal_init

C<method signal_init : void ($uv_signal : L<UV::Handle::Signal|SPVM::UV::Handle::Signal>);>

Initializes a signal handle $uv_signal associated with the event loop. See L<uv_signal_init|https://docs.libuv.org/en/v1.x/signals.html#c.uv_signal_init>.

Exceptions:

$uv_signal must be defined. Otherwise an exception is thrown.

If C<uv_signal_init> fails, an exception is thrown.

=head2 fs_event_init

C<method fs_event_init : void ($uv_fs_event : L<UV::Handle::FsEvent|SPVM::UV::Handle::FsEvent>);>

Initializes a file system event handle $uv_fs_event associated with the event loop. See L<uv_fs_event_init|https://docs.libuv.org/en/v1.x/fs_event.html#c.uv_fs_event_init>.

Exceptions:

$uv_fs_event must be defined. Otherwise an exception is thrown.

If C<uv_fs_event_init> fails, an exception is thrown.

=head2 alive

C<method alive : int ();>

Returns a non-zero value if there are active handles or requests in the event loop, or 0 otherwise. See L<uv_loop_alive|https://docs.libuv.org/en/v1.x/loop.html#c.uv_loop_alive>.

=head2 tcp_init

C<method tcp_init : void ($uv_tcp : L<UV::Handle::TCP|SPVM::UV::Handle::TCP>);>

Initializes a TCP handle $uv_tcp associated with the event loop. See L<uv_tcp_init|https://docs.libuv.org/en/v1.x/tcp.html#c.uv_tcp_init>.

Exceptions:

$uv_tcp must be defined. Otherwise an exception is thrown.

If C<uv_tcp_init> fails, an exception is thrown.

=head2 udp_init

C<method udp_init : void ($uv_udp : L<UV::Handle::UDP|SPVM::UV::Handle::UDP>);>

Initializes a UDP handle $uv_udp associated with the event loop. See L<uv_udp_init|https://docs.libuv.org/en/v1.x/udp.html#c.uv_udp_init>.

Exceptions:

$uv_udp must be defined. Otherwise an exception is thrown.

If C<uv_udp_init> fails, an exception is thrown.

=head2 fork

C<method fork : void ();>

Reinitializes the event loop in the child process after a C<fork>. See L<uv_loop_fork|https://docs.libuv.org/en/v1.x/loop.html#c.uv_loop_fork>.

Exceptions:

If C<uv_loop_fork> fails, an exception is thrown.

=head2 DESTROY

C<method DESTROY : void ();>

Destroys the event loop and releases its resources. See L<uv_loop_close|https://docs.libuv.org/en/v1.x/loop.html#c.uv_loop_close>.

Exceptions:

If C<uv_loop_close> fails, an exception is thrown.
