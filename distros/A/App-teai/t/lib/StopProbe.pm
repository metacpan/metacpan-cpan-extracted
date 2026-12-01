package StopProbe;
use EV;
use POSIX ();
our $IN = 0;
my $big = 'x' x 40_000_000;
our $IDLE = EV::idle sub { $IN = 1; $IN = 0 * unpack '%32C*', $big };
my $exit = \&POSIX::_exit;
no warnings 'redefine';
*POSIX::_exit = sub {
    if (open my $fh, '>', "$ENV{XDG_RUNTIME_DIR}/exit.$$") { print $fh $IN ? "inside an op\n" : "between ops\n"; close $fh }
    $exit->(@_);
};
1;
