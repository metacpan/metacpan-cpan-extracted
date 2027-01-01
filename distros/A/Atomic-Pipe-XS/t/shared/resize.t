use Test2::V0;
use Atomic::Pipe;
use POSIX qw/mkfifo/;
use File::Temp qw/tempdir/;
use Fcntl ();
use Errno qw/EPERM ENOMEM/;

skip_all("F_SETPIPE_SZ not available") unless defined &Fcntl::F_SETPIPE_SZ;

my $dir = tempdir(CLEANUP => 1);
my $f   = "$dir/fifo";
mkfifo($f, 0700) or die "mkfifo: $!";

my $p = Atomic::Pipe->read_fifo($f);

my $before = $p->size;
my $max    = $p->max_size;

skip_all("kernel cap matches default; resize is a no-op")
    if $before >= $max;

my $ret = $p->resize_or_max($max);

# Per-user pipe page budget (fs.pipe-user-pages-soft) can deny F_SETPIPE_SZ
# with EPERM/ENOMEM when the user already has many large pipes open. That's
# environmental, not a bug in resize_or_max, so skip rather than fail.
if (!defined $ret && ($! == EPERM || $! == ENOMEM)) {
    skip_all("kernel pipe-user-pages budget exhausted ($!); cannot grow pipe");
}

is($ret,     $max, "resize_or_max returned the requested size");
is($p->size, $max, "the FIFO has it");

is($p->resize_or_max($max * 2), $max, "a size above the maximum gives the maximum");

# fcntl(F_SETPIPE_SZ, $string) reads a string as a buffer pointer and fails
# with EINVAL, so max_size must be a clean integer with no trailing newline.
like($max, qr/^\d+\z/, "max_size has only digits");

done_testing;
