use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;
use MIME::Base64 ();
use JSON::PP ();
use TempNats;
use App::teai::Config;
use App::teai::Bus;
use App::teai::Wire ();

sub dies :prototype(&) ($c) { eval { $c->(); 1 } ? undef : $@ }

my $srv = TempNats->start;
my $env = $srv->env(TEAI_SESSION => 'claude-aaaaaaaaaa');

my ($rc, $out, $err) = teai($env, 'init');
is $rc, 0, 'init' or diag $err;

local @ENV{keys %$env} = values %$env;
delete @ENV{grep { /^TEAI_/ && !exists $env->{$_} } keys %ENV};
my $bus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
sub call ($m, @a) { $bus->await(sub ($done) { $bus->$m(@a, $done) }) }
sub stored ($seq) {
    my $r = $bus->await(sub ($done) { $bus->js->stream_msg_get('TEAI', { seq => $seq + 0 }, $done) });
    my $m = $r->{message};
    return ($m->{subject}, JSON::PP::decode_json(MIME::Base64::decode_base64($m->{data})));
}

($rc, $out, $err) = teai($env, 'join');
is $rc, 0, 'join exits 0' or diag $err;
like $out, qr/\Aexport TEAI_SESSION=shell-[a-z0-9]{10}\n\z/, 'join output';

($rc, $out, $err) = teai($env, 'session', 'new', '--agent', 'codex');
is $rc, 0, 'session new exits 0' or diag $err;
like $out, qr/\Acodex-[a-z0-9]{10}\n\z/, 'session new output';
chomp(my $sid = $out);
my $info = call('consumer_info', $sid);
is $info->{config}{deliver_policy}, 'all', 'deliver_policy';
is $info->{config}{ack_wait}, 30000000000, 'ack_wait';
is $info->{config}{inactive_threshold}, 691200000000000, 'inactive_threshold';
is $info->{config}{filter_subject}, "teai.s.$sid.>", 'filter_subject';

($rc, $out, $err) = teai($env, 'session', 'new', '--agent', 'nobody');
is $rc, 2, 'unknown agent exits 2';

($rc, $out, $err) = teai($env, 'send', 'session:codex-zzzzzzzzzz', 'hi');
is $rc, 0, 'send exits 0' or diag $err;
like $err, qr/^teai: session codex-zzzzzzzzzz has no inbox yet; the message waits until it is created$/m, 'no inbox warning';
like $out, qr/\A\d+\n\z/, 'send prints seq';
chomp(my $seq = $out);
my ($subj, $p) = stored($seq);
is $subj, 'teai.s.codex-zzzzzzzzzz.claude-aaaaaaaaaa', 'subject';
is $p->{body}, 'hi', 'body';
is $p->{kind}, 'msg', 'kind';
is $p->{agent}, 'claude', 'agent';

($rc, $out, $err) = teai($env, 'send', "session:$sid", '--thread', 't1', 'yo');
is $rc, 0, 'send to existing' or diag $err;
unlike $err, qr/no inbox/, 'no warning when inbox exists';
($subj, $p) = stored($out + 0);
is $p->{thread}, 't1', 'thread';

($rc, $out, $err) = teai({ %$env, STDIN => "from stdin\n" }, 'send', "session:$sid");
is $rc, 0, 'stdin send' or diag $err;
is((stored($out + 0))[1]{body}, "from stdin\n", 'stdin body');
($rc, $out, $err) = teai({ %$env, STDIN => 'dash' }, 'send', "session:$sid", '-');
is((stored($out + 0))[1]{body}, 'dash', 'dash reads stdin');

($rc, $out, $err) = teai({ %$env, STDIN => 'x' x 1100000 }, 'send', "session:$sid");
is $rc, 2, 'too large exits 2';
like $err, qr/message too large/, 'too large message';

for my $cmd (['send', "session:$sid"], ['ask', "session:$sid", '--timeout', 5], ['reply', 1]) {
    my $p = teai_bg($env, @$cmd);
    my $in = delete $p->{in};
    local $SIG{PIPE} = 'IGNORE';
    $in->blocking(0);
    my $chunk = 'x' x 65536;
    my ($sent, $closed, $t) = (0, 0, time + 20);
    while (time < $t && $sent < 8 * 1048576) {
        my $n = syswrite $in, $chunk;
        if (defined $n) { $sent += $n; next }
        if ($!{EPIPE}) { $closed = 1; last }
        select undef, undef, undef, 0.01;
    }
    my ($brc, $bout, $berr) = $p->wait(10);
    close $in;
    is $brc, 2, "$cmd->[0]: input without end past the limit exits 2" or diag "sent $sent";
    is $berr, 'teai: message too large (more than ' . App::teai::Wire::MAX_PAYLOAD . " bytes, limit "
        . App::teai::Wire::MAX_PAYLOAD . ")\n", "$cmd->[0]: the size error";
    is $bout, '', "$cmd->[0]: nothing printed";
    ok $closed, "$cmd->[0]: it stopped reading while the input went on";
}

($rc, $out, $err) = teai({ %$env, STDIN => "a\xffb" }, 'send', "session:$sid");
is $rc, 0, 'invalid utf8 send' or diag $err;
is scalar(() = $err =~ /not valid UTF-8/g), 1, 'one warning';
is((stored($out + 0))[1]{body}, "a\x{FFFD}b", 'replacement char stored');

($rc, $out, $err) = teai($env, 'send', 'nope', 'hi');
is $rc, 2, 'bad target exits 2';

{
    my $gone = call('create_session', 'codex');
    ($rc, $out, $err) = teai($env, 'session', 'rm', $gone);
    is $rc, 0, 'session removed' or diag $err;
    my $warn = "teai: session $gone was removed; nothing will read this message\n";
    ($rc, $out, $err) = teai($env, 'send', "session:$gone", 'late');
    is $rc, 0, 'send to a removed session exits 0' or diag $err;
    is $err, $warn, 'send to a removed session: the removal warning';
    is((stored($out + 0))[0], "teai.s.$gone.claude-aaaaaaaaaa", 'send to a removed session: still sent');
    ($rc, $out, $err) = teai($env, 'ask', '--async', "session:$gone", 'late?');
    is $rc, 0, 'ask --async to a removed session exits 0' or diag $err;
    is $err, $warn, 'ask --async to a removed session: the same warning';
    ok !call('consumer_info', $gone), 'a removed session: not created again';

    require App::teai;
    local *App::teai::Bus::removed = sub ($self, $session, $cb) { $cb->(undef, 'kv down') };
    my $said = '';
    {
        local *STDERR;
        open STDERR, '>', \$said or die $!;
        ok eval { App::teai::_warn_no_inbox($bus, $gone); 1 }, 'removed lookup failing: no error' or diag $@;
    }
    is $said, "teai: session $gone has no inbox yet; the message waits until it is created\n",
        'removed lookup failing: the no inbox warning';
}

{
    my @ids = ($sid, 'codex-freshfresh');
    local *App::teai::Config::new_session_id = sub ($agent) { shift @ids };
    is call('create_session', 'codex'), 'codex-freshfresh', 'collision skipped';
    ok call('consumer_info', 'codex-freshfresh'), 'fresh consumer created';
}

{
    local *App::teai::Wire::new_msg_id = sub { 'a' x 32 };
    my $s1 = call('publish', 'teai.s.x.y', { kind => 'msg', body => 'one' });
    my $n1 = call_info();
    my $s2 = call('publish', 'teai.s.x.y', { kind => 'msg', body => 'one' });
    is $s2, $s1, 'duplicate returns same seq';
    is call_info(), $n1, 'message count unchanged';
}
sub call_info { $bus->await(sub ($d) { $bus->js->stream_info('TEAI', $d) })->{state}{messages} }

{
    my $fs = call('create_session', 'grok');
    my $s = call('publish', "teai.s.$fs.claude-aaaaaaaaaa", { kind => 'msg', body => "h\x{e9}", project => 'p' });
    my $r = call('fetch', $fs, { expires => 5 });
    is $r->{seq}, $s, 'fetch seq';
    is $r->{body}, "h\x{e9}", 'fetch body';
    is $r->{from}, 'claude-aaaaaaaaaa', 'fetch from';
    is $r->{delivered}, 1, 'delivered';
    like $r->{time}, qr/\A\d{4}-\d\d-\d\dT\S+Z\z/, 'time';
    $bus->nak($r);
    ok call('flush'), 'flush';
    $r = call('fetch', $fs, { expires => 5 });
    is $r->{delivered}, 2, 'redelivered after nak';
    $bus->ack($r);
    call('flush');
    is call('fetch', $fs, { no_wait => 1 }), undef, 'nothing left';
    $bus->nats->publish("teai.s.$fs.claude-aaaaaaaaaa", 'not json');
    call('flush');
    my $s2 = call('publish', "teai.s.$fs.claude-aaaaaaaaaa", { kind => 'msg', body => 'ok' });
    $r = call('fetch', $fs, { expires => 5 });
    is $r->{seq}, $s2, 'malformed skipped';
    $bus->ack($r);
    my $r2 = call('fetch', 'codex-nonexistent1', { no_wait => 1 });
    is $r2, undef, 'missing consumer recreated';
    ok call('consumer_info', 'codex-nonexistent1'), 'consumer now exists';
}

{
    my $rs = call('create_session', 'grok');
    my $renv = $srv->env(TEAI_SESSION => $rs);
    my $ask = call('publish', "teai.s.$rs.claude-aaaaaaaaaa", { kind => 'ask', body => 'q' });
    for my $case ([$env, 'send', "session:$rs", 'x'], [$renv, 'reply', $ask, 'x'],
        [$env, 'ask', "session:$rs", '--async', 'x'], [$env, 'init']) {
        my ($e, @args) = @$case;
        my ($rc, $err) = teai_closed_stdout($e, @args);
        is $rc, 3, "$args[0] on closed stdout exits 3";
        like $err, qr/^teai: (?:ask #\d+ sent; )?write failed: /m, "$args[0] reports write failed";
    }
}

done_testing;
