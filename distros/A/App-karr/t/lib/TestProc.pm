package TestProc;
use strict;
use warnings;
use Exporter 'import';
our @EXPORT_OK = qw( proc_state proc_running );

# k354: "is this process still running?" for tests that wait for a killed
# process to be gone. kill 0 is true for a zombie -- dead, but not yet reaped
# -- and in a container whose PID 1 is no init (docker run without --init, a
# CI runner, cpanm exec'd as PID 1) nobody reaps the orphans a killed process
# group leaves behind, so they stay zombies for the whole run. A zombie is
# gone for these tests: it runs nothing and holds nothing.

# The state letter of $pid ('R', 'S', 'Z', ...), undef when there is no such
# process, and '?' where neither /proc nor ps tells it.
sub proc_state {
    my ($pid) = @_;
    if ( open my $fh, '<', "/proc/$pid/stat" ) {
        my $line = <$fh>;
        close $fh;
        # pid (comm) S ... -- comm may hold spaces and parens, so cut at the last ")"
        return $1 if defined $line && $line =~ /\)\s+(\S)/;
        return undef;    # gone between open and read
    }
    return undef if -d '/proc/self' && !-e "/proc/$pid";
    if ( $^O ne 'MSWin32' ) {
        my $out = `ps -o stat= -p $pid 2>/dev/null`;
        if ( defined $out && $out =~ /^\s*(\S)/ ) { return $1 }
        return undef if $? == 0 || ( $? >> 8 ) == 1;    # ps ran, no such pid
    }
    return kill( 0, $pid ) ? '?' : undef;
}

# True while $pid runs; false once it is gone or only a zombie.
sub proc_running {
    my ($pid) = @_;
    my $s = proc_state($pid);
    return 0 unless defined $s;
    return $s eq 'Z' ? 0 : 1;
}

1;
