use Test2::V0;
use Atomic::Pipe;
use Fcntl();

subtest 'from_fh accepts constructor params' => sub {
    my ($r, $w) = Atomic::Pipe->pair;
    my $wp = Atomic::Pipe->from_fh('>&', $w->wh, max_read => 500);
    my $rp = Atomic::Pipe->from_fh('<&', $r->rh, max_read => 500);

    is($wp->max_read, 500, "writer stored the param");
    is($rp->max_read, 500, "reader stored the param");

    $wp->write_message("hello");
    is($rp->read_message, "hello", "round trip works");
};

subtest 'from_fd accepts constructor params' => sub {
    my ($r, $w) = Atomic::Pipe->pair;
    my $wp = Atomic::Pipe->from_fd('>&', fileno($w->wh), max_read => 500);
    my $rp = Atomic::Pipe->from_fd('<&', fileno($r->rh), max_read => 500);

    is($wp->max_read, 500, "writer stored the param");

    $wp->write_message("fd round trip");
    is($rp->read_message, "fd round trip", "round trip works");
};

subtest 'unknown options croak' => sub {
    my ($r, $w) = Atomic::Pipe->pair;
    my $unknown = qr/Unknown option 'compression'\. Valid options: max_read, mixed_data_mode, read_blocking, read_size, write_blocking/;
    like(dies { Atomic::Pipe->new(compression => 'zstd') },                      $unknown, "new() rejects an unknown option");
    like(dies { Atomic::Pipe->pair(compression => 'zstd') },                     $unknown, "pair() rejects an unknown option");
    like(dies { Atomic::Pipe->from_fh('>&', $w->wh, compression => 'zstd') },    $unknown, "from_fh() rejects an unknown option");
    like(dies { Atomic::Pipe->from_fd('>&', fileno($w->wh), compression => 0) }, $unknown, "from_fd() rejects an unknown option, even when false");

    for my $key (qw/mixed_data_mod burst_prefix message_key compress_large_only/) {
        like(dies { Atomic::Pipe->new($key => 1) }, qr/Unknown option '$key'/, "new() rejects $key");
    }

    ok(lives { Atomic::Pipe->new(mixed_data_mode => 1, read_size => 100, read_blocking => 1, write_blocking => 1) }, "the valid options are accepted");
};

subtest 'mixed_data_mode param works on all constructors' => sub {
    my $p = Atomic::Pipe->new(mixed_data_mode => 1);
    ok($p->{mixed_data_mode}, "new() honors mixed_data_mode");

    my ($r, $w) = Atomic::Pipe->pair;
    my $wp = Atomic::Pipe->from_fh('>&', $w->wh, mixed_data_mode => 1);
    ok($wp->{mixed_data_mode}, "from_fh honors mixed_data_mode");

    my $rp = Atomic::Pipe->from_fd('<&', fileno($r->rh), mixed_data_mode => 1);
    ok($rp->{mixed_data_mode}, "from_fd honors mixed_data_mode");
};

subtest 'blocking options set the handles' => sub {
    skip_all "No O_NONBLOCK on Windows" if $^O eq 'MSWin32';

    my $nonblock = sub { (fcntl($_[0], Fcntl::F_GETFL(), 0) & Fcntl::O_NONBLOCK()) ? 1 : 0 };

    my ($r, $w) = Atomic::Pipe->pair(read_blocking => 0, write_blocking => 0);
    is($r->read_blocking,     0, "pair() reader is non-blocking");
    is($w->write_blocking,    0, "pair() writer is non-blocking");
    is($nonblock->($r->rh),   1, "reader handle has O_NONBLOCK");
    is($nonblock->($w->wh),   1, "writer handle has O_NONBLOCK");

    ($r, $w) = Atomic::Pipe->pair(write_blocking => 0);
    is($nonblock->($r->rh),   0, "write_blocking leaves the reader alone");
    is($nonblock->($w->wh),   1, "write_blocking sets the writer");

    ($r, $w) = Atomic::Pipe->pair(read_blocking => 0);
    is($nonblock->($r->rh),   1, "read_blocking sets the reader");
    is($nonblock->($w->wh),   0, "read_blocking leaves the writer alone");

    my $m = Atomic::Pipe->from_fh('<&', $r->rh, mixed_data_mode => 1, read_blocking => 1);
    is($m->read_blocking,     1, "read_blocking overrides the non-blocking mixed mode default");
    is($nonblock->($m->rh),   0, "mixed reader handle is blocking");
};

done_testing;
