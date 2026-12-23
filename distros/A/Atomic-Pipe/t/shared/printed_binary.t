use Test2::V0;
use Atomic::Pipe;

# A program whose STDOUT is a mixed data mode pipe may print binary data that
# holds a frame start and type byte, often followed by zeros or other bytes
# that pass as a plausible length. None of it may be taken for a frame, and
# the real frames around it must still arrive.

srand(42);
my @binary = (
    "\x0E\x11\x00\x10" . ("\0" x 20),                      # zero-filled struct
    "\x0E\x10" . ("\0" x 30),                              # zero-filled header
    "\x0E\x10" . pack('l2L2', 1, 2, 0, 4) . "zzzz",        # a header with no check
    "\x0E\x11" . pack('n', 3) . "abc",                     # a burst head with no check
    join('', map { chr(int rand 256) } 1 .. 300),         # random bytes
    "\xFF\x0E\x11\xFF\xFF\x0E\x10\x0E",                    # frame starts back to back
);

my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
open(my $out, '>&', $w->wh) or die "Could not clone write handle: $!";
$out->autoflush(1);
binmode($out);

# Read after each round, since a pipe on Windows holds only 512 bytes.
my ($text, @got) = ('');
my $drain = sub {
    while (my ($type, $data) = $r->get_line_burst_or_data) {
        if ($type eq 'line') { $text .= $data; next }
        push @got => [$type, $data];
    }
};

$r->read_blocking(0);
my $printed = '';
my @want;
for my $i (0 .. $#binary) {
    print $out $binary[$i];
    $printed .= $binary[$i];
    $w->write_message("message $i");
    push @want => [message => "message $i"];
    $w->write_burst("burst $i");
    push @want => [burst => "burst $i"];
    $drain->();
}
close($out);
$w->close;
$r->read_blocking(1);
$drain->();

is(\@got, \@want, "every real message and burst arrives, in order");
is($text, $printed, "every printed byte comes back as line text");

done_testing;
