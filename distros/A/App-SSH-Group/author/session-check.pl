#!/usr/bin/env perl
use 5.014;
use strict;
use warnings;
use File::Temp qw(tempdir);
use POSIX qw(setsid);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);

sub rss {
    my ($pid) = @_;
    open my $fh, '<', "/proc/$pid/status" or die "status $pid: $!";
    while (my $line = <$fh>) {
        return $1 if $line =~ /^VmRSS:\s+(\d+)/;
    }
    die "Missing VmRSS for $pid\n";
}

sub run {
    my ($n, $action) = @_;
    my $dir = tempdir(CLEANUP => 1);
    open my $mock, '>', "$dir/ssh" or die $!;
    print {$mock} <<'SH';
#!/bin/sh
PATH=/usr/bin:/bin
export PATH
echo $$ > "$PIDDIR/$$" || exit 1
exec /bin/sh 2>&1
SH
    close $mock or die $!;
    chmod 0700, "$dir/ssh" or die $!;

    pipe(my $input, my $send) or die $!;
    pipe(my $read, my $output) or die $!;
    my $pid = fork();
    die "fork: $!" unless defined $pid;
    if (!$pid) {
        setsid() >= 0 or die "setsid: $!";
        close $send;
        close $read;
        open STDIN, '<&', $input or die $!;
        open STDOUT, '>&', $output or die $!;
        open STDERR, '>&', \*STDOUT or die $!;
        # Only the mock may be resolved by the controller.
        $ENV{PATH} = $ENV{PIDDIR} = $dir;
        exec $^X, 'bin/ssh-group', '--group', '--timeout', '2',
            map { "local$_" } 0 .. $n - 1;
        die "exec: $!";
    }
    close $input;
    close $output;
    my ($data, $metrics, $start, @children);
    $data = '';
    local $SIG{PIPE} = 'IGNORE';
    local $SIG{ALRM} = sub { die "check timed out\n" };
    my $status = eval {
        alarm 5;
        if ($n <= 64) {
            until ($data =~ /> \z/) {
                sysread($read, my $chunk, 4096) or die "missing prompt\n";
                $data .= $chunk;
            }
            opendir my $fd, "/proc/$pid/fd" or die $!;
            my $fds = grep { /^\d+$/ } readdir $fd;
            opendir my $pids, $dir or die $!;
            @children = grep { /^\d+$/ } readdir $pids;
            die "wrong peer count\n" unless @children == $n;
            my $peers = 0;
            $peers += rss($_) for @children;
            $metrics = "fd=$fds controller=" . rss($pid) . "KiB peers=${peers}KiB";
            $start = clock_gettime(CLOCK_MONOTONIC);
            alarm 6;
            if ($action eq 'interrupt') {
                kill 'INT', $pid or die $!;
            } else {
                print {$send} ($action eq 'timeout' ? "exec sleep 3\n" : ":quit\n");
            }
        }
        close $send or die "send: $!";
        while (1) {
            my $len = sysread($read, my $chunk, 4096);
            die "read: $!" unless defined $len;
            last unless $len;
            $data .= $chunk;
        }
        waitpid($pid, 0) == $pid or die "wait: $!";
        my $result = $?;
        alarm 0;
        $result;
    };
    if (!defined $status) {
        my $error = $@;
        alarm 0;
        kill 'KILL', -$pid;
        waitpid($pid, 0);
        die "$n $action: $error$data";
    }
    if ($n > 64) {
        opendir my $pids, $dir or die $!;
        die "unexpected connection\n" if grep { /^\d+$/ } readdir $pids;
        die $data unless $status == (2 << 8) && $data =~ /Live limit/;
        print "$n rejected before connecting\n";
        return;
    }
    die "unexpected exit ($status): $data" unless
        $action eq 'quit' ? $status == 0 :
        $status != 0 && ($action eq 'interrupt' ? $data =~ /Stopped/ : $data =~ /Timed out/);
    die "peer still alive: $_\n" for grep { -d "/proc/$_" } @children;
    printf "%d %s %s elapsed=%.3fs\n", $n, $action, $metrics,
        clock_gettime(CLOCK_MONOTONIC) - $start;
}

run($_, 'quit') for (2, 16, 64, 65);
run(2, 'interrupt');
run(2, 'timeout');
