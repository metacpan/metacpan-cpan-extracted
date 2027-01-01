use Test2::V0;
use Atomic::Pipe;
use POSIX ();

my ($rh, $wh);
pipe($rh, $wh) or die "Could not make a pipe: $!";

subtest from_fh => sub {
    my $r = Atomic::Pipe->from_fh('<&', $rh);
    my $w = Atomic::Pipe->from_fh('>&', $wh);

    ok($r->is_reader, "Made Reader");
    ok($w->is_writer, "Made Writer");

    $w->write_message("aaa");
    is($r->read_message, "aaa", "Got message");
};

# Some platforms cannot do it this way
if ($^O eq 'linux' || eval {Atomic::Pipe->_fh_mode($rh) && Atomic::Pipe->_fh_mode($wh)}) {
    subtest from_fh_auto_mode => sub {
        my $r = Atomic::Pipe->from_fh($rh);
        my $w = Atomic::Pipe->from_fh($wh);

        ok($r->is_reader, "Made Reader");
        ok($w->is_writer, "Made Writer");

        $w->write_message("aaa");
        is($r->read_message, "aaa", "Got message");
    };
}

subtest from_fd => sub {
    my $r = Atomic::Pipe->from_fd('<&', fileno($rh));
    my $w = Atomic::Pipe->from_fd('>&', fileno($wh));

    ok($r->is_reader, "Made Reader");
    ok($w->is_writer, "Made Writer");

    $w->write_message("aaa");
    is($r->read_message, "aaa", "Got message");
};

subtest from_fd_reuse => sub {
    my $r = Atomic::Pipe->from_fd('<&=', fileno($rh));
    my $w = Atomic::Pipe->from_fd('>&=', fileno($wh));

    is(fileno($r->{rh}), fileno($rh), "Kept fileno (rh)");
    is(fileno($w->{wh}), fileno($wh), "Kept fileno (wh)");

    ok($r->is_reader, "Made Reader");
    ok($w->is_writer, "Made Writer");

    $w->write_message("aaa");
    is($r->read_message, "aaa", "Got message");
};

# from_fd('<&=') takes over the descriptor. If it dies, the caller still has it.
my $fd = POSIX::open(__FILE__, POSIX::O_RDONLY()) // die "Could not open the test file: $!";
like(dies { Atomic::Pipe->from_fd('<&=', $fd) }, qr/Filehandle is not a pipe/, "from_fd() refuses a file");
is(POSIX::read($fd, my $data, 3), 3, "and leaves it open");

done_testing;
