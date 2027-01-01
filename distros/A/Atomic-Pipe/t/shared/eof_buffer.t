use Test2::V0;
use Atomic::Pipe;

# eof() must report false while the mixed-mode buffer still holds usable
# data, including the falsy-but-real string "0".

my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
syswrite($w->wh, '0') // die "Could not write: $!";
is([$r->get_line_burst_or_data(peek_line => 1)], [peek => '0'], "buffered an unfinished line");
$w->close;
$r->fill_buffer;    # observe the EOF

ok(!$r->eof, "buffered line data '0' means not EOF");

is([$r->get_line_burst_or_data], [line => '0'], "read the line");
ok($r->eof, "empty buffers at EOF really is EOF");

# A blocking reader with a whole message buffered must not wait for more data.
subtest 'blocking eof with a message buffered' => sub {
    skip_all "Needs alarm" if $^O eq 'MSWin32';

    my ($r, $w) = Atomic::Pipe->pair;
    $w->write_message("one");
    $w->write_message("two");
    $r->read_blocking(1);
    is($r->read_message, "one", "read the first message");

    my $got = eval {
        local $SIG{ALRM} = sub { die "timeout\n" };
        alarm 5;
        my $eof = $r->eof;
        alarm 0;
        $eof;
    };
    alarm 0;
    is($@,   '', "eof() did not block");
    is($got, 0,  "eof() is false with a message buffered");
    is($r->read_message, "two", "the buffered message is still there");
};

done_testing;
