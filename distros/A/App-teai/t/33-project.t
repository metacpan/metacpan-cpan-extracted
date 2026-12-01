use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;
use JSON::PP ();
use Time::HiRes qw(time sleep);
use TempNats;
use App::teai ();
use App::teai::Config;
use App::teai::Bus;
use App::teai::Presence;
use App::teai::Wire ();

my $srv = TempNats->start;
my $env = $srv->env;
my ($rc, $out, $err) = teai($env, 'init');
is $rc, 0, 'init' or diag $err;

local @ENV{keys %$env} = values %$env;
delete @ENV{grep { /^TEAI_/ && !exists $env->{$_} } keys %ENV};
my $bus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
my $json = JSON::PP->new->utf8->canonical;
sub call ($m, @a) { $bus->await(sub ($done) { $bus->$m(@a, $done) }) }
sub jcall ($m, @a) { $bus->await(sub ($done) { $bus->js->$m(@a, $done) }) }
sub env_of ($s, %more) { $srv->env(TEAI_SESSION => $s, TEAI_PROJECT => 'P', %more) }
sub until_true ($cond, $secs = 20) {
    my $t = time + $secs;
    until ($cond->()) { return 0 if time > $t; sleep 0.05 }
    return 1;
}
sub new_s ($agent = 'shell') { call('new_session', { agent => $agent, project => 'P' }) }
sub stream_subject ($seq) { jcall('stream_msg_get', 'TEAI', { seq => 0 + $seq })->{message}{subject} }
sub last_seq () { jcall('stream_info', 'TEAI')->{state}{last_seq} }
sub left ($s) { my $i = call('consumer_info', $s) // {}; ($i->{num_pending} // 0) + ($i->{num_ack_pending} // 0) }
sub decoded ($text) { map { $json->decode($_) } grep { length } split /\n/, $text }
sub inbox_json ($s, @a) { decoded((teai(env_of($s), 'inbox', '--json', @a))[1]) }
sub project_json ($s, @a) { decoded((teai(env_of($s), 'inbox', '--project', '--json', @a))[1]) }
sub seq_of ($text) { $text =~ /\A(\d+)\n\z/ ? $1 : undef }
sub lead_of ($project) {
    my ($rc, $out, $err) = teai($srv->env(TEAI_PROJECT => $project), 'join', '--agent', 'claude', '--lead');
    is $rc, 0, "join --lead for $project" or diag $err;
    return $out =~ /\Aexport TEAI_SESSION=(claude-[a-z0-9]{10})\n\z/ ? $1 : undef;
}
sub in_process ($e, @args) {
    my $dir = $srv->dir;
    local @ENV{keys %$e} = values %$e;
    open my $so, '>&', \*STDOUT or die $!;
    open my $se, '>&', \*STDERR or die $!;
    open STDOUT, '>', "$dir/ip.out" or die $!;
    open STDERR, '>', "$dir/ip.err" or die $!;
    my $rc = App::teai::run(@args);
    open STDOUT, '>&', $so or die $!;
    open STDERR, '>&', $se or die $!;
    my @got = map { open my $fh, '<', "$dir/ip.$_" or die $!; local $/; <$fh> // '' } qw(out err);
    return ($rc, @got);
}

my $NOTICE = 'project mail waiting for P - read it with teai inbox --project P or teai_inbox {project: "P"}';
my $ONE = "teai: 1 new message - call teai_inbox or run teai inbox\n";
my $x = new_s('codex');
my $y = new_s('kimi');
my $l = lead_of('P');
ok $l, 'the lead of P';

my $w = teai_bg(env_of($l, TEAI_TEST_WAKE_SETTLE => 0.5, TEAI_TEST_WAKE_POLL => 0.2), 'wait', '--timeout', 20);
ok until_true(sub {
    my $list = $bus->await(sub ($done) { App::teai::Presence::list($bus, $done) });
    grep { $_ eq 'wait' } @{ ($list->{$l} // {})->{live} // [] };
}), 'teai wait as the lead is up';

($rc, $out, $err) = teai(env_of($x), 'send', 'project:P', 'hello');
is $rc, 0, 'send project:P' or diag $err;
my $m1 = seq_of($out);
ok $m1, 'prints the seq of the project mail' or diag $out;
is $err, '', 'nothing on stderr: P has a lead';
is stream_subject($m1), "teai.p.P.$x", 'stored in the project mailbox: teai.p.P.FROM';
is last_seq(), $m1 + 1, 'and one more message, the notice';
is stream_subject($m1 + 1), "teai.s.$l.$x", "in the lead's session inbox, from the sender";
my ($wrc, $wout, $werr) = $w->wait(20);
is_deeply [ $wrc, $wout ], [ 0, $ONE ], 'teai wait as the lead, started before the send, prints the notice line and exits 0'
    or diag $werr;
my @n = inbox_json($l);
is scalar @n, 1, "one message in the lead's inbox";
is_deeply [ @{ $n[0] // {} }{qw(seq from to kind body via)} ], [ $m1 + 1, $x, $l, 'msg', $NOTICE, 'project:P' ],
    'the notice: a msg from the sender, the fixed body, via project:P';
is_deeply [ @{ $n[0] // {} }{qw(thread project agent)} ], [ undef, 'P', 'codex' ], "on no thread, with the sender's project and agent";

($rc, $out, $err) = teai(env_of($l), 'inbox', '--project');
is $rc, 0, 'the lead reads it with inbox --project' or diag $err;
like $out, qr/\A--- #$m1 \S+ \Q$x\E -> project:P msg\nhello\n\z/, 'hello, to project:P, without via';

($rc, $out, $err) = teai(env_of($l), 'reply', $m1, 'ok');
is $rc, 0, 'the lead replies to project mail' or diag $err;
my $r1 = seq_of($out);
is stream_subject($r1 // 0), "teai.s.$x.$l", 'to the sender, from the lead';
is_deeply [ map { [ @$_{qw(seq from kind re body)} ] } inbox_json($x) ], [ [ $r1, $l, 'reply', $m1, 'ok' ] ],
    "the sender's inbox holds the reply";
is_deeply [ teai(env_of($y), 'reply', $m1, 'me too') ], [ 2, '', "teai: this session is not the lead of P\n" ],
    'reply to project mail as another session: exit 2';
is_deeply [ teai(env_of($x), 'reply', $m1, 'self') ], [ 2, '', "teai: this session is not the lead of P\n" ],
    'and as its sender';
is last_seq(), $r1, 'nothing sent';

($rc, $out, $err) = teai(env_of($x), 'send', 'project:P', '--thread', 'T1', 'threaded');
my $m2 = seq_of($out);
ok $m2, 'send project:P --thread T1' or diag $err;
is_deeply [ map { [ @$_{qw(body thread)} ] } inbox_json($l) ], [ [ $NOTICE, undef ] ], 'its notice is on no thread either';
($rc, $out, $err) = teai(env_of($l), 'reply', $m2, 'on T1');
is $rc, 0, 'reply' or diag $err;
is_deeply [ map { [ @$_{qw(re thread)} ] } inbox_json($x) ], [ [ $m2, 'T1' ] ], 'the reply copies the thread';
project_json($l);
{
    my $odd = call('publish', App::teai::Wire::project_subject('P', $y), { kind => 'reply', re => 1, body => 'odd' });
    is_deeply [ teai(env_of($l), 'reply', $odd, 'x') ], [ 2, '', "teai: message #$odd is a reply\n" ],
        'a reply in the project mailbox: the reply text';
    project_json($l);
}

my $ask = teai_bg(env_of($x), 'ask', 'project:P', '--timeout', 10, 'q?');
my @q;
ok until_true(sub { @q = project_json($l, '--wait', 1); @q }), 'the lead reads the ask with inbox --project';
is_deeply [ @{ $q[0] // {} }{qw(from to kind body)} ], [ $x, 'project:P', 'ask', 'q?' ], 'the ask, to project:P';
($rc, $out, $err) = teai(env_of($l), 'reply', $q[0]{seq}, 'ans');
is $rc, 0, 'the lead replies' or diag $err;
my $ra = seq_of($out);
($rc, $out, $err) = $ask->wait(15);
is $rc, 0, 'ask project:P gets the reply of the lead: exit 0' or diag $err;
like $out, qr/\A--- #$ra \S+ \Q$l\E -> \Q$x\E reply re=$q[0]{seq}\nans\n\z/, 'and prints it';
is $err, '', 'nothing on stderr';
inbox_json($l);

{
    ($rc, $out, $err) = teai(env_of($x), 'send', 'project:P', 'brief');
    my $b = seq_of($out);
    is_deeply [ teai(env_of($x), 'inbox', '--re', $b) ], [ 1, '', "teai: no reply yet to #$b\n" ], 'inbox --re: no reply yet';
    project_json($l);
    ($rc, $out, $err) = teai(env_of($l), 'reply', $b, 'done');
    my $rb = seq_of($out);
    ($rc, $out, $err) = teai(env_of($x), 'inbox', '--re', $b, '--wait', 5);
    is $rc, 0, "inbox --re for a project brief: the lead's reply counts" or diag $err;
    like $out, qr/\A--- #$rb \S+ \Q$l\E -> \Q$x\E reply re=$b\n/, 'printed';
    ($rc, $out, $err) = teai(env_of($x), 'send', 'project:P', 'brief 2');
    my $b2 = seq_of($out);
    call('publish', App::teai::Wire::session_subject($x, $y), { kind => 'reply', re => 0 + $b2, body => 'from y' });
    ($rc, $out, $err) = teai(env_of($x), 'inbox', '--re', $b2, '--wait', 5);
    is $rc, 0, 'a reply from any session counts for a project brief' or diag $err;
    my $s = call('publish', App::teai::Wire::session_subject($l, $x), { kind => 'ask', body => 'session brief' });
    call('publish', App::teai::Wire::session_subject($x, $y), { kind => 'reply', re => 0 + $s, body => 'not it' });
    ($rc, $out, $err) = teai(env_of($x), 'inbox', '--re', $s, '--wait', 1);
    is $rc, 1, 'but not for a session brief' or diag $err;
    project_json($l);
    inbox_json($l);
}

{
    my $mark = last_seq();
    ($rc, $out, $err) = teai(env_of($l), 'send', 'project:P', 'own');
    is $rc, 0, 'send project:P as the lead' or diag $err;
    is $err, '', 'quietly';
    is last_seq(), seq_of($out), 'no notice to the lead itself';
    is left($l), 0, 'its inbox stays empty';
    project_json($l);
}

{
    ($rc, $out, $err) = teai(env_of($x), 'send', 'project:R', 'for R');
    is $rc, 0, 'send project:R without a lead: exit 0' or diag $err;
    my $mr = seq_of($out);
    ok $mr, 'prints the seq';
    is $err, "teai: project R has no lead; the message waits for one\n", 'warns that it waits for a lead';
    is last_seq(), $mr, 'no notice';
    is stream_subject($mr), "teai.p.R.$x", 'stored';
    my $lr = lead_of('R');
    ($rc, $out, $err) = teai(env_of($lr, TEAI_PROJECT => 'R'), 'inbox', '--project');
    is $rc, 0, 'a later lead of R' or diag $err;
    like $out, qr/\A--- #$mr \S+ \Q$x\E -> project:R msg\nfor R\n\z/, 'reads it';

    ($rc, $out, $err) = teai(env_of($x), 'ask', 'project:Q', '--async', 'q');
    is $rc, 0, 'ask --async project:Q' or diag $err;
    my $aq = seq_of($out);
    ok $aq, 'prints the seq alone';
    is $err, "teai: project Q has no lead; the message waits for one\n", 'with the warning';
    is stream_subject($aq), "teai.p.Q.$x", 'stored';
    ($rc, $out, $err) = teai(env_of($x), 'ask', 'project:Q', '--timeout', 1, 'q2');
    is $rc, 1, 'a waiting ask to Q times out: exit 1';
    my ($aq2) = $err =~ /no reply to #(\d+) yet/;
    is $err, "teai: project Q has no lead; the message waits for one\n"
        . "teai: no reply to #$aq2 yet; collect it later with teai inbox --re $aq2\n", 'the warning, then the 0.07 timeout text';
}

{
    call('kv_put', 'teai_leads', 'M', 'garbage');
    ($rc, $out, $err) = teai(env_of($x), 'send', 'project:M', 'for M');
    is $rc, 0, 'a malformed lease: still exit 0' or diag $err;
    my $mm = seq_of($out);
    is stream_subject($mm // 0), "teai.p.M.$x", 'stored';
    is $err, "teai: the lead of M was not told: the lease of M in teai_leads is malformed\n", 'the lead was not told';
    is_deeply [ teai(env_of($x), 'reply', $mm, 'x') ], [ 3, '', "teai: the lease of M in teai_leads is malformed\n" ],
        'a reply to that mail: exit 3';
}

{
    no warnings 'redefine';
    my $real = \&App::teai::Bus::publish;
    local *App::teai::Bus::publish = sub ($self, $subject, $payload, $cb) {
        return $cb->(undef, 'boom') if $subject =~ /\Ateai\.s\./;
        $real->($self, $subject, $payload, $cb);
    };
    my $mark = last_seq();
    my @r = in_process(env_of($x), 'send', 'project:P', 'unnoticed');
    is $r[0], 0, 'a notice that cannot be sent: exit 0' or diag $r[2];
    is $r[2], "teai: the lead of P was not told: boom\n", 'the lead of P was not told';
    my $mu = seq_of($r[1]);
    is_deeply [ $mu, last_seq() ], [ $mark + 1, $mark + 1 ], 'the mail is stored, the seq printed';
    @r = in_process(env_of($x), 'ask', 'project:P', '--async', 'unnoticed?');
    is_deeply [ $r[0], $r[2] ], [ 0, "teai: the lead of P was not told: boom\n" ], 'ask --async: the same';
    project_json($l);
}

{
    no warnings 'redefine';
    my $real = \&App::teai::Bus::publish;
    local *App::teai::Bus::publish = sub ($self, $subject, $payload, $cb) {
        return $cb->(undef, 'down') if $subject =~ /\Ateai\.p\./;
        $real->($self, $subject, $payload, $cb);
    };
    my $mark = last_seq();
    my @r = in_process(env_of($x), 'send', 'project:P', 'lost');
    is_deeply [ @r ], [ 3, '', "teai: down\n" ], 'the project mail not stored: exit 3 with the error';
    is last_seq(), $mark, 'and no notice';
}

{
    ($rc, $out, $err) = teai(env_of($x), 'send', 'project:P', 'before the takeover');
    my $bt = seq_of($out);
    ok $bt, 'project mail before a takeover' or diag $err;
    ($rc, $out, $err) = teai(env_of($y), 'session', 'lead', 'P', '--take');
    is_deeply [ $rc, $out ], [ 0, "lead P epoch 2\n" ], 'y takes the lead of P over' or diag $err;
    is_deeply [ teai(env_of($l), 'reply', $bt, 'late') ], [ 2, '', "teai: this session is not the lead of P\n" ],
        'the former lead cannot reply to project mail';
    is_deeply [ teai(env_of($l), 'inbox', '--project') ], [ 2, '', "teai: this session is not the lead of P\n" ], 'nor read it';
    ($rc, $out, $err) = teai(env_of($y), 'reply', $bt, 'from the new lead');
    is $rc, 0, 'the new lead replies to mail sent before the takeover' or diag $err;
    is_deeply [ map { [ @$_{qw(from re)} ] } inbox_json($x) ], [ [ $y, $bt ] ], 'the reply reaches the sender';
    inbox_json($l);
    project_json($y);
}

{
    my $usage_send = 'usage: teai send session:ID|live:P|role:P/R|project:P [--thread T] [BODY|-]';
    my $usage_ask = 'usage: teai ask session:ID|live:P|role:P/R|project:P [--thread T] [--timeout S] [--async] [--json] [BODY|-]';
    is_deeply [ teai(env_of($x), 'send') ], [ 2, '', "teai: $usage_send\n" ], 'the send usage names project:P';
    is_deeply [ teai(env_of($x), 'ask') ], [ 2, '', "teai: $usage_ask\n" ], 'the ask usage names project:P';
    my $mark = last_seq();
    for my $cmd (qw(send ask)) {
        for my $t ('project:a.b', 'project:', 'project:P/R') {
            is_deeply [ teai(env_of($x), $cmd, $t, 'x') ], [ 2, '', "teai: invalid target '$t'\n" ], "$cmd $t: invalid target";
        }
    }
    is last_seq(), $mark, 'nothing sent';
}

{
    my $old = TempNats->start;
    local $ENV{TEAI_URL} = $old->url;
    my $ob = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
    $ob->await(sub ($done) { $ob->js->stream_create(App::teai::Bus::stream_config(), $done) });
    for my $b (qw(teai_removed teai_peers)) {
        $ob->await(sub ($done) { $ob->_kv($b)->create_bucket(App::teai::Bus::buckets()->{$b}, $done) });
    }
    my $ox = $ob->await(sub ($done) { $ob->create_session('codex', $done) });
    my $oe = $old->env(TEAI_SESSION => $ox, TEAI_PROJECT => 'P');
    my $no_lead = "teai: project P has no lead; the message waits for one\n";
    ($rc, $out, $err) = teai($oe, 'send', 'project:P', 'old hub');
    is $rc, 0, 'a hub without teai_leads: send project:P exits 0' or diag $err;
    is $err, $no_lead, 'with the no-lead warning';
    my $os = seq_of($out);
    my $got = $ob->await(sub ($done) { $ob->js->stream_msg_get('TEAI', { seq => 0 + ($os // 0) }, $done) });
    is $got->{message}{subject}, "teai.p.P.$ox", 'the mail is stored';
    ($rc, $out, $err) = teai($oe, 'ask', 'project:P', '--async', 'old hub?');
    is_deeply [ $rc, $err ], [ 0, $no_lead ], 'ask --async the same';
    is_deeply [ teai($oe, 'reply', $os, 'x') ], [ 3, '', "teai: the hub has no teai_leads bucket: run teai init\n" ],
        'a reply to project mail there: the init hint';
}

{
    my $lz = lead_of('Z');
    call('mark_removed', $lz, undef);
    my $mark = last_seq();
    ($rc, $out, $err) = teai(env_of($x), 'send', 'project:Z', 'to a removed lead');
    is $rc, 0, 'send project:Z, its lead marked removed' or diag $err;
    is $err, "teai: project Z has no lead; the message waits for one\n", 'a lease whose holder was removed counts as no lead';
    is last_seq(), $mark + 1, 'the mail stored, no notice';
    is left($lz), 0, 'nothing in the removed inbox';
    my @r = in_process(env_of($x), 'ask', 'project:Z', '--async', 'q?');
    is_deeply [ $r[0], $r[2] ], [ 0, "teai: project Z has no lead; the message waits for one\n" ], 'ask --async: the same';
}

{
    my $lw = lead_of('W');
    ($rc, $out, $err) = teai(env_of($lw, TEAI_PROJECT => 'W2'), 'session', 'lead', 'W2');
    is_deeply [ $rc, $out ], [ 0, "lead W2 epoch 1\n" ], 'the same session leads W2 too' or diag $err;
    my $lv = lead_of('V');
    ($rc, $out, $err) = teai(env_of($x), 'send', 'project:W', 'before rm');
    my $before = seq_of($out);
    ($rc, $out, $err) = teai($env, 'session', 'rm', '--force', $lw);
    is_deeply [ $rc, $out, $err ], [ 0, "removed $lw\n", '' ], 'session rm of a lead' or diag $err;
    is call('kv_entry', 'teai_leads', $_), undef, "its lease of $_ is deleted" for qw(W W2);
    is $json->decode(call('kv_get', 'teai_leads', 'V'))->{session}, $lv, 'the lease of another session stays';
    ($rc, $out, $err) = teai(env_of($x), 'send', 'project:W', 'after rm');
    is $err, "teai: project W has no lead; the message waits for one\n", 'project W has no lead now';
    my $after = seq_of($out);
    my $nw = lead_of('W');
    ok $nw, 'a new lead of W at once, without --take';
    ($rc, $out, $err) = teai(env_of($nw, TEAI_PROJECT => 'W'), 'inbox', '--project', '--json');
    is_deeply [ map { $_->{seq} } decoded($out) ], [ $before, $after ], 'it reads the mail left for W';

    my $lu = lead_of('U');
    my $take = new_s('grok');
    no warnings 'redefine';
    my $entry = \&App::teai::Bus::kv_entry;
    local *App::teai::Bus::kv_entry = sub ($self, $b, $k, $cb) {
        $self->$entry($b, $k, sub ($e, @r) {
            return $cb->($e, @r) unless $b eq 'teai_leads' && $k eq 'U';
            $self->kv_put('teai_leads', 'U', $json->encode({ session => $take, epoch => 9, since => App::teai::Wire::utc_now() }),
                sub (@) { $cb->($e, @r) });
        });
    };
    require App::teai::Session;
    my $res = $bus->await(sub ($done) { App::teai::Session::remove($bus, $lu, force => 1, $done) });
    is_deeply [ @$res{qw(removed leases)} ], [ 1, undef ], 'a lease taken between the read and the delete';
    is $json->decode(call('kv_get', 'teai_leads', 'U') // '{}')->{session}, $take, 'is kept: the delete is by revision';
}

done_testing;
