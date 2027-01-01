use Test2::V0;
use Atomic::Pipe;

skip_all "uses POSIX pipe flags" if $^O eq 'MSWin32';

subtest 'from_fh on a non-blocking handle' => sub {
    # Where pipes are bidirectional (BSDs, Solaris, Hurd), the system reports
    # both ends as read-write, so from_fh() cannot tell the mode of any pipe.
    pipe(my $rh, my $wh) or die "Could not create pipe: $!";
    skip_all "pipe handles here do not report their direction"
        unless $^O eq 'linux' || eval { Atomic::Pipe->from_fh($rh); 1 };

    pipe($rh, $wh) or die "Could not create pipe: $!";
    $rh->blocking(0);
    my $r = Atomic::Pipe->from_fh($rh);
    ok($r->is_reader, "the access mode is found despite O_NONBLOCK");
};

subtest 'from_fh with an invalid mode' => sub {
    pipe(my $rh, my $wh) or die "Could not create pipe: $!";
    like(dies { Atomic::Pipe->from_fh('<', $rh) }, qr/Invalid mode: </, "the mode is named");
};

subtest 'a false blocking value' => sub {
    my ($r, $w) = Atomic::Pipe->pair;
    $r->read_blocking(undef);
    is($r->read_blocking, 0, "after undef, read_blocking() returns 0");
    ok(!$r->rh->blocking, "the handle is non-blocking");
    $w->write_blocking(undef);
    is($w->write_blocking, 0, "the same for the writer");
};

subtest 'read_message in mixed data mode' => sub {
    my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
    like(dies { $r->read_message }, qr/read_message cannot be used in mixed_data_mode/, "croaks");
};

subtest 'writer() closes the read end' => sub {
    my $p = Atomic::Pipe->new;
    my $r = $p->clone_reader;
    $p->writer;
    $r->close;

    local $SIG{PIPE} = 'IGNORE';
    like(dies { $p->write_message('x') }, qr/Disconnected pipe/, "so the writer sees that the last reader is gone");
};

subtest 'close() closes the handles even when its flush croaks' => sub {
    my ($r, $w) = Atomic::Pipe->pair;
    $w->write_blocking(0);
    $w->write_message("x" x 1000) until $w->pending_output;
    $r->close;

    local $SIG{PIPE} = 'IGNORE';
    like(dies { $w->close }, qr/Disconnected pipe/, "the flush croaks");
    ok(!$w->wh, "the write handle is closed anyway");
};

done_testing;
