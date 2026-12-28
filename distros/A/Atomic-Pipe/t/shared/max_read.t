use Test2::V0;
use Atomic::Pipe;

# This reader simulates a writer that is always faster than it. More data is
# written just before each of the first $LIMIT reads, and then the writer
# closes. Each write must fit in an empty pipe, because nothing reads until it
# returns, and a pipe on Windows holds only 512 bytes.
package Busy::Pipe {
    use parent -norequire, 'Atomic::Pipe';
    our ($WRITER, $READS, $LIMIT);

    sub busy_reader {
        my ($class, $limit, %params) = @_;
        (my $r, $WRITER) = $class->pair(mixed_data_mode => 1, %params);
        ($READS, $LIMIT) = (0, $limit);
        return $r;
    }

    sub fill_buffer {
        my $self = shift;
        if    ($READS < $LIMIT)  { syswrite($WRITER->wh, 'x' x 512) }
        elsif ($READS == $LIMIT) { $WRITER->close }
        $READS++;
        return $self->SUPER::fill_buffer(@_);
    }
}

subtest accessor => sub {
    my ($r) = Atomic::Pipe->pair(mixed_data_mode => 1);
    is($r->max_read,               131072, "default");
    is($r->max_read(5000),         5000,   "set a limit");
    is($r->clone_reader->max_read, 5000,   "a clone keeps the limit");
    is($r->max_read(0),            0,      "0 is kept");
    is($r->max_read(undef),        131072, "undef restores the default");

    ($r) = Atomic::Pipe->pair(max_read => 7000);
    is($r->max_read, 7000, "constructor option");
};

subtest flood_without_newline => sub {
    my $r = Busy::Pipe->busy_reader(1600);

    is([$r->get_line_burst_or_data], [],  "one call returns an empty list while the line is unfinished");
    is($Busy::Pipe::READS,           256, "the first call read 128 KiB");

    is([$r->get_line_burst_or_data(peek_line => 1)], [peek => 'x' x (512 * 512)], "the next call carries on and peeks");
    is($Busy::Pipe::READS,                           512,                         "the second call read another 128 KiB");

    my @got;
    my $calls = 0;
    @got = $r->get_line_burst_or_data until @got || $calls++ > 200;
    is(\@got, [line => 'x' x (1600 * 512)], "the whole line arrives once the writer closes");
};

subtest no_limit => sub {
    for my $max (0, -1, 9**9**9) {
        my $r = Busy::Pipe->busy_reader(400, max_read => $max);
        is([$r->get_line_burst_or_data], [line => 'x' x (400 * 512)], "with max_read => $max, one call returns the whole line");
    }
};

subtest blocking => sub {
    my $r = Busy::Pipe->busy_reader(400, max_read => 4096, read_blocking => 1);
    is([$r->get_line_burst_or_data], [line => 'x' x (400 * 512)], "a blocking reader ignores the limit");
};

subtest long_message => sub {
    my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1, read_size => 1000, max_read => 3000);
    $w->write_blocking(0);

    my $msg = join '' => map { chr($_ % 256) } 1 .. 100_000;
    $w->write_message($msg);
    $w->write_burst("after");

    my ($empty, @got) = (0);
    while (@got < 2 && $empty < 10_000) {
        $w->flush;
        my @item = $r->get_line_burst_or_data;
        if (@item) { push @got => \@item }
        else       { $empty++ }
    }

    ok($empty >= 33, "no call read much more than max_read");
    is(\@got, [[message => $msg], [burst => 'after']], "the message and the burst after it arrive whole");
};

done_testing;
