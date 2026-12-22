#!/usr/bin/env perl
# Tests for keeping the cache of interclacks servers in sync, including link outages,
# expiry and concurrent writes. Also tests for hanging TLS peers and lost LISTENs.

use strict;
use warnings;
use Test::More;

# Author test - skip unless explicitly enabled
unless ($ENV{TEST_AUTHOR}) {
    plan skip_all => 'Author test. Set TEST_AUTHOR to run.';
}

# Skip on Windows - uses fork()
if ($^O eq 'MSWin32') {
    plan skip_all => 'Test uses fork() which is not reliable on Windows';
}

use Net::Clacks::Server;
use Net::Clacks::Client;
use Time::HiRes qw(time sleep alarm);
use IO::Socket::UNIX;
use IO::Socket::INET;
use File::Temp qw(tempdir);
use Cwd qw(getcwd);
use MIME::Base64;
use YAML::Syck;
use POSIX ();

my $dir = tempdir(CLEANUP => 1);
my $example = getcwd() . '/example';
$ENV{PC_CONFIG_PATHS} = $dir;
my $mainpid = $$;
my %pids;

sub write_config {
    my ($name, %opt) = @_;
    $opt{stale} //= 600;
    $opt{deleted} //= 1200;
    my $appname = $opt{appname} // "Test $name";
    my $xml = "<clacks><appname>$appname</appname><socket>$dir/$name.sock</socket>" .
        "<username>u</username><password>p</password>" .
        "<user><username>reader</username><password>r</password><read>1</read></user>" .
        "<pingtimeout>600</pingtimeout><interclackspingtimeout>60</interclackspingtimeout>" .
        "<interclacksreconnecttimeout>0</interclacksreconnecttimeout>" .
        "<stalecachetime>$opt{stale}</stalecachetime><deletedcachetime>$opt{deleted}</deletedcachetime>" .
        "<cachecleaninterval>1</cachecleaninterval><throttle><maxsleep>50</maxsleep><step>10</step></throttle>";
    $xml .= "<master><socket>$dir/$opt{master}.sock</socket></master>" if($opt{master});
    $xml .= "<persistancefile>$dir/$name.dat</persistancefile><persistanceinterval>1</persistanceinterval>" if($opt{persist});
    $xml .= "<ip>127.0.0.1</ip><port>$opt{port}</port><ssl><cert>$example/exampleserver.crt</cert><key>$example/exampleserver.key</key></ssl>" if($opt{port});
    $xml .= "<master><ip>127.0.0.1</ip><port>$opt{masterport}</port></master>" if($opt{masterport});
    $xml .= "</clacks>";
    open(my $fh, '>', "$dir/$name.xml") or die $!;
    print $fh $xml;
    close $fh;
    return;
}

sub start {
    my ($name, $timeoffset) = @_;
    unlink "$dir/$name.sock";
    my $pid = fork();
    if(!$pid) {
        $ENV{CLACKS_SIMULATED_TIME_OFFSET} = $timeoffset if($timeoffset);
        open STDOUT, '>>', "$dir/$name.log";
        open STDERR, '>&', \*STDOUT;
        Net::Clacks::Server->new(0, "$name.xml")->run;
        POSIX::_exit(0);
    }
    $pids{$name} = $pid;
    for(1..100) {
        last if(-S "$dir/$name.sock");
        sleep 0.05;
    }
    sleep 0.2;
    return;
}

sub stop {
    foreach my $name (@_) {
        next unless($pids{$name});
        kill 'CONT', $pids{$name};
        kill 'TERM', $pids{$name};
        waitpid $pids{$name}, 0;
        delete $pids{$name};
    }
    return;
}

END {
    if(defined($mainpid) && $$ == $mainpid) { # not set if tests are skipped
        my $status = $?;
        kill 'KILL', values %pids if(%pids);
        $? = $status;
    }
}

sub conn {
    my ($name, $user, $pass) = @_;
    my $sock = IO::Socket::UNIX->new(Peer => "$dir/$name.sock", Type => SOCK_STREAM) or die "$name: $!";
    $sock->autoflush(1);
    print $sock "CLACKS test\r\nOVERHEAD A " . encode_base64($user // 'u', '') . ':' . encode_base64($pass // 'p', '') . "\r\n";
    return $sock;
}

sub cmd {
    my ($sock, $cmd) = @_;
    print $sock "$cmd\r\n";
    return;
}

sub get {
    my ($sock, $key) = @_;
    cmd($sock, "RETRIEVE $key");
    my $val = 'NO ANSWER';
    eval {
        local $SIG{ALRM} = sub { die "timeout\n" };
        alarm 8;
        while(my $line = <$sock>) {
            $line =~ s/[\r\n]+$//;
            if($line =~ /^RETRIEVED \Q$key\E=(.*)/) { $val = $1; last; }
            if($line eq "NOTRETRIEVED $key") { $val = undef; last; }
        }
        alarm 0;
    };
    return $val;
}

sub keylist {
    my ($sock) = @_;
    cmd($sock, 'KEYLIST');
    my @keys;
    while(my $line = <$sock>) {
        push @keys, $1 if($line =~ /^KEY ([^\r\n]+)/);
        last if($line =~ /^KEYLISTEND/);
    }
    return join(',', grep { !/^VERSION/ } @keys);
}

# Wait until a value written on one server shows up on the other
sub wait_link {
    my ($from, $to) = @_;
    my $mark = 'mark' . int(rand(1_000_000_000));
    my $end = time + 20;
    while(time < $end) {
        # Write it again every time. If the clock of this server is behind, a marker from before
        # the reconnect is rightfully removed by a newer CLEARCACHE
        cmd($from, "STORE $mark=1");
        return 1 if(defined(get($to, $mark)));
        sleep 0.1;
    }
    return 0;
}

sub logfile {
    my ($name) = @_;
    open(my $fh, '<', "$dir/$name.log") or return '';
    local $/ = undef;
    return scalar <$fh>;
}

subtest 'concurrent writes' => sub {
    write_config('m');
    write_config('s1', master => 'm');
    write_config('s2', master => 'm');
    start($_) foreach(qw[m s1 s2]);
    my ($m, $s1, $s2) = map { conn($_) } qw[m s1 s2];
    ok(wait_link($s1, $s2) && wait_link($m, $s1), 'links are up');

    foreach my $i (1..50) {
        cmd($m, "STORE R$i=M");
        cmd($s1, "STORE R$i=S1");
        cmd($s2, "SETANDSTORE R$i=S2");
        cmd($i % 2 ? $m : $s1, "REMOVE R$i") if($i > 25);
    }
    cmd($_, 'INCREMENT C=5') foreach(($m, $s1, $s2) x 20);
    cmd($s2, 'DECREMENT C=100');
    sleep 1;

    my $diverged = 0;
    foreach my $i (1..50) {
        my @vals = map { get($_, "R$i") // 'none' } ($m, $s1, $s2);
        $diverged++ if($vals[0] ne $vals[1] || $vals[0] ne $vals[2]);
    }
    is($diverged, 0, 'all servers agree on all keys');
    is(join(',', map { get($_, 'C') } ($m, $s1, $s2)), '200,200,200', 'no counts lost');
    is(keylist($s1), keylist($m), 'KEYLIST is identical');

    cmd($s1, 'STORE gone=1');
    sleep 0.3;
    cmd($s2, 'REMOVE gone');
    sleep 0.5;
    unlike(keylist($_), qr/gone/, 'KEYLIST has no deleted keys') foreach($m, $s1, $s2);

    cmd($s1, 'CLEARCACHE');
    cmd($s1, 'STORE afterclear=1');
    sleep 0.5;
    is(keylist($_), 'afterclear', 'CLEARCACHE works on all servers') foreach($m, $s1, $s2);

    my $reader = conn('s1', 'reader', 'r');
    cmd($reader, 'STORE forbidden=1');
    cmd($reader, 'CLEARCACHE');
    sleep 0.5;
    is(get($_, 'forbidden'), undef, 'no STORE without write permission') foreach($m, $s1, $s2);
    is(get($m, 'afterclear'), 1, 'no CLEARCACHE without manage permission');
    stop(qw[s2 s1 m]);
};

subtest 'access time' => sub {
    write_config('m', stale => 4, deleted => 60);
    write_config('s1', master => 'm', stale => 4, deleted => 60);
    write_config('s2', master => 'm', stale => 4, deleted => 60);
    start($_) foreach(qw[m s1 s2]);
    my ($m, $s1, $s2) = map { conn($_) } qw[m s1 s2];
    ok(wait_link($s1, $s2) && wait_link($m, $s1), 'links are up');
    cmd($m, 'STORE used=v1');
    cmd($m, 'STORE unused=v1');
    foreach(1..40) {
        get($s1, 'used');
        sleep 0.2;
    }
    is(get($_, 'used'), 'v1', 'key that is only read on one server stays on all') foreach($m, $s2);
    is(get($_, 'unused'), undef, 'unused key expires') foreach($m, $s1, $s2);
    stop(qw[s2 s1 m]);
};

subtest 'link outage' => sub {
    write_config('m', persist => 1);
    write_config('s1', master => 'm');
    # Slave clock is way off
    start('m');
    start('s1', -5000);
    my ($m, $s1) = (conn('m'), conn('s1'));
    ok(wait_link($s1, $m) && wait_link($m, $s1), 'link is up');
    cmd($s1, "STORE $_=old") foreach(qw[removed changedm changeds]);
    sleep 0.5;
    is(get($m, 'removed'), 'old', 'synced before outage');
    cmd($m, 'STORE changeds=older');
    sleep 0.3;

    kill 'STOP', $pids{s1};
    stop('m');
    start('m');
    $m = conn('m');
    is(get($m, 'changedm'), 'old', 'persistance file was loaded');
    cmd($m, 'REMOVE removed');
    cmd($m, 'STORE changedm=new');
    sleep 0.5;
    # Nobody is listening on the master socket while the slave writes
    kill 'STOP', $pids{m};
    kill 'CONT', $pids{s1};
    cmd($s1, 'STORE changeds=new');
    is(get($s1, 'changeds'), 'new', 'written on slave during outage');
    kill 'CONT', $pids{m};

    ok(wait_link($s1, $m) && wait_link($m, $s1), 'link is up again');
    foreach my $sock ($m, $s1) {
        is(get($sock, 'removed'), undef, 'deleted key stays deleted');
        is(get($sock, 'changedm'), 'new', 'newest value wins (master)');
        is(get($sock, 'changeds'), 'new', 'newest value wins (slave)');
    }

    # CLEARCACHE while the slave is away
    kill 'STOP', $pids{s1};
    stop('m');
    start('m');
    $m = conn('m');
    cmd($m, 'CLEARCACHE');
    get($m, 'x');
    stop('m');
    start('m');
    kill 'CONT', $pids{s1};
    $m = conn('m');
    ok(wait_link($s1, $m) && wait_link($m, $s1), 'link is up again');
    is(get($_, 'changedm'), undef, 'CLEARCACHE reaches server that was disconnected') foreach($m, $s1);
    stop(qw[s1 m]);
};

subtest 'config, old files and refused links' => sub {
    write_config('m', persist => 1, stale => 100, deleted => 50);
    my $now = time;
    open(my $fh, '>', "$dir/m.dat") or die $!;
    print $fh chr(0) . 'CLACKSV3' . Dump({
        live => {data => 'x', cachetime => $now - 50, accesstime => $now - 5, deleted => 0},
        dead => {data => '', cachetime => $now - 50, accesstime => 0, deleted => 1},
    }) . chr(0) . 'CLACKSV3';
    close $fh;
    start('m');
    my $m = conn('m');
    is(get($m, 'live'), 'x', 'old persistance file can be loaded');
    is(get($m, 'dead'), undef, 'deleted entry is still deleted');
    like(logfile('m'), qr/deletedcachetime must be longer than stalecachetime, using 200/, 'deletedcachetime gets corrected');

    cmd($m, 'OVERHEAD I 1');
    my $answer = '';
    while(my $line = <$m>) {
        $answer .= $line;
    }
    like($answer, qr/OVERHEAD E interclacks_version_mismatch/, 'old server gets refused');
    unlike($answer, qr/KEYVERSION|OVERHEAD L/, 'no sync with old server');

    write_config('s1', master => 'm', appname => 'Test m');
    start('s1');
    sleep 1;
    like(logfile('m'), qr/duplicate_serverid/, 'duplicate server ID gets refused');
    stop(qw[s1 m]);
};

subtest 'TLS' => sub {
    my $probe = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1) or die $!;
    my $port = $probe->sockport;
    close $probe;
    write_config('m', port => $port);
    write_config('s1', masterport => $port);
    start('m');
    my $silent = IO::Socket::INET->new(PeerAddr => "127.0.0.1:$port") or die $!;
    my $garbage = IO::Socket::INET->new(PeerAddr => "127.0.0.1:$port") or die $!;
    print $garbage "GET / HTTP/1.0\r\n\r\n";
    $garbage->flush;
    sleep 0.5;
    my $start = time;
    my $m = conn('m');
    is(get($m, 'x'), undef, 'server still answers with a silent TLS peer');
    cmp_ok(time - $start, '<', 1, '...without delay');

    start('s1');
    my $s1 = conn('s1');
    ok(wait_link($s1, $m) && wait_link($m, $s1), 'interclacks link over TLS');
    my $big = 'x' x 300_000;
    cmd($m, "STORE big=$big");
    ok(wait_link($m, $s1), 'link still works');
    is(length(get($s1, 'big')), 300_000, 'big value');
    my $client = Net::Clacks::Client->new('127.0.0.1', $port, 'u', 'p', 'tlsclient');
    is($client->retrieve('big'), $big, 'TLS client');

    local $SIG{ALRM} = sub { die "timeout\n" };
    my $closed = 0;
    eval {
        alarm 25;
        my $bytes = sysread($silent, my $buf, 100);
        $closed = 1 if(!$bytes);
        alarm 0;
    };
    ok($closed, 'silent peer gets disconnected');
    stop(qw[s1 m]);
};

subtest 'LISTEN survives reconnect' => sub {
    write_config('m');
    start('m');
    my $listener = Net::Clacks::Client->newSocket("$dir/m.sock", 'u', 'p', 'listener');
    $listener->listen('X');
    $listener->listen('Y');
    $listener->unlisten('Y');
    $listener->doNetwork();
    my $sender = conn('m');

    my $received = sub {
        my %types;
        my $val = int(rand(1_000_000));
        cmd($sender, "SET Y=$val");
        cmd($sender, "SET X=$val");
        foreach(1..10) {
            sleep 0.05;
            $listener->doNetwork();
            while(my $msg = $listener->getNext()) {
                $types{$msg->{type}}++;
                $types{"got$msg->{name}"}++ if($msg->{type} eq 'set');
            }
        }
        return \%types;
    };
    is($received->()->{gotX}, 1, 'message received');

    $listener->{requesttimeout} = 1;
    kill 'STOP', $pids{m};
    {
        local $SIG{__WARN__} = sub {};
        $listener->retrieve('foo');
    }
    kill 'CONT', $pids{m};
    $listener->doNetwork(); # reconnects
    sleep 0.3;
    my $types = $received->();
    is($types->{reconnected}, 1, 'reconnected after timeout');
    is($types->{gotX}, 1, 'still listening after timeout');
    is($types->{gotY}, undef, 'UNLISTEN is remembered');

    stop('m');
    $listener->doNetwork(); # detects EOF
    start('m');
    $sender = conn('m');
    $listener->doNetwork(); # reconnects
    sleep 0.3;
    $types = $received->();
    is($types->{disconnect}, 1, 'disconnect is reported');
    is($types->{reconnected}, 1, 'only one reconnect');
    is($types->{gotX}, 1, 'still listening after server restart');
    stop('m');
};

done_testing();
