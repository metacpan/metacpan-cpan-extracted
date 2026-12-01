use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;
use IO::Select;
use POSIX ();
use Time::HiRes qw(time sleep);
use TempNats;
use App::teai::Config;
use App::teai::Bus;
use App::teai::Wire ();

my $srv = TempNats->start;
my $from = 'claude-aaaaaaaaaa';
my $senv = $srv->env(TEAI_SESSION => $from);

my ($rc, $out, $err) = teai($senv, 'init');
is $rc, 0, 'init' or diag $err;

local @ENV{keys %$senv} = values %$senv;
delete @ENV{grep { /^TEAI_/ && !exists $senv->{$_} } keys %ENV};
my $bus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
sub call ($m, @a) { $bus->await(sub ($done) { $bus->$m(@a, $done) }) }

my $sid = call('create_session', 'codex');
my $env = $srv->env(TEAI_SESSION => $sid);

sub now () { App::teai::Bus::now() }
sub queue ($body, %f) {
    call('publish', App::teai::Wire::session_subject($f{to} // $sid, $from),
        { kind => 'msg', body => $body, (defined $f{thread} ? (thread => $f{thread}) : ()) });
}
sub info ($s = $sid) { call('consumer_info', $s) }
sub pending () { teai($env, 'pending') }
sub inbox (@a) { teai($env, 'inbox', @a) }
sub bodies ($o) { [map { (split /\n/, $_, 2)[1] =~ s/\n\z//r } split /^(?=--- #)/m, $o] }
sub got ($r) { [map { $_->{body} } @{ $r->{records} }] }
sub lock_held ($s = $sid) { my $fh = App::teai::Config::reader_lock($s, 1); !defined $fh }
sub until_true ($cond, $secs = 20) {
    my $t = time + $secs;
    until ($cond->()) {
        return 0 if time > $t;
        my $w = EV::timer 0.05, 0, sub {};
        EV::run(EV::RUN_ONCE);
    }
    return 1;
}
sub pump ($secs) { my $t = time + $secs; until_true(sub { time > $t }) }

sub collect (%o) {
    my $wait = delete $o{wait} // 0;
    my $lease;
    my $r = $bus->await(sub ($done) {
        $lease = $bus->collect(session => $sid, deadline => now() + $wait, %o, sub ($res) { $done->($res) });
    });
    return ($r, $lease);
}
sub settle ($r, @ack) {
    my $e;
    $bus->await(sub ($done) { $r->{settle}->([@ack], sub ($err = undef) { $e = $err; $done->(1) }) });
    return $e;
}

sub hold_lock ($session, $secs) {
    pipe my ($r, $w) or die "pipe: $!";
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        close $r;
        my $fh = App::teai::Config::reader_lock($session, 1) or POSIX::_exit(1);
        syswrite $w, "held\n";
        sleep $secs;
        POSIX::_exit(0);
    }
    close $w;
    my $line = IO::Select->new($r)->can_read(20) ? <$r> : undef;
    die "lock holder did not start\n" unless ($line // '') eq "held\n";
    return $pid;
}

{
    my $ghost = 'codex-zzzzzzzzzz';
    ($rc, $out, $err) = teai($srv->env(TEAI_SESSION => $ghost), 'pending');
    is $rc, 0, 'pending for a session without a consumer exits 0' or diag $err;
    is $out, "0\n", 'prints 0';
    ok !info($ghost), 'and creates no consumer';
    ($rc, $out, $err) = teai($srv->env, 'pending');
    is $rc, 2, 'pending without a session exits 2';
    like $err, qr/^teai: no session: run 'teai join' and export TEAI_SESSION$/m, 'the existing message';
    ($rc, $out, $err) = teai($env, 'pending', 'x');
    is $rc, 2, 'pending takes no arguments';
    ($rc, $out, $err) = teai($srv->env(TEAI_SESSION => $sid, TEAI_URL => 'nats://127.0.0.1:1'), 'pending');
    is $rc, 3, 'broker failure exits 3';
    is $out, '', 'nothing printed';
    ($rc, $out, $err) = pending();
    is $rc, 0, 'pending exits 0' or diag $err;
    is $out, "0\n", 'empty inbox';
}

{
    queue('P1');
    queue('P2');
    ($rc, $out, $err) = pending();
    is $out, "2\n", 'two queued';
    my ($r, $lease) = collect(drain => 1);
    is_deeply got($r), [qw(P1 P2)], 'drain collects both';
    ok lock_held(), 'the lease holds the reader lock';
    is info()->{num_ack_pending}, 2, 'held unacked';
    ($rc, $out, $err) = pending();
    is $out, "2\n", 'pending counts held records';
    is settle($r, @{ $r->{records} }), undef, 'settle reports no error';
    ok !lock_held(), 'settle releases the lock';
    my $i = info();
    is $i->{num_ack_pending}, 0, 'acked';
    is $i->{num_pending}, 0, 'nothing left';
    ($rc, $out) = pending();
    is $out, "0\n", 'pending 0 after the ack';
    my $calls = 0;
    $r->{settle}->([], sub ($e = undef) { $calls++ });
    is $calls, 0, 'a second settle never calls back synchronously';
    ok until_true(sub { $calls }), 'it only calls back';
    pump(0.2);
    is $calls, 1, 'once';
    $lease->cancel;
    is info()->{num_pending}, 0, 'nothing handed back after the ack';
}

{
    queue('N1');
    queue('N2');
    my ($r) = collect(drain => 1);
    is_deeply got($r), [qw(N1 N2)], 'collected';
    settle($r);
    my $t0 = time;
    ($rc, $out, $err) = inbox('--wait', 5);
    is_deeply bodies($out), [qw(N1 N2)], 'settle with nothing to ack hands both back' or diag $err;
    is scalar(() = $out =~ /delivered=2$/mg), 2, 'redelivered, not new';
    cmp_ok time - $t0, '<', 5, 'at once, not after the ack wait';
}

{
    my $u = queue('U1');
    my $k = queue('K1', thread => 'K');
    my ($r) = collect(wait => 5, keep => sub ($rec) { ($rec->{thread} // '') eq 'K' });
    is_deeply [map { $_->{seq} } @{ $r->{records} }], [$k], 'only the kept record returned';
    is info()->{num_ack_pending}, 2, 'the skipped record is held too';
    settle($r, @{ $r->{records} });
    ($rc, $out, $err) = inbox();
    is_deeply bodies($out), ['U1'], 'the skipped record stays in the inbox, the kept one is acked';
    like $out, qr/^--- #\Q$u\E .* delivered=2$/m, 'handed back once, at settle';
}

{
    queue("L$_") for 1 .. 3;
    my ($r) = collect(drain => 1, limit => 1);
    is_deeply got($r), ['L1'], 'limit 1';
    my $i = info();
    is $i->{num_pending}, 2, 'two left unfetched';
    is $i->{num_ack_pending}, 1, 'one held';
    settle($r, @{ $r->{records} });
    ($r) = collect();
    is_deeply got($r), ['L2'], 'without drain the first wanted record ends it';
    settle($r, @{ $r->{records} });
    queue('L4');
    ($r) = collect(drain => 1);
    is_deeply got($r), [qw(L3 L4)], 'drain returns all queued';
    settle($r, @{ $r->{records} });
    is info()->{num_pending}, 0, 'all taken';
}

{
    queue('W1');
    queue('W2', thread => 'W');
    queue('W3');
    my ($r) = collect(wait => 5, want => sub ($rec) { ($rec->{thread} // '') eq 'W' });
    is_deeply got($r), [qw(W1 W2)], 'want ends the collect, kept records met on the way included';
    settle($r, @{ $r->{records} });
    my $asked = 0;
    ($r) = collect(wait => 1, want => sub ($rec) { $asked++; 1 }, keep => sub ($rec) { 0 });
    is_deeply got($r), [], 'nothing kept';
    is $asked, 0, 'want is asked only about kept records';
    settle($r);
    ($rc, $out) = inbox();
    is_deeply bodies($out), ['W3'], 'nothing lost';
}

{
    my $t0 = time;
    my ($r) = collect(wait => 3, drain => 1);
    my $took = time - $t0;
    is_deeply $r->{records}, [], 'empty inbox collects nothing';
    cmp_ok $took, '>=', 2.9, 'waited until the deadline';
    cmp_ok $took, '<', 6, 'and no longer';
    is settle($r), undef, 'empty settle';
    ok !lock_held(), 'lock released';
}

{
    queue('B1');
    my $holder = hold_lock($sid, 10);
    my ($calls, $res) = (0);
    my $lease = $bus->collect(session => $sid, deadline => now() + 5, sub ($r) { $calls++; $res = $r });
    is $calls, 0, 'the callback never runs before collect returns';
    my $t0 = time;
    ok until_true(sub { $calls }), 'called back';
    my $took = time - $t0;
    kill 'KILL', $holder;
    waitpid $holder, 0;
    is_deeply $res, { busy => 1 }, 'busy while another reader holds the lock';
    cmp_ok $took, '<', 1, 'without waiting';
    my $i = info();
    is $i->{num_ack_pending}, 0, 'nothing fetched';
    is $i->{num_pending}, 1, 'the message stays queued';
    $lease->cancel;
    pump(0.2);
    is $calls, 1, 'cancel after busy calls nothing';
    my ($r) = collect();
    is_deeply got($r), ['B1'], 'next collect gets it';
    settle($r, @{ $r->{records} });
}

{
    my $c = queue('C1');
    my ($lease, $t_cancel);
    my $calls = 0;
    my $tick = EV::timer 1, 0, sub { $t_cancel = time; $lease->cancel };
    my $r = $bus->await(sub ($done) {
        $lease = $bus->collect(session => $sid, deadline => now() + 15, keep => sub ($rec) { 0 },
            sub ($res) { $calls++; $done->($res) });
    });
    is_deeply $r, { cancelled => 1 }, 'cancel during a wait';
    cmp_ok time - $t_cancel, '<', 2, 'settled at once';
    ok !lock_held(), 'lock released';
    $lease->cancel;
    pump(0.2);
    is $calls, 1, 'called back once';
    ($rc, $out, $err) = inbox('--no-wait-lock', '--wait', 5);
    is $rc, 0, 'a CLI reader gets the lock' or diag $err;
    is_deeply bodies($out), ['C1'], 'and the held record';
    like $out, qr/^--- #\Q$c\E .* delivered=[23]$/m, 'NAKed by cancel (and once more by the open pull it bounced to)';
}

{
    my $c = queue('X1');
    my $xb = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
    my ($lease, $sync);
    my $tick = EV::timer 1, 0, sub { $lease->cancel; $sync = $lease->{calls} };
    my $r = $xb->await(sub ($done) {
        $lease = $xb->collect(session => $sid, deadline => now() + 15, keep => sub ($rec) { 0 }, sub ($res) {
            $lease->{calls}++;
            $xb->nats->disconnect;
            $done->($res);
        });
    });
    is_deeply $r, { cancelled => 1 }, 'cancelled, then the connection closed at once';
    is $sync, undef, 'cancel never calls back synchronously';
    my $t0 = time;
    ($rc, $out, $err) = inbox('--no-wait-lock', '--wait', 5);
    is_deeply bodies($out), ['X1'], 'the record bounced into the open pull was NAKed before the callback' or diag $err;
    cmp_ok time - $t0, '<', 5, 'not left to the ack wait';

    my $yb = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 1);
    my $res;
    my $l = $yb->collect(session => $sid, deadline => now() + 15, sub ($x) { $res = $x });
    pump(0.3);
    $yb->nats->disconnect;
    pump(0.3);
    is $res, undef, 'a closed connection on a reconnecting bus: still waiting';
    $l->cancel;
    is $res, undef, 'cancel on a closed connection does not call back synchronously';
    ok until_true(sub { $res }), 'but calls back';
    is_deeply $res, { cancelled => 1 }, 'with cancelled';
    ok !lock_held(), 'lock released';
}

{
    my $lease;
    my $tick = EV::timer 0.5, 0, sub { $lease->cancel };
    my $r = $bus->await(sub ($done) {
        $lease = $bus->collect(session => $sid, deadline => now() + 15, sub ($res) { $done->($res) });
    });
    is_deeply $r, { cancelled => 1 }, 'an idle collect cancelled';
    queue("late$_") for 1, 2;
    ($rc, $out, $err) = inbox('--no-wait-lock');
    is_deeply bodies($out), [qw(late1 late2)], 'two records queued at once after the cancel reach the next reader, in order'
        or diag $err;
    unlike $out, qr/delivered=/, 'none went to the cancelled pull';
}

{
    my $holder = hold_lock($sid, 10);
    my $res;
    my $lease = $bus->collect(session => $sid, deadline => now() + 5, sub ($r) { $res = $r });
    $lease->cancel;
    ok until_true(sub { $res }), 'busy, cancelled in the same tick: called back';
    kill 'KILL', $holder;
    waitpid $holder, 0;
    is_deeply $res, { cancelled => 1 }, 'with cancelled, not busy';
}

{
    queue("S$_") for 1 .. 40;
    my $t0 = time;
    my ($r) = collect(drain => 1, stop => now() + 0.5, keep => sub ($rec) { sleep 0.05; 1 });
    my $took = time - $t0;
    cmp_ok scalar @{ $r->{records} }, '<', 40, 'stop ends a drain that is still finding records (' . @{ $r->{records} } . ')';
    cmp_ok $took, '<', 1.5, 'near the stop';
    ok !$r->{full}, 'not full';
    ok $r->{stopped}, 'stopped: the stop cut the drain';
    settle($r);
    ($r) = collect(stop => now() + 0.5, keep => sub ($rec) { sleep 0.05; 0 });
    is_deeply $r->{records}, [], 'a scan that keeps nothing';
    ok $r->{stopped}, 'stopped: the stop cut the scan';
    settle($r);
    ($r) = collect(wait => 1, keep => sub ($rec) { 0 }, max_held => 25);
    is_deeply $r->{records}, [], 'nothing kept';
    ok $r->{full}, 'max_held unkept records: full';
    is info()->{num_ack_pending}, 25, 'it stopped at 25 held';
    settle($r);
    ($rc, $out) = inbox();
    is scalar @{ bodies($out) }, 40, 'all 40 still queued';

    queue("L$_") for 1 .. 3;
    $t0 = time;
    ($r) = collect(wait => 5, stop => now() + 1, keep => sub ($rec) { 0 });
    cmp_ok time - $t0, '>=', 0.9, 'a scan that passed every queued record waits until the stop';
    ok !$r->{stopped}, 'and is not stopped';
    settle($r);
    ($r) = collect(wait => 5, drain => 1, stop => now() + 1);
    is_deeply got($r), [qw(L1 L2 L3)], 'a drain that empties the inbox before the stop';
    ok !$r->{stopped}, 'is not stopped';
    settle($r, @{ $r->{records} });
}

{
    queue(q{D1});
    my ($r, $lease) = collect();
    is_deeply got($r), ['D1'], 'collected';
    undef $lease;
    pump(0.2);
    ok lock_held(), 'the settle callback keeps the lease alive';
    undef $r;
    ok until_true(sub { !lock_held() }), 'dropping the lease unsettled releases the lock';
    ($rc, $out, $err) = inbox('--no-wait-lock', '--wait', 5);
    is_deeply bodies($out), ['D1'], 'and hands the record back' or diag $err;
    like $out, qr/delivered=2$/m, 'NAKed';

    queue('D2');
    my $res;
    {
        my $l = $bus->collect(session => $sid, deadline => now() + 15, sub ($x) { $res = $x });
    }
    ok until_true(sub { $res }), 'a lease dropped while collecting still completes';
    is_deeply got($res), ['D2'], 'and reports its records';
    undef $res;
    ok until_true(sub { !lock_held() }), 'dropping its settle releases the lock';
    ($rc, $out, $err) = inbox('--no-wait-lock', '--wait', 5);
    is_deeply bodies($out), ['D2'], 'and hands the record back' or diag $err;
}

{
    my $dsid = 'codex-dedupe0001';
    my $cfg = {
        durable_name => "s_$dsid", filter_subject => "teai.s.$dsid.>", deliver_policy => 'all',
        ack_policy => 'explicit', ack_wait => App::teai::Wire::ns(1),
    };
    $bus->await(sub ($d) { $bus->js->consumer_create('TEAI', $cfg, sub ($i, $e = undef) { $d->($i, $e) }) });
    my $seq = queue('dup', to => $dsid);
    my ($r) = collect(session => $dsid, wait => 3.5, want => sub ($rec) { 0 });
    is_deeply [map { $_->{seq} } @{ $r->{records} }], [$seq], 'a record redelivered during the collect is kept once';
    cmp_ok $r->{records}[0]{delivered}, '>=', 2, 'it was redelivered';
    settle($r);
    ($r) = collect(session => $dsid, wait => 5);
    is_deeply [map { $_->{seq} } @{ $r->{records} }], [$seq], 'the repeat was not acked: settle handed it back';
    settle($r, @{ $r->{records} });
    is info($dsid)->{num_ack_pending}, 0, 'acked through the latest delivery';
}

{
    my $rs = TempNats->start;
    my $renv = $rs->env(TEAI_SESSION => $from);
    local $ENV{TEAI_URL} = $rs->url;
    my $mk = sub ($re) { App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => $re) };
    my $rbus = $mk->(1);
    $rbus->await(sub ($d) { $rbus->init($d) });
    my $rsid = $rbus->await(sub ($d) { $rbus->create_session('codex', $d) });

    my $probe = $mk->(0);
    my $phase = 0;
    my $tick = EV::timer 0.05, 0.05, sub {
        if ($phase == 0) {
            $phase = 1;
            $probe->consumer_info($rsid, sub ($i, $e = undef) { $phase = ($i // {})->{num_waiting} ? 2 : 0 });
        }
        elsif ($phase == 2) {
            $probe->nats->disconnect;
            $rs->restart('KILL');
            $phase = 3;
        }
        elsif ($phase == 3 && $rbus->{disconnects} && $rbus->nats->is_connected) {
            $phase = 4;
            my ($c, $o, $e) = teai($renv, 'send', "session:$rsid", 'after restart');
            diag $e if $c;
        }
    };
    my $lease;
    my $t0 = time;
    my $r = $rbus->await(sub ($d) {
        $lease = $rbus->collect(session => $rsid, deadline => now() + 30, sub ($res) { $d->($res) });
    });
    my $took = time - $t0;
    undef $tick;
    is_deeply got($r), ['after restart'], 'collect waits out a broker restart' or diag explain $r;
    cmp_ok $took, '<', 20, 'and fetches again once reconnected';
    is $rbus->await(sub ($d) { $r->{settle}->($r->{records}, sub ($e = undef) { $d->(1, $e) }) }), 1, 'settled';
    $rbus->nats->disconnect;

    my $ebus = $mk->(0);
    my $halt = EV::timer 0.5, 0, sub { $rs->halt };
    $t0 = time;
    $r = $ebus->await(sub ($d) {
        $lease = $ebus->collect(session => $rsid, deadline => now() + 15, sub ($res) { $d->($res) });
    });
    $took = time - $t0;
    like $r->{error} // '', qr/\A(?:not connected|disconnected)\z/, 'a drop without reconnect is an error'
        or diag explain $r;
    cmp_ok $took, '<', 5, 'reported at once';
    ok !lock_held($rsid), 'lock released';
}

done_testing;
