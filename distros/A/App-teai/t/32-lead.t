use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;
use Cwd ();
use File::Temp qw(tempdir);
use JSON::PP ();
use Time::HiRes qw(time sleep);
use TempNats;
use App::teai ();
use App::teai::Config;
use App::teai::Bus;
use App::teai::Presence;
use App::teai::Wire ();

my $UTC = qr/\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z\z/;
my $srv = TempNats->start;
my $env = $srv->env;
my ($rc, $out, $err) = teai($env, 'init');
is $rc, 0, 'init' or diag $err;

local @ENV{keys %$env} = values %$env;
delete @ENV{grep { /^TEAI_/ && !exists $env->{$_} } keys %ENV};
my $bus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
my $json = JSON::PP->new->canonical;
sub call ($m, @a) { $bus->await(sub ($done) { $bus->$m(@a, $done) }) }
sub jcall ($m, @a) { $bus->await(sub ($done) { $bus->js->$m(@a, $done) }) }
my $pe = $srv->env(TEAI_PROJECT => 'P');
sub env_of ($s, %more) { $srv->env(TEAI_SESSION => $s, TEAI_PROJECT => 'P', %more) }
sub until_true ($cond, $secs = 20) {
    my $t = time + $secs;
    until ($cond->()) { return 0 if time > $t; sleep 0.05 }
    return 1;
}
sub lease ($p) { my $v = call('kv_get', 'teai_leads', $p); defined $v ? $json->decode($v) : undef }
sub consumer ($name) {
    $bus->await(sub ($done) {
        $bus->js->consumer_info('TEAI', $name, sub ($i, $e = undef, @) {
            defined $e && $e =~ /consumer not found/ ? $done->(undef) : $done->($i, $e);
        });
    });
}
sub epochs ($p = 'P') {
    [ sort { $a <=> $b } map { $_->{name} =~ /\Ap_\Q$p\E_e(\d+)\z/ ? $1 : () } @{ jcall('consumer_list', 'TEAI')->{consumers} } ];
}
sub floor_of ($name) { (consumer($name) // {})->{ack_floor}{stream_seq} }
sub sessions () { scalar @{ call('sessions') } }
sub new_s ($agent = 'shell') { call('new_session', { agent => $agent, project => 'P' }) }
sub entry ($s, %v) {
    call('kv_put', 'teai_peers', "h1.$s.100-1",
        $json->encode({ kind => 'wait', pid => 100, ts => App::teai::Wire::utc_now(), %v }));
}
sub unentry ($s) { call('kv_delete', 'teai_peers', "h1.$s.100-1") }
sub head_re ($seq, $from, $body) { qr/--- #$seq \S+ \Q$from\E -> project:P msg\n\Q$body\E\n/ }
sub epoch_cfg ($n, %start) {
    {
        durable_name => "p_P_e$n", filter_subject => 'teai.p.P.>', ack_policy => 'explicit',
        ack_wait => 30_000_000_000, inactive_threshold => 2_592_000_000_000_000, %start,
    };
}

my $x = new_s('codex');
my @project_mail;
sub publish_p ($body, $from = $x) {
    my $seq = call('publish', App::teai::Wire::project_subject('P', $from), { kind => 'msg', body => $body });
    push @project_mail, $seq;
    return $seq;
}
sub in_process ($cwd, @args) {
    my $file = $srv->dir . '/in_process.err';
    my $here = Cwd::getcwd();
    chdir $cwd or die "$cwd: $!";
    open my $save, '>&', \*STDERR or die $!;
    open STDERR, '>', $file or die $!;
    my $rc = App::teai::run(@args);
    open STDERR, '>&', $save or die $!;
    chdir $here or die "$here: $!";
    open my $in, '<', $file or die $!;
    return ($rc, do { local $/; <$in> } // '');
}

my $early = publish_p('early');
my $count = sessions();
($rc, $out, $err) = teai($pe, 'join', '--agent', 'claude', '--lead');
is $rc, 0, 'join --lead' or diag $err;
is $err, '', 'quietly';
my ($l1) = $out =~ /\Aexport TEAI_SESSION=(claude-[a-z0-9]{10})\n\z/;
ok $l1, 'prints only the export line' or diag $out;
is sessions(), $count + 1, 'one session created';
is_deeply call('session_attrs', $l1), { agent => 'claude', project => 'P' }, 'with the project it leads';
my $since1 = (lease('P') // {})->{since} // '';
like $since1, $UTC, 'since is UTC';
is_deeply lease('P'), { session => $l1, epoch => 1, since => $since1 }, 'the lease: session, epoch 1, since';
my $c1 = consumer('p_P_e1') // {};
is $c1->{config}{deliver_policy}, 'all', 'p_P_e1 delivers all: no earlier epoch';
is_deeply [ @{ $c1->{config} // {} }{qw(filter_subject ack_policy ack_wait inactive_threshold)} ],
    [ 'teai.p.P.>', 'explicit', 30_000_000_000, 2_592_000_000_000_000 ], 'filter, explicit ack, 30 s ack wait, 30 days idle';
is_deeply epochs(), [1], 'one epoch consumer';

($rc, $out, $err) = teai(env_of($l1), 'inbox', '--project');
is $rc, 0, 'inbox --project as the lead' or diag $err;
like $out, qr/\A${\ head_re($early, $x, 'early')}\z/, 'prints the project mail that was waiting';
is_deeply [ teai(env_of($l1), 'inbox', '--project', 'P') ], [ 1, '', '' ], 'acked: nothing left, an explicit P';
my $j = publish_p('json');
($rc, $out, $err) = teai(env_of($l1), 'inbox', '--project', '--json');
is $rc, 0, 'inbox --project --json' or diag $err;
is_deeply [ map { [ @$_{qw(seq from to kind body)} ] } map { $json->decode($_) } split /\n/, $out ],
    [ [ $j, $x, 'project:P', 'msg', 'json' ] ], 'to is project:P';
is_deeply [ teai(env_of($x), 'inbox', '--project') ], [ 2, '', "teai: this session is not the lead of P\n" ],
    'inbox --project as another session: exit 2';
is_deeply [ teai(env_of($l1), 'inbox', '--project', 'Q') ], [ 2, '', "teai: this session is not the lead of Q\n" ],
    'nor of a project without a lead';
{
    my $lock = App::teai::Config::reader_lock('p_P', 1);
    ok $lock, 'the project reader lock taken here';
    my $m = publish_p('locked');
    is_deeply [ teai(env_of($l1), 'inbox', '--project', '--no-wait-lock') ],
        [ 4, '', "teai: the project mailbox of P is being read by another process\n" ], 'busy: exit 4';
    undef $lock;
    like +(teai(env_of($l1), 'inbox', '--project'))[1], head_re($m, $x, 'locked'), 'read once the lock is free';
}
my $usage = 'usage: teai inbox [--wait S] [--thread T --count N | [--thread T] --re SEQ,... | --project [P]] [--json] [--no-wait-lock]';
for my $case ([ '--project', '--thread', 'T', '--count', '1' ], [ '--project', '--re', '5' ], [ '--project', '--thread', 'T', '--re', '5' ],
    [ '--project', 'P', 'extra' ]) {
    is_deeply [ teai(env_of($l1), 'inbox', @$case) ], [ 2, '', "teai: $usage\n" ], "inbox @$case: usage";
}
is_deeply [ teai(env_of($l1), 'inbox', '--project', 'a.b') ], [ 2, '', "teai: invalid project id 'a.b'\n" ], 'an invalid project';
($rc, $out, $err) = teai(env_of($l1), 'inbox', '--bogus');
like $err, qr/^teai: \Q$usage\E$/m, 'the inbox usage names --project';

{
    my $tmp = tempdir(CLEANUP => 1);
    local $ENV{TEAI_SESSION} = $l1;
    delete local $ENV{TEAI_PROJECT};
    is_deeply [ in_process($tmp, 'inbox', '--project') ], [ 2, "teai: no project: add --project P, or set TEAI_PROJECT or .teai/id\n" ],
        'inbox --project without a project: exit 2';
}
{
    require App::teai::Lead;
    my $before = sessions();
    no warnings qw(once redefine);
    local *App::teai::Lead::take = sub ($b, $p, $s, $t, $cb) { $cb->(undef, eval { App::teai::Err::fail(1, 'take refused') } // $@) };
    local $ENV{TEAI_PROJECT} = 'R';
    is_deeply [ in_process(Cwd::getcwd(), 'join', '--lead') ], [ 1, "teai: take refused\n" ], 'join --lead whose take fails: its error';
    is sessions(), $before, 'and the new session is deleted';
}
is_deeply [ teai($srv->env, 'join', '--project', '', '--lead') ],
    [ 2, '', "teai: no project: add --project P, or set TEAI_PROJECT or .teai/id\n" ], 'join --lead without a project: exit 2';
is_deeply [ teai($pe, 'join', '--take') ], [ 2, '', "teai: usage: teai join [--agent AGENT] [--project P] [--role R] [--lead [--take]]\n" ],
    'join --take without --lead: usage';
is sessions(), $count + 1, 'the refusals create no session';

{
    entry($l1);
    my $y = new_s();
    $count = sessions();
    is_deeply [ teai($pe, 'join', '--lead') ], [ 1, '', "teai: project P has a live lead $l1; add --take to take it over\n" ],
        'join --lead with a live lead: exit 1';
    is_deeply [ teai(env_of($y), 'session', 'lead', 'P') ], [ 1, '', "teai: project P has a live lead $l1; add --take to take it over\n" ],
        'session lead P: the same';
    is sessions(), $count, 'no session created';
    {
        my $made = 0;
        my $new = \&App::teai::Bus::new_session;
        no warnings 'redefine';
        local *App::teai::Bus::new_session = sub (@a) { $made++; $new->(@a) };
        local $ENV{TEAI_PROJECT} = 'P';
        is_deeply [ in_process(Cwd::getcwd(), 'join', '--lead') ], [ 1, "teai: project P has a live lead $l1; add --take to take it over\n" ],
            'in process: the same refusal';
        is $made, 0, 'given before a session is made';
    }
    unentry($l1);
    my $young = "teai: project P is led by $l1 since $since1; without --take it can be taken over 120 seconds after that\n";
    is_deeply [ teai($pe, 'join', '--lead') ], [ 1, '', $young ], 'no live entry but a young lease: exit 1';
    is_deeply [ teai(env_of($y), 'session', 'lead', 'P') ], [ 1, '', $young ], 'session lead P: the same';
    is sessions(), $count, 'still no session created';
    is_deeply lease('P'), { session => $l1, epoch => 1, since => $since1 }, 'the lease is unchanged';
    is_deeply [ teai(env_of($l1), 'session', 'lead', 'P') ], [ 0, "lead P epoch 1\n", '' ], 'the holder runs session lead P: its epoch';
    is_deeply lease('P'), { session => $l1, epoch => 1, since => $since1 }, 'and the lease is not rewritten';
    is_deeply epochs(), [1], 'nor the consumer';
}

my $m1 = publish_p('m1');
like +(teai(env_of($l1), 'inbox', '--project'))[1], qr/\A${\ head_re($m1, $x, 'm1')}\z/, 'm1 read and acked by the lead';
my $m2 = publish_p('m2');
my $held = jcall('fetch', 'TEAI', 'p_P_e1', { batch => 1, no_wait => 1 }) // [];
is((App::teai::Wire::parse_ack($held->[0]{reply} // '') // {})->{seq}, $m2, 'm2 delivered on p_P_e1 and not acked');
my $floor1 = floor_of('p_P_e1');
is $floor1, $m1, 'the ack floor of p_P_e1 is m1';

ok until_true(sub { time - App::teai::Wire::utc_epoch($since1) >= 1.2 }, 5), '1.2 s after the lease';
($rc, $out, $err) = teai($srv->env(TEAI_PROJECT => 'P', TEAI_TEST_LEAD_AGE => 1), 'join', '--agent', 'kimi', '--lead');
is $rc, 0, 'TEAI_TEST_LEAD_AGE=1: join --lead takes the lease over without --take' or diag $err;
my ($l2) = $out =~ /\Aexport TEAI_SESSION=(kimi-[a-z0-9]{10})\n\z/;
ok $l2, 'a new session';
my $since2 = (lease('P') // {})->{since} // '';
like $since2, $UTC, 'a new since';
is_deeply lease('P'), { session => $l2, epoch => 2, since => $since2 }, 'epoch 2';
my $c2 = consumer('p_P_e2') // {};
is $c2->{config}{deliver_policy}, 'by_start_sequence', 'p_P_e2 starts by sequence';
is $c2->{config}{opt_start_seq}, $floor1 + 1, "at p_P_e1's ack floor + 1";
is consumer('p_P_e1'), undef, 'p_P_e1 is deleted';
is_deeply epochs(), [2], 'one epoch consumer';
($rc, $out, $err) = teai(env_of($l2), 'inbox', '--project');
is $rc, 0, 'the new lead reads' or diag $err;
like $out, qr/\A${\ head_re($m2, $x, 'm2')}\z/, 'm2, taken but not acked by the old lead, and not m1';
is_deeply [ teai(env_of($l1), 'inbox', '--project') ], [ 2, '', "teai: this session is not the lead of P\n" ], 'the old lead: not the lead';

my $l3 = new_s('grok');
{
    my $bg = teai_bg(env_of($l2), 'inbox', '--project', '--wait', 30);
    ok until_true(sub { (consumer('p_P_e2') // {})->{num_waiting} }, 10), 'the lead waits on p_P_e2';
    is_deeply [ teai(env_of($l3), 'session', 'lead', 'P', '--take') ], [ 0, "lead P epoch 3\n", '' ], 'session lead P --take';
    my $t0 = time;
    my ($brc, $bout, $berr) = $bg->wait(10);
    is_deeply [ $brc, $bout, $berr ], [ 2, '', "teai: this session is no longer the lead of P\n" ], 'the waiting reader is fenced: exit 2';
    cmp_ok time - $t0, '<', 3, 'within 3 s';
    is_deeply [ teai(env_of($l2), 'inbox', '--project') ], [ 2, '', "teai: this session is not the lead of P\n" ],
        'its next read: not the lead';
    is lease('P')->{session}, $l3, 'the lease names the new lead';
    is_deeply epochs(), [3], 'p_P_e3 only';
}

{
    my $m3 = publish_p('m3');
    my $bg = teai_bg(env_of($l3, TEAI_TEST_PAUSE_EMIT => 3), 'inbox', '--project');
    ok until_true(sub { (consumer('p_P_e3') // {})->{num_ack_pending} }, 10), 'the lead holds m3 before writing it';
    my $l4 = new_s();
    is_deeply [ teai(env_of($l4), 'session', 'lead', 'P', '--take') ], [ 0, "lead P epoch 4\n", '' ], 'taken over meanwhile';
    my ($brc, $bout, $berr) = $bg->wait(15);
    is_deeply [ $brc, $berr ], [ 2, "teai: this session is no longer the lead of P\n" ], 'the old reader is fenced: exit 2';
    like $bout, qr/\A(?:${\ head_re($m3, $x, 'm3')})?\z/, 'having written at most m3';
    ($rc, $out, $err) = teai(env_of($l4), 'inbox', '--project');
    is $rc, 0, 'the new lead reads' or diag $err;
    like $out, qr/\A${\ head_re($m3, $x, 'm3')}\z/, 'm3 again: it is not lost';

    my $bg2 = teai_bg(env_of($l4), 'inbox', '--project', '--wait', 30);
    ok until_true(sub { (consumer('p_P_e4') // {})->{num_waiting} }, 10), 'the lead of epoch 4 waits on p_P_e4';
    my $l5a = new_s();
    call('kv_put', 'teai_leads', 'P', $json->encode({ session => $l5a, epoch => 5, since => App::teai::Wire::utc_now() }));
    jcall('consumer_create', 'TEAI', epoch_cfg(5, deliver_policy => 'by_start_sequence', opt_start_seq => floor_of('p_P_e4') + 1));
    is_deeply epochs(), [ 4, 5 ], 'a takeover stopped after creating p_P_e5 leaves both consumers';
    {
        no warnings 'redefine';
        local *EV::Nats::JetStream::consumer_delete = sub ($js, $stream, $name, $cb) { $cb->(undef, 'boom'); return };
        local $ENV{TEAI_SESSION} = $l5a;
        local $ENV{TEAI_PROJECT} = 'P';
        is_deeply [ in_process(Cwd::getcwd(), 'inbox', '--project') ], [ 3, "teai: cannot delete p_P_e4: boom; run teai session lead P\n" ],
            "the new lead's read, when the old consumer cannot be deleted: exit 3 with the advice";
    }
    ok +(consumer('p_P_e4') // {})->{num_waiting}, 'p_P_e4 is kept and the old reader still waits';
    is_deeply [ teai(env_of($l5a), 'inbox', '--project') ], [ 1, '', '' ], "the new lead's read";
    my $t0 = time;
    is_deeply [ $bg2->wait(10) ], [ 2, '', "teai: this session is no longer the lead of P\n" ],
        'deletes p_P_e4 first: the old reader is fenced, exit 2';
    cmp_ok time - $t0, '<', 3, 'at once';
    is_deeply epochs(), [5], 'one epoch consumer left';
}

for my $round (1 .. 5) {
    my @s = (new_s(), new_s());
    my @p = map { teai_bg(env_of($_), 'session', 'lead', 'P', '--take') } @s;
    my @r = map { [ $_->wait(20) ] } @p;
    my $l = lease('P') // {};
    is_deeply epochs(), [ $l->{epoch} ], "race $round: one epoch consumer left, of the lease's epoch";
    my ($w) = grep { $s[$_] eq ($l->{session} // '') } 0, 1;
    ok defined $w, "race $round: the lease names one of the two" or next;
    is_deeply $r[$w], [ 0, "lead P epoch $l->{epoch}\n", '' ], "race $round: that one took it";
    my ($lrc, $lout, $lerr) = @{ $r[1 - $w] };
    my $ok = $lrc == 1 && $lerr eq "teai: the lead of P changed while taking it; run it again\n"
        || $lrc == 2 && $lerr eq "teai: this session is no longer the lead of P\n"
        || $lrc == 0 && $lout =~ /\Alead P epoch (\d+)\n\z/ && $1 < $l->{epoch};
    ok $ok, "race $round: the other lost, or led before it" or diag explain $r[1 - $w];
}

sub take_in ($s, $take = 1) {
    my @r;
    $bus->await(sub ($done) { App::teai::Lead::take($bus, 'P', $s, $take, sub (@x) { @r = @x; $done->(1) }) });
    return @r;
}
sub err_of ($e) { ref $e ? [ App::teai::Err::code($e), App::teai::Err::msg($e) ] : [ 3, $e ] }

{
    my ($loser, $winner) = (new_s(), new_s());
    my $create = \&EV::Nats::JetStream::consumer_create;
    my ($made, $won);
    no warnings 'redefine';
    local *EV::Nats::JetStream::consumer_create = sub ($js, $stream, $cfg, $cb) {
        if (!defined $made) {
            $made = $cfg->{durable_name};
            $won = [ teai(env_of($winner), 'session', 'lead', 'P', '--take') ];
        }
        $js->$create($stream, $cfg, $cb);
    };
    my ($r, $e) = take_in($loser);
    my $l = lease('P');
    is_deeply $won, [ 0, "lead P epoch $l->{epoch}\n", '' ], "another session takes over between the lease write and the consumer";
    is_deeply [ $r, err_of($e) ], [ undef, [ 2, 'this session is no longer the lead of P' ] ], 'the first one fails: no longer the lead';
    is $l->{session}, $winner, 'the lease names the winner';
    is consumer($made), undef, 'the consumer the loser made after the cleanup is deleted';
    is_deeply epochs(), [ $l->{epoch} ], "only the winner's consumer is left";
}

{
    my $c = new_s();
    my $other = new_s();
    my $update = \&App::teai::Bus::kv_update;
    my $moves = 1;
    no warnings 'redefine';
    local *App::teai::Bus::kv_update = sub ($self, $bucket, $key, $bytes, $rev, $cb) {
        return $self->$update($bucket, $key, $bytes, $rev, $cb) unless $moves-- > 0;
        my $moved = $json->encode({ %{ $json->decode($bytes) }, session => $other });
        $self->kv_put($bucket, $key, $moved, sub (@) { $self->$update($bucket, $key, $bytes, $rev, $cb) });
    };
    my $before = lease('P')->{epoch};
    my ($r, $e) = take_in($c);
    is_deeply $r, { epoch => $before + 2 }, 'a write that conflicts starts over once, above the lease it then finds'
        or diag explain err_of($e);
    is_deeply [ @{ lease('P') }{qw(session epoch)} ], [ $c, $before + 2 ], 'the lease';
    is_deeply epochs(), [ $before + 2 ], 'and its consumer alone';
    $moves = 2;
    ($r, $e) = take_in(new_s());
    is_deeply [ $r, err_of($e) ], [ undef, [ 1, 'the lead of P changed while taking it; run it again' ] ], 'a second conflict: exit 1';
    is lease('P')->{session}, $other, 'nothing more written';
    is_deeply epochs(), [ $before + 2 ], 'nor any consumer';
}

my $l5 = new_s('kimi');
{
    my @old = @{ epochs() };
    my $start = floor_of("p_P_e$old[-1]") + 1;
    jcall('consumer_create', 'TEAI', epoch_cfg(8, deliver_policy => 'by_start_sequence', opt_start_seq => $start));
    jcall('consumer_delete', 'TEAI', "p_P_e$_") for @old;
    my $since = App::teai::Wire::utc_now();
    call('kv_put', 'teai_leads', 'P', $json->encode({ session => $l5, epoch => 9, since => $since }));
    my $m4 = publish_p('m4');
    my $missing = "teai: the project mailbox of P (epoch 9) is missing: run teai session lead P\n";
    is_deeply [ teai(env_of($l5), 'inbox', '--project') ], [ 2, '', $missing ], 'an interrupted rotation: the read exits 2';
    is_deeply [ teai(env_of($l5), 'inbox', '--project', '--wait', 2) ], [ 2, '', $missing ], 'also with a wait';
    is consumer('p_P_e9'), undef, 'and creates no p_P_e9';
    is_deeply epochs(), [8], 'nor deletes p_P_e8, whose floor the rotation needs';
    my $f8 = floor_of('p_P_e8');
    is_deeply [ teai(env_of($l5), 'session', 'lead', 'P') ], [ 0, "lead P epoch 9\n", '' ], 'session lead P finishes it';
    is consumer('p_P_e9')->{config}{opt_start_seq}, $f8 + 1, "p_P_e9 from p_P_e8's floor";
    is consumer('p_P_e8'), undef, 'p_P_e8 deleted';
    is_deeply epochs(), [9], 'p_P_e9 only';
    is_deeply lease('P'), { session => $l5, epoch => 9, since => $since }, 'the lease as it was';
    like +(teai(env_of($l5), 'inbox', '--project'))[1], qr/\A${\ head_re($m4, $x, 'm4')}\z/, 'm4 is read';

    jcall('consumer_delete', 'TEAI', 'p_P_e9');
    is_deeply [ teai(env_of($l5), 'inbox', '--project') ], [ 2, '', $missing ], 'p_P_e9 deleted: the read exits 2';
    is consumer('p_P_e9'), undef, 'a read never creates an epoch consumer';
    is_deeply [ teai(env_of($l5), 'session', 'lead', 'P') ], [ 0, "lead P epoch 9\n", '' ], 'session lead P again';
    is consumer('p_P_e9')->{config}{deliver_policy}, 'all', 'with no earlier epoch consumer: all';
    ($rc, $out, $err) = teai(env_of($l5), 'inbox', '--project');
    is_deeply [ $out =~ /^--- #(\d+) /mg ], \@project_mail, 'every project mail comes again' or diag $err;
}

my $l6 = new_s('kimi');
{
    my $f9 = floor_of('p_P_e9');
    call('kv_delete', 'teai_leads', 'P');
    is_deeply [ teai(env_of($l6), 'session', 'lead', 'P') ], [ 0, "lead P epoch 10\n", '' ],
        'no lease but p_P_e9 left: the next epoch is above it';
    is consumer('p_P_e10')->{config}{opt_start_seq}, $f9 + 1, "from p_P_e9's floor";
    is_deeply epochs(), [10], 'and p_P_e9 is deleted';

    call('kv_put', 'teai_leads', 'P', 'not a lease');
    my $bad = "teai: the lease of P in teai_leads is malformed\n";
    is_deeply [ teai(env_of($l6), 'inbox', '--project') ], [ 3, '', $bad ], 'a malformed lease: inbox --project exits 3';
    is_deeply [ teai(env_of($l5), 'session', 'lead', 'P') ], [ 3, '', $bad ], 'session lead P without --take: exit 3';
    is_deeply [ teai($env, 'who', '--project', 'P') ], [ 0, '', '' ], 'who leaves it out';
    is_deeply [ teai(env_of($l6), 'session', 'lead', 'P', '--take') ], [ 0, "lead P epoch 11\n", '' ], '--take replaces it';
    is_deeply epochs(), [11], 'p_P_e11 alone';
}

{
    my $m5 = publish_p('m5');
    my $fetch = \&EV::Nats::JetStream::fetch;
    my $fails = 1;
    my @calls;
    no warnings 'redefine';
    local *EV::Nats::JetStream::fetch = sub ($js, $stream, $name, $o, $cb) {
        push @calls, $name;
        return $js->$fetch($stream, $name, $o, $cb) unless $name eq 'p_P_e11' && $fails-- > 0;
        EV::once undef, 0, 0, sub { $cb->(undef, 'fetch failed: NATS/1.0 503') };
        return;
    };
    my @got;
    my $box = App::teai::Lead::box($bus, 'P', $l6, 11);
    my $n = $bus->await(sub ($done) {
        $bus->receive(box => $box, wait => 0, want => sub ($r) { 1 }, emit => sub ($r) { push @got, $r; 1 }, drain => 1, $done);
    });
    is_deeply [ $n, map { [ @$_{qw(seq to)} ] } @got ], [ 1, [ $m5, 'project:P' ] ],
        'a 503 while the lease and the consumer are there: the fetch is tried again';
    $fails = 5;
    my $m6 = publish_p('m6');
    my $ok = eval {
        $bus->await(sub ($done) { $bus->receive(box => $box, wait => 0, want => sub ($r) { 1 }, emit => sub ($r) { 1 }, drain => 1, $done) });
        1;
    };
    is_deeply [ $ok, err_of($@) ], [ undef, [ 3, 'fetch failed: NATS/1.0 503' ] ], 'a second one in the same fetch is a broker error';
    $fails = 0;

    my $res;
    $bus->await(sub ($done) { $bus->collect(box => $box, deadline => App::teai::Bus::now() + 1, sub ($r) { $res = $r; $done->(1) }) });
    is_deeply [ map { $_->{seq} } @{ $res->{records} // [] } ], [$m6], 'collect takes a box';
    $bus->await(sub ($done) { $res->{settle}->($res->{records}, sub (@) { $done->(1) }) });
    ok until_true(sub { (floor_of('p_P_e11') // 0) == $m6 }, 5), 'and its settle acks there';
    my $lock = App::teai::Config::reader_lock('p_P', 1);
    my $held;
    $bus->await(sub ($done) { $held = $bus->collect(box => $box, sub ($r) { $res = $r; $done->(1) }) });
    is_deeply $res, { busy => 1 }, "collect is busy while the box's lock is held";
}

{
    my $u = new_s();
    is_deeply [ teai(env_of($u), 'session', 'lead') ], [ 2, '', "teai: usage: teai session lead P [--take]\n" ], 'session lead: usage';
    is_deeply [ teai(env_of($u), 'session', 'lead', 'P', 'Q') ], [ 2, '', "teai: usage: teai session lead P [--take]\n" ], 'two projects: usage';
    is_deeply [ teai(env_of($u), 'session', 'lead', 'a.b') ], [ 2, '', "teai: invalid project id 'a.b'\n" ], 'an invalid project';
    is_deeply [ teai($pe, 'session', 'lead', 'P') ], [ 2, '', "teai: no session: run 'teai join' and export TEAI_SESSION\n" ],
        'no TEAI_SESSION';
    call('mark_removed', $u, undef);
    call('remove_session', $u);
    is_deeply [ teai(env_of($u), 'session', 'lead', 'P', '--take') ],
        [ 2, '', "teai: session $u was removed: run teai join for a new one\n" ], 'a removed session cannot lead';
    is_deeply [ teai(env_of($u), 'inbox', '--project') ],
        [ 2, '', "teai: session $u was removed: run teai join for a new one\n" ], 'nor read project mail';
    is lease('P')->{session}, $l6, 'the lease is unchanged';
    like +(teai($env, 'session'))[2],
        qr/\A\Qteai: usage: teai session <new [--agent AGENT] [--project P] [--role R]|list [--json]|set ID [--project P] [--role R]|lead P [--take]|rm [--self] [--force] ID...>\E\n\z/,
        'the session usage names lead';
}

{
    my $long = 'L' x 64;
    ($rc, $out, $err) = teai($srv->env(TEAI_PROJECT => $long), 'join', '--lead');
    is $rc, 0, 'join --lead in a project with a 64-character id' or diag $err;
    my ($ll) = $out =~ /\Aexport TEAI_SESSION=(\S+)\n\z/;
    my $m = call('publish', App::teai::Wire::project_subject($long, $x), { kind => 'msg', body => 'long' });
    ($rc, $out, $err) = teai(env_of($ll), 'inbox', '--project', $long);
    is $rc, 0, 'its lead reads: the reader lock name fits' or diag $err;
    like $out, qr/\A--- #$m \S+ \Q$x\E -> project:\Q$long\E msg\nlong\n\z/, 'its mail';
    is_deeply epochs($long), [1], 'p_LONG_e1';
}

{
    my $old = TempNats->start;
    local $ENV{TEAI_URL} = $old->url;
    my $ob = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
    $ob->await(sub ($done) { $ob->js->stream_create(App::teai::Bus::stream_config(), $done) });
    for my $b (qw(teai_removed teai_peers)) {
        $ob->await(sub ($done) { $ob->_kv($b)->create_bucket(App::teai::Bus::buckets()->{$b}, $done) });
    }
    my $oe = $old->env(TEAI_PROJECT => 'P');
    my $hint = "teai: the hub has no teai_leads bucket: run teai init\n";
    is_deeply [ teai($oe, 'join', '--lead') ], [ 3, '', $hint ], 'a 0.07 hub: join --lead exits 3';
    my $cl = $ob->await(sub ($done) { $ob->js->consumer_list('TEAI', $done) });
    is scalar @{ $cl->{consumers} }, 0, 'and creates no session';
    my $oe2 = $old->env(TEAI_PROJECT => 'P', TEAI_SESSION => 'shell-oldoldoldo');
    is_deeply [ teai($oe2, 'session', 'lead', 'P') ], [ 3, '', $hint ], 'session lead P: the same';
    is_deeply [ teai($oe2, 'inbox', '--project') ], [ 3, '', $hint ], 'inbox --project: the same';
    is_deeply [ teai($oe, 'who') ], [ 0, '', '' ], 'who still works';
}

{
    entry($l6, agent => 'kimi', project => 'P');
    my $now = App::teai::Wire::utc_now();
    call('kv_put', 'teai_peers', "h1.$x.101-1", $json->encode({ kind => 'mcp', pid => 101, ts => $now, agent => 'codex', project => 'P' }));
    ($rc, $out, $err) = teai($env, 'who', '--project', 'P');
    is $rc, 0, 'who --project P' or diag $err;
    like $out, qr/^\Q$l6\E agent=kimi project=P role=- live=wait host=h1 seen=\S+ lead=P$/m, 'the live lead ends lead=P';
    like $out, qr/^\Q$x\E agent=codex project=P role=- live=mcp host=h1 seen=\S+$/m, 'another session has no lead=';
    like +(teai($env, 'who'))[1], qr/^\Q$l6\E .* lead=P$/m, 'also without a filter';
    my ($rec) = grep { $_->{session} eq $l6 } map { $json->decode($_) } split /\n/, (teai($env, 'who', '--json'))[1];
    is_deeply $rec->{lead}, ['P'], '--json: lead';
    my ($other) = grep { $_->{session} eq $x } map { $json->decode($_) } split /\n/, (teai($env, 'who', '--json'))[1];
    ok !exists $other->{lead}, '--json: no lead key for a session that leads nothing';
    unentry($l6);
    is_deeply [ teai($env, 'who', '--project', 'P') ],
        [ 0, join('', sort "$l6 agent=kimi project=P role=- live=no host=- seen=- lead=P\n", grep { /^\Q$x\E / } split /^/, $out), '' ],
        'a lead with no live entry is still listed with --project P';
    unlike +(teai($env, 'who'))[1], qr/^\Q$l6\E /m, 'but not without the filter';
    is_deeply [ teai($env, 'who', '--project', 'P', '--role', 'rev') ], [ 0, '', '' ], 'the other filters still apply';
    ($rec) = grep { $_->{session} eq $l6 } map { $json->decode($_) } split /\n/, (teai($env, 'who', '--project', 'P', '--json'))[1];
    is_deeply $rec, { session => $l6, agent => 'kimi', project => 'P', role => undef, live => [], hosts => [], entries => [], seen => undef, lead => ['P'] },
        '--json of a lead with no live entry';
    call('kv_delete', 'teai_peers', "h1.$x.101-1");

    my $z = new_s();
    call('kv_put', 'teai_peers', "0.$z.105-1",
        $json->encode({ kind => 'wait', pid => 105, ts => App::teai::Wire::utc_now(), agent => 'shell', project => 'Z' }));
    like +(teai($env, 'who', '--project', 'Z'))[1], qr/\A\Q$z\E agent=shell project=Z role=- live=wait host=0 seen=\S+\n\z/,
        'a host named 0 is shown as 0';
    call('kv_delete', 'teai_peers', "0.$z.105-1");
}

{
    my $w = teai_bg(env_of($l6, TEAI_TEST_PRESENCE_BEAT => 0.5), 'wait', '--timeout', 30);
    my $key;
    ok until_true(sub {
        my $e = call('kv_entries', 'teai_peers');
        ($key) = grep { /\A[^.]+\.\Q$l6\E\.$w->{pid}-\d+\z/ } keys %$e;
        $key;
    }, 10), 'teai wait as the lead writes its entry';
    ok !exists $json->decode(call('kv_get', 'teai_peers', $key) // '{}')->{lead}, 'its entry has no lead field';
    my $list = $bus->await(sub ($done) { App::teai::Presence::list($bus, $done) });
    ok $list->{$l6} && !exists $list->{$l6}{lead}, 'nor its Presence::list record';
    like +(teai($env, 'who', '--project', 'P'))[1], qr/^\Q$l6\E agent=\S+ project=P .* lead=P$/m, 'who finds the lead by its lease';
    $w->kill('TERM');
    $w->wait(10);
}

{
    my $epoch = lease('P')->{epoch};
    my $bg = teai_bg(env_of($l6), 'inbox', '--project', '--wait', 25);
    ok until_true(sub { (consumer("p_P_e$epoch") // {})->{num_waiting} }, 10), 'the lead waits on its consumer';
    my $before = epochs();
    $srv->restart;
    $bus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
    ok until_true(sub { eval { jcall('stream_info', 'TEAI'); 1 } }, 20), 'the hub is back';
    my $m = publish_p('after the restart');
    my ($brc, $bout, $berr) = $bg->wait(40);
    ok $brc == 0 && $bout =~ /\A${\ head_re($m, $x, 'after the restart')}\z/ || $brc == 3 && $berr =~ /\Ateai: /,
        'across a hub restart the reader goes on and reads, or exits 3' or diag explain [ $brc, $bout, $berr ];
    note "across the restart the reader exited $brc: $berr";
    is_deeply epochs(), $before, 'no epoch consumer is created';
}

{
    my $s = new_s();
    my $project = 'ReadFail';
    call('kv_put', 'teai_leads', $project, $json->encode({
        session => $s, epoch => 1, since => App::teai::Wire::utc_now(),
    }));
    my @r;
    {
        my $get = \&App::teai::Bus::kv_get;
        no warnings 'redefine';
        local *App::teai::Bus::kv_get = sub ($self, $bucket, $key, $cb) {
            return $cb->(undef, 'get failed') if $bucket eq 'teai_leads' && $key eq $project;
            $self->$get($bucket, $key, $cb);
        };
        $bus->await(sub ($done) {
            App::teai::Lead::release($bus, $s, sub ($ok, $e = undef) { @r = ($ok, $e); $done->(1) });
        });
        is_deeply [ $r[0], err_of($r[1]) ], [ undef, [ 3, "cannot read the lease of $project: get failed" ] ],
            'release: a lease that cannot be read is an error';
        is_deeply [ in_process(Cwd::getcwd(), 'who') ],
            [ 3, "teai: cannot read the lease of $project: get failed\n" ],
            'who: a lease that cannot be read exits 3';
    }
    is((lease($project) // {})->{session}, $s, 'the lease is kept');
    call('kv_delete', 'teai_leads', $project);
}
{
    my $project = 'JoinFail';
    my $before = sessions();
    my $create = \&EV::Nats::JetStream::consumer_create;
    my $rotated = 0;
    no warnings 'redefine';
    local *EV::Nats::JetStream::consumer_create = sub ($js, $stream, $cfg, $cb) {
        my $name = ref $cfg eq 'HASH' ? $cfg->{durable_name} // '' : '';
        if ($name =~ /\Ap_\Q$project\E_e/) {
            $rotated++;
            return EV::once undef, 0, 0, sub { $cb->(undef, 'rotate failed') };
        }
        $js->$create($stream, $cfg, $cb);
    };
    local $ENV{TEAI_PROJECT} = $project;
    is_deeply [ in_process(Cwd::getcwd(), 'join', '--agent', 'claude', '--lead') ],
        [ 3, "teai: rotate failed\n" ], 'join --lead whose rotation fails after the lease: the take error';
    is $rotated, 1, 'the rotation ran after the lease was written';
    is sessions(), $before, 'the new session is removed';
    is lease($project), undef, 'no lease names the removed session';
}
{
    my $project = 'JoinHide';
    my $before = sessions();
    my $create = \&EV::Nats::JetStream::consumer_create;
    no warnings 'redefine';
    local *EV::Nats::JetStream::consumer_create = sub ($js, $stream, $cfg, $cb) {
        my $name = ref $cfg eq 'HASH' ? $cfg->{durable_name} // '' : '';
        if ($name =~ /\Ap_\Q$project\E_e/) {
            return EV::once undef, 0, 0, sub { $cb->(undef, 'rotate failed') };
        }
        $js->$create($stream, $cfg, $cb);
    };
    local *App::teai::Lead::release = sub ($b, $id, $cb) {
        $cb->(undef, eval { App::teai::Err::fail(3, 'release failed') } // $@);
    };
    local $ENV{TEAI_PROJECT} = $project;
    is_deeply [ in_process(Cwd::getcwd(), 'join', '--agent', 'claude', '--lead') ],
        [ 3, "teai: rotate failed\n" ], 'a failed release does not hide the take error';
    is sessions(), $before, 'the session is still removed';
    call('kv_delete', 'teai_leads', $project);
}

done_testing;
