use Test2::V0;
use Test2::IPC;
use Atomic::Pipe;

BEGIN { *PIPE_BUF = Atomic::Pipe->can('PIPE_BUF') }

use Fcntl;
use POSIX qw/mkfifo/;
use File::Temp qw/tempdir/;
use File::Spec;
use Time::HiRes qw/alarm/;

my $tempdir = tempdir(CLEANUP => 1);
my $fifo = File::Spec->catfile($tempdir, 'fifo');
unless (eval { mkfifo($fifo, 0700) or die "Failed to make fifo: $!" }) {
    die $@ unless $@ =~ m/not implemented on this architecture/;
    skip_all $@;
};

subtest 'a message goes through a FIFO' => sub {
    my $r = Atomic::Pipe->read_fifo($fifo);
    my $w = Atomic::Pipe->write_fifo($fifo);

    my $msg = "aaa\n";
    my $msg_len = length($msg);

    my $max_bytes = eval { fcntl($w->wh, Fcntl::F_GETPIPE_SZ(), 0) } // 16_384;
    my $atomic_bytes = PIPE_BUF();

    # Start with the atomic_byte count, multiplied by multiple message characters
    # means we exceed the atomic limit.
    my $count = $atomic_bytes;

    # If our total size would exceed the buffer size we need to back off a bit to
    # avoid blocking on write forever.
    $count-- while ($count * $msg_len) >= $max_bytes;

    note "Buffer Size:   $max_bytes\n";
    note "Atomic Size:   $atomic_bytes\n";
    note "Multiplier:    $msg_len\n";
    note "Multiple:      $count\n";
    note "Bytes to send: " . ($count * $msg_len) . "\n";

    $w->write_message("aaa\n" x $count);

    is(
        $r->read_message,
        "aaa\n" x $count,
        "Got message"
    );
};

subtest 'a signal handler runs while write_fifo() waits for a reader' => sub {
    my $r;
    local $SIG{ALRM} = sub { $r //= Atomic::Pipe->read_fifo($fifo) };
    alarm 0.2, 0.2;    # a signal that comes just before the open() does not interrupt it
    my $w = Atomic::Pipe->write_fifo($fifo);
    alarm 0;
    $w->write_message('hello');
    is($r->read_message, 'hello', 'write_fifo() goes on after the handler');
};

# A list of paths as an object. Each use as a string takes the next path, and
# the last one stays.
package Changing::Path {
    use overload '""' => sub { my ($self) = @_; return @$self > 1 ? shift @$self : $self->[0] };
}

like(dies { Atomic::Pipe->$_($fifo, compression => 1) }, qr/Unknown option 'compression'/, "$_() rejects an unknown option") for qw/read_fifo write_fifo/;

subtest 'the FIFO is removed just before write_fifo() opens it' => sub {
    my $missing = File::Spec->catfile($tempdir, 'missing');
    my $path    = bless [$fifo, $missing], 'Changing::Path';
    like(dies { Atomic::Pipe->write_fifo($path) }, qr/^Could not open fifo \(\Q$missing\E\) for writing: /, 'write_fifo() dies');
    ok(!-e $missing, 'it does not create a regular file');
};

done_testing;
