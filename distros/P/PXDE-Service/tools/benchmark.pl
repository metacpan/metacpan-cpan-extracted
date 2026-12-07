use v5.36;
use Getopt::Long qw(GetOptions);
use File::Temp qw(tempdir);
use File::Spec;
use FindBin qw($Bin);
use POSIX qw(WNOHANG _SC_CLK_TCK sysconf);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC sleep);
use Linux::Event::Loop;
use PXDE::Service::Client;

my ($theme,$size,$seconds,$x11,$help)=('hicolor',32,10,length($ENV{DISPLAY}//'')?1:0,0);
GetOptions('icon-theme=s'=>\$theme,'icon-size=i'=>\$size,'seconds=f'=>\$seconds,
    'x11!'=>\$x11,'help'=>\$help) or die "Invalid options\n";
if ($help) {
    say "Usage: perl -Mblib tools/benchmark.pl [--icon-theme THEME] [--icon-size N] [--seconds N] [--x11|--no-x11]";
    exit 0;
}
die "Unexpected arguments\n" if @ARGV;
die "Run as a normal user\n" if !$< || !$>;
die "Seconds must be 0.1 to 300\n" unless $seconds>=0.1 && $seconds<=300;
my $ticks=sysconf(_SC_CLK_TCK);
die "Cannot read CPU clock tick rate\n" unless $ticks>0;
my $dir=tempdir(CLEANUP=>1);
chmod 0700,$dir or die "chmod: $!";
my $log="$dir/service.log";
my $script=File::Spec->rel2abs("$Bin/../bin/pxde-service");
my $start=clock_gettime(CLOCK_MONOTONIC);
my $pid=fork;
die "fork: $!" unless defined $pid;
if (!$pid) {
    open STDERR,'>',$log or POSIX::_exit(125);
    open STDOUT,'>&',\*STDERR or POSIX::_exit(125);
    open STDIN,'<','/dev/null' or POSIX::_exit(125);
    exec $^X,(map { '-I'.File::Spec->rel2abs($_) } grep {!ref} @INC),
        $script,'--runtime-dir',$dir,'--icon-theme',$theme,'--icon-size',$size,
        $x11?'--x11':'--no-x11' or POSIX::_exit(126);
}
my $owner=$$;
sub alive () {
    return 0 unless $pid;
    my $wait=waitpid($pid,WNOHANG);
    if ($wait!=0) { $pid=undef; return 0 }
    return 1;
}
sub stop () {
    return unless $$==$owner && alive();
    kill 'TERM',$pid;
    my $end=clock_gettime(CLOCK_MONOTONIC)+5;
    while (alive() && clock_gettime(CLOCK_MONOTONIC)<$end) { sleep 0.02 }
    if ($pid) {
        warn "Benchmark service did not stop cleanly; forcing termination\n";
        kill 'KILL',$pid;
        waitpid($pid,0);
        $pid=undef;
    }
}
END { stop() if defined($owner) }
local $SIG{INT}=local $SIG{TERM}=sub { die "Benchmark interrupted\n" };

sub contents ($path) {
    open my $fh,'<',$path or return undef;
    local $/;
    return <$fh>;
}
sub counters ($p) {
    my $stat=contents("/proc/$p/stat") // die "Process $p disappeared\n";
    $stat =~ /\A\d+ \(.+\) (.+)\z/s or die "Invalid process stat\n";
    my @fields=split /\s+/,$1;
    my $smaps=contents("/proc/$p/smaps_rollup") // '';
    my ($rss)=$smaps=~/^Rss:\s+(\d+)\s+kB/m;
    my ($pss)=$smaps=~/^Pss:\s+(\d+)\s+kB/m;
    if (!defined $rss) {
        my $status=contents("/proc/$p/status") // '';
        ($rss)=$status=~/^VmRSS:\s+(\d+)\s+kB/m;
    }
    die "Cannot read memory for process $p\n" unless defined $rss;
    return {cpu=>$fields[11]+$fields[12],rss=>$rss,pss=>$pss,start=>$fields[19]};
}
sub children ($p) {
    my $list=contents("/proc/$p/task/$p/children") // die "Cannot read process children\n";
    return grep {length} split /\s+/,$list;
}
my $ok=eval {
    my $deadline=$start+30;
    until (-S "$dir/pxde-service.sock") {
        die "Service exited during startup\n" unless alive();
        die "Startup timed out\n" if clock_gettime(CLOCK_MONOTONIC)>$deadline;
        sleep 0.005;
    }
    my $loop=Linux::Event::Loop->new;
    my ($failure,$changed);
    my $client=PXDE::Service::Client->new(loop=>$loop,runtime_dir=>$dir,
        on_error=>sub ($c,$e) {$failure=$e},
        on_event=>sub ($c,$e) {$changed=1 if $e->{topic} eq 'desktop.changed'});
    my $until_it=sub ($condition) {
        until ($condition->()) {
            die "$failure\n" if defined $failure;
            die "Service exited\n" unless alive();
            die "Benchmark request timed out\n" if clock_gettime(CLOCK_MONOTONIC)>$deadline;
            $loop->run_once(20);
        }
    };
    my $rpc=sub ($method,@args) {
        my $r;
        $client->request($method,\@args,sub ($c,$v) {$r=$v});
        $until_it->(sub {defined $r});
        die "$method: ".($r->{error}//'Unknown error')."\n" unless $r->{status} eq 'ok';
        return $r->{value};
    };
    $until_it->(sub {$client->state eq 'ready'});
    $rpc->('ping');
    printf "Service startup to first ping: %.1f ms\n",1000*(clock_gettime(CLOCK_MONOTONIC)-$start);
    if ($x11) {
        $rpc->('subscribe','desktop.changed');
        while (1) {
            $changed=0;
            my $info=$rpc->('desktop.info');
            last if $info->{state} eq 'ready';
            die "Desktop worker unavailable\n" unless $info->{state} eq 'starting';
            $until_it->(sub {$changed});
        }
        printf "Startup to X11 ready: %.1f ms\n",1000*(clock_gettime(CLOCK_MONOTONIC)-$start);
    }
    my $apps=$rpc->('applications.list','','',0,1);
    my $icons=$rpc->('icons.info');
    printf "Applications: %d; cached icon names: %d; theme: %s\n",
        $apps->{total},$icons->{cached},$icons->{theme};
    $client->close;
    my @workers=children($pid);
    die "Unexpected number of service children\n" unless @workers==($x11?1:0);
    my @pids=($pid,@workers);
    printf "Sampling service%s for %.1f seconds (no benchmark clients connected)...\n",
        $x11?' and X11 worker':'',$seconds;
    my $t0=clock_gettime(CLOCK_MONOTONIC);
    my @before=map {counters($_)} @pids;
    sleep $seconds;
    my @after=map {counters($_)} @pids;
    my $elapsed=clock_gettime(CLOCK_MONOTONIC)-$t0;
    my ($total_cpu,$total_rss,$total_pss,$pss_known)=(0,0,0,1);
    printf "%-14s %7s %10s %10s %10s %10s\n",'Process','PID','RSS MiB','PSS MiB','CPU ms','CPU %';
    for my $i (0..$#pids) {
        my ($a,$b)=($before[$i],$after[$i]);
        die "Process changed during sampling\n" unless $a->{start} eq $b->{start};
        my $cpu=($b->{cpu}-$a->{cpu})/$ticks;
        $total_cpu+=$cpu;
        $total_rss+=$b->{rss};
        $total_pss+=$b->{pss}//0;
        $pss_known=0 unless defined $b->{pss};
        printf "%-14s %7d %10.2f %10s %10.1f %9.3f%%\n",
            $i?'X11 worker':'Service',$pids[$i],$b->{rss}/1024,
            defined($b->{pss})?sprintf('%.2f',$b->{pss}/1024):'n/a',
            1000*$cpu,100*$cpu/$elapsed;
    }
    printf "%-14s %7s %10.2f %10s %10.1f %9.3f%%\n",'Total','-',$total_rss/1024,
        $pss_known?sprintf('%.2f',$total_pss/1024):'n/a',1000*$total_cpu,100*$total_cpu/$elapsed;
    printf "Actual sample: %.2f s; CPU counter resolution: %.1f ms\n",$elapsed,1000/$ticks;
    1;
};
my $error=$@;
stop();
unless ($ok) {
    my $diagnostic=contents($log);
    warn $diagnostic if defined($diagnostic) && length($diagnostic);
    die $error;
}
