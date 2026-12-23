use Test2::V0;
use Atomic::Pipe;

# clone_reader() and clone_writer() keep the settings of the object they
# copy: mixed data mode, read_size and use_io_select.
my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1, use_io_select => 0);
$r->read_size(10);

my $rc = $r->clone_reader;
my $wc = $w->clone_writer;

is($rc->read_size,     10, "the reader clone keeps read_size");
is($rc->use_io_select, 0,  "the reader clone keeps use_io_select");
is($wc->use_io_select, 0,  "the writer clone keeps use_io_select");
is($rc->read_blocking, 0,  "the mixed-mode reader clone is non-blocking");

$wc->write_burst("from the clone");
$wc->write_message("message from the clone");
$wc->close;
$w->close;
$rc->blocking(1);

is([$rc->get_line_burst_or_data], [burst   => "from the clone"],         "a burst from the writer clone is framed");
is([$rc->get_line_burst_or_data], [message => "message from the clone"], "and so is a message");

# The handles share their blocking flag, so cloning must not change the
# original's blocking mode.
($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1, use_io_select => 0);
$r->blocking(1);
$rc = $r->clone_reader;
is($rc->read_blocking, 1, "the clone of a mixed-mode reader set back to blocking is blocking");
$w->write_burst("x");
$w->close;
is([$r->get_line_burst_or_data], [burst => "x"], "the original still blocks and reads");

my ($pr, $pw) = Atomic::Pipe->pair;
ok(!$pr->clone_reader->{mixed_data_mode}, "a plain pipe's clone stays plain");

done_testing;
