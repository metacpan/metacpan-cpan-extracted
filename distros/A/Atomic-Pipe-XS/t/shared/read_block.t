use Test2::V0;
use Atomic::Pipe;

BEGIN {
    my $path = __FILE__;
    $path =~ s{[^/\\]+\.t$}{worker.pm};
    require "./$path";
}

my ($r, $w) = Atomic::Pipe->pair;

# Test 1: blocking read waits until writer writes.
# Sync replaces wall-clock timing: worker signals ready, parent verifies
# the read end is not currently readable (proving a read would block),
# then releases the worker to perform the write.
my $sync = make_sync();
worker {
    sync_signal($sync->{from_worker_w});
    sync_wait($sync->{to_worker_r});
    $w->write_message("aaa\n");
};

sync_wait($sync->{from_worker_r});
ok(!can_read_now($r->rh), "Read would block (no data yet)");

sync_signal($sync->{to_worker_w});
my $msg = $r->read_message;
is($msg, "aaa\n", "got the message");

cleanup();

# Test 2: non-blocking read returns immediately when no data is available.
$sync = make_sync();
worker {
    sync_signal($sync->{from_worker_w});
    sync_wait($sync->{to_worker_r});
    $w->write_message("bbb\n");
};

sync_wait($sync->{from_worker_r});

$r->blocking(0);
$msg = $r->read_message;
ok(!$msg, "No message (did not block)");

sync_signal($sync->{to_worker_w});
cleanup();

subtest 'a handled signal does not end a blocking read' => sub {
    skip_all('Windows has no SIGUSR1') if $^O eq 'MSWin32';
    my ($r, $w) = Atomic::Pipe->pair;
    my $pid = fork // die "fork: $!";
    unless ($pid) { sleep 1; $w->write_message("after the signal"); exit 0 }

    my $hits = 0;
    local $SIG{USR1} = sub { $hits++ };
    my $kid = fork // die "fork: $!";
    unless ($kid) { select(undef, undef, undef, 0.3); kill USR1 => getppid(); exit 0 }

    local $SIG{ALRM} = sub { die "DEADLINE\n" };
    alarm 10;
    my $msg = eval { $r->read_message };
    my $err = $@;
    alarm 0;
    waitpid($_, 0) for $pid, $kid;
    is($err,  '',                 "no exception");
    is($hits, 1,                  "the signal was handled");
    is($msg,  "after the signal", "the read kept waiting for the message");
};

done_testing;
