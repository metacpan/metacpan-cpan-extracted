use Test2::V0;
use Test2::IPC;
use Atomic::Pipe;

BEGIN { *PIPE_BUF = Atomic::Pipe->can('PIPE_BUF') }

BEGIN {
    my $path = __FILE__;
    $path =~ s{[^/\\]+\.t$}{worker.pm};
    require "./$path";
}

my $COUNT = 10_000;

diag("Using count: $COUNT");

my ($r, $w) = Atomic::Pipe->pair;

for my $letter ('a' .. 'e') {
    worker { $w->write_message($letter x (3 * PIPE_BUF)) for 1 .. $COUNT };
}

# Without this windows blocks in the main thread and the other threads never do their work.
sleep 2 if $^O eq 'MSWin32';

# An assertion for each message would take longer than the pipe does.
my %sent = map { $_ x (3 * PIPE_BUF) => $_ } 'a' .. 'e';
my %seen;
for (1 .. 5 * $COUNT) {
    my $msg = $r->read_message // last;
    $seen{$sent{$msg} // 'mangled'}++;
}

is(\%seen, {map { $_ => $COUNT } 'a' .. 'e'}, "Got all $COUNT messages from each thread, and none is mangled");

cleanup();

done_testing;
