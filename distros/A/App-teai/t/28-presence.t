use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;
use Cwd ();
use EV;
use JSON::PP ();
use Time::HiRes ();
use TempNats;
use App::teai::Config;
use App::teai::Bus;
use App::teai::Presence;
use App::teai::Wire ();

my $UTC = qr/\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z\z/;

my $srv = TempNats->start;
my $env = $srv->env;
my ($rc, $out, $err) = teai($env, 'init');
is $rc, 0, 'init' or diag $err;
my $bare = TempNats->start;

local @ENV{keys %$env} = values %$env;
delete @ENV{grep { /^TEAI_/ && !exists $env->{$_} } keys %ENV};

sub bus_at ($url) {
    local $ENV{TEAI_URL} = $url;
    App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
}
my $bus = bus_at($srv->url);
my $bbus = bus_at($bare->url);
$bbus->await(sub ($done) { $bbus->js->stream_create(App::teai::Bus::stream_config(), $done) });

sub on ($b, $m, @a) { $b->await(sub ($done) { $b->$m(@a, $done) }) }
sub call ($m, @a) { on($bus, $m, @a) }
sub raw ($b, $m, @a) {
    my @r;
    $b->await(sub ($done) { $b->$m(@a, sub (@x) { @r = @x; $done->(1) }) });
    return @r;
}
sub info ($s) { call('consumer_info', $s) }
sub env_of ($s) { $srv->env(TEAI_SESSION => $s) }
sub loop_for ($secs) {
    my $over;
    EV::now_update();
    my $t = EV::timer $secs, 0, sub { $over = 1 };
    EV::run(EV::RUN_ONCE) until $over;
}
sub until_loop ($cond, $secs) {
    my $end = Time::HiRes::time() + $secs;
    until ($cond->()) {
        return 0 if Time::HiRes::time() > $end;
        loop_for(0.05);
    }
    return 1;
}
sub peer ($key) {
    my $v = call('kv_get', 'teai_peers', $key);
    return defined $v ? JSON::PP::decode_json($v) : undef;
}

{
    is call('kv_put', 'teai_removed', 'shell-kvkvkvkvkv', 'v1'), 1, 'kv_put';
    is call('kv_get', 'teai_removed', 'shell-kvkvkvkvkv'), 'v1', 'kv_get reads it back';
    is call('kv_get', 'teai_removed', 'shell-nonenonene'), undef, 'kv_get of an absent key';
    call('kv_put', 'teai_removed', 'shell-kvkvkvkvk2', 'v2');
    is_deeply call('kv_entries', 'teai_removed'), { 'shell-kvkvkvkvkv' => 'v1', 'shell-kvkvkvkvk2' => 'v2' }, 'kv_entries';
    is call('kv_delete', 'teai_removed', 'shell-kvkvkvkvkv'), 1, 'kv_delete';
    is call('kv_get', 'teai_removed', 'shell-kvkvkvkvkv'), undef, 'kv_get of a deleted key';
    is_deeply call('kv_entries', 'teai_removed'), { 'shell-kvkvkvkvk2' => 'v2' }, 'kv_entries leaves a deleted key out';
    call('kv_delete', 'teai_removed', 'shell-kvkvkvkvk2');
}

{
    my $s = 'shell-barebarebb';
    for my $case (['kv_get', 'teai_removed', $s], ['kv_put', 'teai_removed', $s, 'x'],
        ['kv_delete', 'teai_removed', $s], ['kv_entries', 'teai_peers']) {
        my ($r, $e) = raw($bbus, @$case);
        ok !defined $r && App::teai::Bus::no_bucket($e), "$case->[0] without the bucket" or diag $e;
    }
    my ($r, $e) = raw($bbus, 'removed', $s);
    is $r, 0, 'removed is 0 without the bucket' or diag $e;
    ($r, $e) = raw($bbus, 'mark_removed', $s, undef);
    ok !defined $r && App::teai::Bus::no_bucket($e), 'mark_removed fails without the bucket' or diag $e;
    ok !App::teai::Bus::no_bucket($_), "no_bucket('$_') is false" for 'no responders', 'request timeout';
    my $wrapped = eval { $bbus->await(sub ($done) { $bbus->kv_get('teai_removed', $s, $done) }) } ? undef : $@;
    ok App::teai::Bus::no_bucket($wrapped), 'no_bucket reads an error from await';
}

{
    my $s = 'codex-tombstoned';
    is call('removed', $s), 0, 'not removed before the mark';
    is call('mark_removed', $s, 'claude-aaaaaaaaaa'), 1, 'mark_removed';
    is call('removed', $s), 1, 'removed after the mark';
    my $v = JSON::PP::decode_json(call('kv_get', 'teai_removed', $s));
    is_deeply [ sort keys %$v ], [qw(by ts)], 'mark keys';
    is $v->{by}, 'claude-aaaaaaaaaa', 'mark by';
    like $v->{ts}, $UTC, 'mark ts is UTC';
    call('mark_removed', 'codex-anonymous', undef);
    is call('kv_get', 'teai_removed', 'codex-anonymous') =~ s/"ts":"[^"]+"/"ts":T/r, '{"by":null,"ts":T}',
        'mark by null, canonical';
    my $e = App::teai::Bus::removed_err($s);
    is App::teai::Err::code($e), 2, 'removed_err code';
    is App::teai::Err::msg($e), "session $s was removed: run teai join for a new one", 'removed_err text';
    is $e->{removed}, 1, 'removed_err carries the removed flag';
}

{
    my $g = call('create_session', 'codex');
    is call('remove_session', $g), 1, 'gated session removed';
    call('mark_removed', $g, undef);
    ($rc, $out, $err) = teai(env_of($g), 'inbox', '--wait', '1');
    is $rc, 2, 'inbox of a removed session exits 2';
    is $err, "teai: session $g was removed: run teai join for a new one\n", 'and says so';
    ok !info($g), 'the inbox is not created again';
    ($rc, $out, $err) = teai(env_of($g), 'inbox');
    is $rc, 2, 'inbox without a wait exits 2 too';
    ok !info($g), 'still not created';
    my $ran = $srv->dir . '/RAN';
    call('publish', "teai.s.$g.claude-aaaaaaaaaa", { kind => 'ask', body => 'brief' });
    ($rc, $out, $err) = teai($env, 'exec', '--session', $g, '--wait', '2', '--', 'sh', '-c', "touch '$ran'");
    is $rc, 2, 'exec on a removed session exits 2';
    is $err, "teai: session $g was removed: run teai join for a new one\n", 'exec says so';
    ok !-e $ran, 'the command did not run';
    ok !info($g), 'exec does not create it again';

    my $h = call('new_session', { agent => 'codex', project => 'P', role => 'rev' });
    call('remove_session', $h);
    ($rc, $out, $err) = teai(env_of($h), 'inbox');
    is $rc, 1, 'without a mark the read goes on' or diag $err;
    ok info($h), 'and creates the inbox again, as before';
    is_deeply call('session_attrs', $h), {}, 'without its attributes';

    my $g2 = call('create_session', 'codex');
    call('remove_session', $g2);
    {
        no warnings 'redefine';
        local *App::teai::Bus::removed = sub ($self, $s, $cb) { $cb->(undef, 'boom') };
        my $ok = eval { call('fetch', $g2, { no_wait => 1 }); 1 };
        my $e = $@;
        ok !$ok && ref $e && App::teai::Err::code($e) == 3 && App::teai::Err::msg($e) eq 'boom',
            'a failed mark lookup fails the repair' or diag explain $e;
    }
    ok !info($g2), 'and creates nothing';
}

{
    local $ENV{TEAI_TEST_PRESENCE_BEAT} = 0.5;
    local $ENV{TEAI_HOST} = 'my.host name';
    my $s = 'codex-presentppp';
    my @warned;
    local $SIG{__WARN__} = sub { push @warned, @_ };
    my $key = App::teai::Presence::key($s);
    like $key, qr/\Amy_host_name\.\Q$s\E\.$$-\d+\z/, 'host reduced';
    my $p = App::teai::Presence->new(kind => 'wait', session => $s, bus => sub { $bus });
    ok until_loop(sub { peer($key) }, 1), 'presence written at once';
    my $v = peer($key) // {};
    like delete $v->{ts}, $UTC, 'ts is UTC';
    is_deeply $v, { agent => 'codex', kind => 'wait', pid => $$, cwd => Cwd::getcwd(),
        project => App::teai::Config::project(), role => undef },
        'presence value';
    like call('kv_get', 'teai_peers', $key), qr/\A\{"agent":"codex","cwd":.+?,"kind":"wait","pid":$$,"project":/,
        'canonical, pid a number';
    my $ts = (peer($key) // {})->{ts} // '';
    ok until_loop(sub { ((peer($key) // {})->{ts} // '') ne $ts }, 2), 'the beat writes it again';
    my $listed = $bus->await(sub ($done) { App::teai::Presence::list($bus, $done) });
    is_deeply $listed->{$s}{live}, ['wait'], 'listed under its session despite the host';
    my $t0 = Time::HiRes::time();
    is_deeply [ $p->stop ], [], 'stop returns nothing';
    cmp_ok Time::HiRes::time() - $t0, '<', 1.5, 'stop returns within 1.5 s';
    is peer($key), undef, 'stop deletes the key';
    loop_for(1);
    is peer($key), undef, 'and no beat writes it again';
    $p->stop;

    my $n = 0;
    my $q = App::teai::Presence->new(kind => 'exec', session => $s, bus => sub { $n++ < 2 ? undef : $bus });
    loop_for(0.5);
    is peer($key), undef, 'nothing written without a bus';
    ok until_loop(sub { peer($key) }, 3), 'written once the getter gives a bus';
    is((peer($key) // {})->{kind}, 'exec', 'kind exec');
    $q->stop;
    is peer($key), undef, 'deleted on stop';

    {
        local $ENV{TEAI_TEST_PRESENCE_BEAT} = 3;
        my @at;
        my $put = \&App::teai::Bus::kv_put;
        no warnings 'redefine';
        local *App::teai::Bus::kv_put = sub ($self, $bucket, $k, $bytes, $cb) {
            push @at, Time::HiRes::time();
            return $cb->(undef, 'request timeout') if @at == 1;
            if (@at == 2) { my $t; $t = EV::timer 0.05, 0, sub { undef $t; $cb->(undef, 'request timeout') }; return }
            $self->$put($bucket, $k, $bytes, $cb);
        };
        my $f = App::teai::Presence->new(kind => 'mcp', session => $s, bus => sub { $bus });
        ok until_loop(sub { @at >= 3 }, 4), 'a failed write is tried again';
        my @gap = map { $at[$_] - $at[ $_ - 1 ] } 1 .. $#at;
        cmp_ok $gap[0], '<', 2, 'a second after a write that failed at once';
        cmp_ok $gap[1] // 9, '<', 2, 'and a second after one whose reply was an error';
        ok until_loop(sub { peer($key) }, 2), 'the third write is stored';
        ok until_loop(sub { @at >= 4 }, 5), 'the beat goes on';
        cmp_ok(($at[3] // 0) - ($at[2] // 0), '>=', 2.5, 'at the beat once a write succeeds');
        $f->stop;
        my $n = @at;
        my $nb = App::teai::Presence->new(kind => 'mcp', session => $s, bus => sub { $bbus });
        local *App::teai::Bus::kv_put = sub ($self, @a) { push @at, Time::HiRes::time(); $self->$put(@a) };
        loop_for(2);
        $nb->stop;
        is @at - $n, 1, 'a hub without the bucket is not asked again before the beat';
    }

    my $d = 0;
    my $r = App::teai::Presence->new(kind => 'mcp', session => $s, bus => sub { $d++; die "no bus\n" });
    loop_for(1.5);
    cmp_ok $d, '>=', 2, 'a dying getter is asked again';
    is peer($key), undef, 'and nothing is written';
    $r->stop;
    is_deeply \@warned, [], 'no warnings';
}

{
    local $ENV{TEAI_TEST_PRESENCE_BEAT} = 0.5;
    my $file = $bare->dir . '/stderr';
    open my $save, '>&', \*STDERR or die $!;
    open STDERR, '>', $file or die $!;
    my $ok = eval {
        my $p = App::teai::Presence->new(kind => 'wait', session => 'codex-barebarepp', bus => sub { $bbus });
        loop_for(2);
        $p->stop;
        1;
    };
    my $died = $@;
    open STDERR, '>&', $save or die $!;
    ok $ok, 'presence on a hub without the bucket does not die' or diag $died;
    open my $in, '<', $file or die $!;
    is do { local $/; <$in> }, '', 'and prints nothing';
}

{
    my ($t1, $t2, $t3) = map { "2026-11-27T10:00:0$_.000Z" } 1 .. 3;
    my %v = (agent => 'codex', project => undef);
    my $put = sub ($k, $bytes) { call('kv_put', 'teai_peers', $k, $bytes) };
    my $json = JSON::PP->new->canonical;
    $put->('h1.s1.100-5', $json->encode({ %v, kind => 'wait', ts => $t1 }));
    $put->('h2.s1.101-6', $json->encode({ %v, kind => 'mcp', pid => 101, cwd => '/p/one', ts => $t2 }));
    $put->('h1.s1.102-7', $json->encode({ %v, kind => 'mcp', pid => 102, cwd => '/p/two', ts => $t1 }));
    $put->('h1.s2.103-8', $json->encode({ %v, kind => 'exec', ts => $t3 }));
    $put->('h1.s3.104-9', 'not json');
    $put->('h1.s4.105-1', $json->encode({ %v, kind => 'bogus', ts => $t3 }));
    $put->('h1.s5.106-2', '{"kind":"wait","ts":20261127}');
    $put->('h1.s6.107-3', $json->encode([ 'wait' ]));
    $put->('h1.s7.0-3', $json->encode({ %v, kind => 'wait', ts => $t3 }));
    $put->('foo', $json->encode({ %v, kind => 'wait', ts => $t3 }));
    $put->('h1.s8.108-4', $json->encode({ %v, kind => 'wait', ts => $t3 }));
    call('kv_delete', 'teai_peers', 'h1.s8.108-4');
    my $list = $bus->await(sub ($done) { App::teai::Presence::list($bus, $done) });
    my %none = (agent => 'codex', project => undef, role => undef);
    is_deeply $list->{s1}{counts}, { mcp => 2, wait => 1 }, 'each live entry counts for its kind';
    is_deeply $list->{s1}{entries}, [
        { kind => 'wait', pid => 100, host => 'h1', cwd => undef, seen => $t1 },
        { kind => 'mcp', pid => 102, host => 'h1', cwd => '/p/two', seen => $t1 },
        { kind => 'mcp', pid => 101, host => 'h2', cwd => '/p/one', seen => $t2 },
    ], 'entries retain their own host, pid, cwd and timestamp';
    my %summary = map { my %s = %{ $list->{$_} }; delete @s{qw(counts entries)}; ($_ => \%s) } keys %$list;
    is_deeply \%summary, {
        s1 => { live => ['mcp', 'wait'], seen => $t2, hosts => ['h1', 'h2'], %none },
        s2 => { live => ['exec'], seen => $t3, hosts => ['h1'], %none },
    }, 'list: distinct sorted kinds and hosts, the newest ts per session';
    my @r;
    $bbus->await(sub ($done) { App::teai::Presence::list($bbus, sub (@x) { @r = @x; $done->(1) }) });
    ok !defined $r[0] && App::teai::Bus::no_bucket($r[1]), 'list without the bucket' or diag $r[1];
}

{
    my $ts = '2026-11-27T11:00:00.000Z';
    my $json = JSON::PP->new->canonical;
    my %put = ('h1.k1.200-1' => 'wait', 'h1.k2.201-1' => 'mcp', 'h1.k2.202-1' => 'exec', 'h1.k3.203-1' => 'wait');
    call('kv_put', 'teai_peers', $_, $json->encode({ kind => $put{$_}, ts => $ts })) for sort keys %put;
    my %bad = map { $_ => 1 } 'h1.k1.200-1', 'h1.k2.202-1';
    my $get = \&App::teai::Bus::kv_get;
    no warnings 'redefine';
    local *App::teai::Bus::kv_get = sub ($self, $bucket, $key, $cb) {
        return $cb->(undef, 'get failed') if $bad{$key};
        $self->$get($bucket, $key, $cb);
    };
    my ($entries, $e) = raw($bus, 'kv_entries', 'teai_peers');
    ok $entries && !defined $e, 'kv_entries with a key that cannot be read still lists' or diag $e;
    is_deeply [ grep { /\.k\d\./ } sort keys %{ $entries // {} } ], ['h1.k2.201-1', 'h1.k3.203-1'],
        'the keys that could be read, the others skipped';
    my $plist = sub { my @r; $bus->await(sub ($done) { App::teai::Presence::list($bus, sub (@x) { @r = @x; $done->(1) }) }); @r };
    my ($list, $le) = $plist->();
    is_deeply { map { $_ => $list->{$_} } grep { /\Ak\d\z/ } keys %{ $list // {} } }, {
        k1 => { live => undef, seen => undef, error => 'get failed' },
        k2 => { live => ['mcp'], seen => $ts, hosts => ['h1'], agent => 'k2', project => undef, role => undef,
            counts => { mcp => 1 }, entries => [{ kind => 'mcp', host => 'h1', pid => 201, cwd => undef, seen => $ts }] },
        k3 => { live => ['wait'], seen => $ts, hosts => ['h1'], agent => 'k3', project => undef, role => undef,
            counts => { wait => 1 }, entries => [{ kind => 'wait', host => 'h1', pid => 203, cwd => undef, seen => $ts }] },
    }, 'list: a session with no entry read is unknown, with the error; the rest as they are' or diag $le;
    local *EV::Nats::KV::keys = sub ($kv, $cb) { $cb->(undef, 'keys failed') };
    ($list, $le) = $plist->();
    ok !defined $list && ($le // '') eq 'keys failed', 'a listing that fails still fails' or diag $le;
}

{
    my $wait_env = sub ($s) { $srv->env(TEAI_SESSION => $s, TEAI_PROJECT => 'Q', TEAI_ROLE => 'other', TEAI_TEST_PRESENCE_BEAT => 0.5) };
    my $key_of = sub ($s, $pid) {
        my $k;
        until_loop(sub { ($k) = grep { /\A[^.]+\.\Q$s\E\.$pid-\d+\z/ } keys %{ call('kv_entries', 'teai_peers') }; $k }, 10);
        return $k;
    };
    my $s = call('new_session', { agent => 'codex', project => 'P', role => 'rev' });
    like $s, qr/\Acodex-[a-z0-9]{10}\z/, 'new_session gives an id of its agent';
    my $w = teai_bg($wait_env->($s), 'wait', '--timeout', 30);
    my $pid = $w->{pid};
    my $key = $key_of->($s, $pid);
    ok $key, 'teai wait writes its entry';
    my $v = peer($key // '') // {};
    like delete $v->{ts}, $UTC, 'ts is UTC';
    is_deeply $v, { agent => 'codex', kind => 'wait', pid => $pid, cwd => Cwd::getcwd(), project => 'P', role => 'rev' },
        'project and role from the session, not from TEAI_PROJECT and TEAI_ROLE';
    is call('set_session_attrs', $s, { role => 'dev' }), 1, 'role changed';
    ok until_loop(sub { ((peer($key // '') // {})->{role} // '') eq 'dev' }, 1.0), 'the entry has the new role within 2 beats';
    is((peer($key // '') // {})->{project}, 'P', 'and the project kept');
    $w->kill('TERM');
    $w->wait(10);

    my $old = 'codex-oldoldoldo';
    $bus->await(sub ($d) { $bus->js->consumer_create('TEAI', App::teai::Bus::_consumer_config($old), $d) });
    $w = teai_bg($wait_env->($old), 'wait', '--timeout', 30);
    $pid = $w->{pid};
    $key = $key_of->($old, $pid);
    $v = peer($key // '') // {};
    delete $v->{ts};
    is_deeply $v, { agent => 'codex', kind => 'wait', pid => $pid, cwd => Cwd::getcwd(), project => 'Q', role => 'other' },
        'a session without metadata: project and role of the process';
    ($rc, $out, $err) = teai($env, 'session', 'set', $old, '--role', 'lead');
    is_deeply [ $rc, $out, $err ], [ 0, '', '' ], 'session set --role on it';
    is_deeply call('session_attrs', $old), { agent => 'codex', project => 'Q', role => 'lead' },
        'it gets the agent of its id and keeps the project its entry shows';
    ok until_loop(sub { ((peer($key // '') // {})->{role} // '') eq 'lead' }, 1.0), 'then the entry has the role within 2 beats';
    is((peer($key // '') // {})->{project}, 'Q', 'and still project Q');
    like +(teai($env, 'who', '--project', 'Q'))[1], qr/^\Q$old\E agent=codex project=Q role=lead /m,
        'so who --project Q still lists it';
    $w->kill('TERM');
    $w->wait(10);
}

{
    local $ENV{TEAI_TEST_PRESENCE_BEAT} = 3;
    local $ENV{TEAI_HOST} = 'h';
    my $s = 'codex-readreadrd';
    my $key = App::teai::Presence::key($s);
    my (@reads, @puts, @held);
    my ($attrs, $put) = (\&App::teai::Bus::session_attrs, \&App::teai::Bus::kv_put);
    no warnings 'redefine';
    local *App::teai::Bus::kv_put = sub ($self, @a) { push @puts, Time::HiRes::time(); $self->$put(@a) };
    {
        local *App::teai::Bus::session_attrs = sub ($self, $id, $cb) {
            push @reads, Time::HiRes::time();
            return $cb->(undef, 'request timeout') if @reads == 1;
            $self->$attrs($id, $cb);
        };
        my $p = App::teai::Presence->new(kind => 'mcp', session => $s, bus => sub { $bus });
        ok until_loop(sub { @puts }, 3), 'written after a read that failed';
        is scalar @reads, 2, 'read again first';
        cmp_ok $puts[0] - $reads[0], '<', 2, 'a second after the failed read';
        $p->stop;
        is peer($key), undef, 'deleted on stop';
    }
    @puts = ();
    {
        local *App::teai::Bus::session_attrs = sub ($self, $id, $cb) { push @held, $cb };
        my $p = App::teai::Presence->new(kind => 'mcp', session => $s, bus => sub { $bus });
        ok until_loop(sub { @held }, 1), 'the read is sent';
        $p->stop;
        $held[0]->({ agent => 'codex' });
        loop_for(0.3);
        is scalar @puts, 0, 'a read answered after stop writes nothing';
        is peer($key), undef, 'and leaves no entry';
    }
    {
        local $ENV{TEAI_TEST_PRESENCE_BEAT} = 0.5;
        my ($n, @written) = (0);
        local *App::teai::Bus::session_attrs = sub ($self, $id, $cb) {
            return $cb->({ agent => 'codex', project => 'P', role => 'rev' }) unless $n++;
            $cb->(undef, 'request timeout');
        };
        local *App::teai::Bus::kv_put = sub ($self, $b, $k, $bytes, $cb) { push @written, $bytes; $self->$put($b, $k, $bytes, $cb) };
        my $p = App::teai::Presence->new(kind => 'mcp', session => $s, bus => sub { $bus });
        ok until_loop(sub { @written >= 3 }, 2), 'the beats whose read fails still write';
        cmp_ok $n, '>=', 3, 'after a read each';
        is_deeply [ map { my $v = JSON::PP::decode_json($_); [ @$v{qw(agent project role)} ] } @written[1, 2] ],
            [ [qw(codex P rev)], [qw(codex P rev)] ], 'with the attributes of the last read that succeeded';
        $p->stop;
    }
}

{
    my $s = 'codex-listlistli';
    my ($t1, $t2) = ('2026-11-27T12:00:01.000Z', '2026-11-27T12:00:02.000Z');
    my $json = JSON::PP->new->canonical;
    my %v = (agent => 'codex', project => 'P');
    call('kv_put', 'teai_peers', "h1.$s.300-1", $json->encode({ %v, kind => 'wait', pid => 300, role => 'rev', lead => 'Q', ts => $t1 }));
    call('kv_put', 'teai_peers', "h2.$s.301-1", $json->encode({ %v, kind => 'mcp', pid => 301, role => 'dev', lead => 'P', ts => $t2 }));
    call('kv_put', 'teai_peers', "h1.$s.302-1", $json->encode({ %v, kind => 'wait', pid => 302, role => 'old', ts => $t1 }));
    my $old = 'kimi-oldentryold';
    call('kv_put', 'teai_peers', "h1.$old.303-1", $json->encode({ agent => 'kimi', kind => 'wait', pid => 303, project => 'P', ts => $t1 }));
    my $bad = 'grok-badattrsbad';
    call('kv_put', 'teai_peers', "h1.$bad.304-1",
        $json->encode({ agent => 'bogus', kind => 'exec', pid => 304, project => 'a.b', role => ['x'], lead => 'a.b', ts => $t1 }));
    my $list = $bus->await(sub ($done) { App::teai::Presence::list($bus, $done) });
    my @attrs = qw(live hosts seen agent project role);
    is_deeply [@{ $list->{$s} }{@attrs}], [['mcp', 'wait'], ['h1', 'h2'], $t2, 'codex', 'P', 'dev'],
        'list: kinds and hosts of every entry, attributes of the newest, no lead field';
    ok !exists $list->{$s}{lead}, 'no lead field';
    is_deeply [@{ $list->{$old} }{@attrs}], [['wait'], ['h1'], $t1, 'kimi', 'P', undef],
        'an entry without role';
    is_deeply [@{ $list->{$bad} }{@attrs}], [['exec'], ['h1'], $t1, 'grok', undef, undef],
        'invalid attributes are dropped, the agent taken from the id';

    my $gone = 'codex-markedmark';
    call('kv_put', 'teai_peers', "h1.$gone.305-1", $json->encode({ %v, kind => 'mcp', pid => 305, ts => $t2 }));
    my $unread = 'codex-unreadmark';
    call('kv_put', 'teai_peers', "h1.$unread.306-1", $json->encode({ %v, kind => 'mcp', pid => 306, ts => $t2 }));
    ok $bus->await(sub ($done) { App::teai::Presence::list($bus, $done) })->{$gone}, 'listed before its mark';
    call('mark_removed', $_, undef) for $gone, $unread;
    my $get = \&App::teai::Bus::kv_get;
    no warnings 'redefine';
    local *App::teai::Bus::kv_get = sub ($self, $b, $k, $cb) {
        return $cb->(undef, 'get failed') if $k eq "h1.$unread.306-1";
        $self->$get($b, $k, $cb);
    };
    $list = $bus->await(sub ($done) { App::teai::Presence::list($bus, $done) });
    ok !exists $list->{$gone}, 'a session with a removal mark is left out';
    ok !exists $list->{$unread}, 'also one whose entry cannot be read';
    ok $list->{$s}, 'the others stay';
    call('kv_put', 'teai_removed', 'codex-unmarkedun', 'x');
    call('kv_delete', 'teai_removed', 'codex-unmarkedun');
    is_deeply call('removed_ids', [ $gone, $s, 'codex-unmarkedun' ]), { $gone => 1 }, 'removed_ids: those of the ids with a mark';
    is_deeply on($bbus, 'removed_ids', [$gone]), {}, 'removed_ids without the bucket: none';
    {
        local *EV::Nats::KV::keys = sub ($kv, $cb) { $kv->{stream} eq 'KV_teai_removed' ? $cb->(undef, 'keys failed') : $cb->([]) };
        my @r;
        $bus->await(sub ($done) { App::teai::Presence::list($bus, sub (@x) { @r = @x; $done->(1) }) });
        ok !defined $r[0] && ($r[1] // '') eq 'keys failed', 'marks that cannot be listed fail the listing' or diag $r[1];
    }
}

{
    local $ENV{TEAI_TEST_PRESENCE_BEAT} = 0.5;
    local $ENV{TEAI_HOST} = 'h';
    my $s = call('new_session', { agent => 'codex', project => 'RM' });
    my $key = App::teai::Presence::key($s);
    my (@asked, @puts);
    my ($removed, $put) = (\&App::teai::Bus::removed, \&App::teai::Bus::kv_put);
    no warnings 'redefine';
    local *App::teai::Bus::kv_put = sub ($self, $b, @a) { push @puts, 1 if $b eq 'teai_peers'; $self->$put($b, @a) };
    my $p = App::teai::Presence->new(kind => 'mcp', session => $s, bus => sub { $bus });
    ok until_loop(sub { peer($key) }, 1), 'written at once';
    ok !exists((peer($key) // {})->{lead}), 'with no lead field';
    {
        local *App::teai::Bus::removed = sub ($self, $id, $cb) { push @asked, $id; $cb->(undef, 'request timeout') };
        my $was = @puts;
        ok until_loop(sub { @puts >= $was + 2 }, 1.5), 'beats whose mark lookup fails still write';
        is_deeply [ sort keys %{ { map { $_ => 1 } @asked } } ], [$s], 'the lookup is of its session';
        cmp_ok abs(@asked - (@puts - $was)), '<=', 1, 'one lookup per beat';
    }
    ($rc, $out, $err) = teai($env, 'session', 'rm', '--force', $s);
    is $rc, 0, 'session rm --force while the entry is written' or diag $err;
    ok until_loop(sub { !peer($key) }, 1.5), 'its entry is deleted within 2 beats';
    my $was = @puts;
    loop_for(1.2);
    is scalar @puts, $was, 'and no more writes';
    is peer($key), undef, 'so it stays deleted';
    $p->stop;
    is peer($key), undef, 'stop after that is quiet';
}

ok App::teai::Presence::interactive($_), "interactive: @$_" for ['exec', 'wait'], ['mcp'], ['waiter'], ['exec', 'mcp', 'wait'];
ok !App::teai::Presence::interactive($_), 'not interactive: ' . ("@{ $_ // [] }" || 'none') for ['exec'], [], undef;

done_testing;
