use Test2::V0;
use Atomic::Pipe;

# An empty plain-mode burst has no bytes to send. It must return at once
# instead of retrying a zero-byte write forever.
my ($r, $w) = Atomic::Pipe->pair;

local $SIG{ALRM} = sub { die "TIMEOUT - write_burst('') hung\n" };
alarm 5;
is($w->write_burst(''), 1, "an empty plain burst returns 1");
alarm 0;

ok(!$w->pending_output, "nothing was queued");

$w->write_burst('after');
$w->close;
$r->read_blocking(1);
sysread($r->rh, my $got, 100);
is($got, 'after', "only the later burst reached the pipe");

# In mixed data mode an empty burst is a frame of its own.
($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
is($w->write_burst(''), 1, "an empty mixed burst is written");
$w->close;
$r->blocking(1);
is([$r->get_line_burst_or_data], [burst => ''], "and read back as an empty burst");

done_testing;
