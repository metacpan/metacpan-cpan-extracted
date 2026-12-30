package TestCapture;
use strict;
use warnings;
use Exporter 'import';
use File::Temp ();

our @EXPORT_OK = qw( capture_stdout );

# k358: a test that runs a command object in-process and wants what it prints
# used to reopen STDOUT onto a scalar. karr spawns git for some transports, and
# on MSWin32 IPC::Open3 swaps the standard handles around the spawn and puts
# them back from a copy made through their file descriptor -- which an
# in-memory handle has none of. STDOUT then stayed pointed at the child's
# capture and the rest of the command printed into the void. On MSWin32 the
# capture therefore goes through a file, as t/lib/TestKarr.pm does for run_karr.

# capture_stdout( sub { ... }, \my $out ): runs the code with STDOUT captured
# into $out (through a file when the third argument is true, or on MSWin32), and rethrows what it died with -- after $out is filled.
sub capture_stdout {
    my ( $code, $into, $through_file ) = @_;
    $through_file //= $^O eq 'MSWin32';
    my $file = $through_file ? File::Temp->new : undef;
    my $mem  = '';
    my ( $ok, $err );
    {
        local *STDOUT;
        open( STDOUT, '>', $file ? $file->filename : \$mem ) or die "capture STDOUT: $!";
        binmode STDOUT if $file;
        local $@;
        $ok  = eval { $code->(); 1 };
        $err = $@;
        close STDOUT;
    }
    if ($file) {
        open my $in, '<', $file->filename or die "read capture: $!";
        binmode $in;
        local $/;
        $mem = <$in> // '';
    }
    $$into = $mem;
    die $err unless $ok;
    return;
}

1;
