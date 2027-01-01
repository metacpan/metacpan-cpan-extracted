use Test2::V0;
use Test2::IPC;
use Atomic::Pipe;

BEGIN { *PIPE_BUF = Atomic::Pipe->can('PIPE_BUF') }

BEGIN {
    my $path = __FILE__;
    $path =~ s{[^/\\]+\.t$}{worker.pm};
    require "./$path";
}

# Atomic::Pipe documents that several writers to one named FIFO can mix their
# messages on GNU/Hurd once the FIFO is nearly full.
skip_all "writes to a nearly full named FIFO are not atomic on GNU/Hurd" if $^O eq 'gnu';

use POSIX qw/mkfifo/;
use File::Temp qw/tempdir/;
use File::Spec;

my $tempdir = tempdir(CLEANUP => 1);
my $fifo = File::Spec->catfile($tempdir, 'fifo');
unless (eval { mkfifo($fifo, 0700) or die "Failed to make fifo: $!" }) {
    die $@ unless $@ =~ m/not implemented on this architecture/;
    skip_all $@;
};

my $COUNT = 10_000;

my $r = Atomic::Pipe->read_fifo($fifo);

for my $letter ('a' .. 'e') {
    worker { my $w = Atomic::Pipe->write_fifo($fifo); $w->write_message($letter x (3 * PIPE_BUF)) for 1 .. $COUNT };
}

# Without this windows blocks in the main thread and the other threads never do their work.
sleep 4 if $^O eq 'MSWin32';

# An assertion for each message would take longer than the FIFO does.
my %sent = map { $_ x (3 * PIPE_BUF) => $_ } 'a' .. 'e';
my %seen;
for (1 .. 5 * $COUNT) {
    my $msg = $r->read_message // last;
    $seen{$sent{$msg} // 'mangled'}++;
}

is(\%seen, {map { $_ => $COUNT } 'a' .. 'e'}, "Got all $COUNT messages from each process, and none is mangled");

cleanup();

done_testing;
