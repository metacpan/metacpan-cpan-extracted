use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;
use IO::Socket::INET;
use IO::Select;
use POSIX ();
use Time::HiRes qw(time);
use TempNats;
use App::teai::Config;
use App::teai::Bus;
use App::teai::Err;
use EV::Nats::KV;

my $srv = TempNats->start;
my $env = $srv->env;

my @BUCKETS = qw(teai_removed teai_peers teai_rounds teai_leads);
my $READY = join '', map { "$_\n" } 'stream TEAI ready', map { "bucket $_ ready" } @BUCKETS;

sub bus_of ($s) {
    my $e = $s->env;
    local @ENV{keys %$e} = values %$e;
    delete local @ENV{grep { /^TEAI_/ && !exists $e->{$_} } keys %ENV};
    return App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
}

sub stream_info ($name, $s = $srv) {
    my $bus = bus_of($s);
    return $bus->await(sub ($done) { $bus->js->stream_info($name, $done) });
}

sub errmsg ($e) { ref $e ? App::teai::Err::msg($e) : $e }

my ($rc, $out, $err) = teai($env, 'init');
is $rc, 0, 'init exits 0' or diag $err;
is $out, $READY, 'init output';
for ([teai_removed => 691200000000000], [teai_peers => 120000000000], [teai_rounds => 2592000000000000], [teai_leads => 0]) {
    my ($b, $age) = @$_;
    my $c = stream_info("KV_$b")->{config};
    is $c->{max_age}, $age, "$b max_age";
    is $c->{max_msgs_per_subject}, 1, "$b history 1";
}

{
    local @ENV{keys %$env} = values %$env;
    delete @ENV{grep { /^TEAI_/ && !exists $env->{$_} } keys %ENV};
    my $bus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
    my $info = $bus->await(sub ($done) { $bus->js->stream_info('TEAI', $done) });
    my $c = $info->{config};
    is $c->{max_age}, 604800000000000, 'max_age';
    is $c->{max_msg_size}, 1048576, 'max_msg_size';
    is $c->{duplicate_window}, 120000000000, 'duplicate_window';
    is_deeply $c->{subjects}, ['teai.>'], 'subjects';
}

($rc, $out, $err) = teai($env, 'init');
is $rc, 0, 'second init exits 0' or diag $err;
is $out, $READY, 'second init output';

{
    my $old = TempNats->start;
    my $e = $old->env;
    local @ENV{keys %$e} = values %$e;
    delete local @ENV{grep { /^TEAI_/ && !exists $e->{$_} } keys %ENV};
    my $bus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
    $bus->await(sub ($done) { $bus->js->stream_create(App::teai::Bus::stream_config(), $done) });
    $bus->await(sub ($done) { $bus->publish('teai.s.codex-aaaaaaaaaa.claude-aaaaaaaaaa', { kind => 'msg', body => 'kept' }, $done) });
    ok !eval { stream_info("KV_$_", $old); 1 }, "no bucket $_ before" for @BUCKETS;
    my $before = stream_info('TEAI', $old);
    ($rc, $out, $err) = teai($e, 'init');
    is $rc, 0, 'init on a 0.06 hub exits 0' or diag $err;
    is $out, $READY, 'init on a 0.06 hub output';
    my $after = stream_info('TEAI', $old);
    is_deeply $after->{config}, $before->{config}, 'the TEAI stream config is unchanged';
    is $after->{state}{messages}, 1, 'its messages are kept';
    ok eval { stream_info("KV_$_", $old); 1 }, "bucket $_ added" for @BUCKETS;
}

{
    my $old = TempNats->start;
    my $bus = bus_of($old);
    my %v07 = (
        teai_removed => { max_history => 1, max_age => 691200000000000 },
        teai_peers   => { max_history => 1, max_age => 120000000000 },
    );
    $bus->await(sub ($done) { $bus->js->stream_create(App::teai::Bus::stream_config(), $done) });
    for my $b (sort keys %v07) {
        my $kv = EV::Nats::KV->new(js => $bus->js, bucket => $b);
        $bus->await(sub ($done) { $kv->create_bucket($v07{$b}, $done) });
    }
    $bus->await(sub ($done) { $bus->publish('teai.s.codex-aaaaaaaaaa.claude-aaaaaaaaaa', { kind => 'msg', body => 'kept' }, $done) });
    my %before = map { ($_ => stream_info($_, $old)->{config}) } 'TEAI', map { "KV_$_" } sort keys %v07;
    ($rc, $out, $err) = teai($old->env, 'init');
    is $rc, 0, 'init on a 0.07 hub exits 0' or diag $err;
    is $out, $READY, 'init on a 0.07 hub output';
    is_deeply stream_info($_, $old)->{config}, $before{$_}, "$_ config is unchanged" for sort keys %before;
    is stream_info('TEAI', $old)->{state}{messages}, 1, 'the 0.07 hub keeps its messages';
    ok eval { stream_info("KV_$_", $old); 1 }, "bucket $_ added to a 0.07 hub" for qw(teai_rounds teai_leads);
}

ok App::teai::Bus::version_ok($_), "$_ ok" for '2.10.0', '2.15.1', 'v2.10.0-RC.1', '3.0.0';
ok !App::teai::Bus::version_ok($_), ($_ // 'undef') . ' old' for '2.9.25', '1.4.0', 'v2.9.0', 'x', '', undef;

{
    my $bare = TempNats->start;
    my $bus = bus_of($bare);
    {
        no warnings 'redefine';
        local *EV::Nats::server_info = sub { '{"version":"2.9.25"}' };
        my $e = eval { $bus->await(sub ($d) { $bus->init($d) }); 1 } ? undef : $@;
        is ref $e && $e->{code}, 3, 'an old hub is refused with code 3';
        is errmsg($e), 'nats-server 2.9.25 is older than 2.10 (consumer metadata)', 'and named';
    }
    ok !eval { stream_info('TEAI', $bare); 1 }, 'the refusal creates nothing';

    my $fake = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 8, ReuseAddr => 1)
        or die "listen: $!";
    my $port = $fake->sockport;
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        my $c = IO::Select->new($fake)->can_read(10) && $fake->accept;
        if ($c) {
            syswrite $c, qq(INFO {"server_id":"OLD","version":"2.9.25","proto":1,"headers":true,"max_payload":4194304}\r\n);
            my $sel = IO::Select->new($c);
            while ($sel->can_read(10)) {
                my $n = sysread $c, my $chunk, 65536;
                last unless $n;
                my $pings = () = $chunk =~ /PING\r\n/g;
                syswrite $c, "PONG\r\n" x $pings if $pings;
            }
        }
        POSIX::_exit(0);
    }
    close $fake;
    ($rc, $out, $err) = teai($bare->env(TEAI_URL => "nats://127.0.0.1:$port"), 'init');
    waitpid $pid, 0;
    is $rc, 3, 'teai init on a 2.9 hub exits 3';
    is $err, "teai: nats-server 2.9.25 is older than 2.10 (consumer metadata)\n", 'and says why';
    is $out, '', 'and prints no ready line';

    $bus->await(sub ($done) { $bus->js->stream_create(App::teai::Bus::stream_config(), $done) });
    for my $case (['kv_entry', 'P.T'], ['kv_create', 'P.T', '{}'], ['kv_update', 'P.T', '{}', 1]) {
        my ($m, @a) = @$case;
        my ($r, $e) = $bus->await(sub ($done) { $bus->$m('teai_rounds', @a, sub (@r) { $done->([@r]) }) })->@*;
        ok !defined $r && App::teai::Bus::no_bucket($e), "$m on a hub without the bucket: no_bucket"
            or diag errmsg($e // 'no error');
    }
}

{
    my $bus = bus_of($srv);
    my sub call ($m, @a) { $bus->await(sub ($d) { $bus->$m(@a, $d) }) }
    my sub err_of ($m, @a) { eval { call($m, @a); 1 } ? undef : $@ }
    my $r1 = call('kv_create', 'teai_rounds', 'P.T', '{"a":1}');
    cmp_ok $r1, '>', 0, 'kv_create gives the revision';
    my $e = err_of('kv_create', 'teai_rounds', 'P.T', '{"a":2}');
    ok App::teai::Bus::kv_conflict($e), 'create of an existing key conflicts' or diag errmsg($e // 'no error');
    is_deeply call('kv_entry', 'teai_rounds', 'P.T'), { value => '{"a":1}', revision => $r1 }, 'kv_entry';
    my $r2 = call('kv_update', 'teai_rounds', 'P.T', '{"a":3}', $r1);
    cmp_ok $r2, '>', $r1, 'kv_update gives the new revision';
    $e = err_of('kv_update', 'teai_rounds', 'P.T', '{"a":4}', $r1);
    ok App::teai::Bus::kv_conflict($e), 'stale revision conflicts' or diag errmsg($e // 'no error');
    is_deeply call('kv_entry', 'teai_rounds', 'P.T'), { value => '{"a":3}', revision => $r2 }, 'the stale update changed nothing';
    is call('kv_entry', 'teai_rounds', 'P.Z'), undef, 'absent key';
    call('kv_delete', 'teai_rounds', 'P.T');
    is call('kv_entry', 'teai_rounds', 'P.T'), undef, 'deleted key';
    my $r3 = call('kv_create', 'teai_rounds', 'P.T', '{"a":5}');
    cmp_ok $r3, '>', $r2, 'a deleted key can be created again';
    ok !App::teai::Bus::kv_conflict($_), 'not a conflict: ' . ($_ // 'undef') for undef, 'stream not found (code 404)';
    call('kv_put', 'teai_removed', 'shell-kvkvkvkvkv', 'v') for 1 .. 2;
    is call('kv_put', 'teai_removed', 'shell-kvkvkvkvkv', 'v'), 1, 'kv_put still calls back with 1, not the revision';
    is call('kv_delete', 'teai_removed', 'shell-kvkvkvkvkv'), 1, 'kv_delete still calls back with 1';
}

{
    my $odd = TempNats->start;
    my $e = $odd->env;
    local @ENV{keys %$e} = values %$e;
    delete local @ENV{grep { /^TEAI_/ && !exists $e->{$_} } keys %ENV};
    my $bus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
    my $kv = EV::Nats::KV->new(js => $bus->js, bucket => 'teai_peers');
    $bus->await(sub ($done) { $kv->create_bucket({ max_history => 1, max_age => 60_000_000_000 }, $done) });
    ($rc, $out, $err) = teai($e, 'init');
    is $rc, 3, 'init with a bucket of another config exits 3';
    like $err, qr/^teai: bucket teai_peers: stream name already in use with a different configuration\b/,
        'and names the bucket';
    is stream_info('KV_teai_peers', $odd)->{config}{max_age}, 60_000_000_000, 'the bucket is left as it was';
}

my $small = TempNats->start(max_payload => '1MB');
($rc, $out, $err) = teai($small->env, 'init');
is $rc, 3, 'small max_payload refused';
like $err, qr/max_payload 1048576 is below 2097152/, 'max_payload message';

my $l = IO::Socket::INET->new(Listen => 1, LocalAddr => '127.0.0.1', LocalPort => 0) or die $!;
my $port = $l->sockport;
close $l;
my $t0 = time;
($rc, $out, $err) = teai($srv->env(TEAI_URL => "nats://127.0.0.1:$port"), 'init');
is $rc, 3, 'unreachable exits 3';
cmp_ok time - $t0, '<', 12, 'fails within 12s';
like $err, qr/cannot connect to nats:\/\/127\.0\.0\.1:/, 'unreachable message';

{
    local @ENV{keys %$env} = values %$env;
    delete @ENV{grep { /^TEAI_/ && !exists $env->{$_} } keys %ENV};
    my $bus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
    open my $kid, '-|', $^X, '-Ilib', '-MEV', '-MTime::HiRes=time', '-MApp::teai::Config', '-MApp::teai::Bus', '-e', <<'EOT'
EV::run(EV::RUN_NOWAIT);
sleep 6;
my $t0 = time;
my $bus = eval { App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0) };
print $bus ? sprintf('%.3f', time - $t0) : 'failed: ' . App::teai::Bus::_text($@);
EOT
        or die "spawn: $!";
    sleep 6;
    my $info = eval { $bus->await(sub ($done) { $bus->js->stream_info('TEAI', $done) }) };
    ok $info, 'await after blocking work' or diag $@ && (ref $@ ? $@->{msg} : $@);
    my $took = do { local $/; <$kid> } // '';
    close $kid;
    ok $took =~ /\A[0-9.]+\z/ && $took < 2, 'connect after blocking work, in a process that slept meanwhile' or diag $took;
}

done_testing;
