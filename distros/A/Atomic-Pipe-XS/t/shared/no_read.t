use Test2::V0;
use Atomic::Pipe;

# With no_read => 1, only fill_buffer() takes data from the pipe. An event loop
# can then rely on the number of bytes that fill_buffer() returns.
my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
$r->read_blocking(0);
my $buffered = sub { [$r->get_line_burst_or_data(no_read => 1, @_)] };

syswrite($w->wh, "one\ntwo\npart");
is($buffered->(),         [], "nothing is buffered yet");
is($r->eof(no_read => 1), 0,  "not at EOF");
is($r->fill_buffer,       12, "neither call took anything from the pipe");

is($buffered->(), [line => "one\n"], "a buffered line");
syswrite($w->wh, "ial\n");
is($buffered->(),               [line => "two\n"],     "the next line");
is($buffered->(),               [],                    "the unfinished line stays buffered");
is($buffered->(peek_line => 1), [peek => "part"],      "peek_line shows it");
is($r->fill_buffer,             4,                     "the rest of the line was still in the pipe");
is($buffered->(),               [line => "partial\n"], "now the line is complete");

$w->write_message("a message");
$w->write_burst("a burst");
ok($r->fill_buffer, "read a message and a burst");
is($buffered->(), [message => "a message"], "the message");
is($buffered->(), [burst   => "a burst"],   "the burst");

syswrite($w->wh, "the end");
$w->close;
ok($r->fill_buffer, "read the rest");
is($buffered->(),         [],                  "no read has found the end yet");
is($r->fill_buffer,       0,                   "this one finds it");
is($r->eof(no_read => 1), 0,                   "but something is left");
is($buffered->(),         [line => "the end"], "the unfinished line");
is($r->eof(no_read => 1), 1,                   "now eof() returns 1");

# A blocking reader does not wait for data.
($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
$r->read_blocking(1);
local $SIG{ALRM} = sub { die "waited for data\n" };
alarm 10;
is($buffered->(),         [], "nothing is buffered, and the call returned");
is($r->eof(no_read => 1), 0,  "so did eof()");
alarm 0;

done_testing;
