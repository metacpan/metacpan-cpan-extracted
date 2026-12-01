use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;
use JSON::PP ();
use IO::Select;
use IO::Socket::INET;
use Time::HiRes qw(time sleep);
use TempNats;
use App::teai::Config;
use App::teai::Bus;
use App::teai::Exec;
use App::teai::Wire ();

my $long = $ENV{TEAI_LONG_TESTS};
my $srv = TempNats->start(lame_duck_grace => '7s');
my $base = $srv->env;
my ($rc, $out, $err) = teai($base, 'init');
is $rc, 0, 'init' or diag $err;

local @ENV{keys %$base} = values %$base;
delete @ENV{grep { /^TEAI_/ && !exists $base->{$_} } keys %ENV};

sub bus ($reconnect = 0) { App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => $reconnect) }
sub with_bus ($start) {
    my $b = bus();
    my $r = $b->await(sub ($done) { $start->($b, $done) });
    $b->nats->disconnect;
    return $r;
}
sub call ($m, @a) { with_bus(sub ($b, $done) { $b->$m(@a, $done) }) }
sub info ($s) { call('consumer_info', $s) // {} }
sub waiting ($s) { eval { info($s)->{num_waiting} } // 0 }
sub stream () {
    my $s = with_bus(sub ($b, $done) { $b->js->stream_info('TEAI', $done) })->{state};
    return [@$s{qw(messages last_seq consumer_count)}];
}
sub until_true ($cond, $secs = 20) {
    my $t = time + $secs;
    until ($cond->()) { return 0 if time > $t; sleep 0.05 }
    return 1;
}
sub reader_up ($s) {
    until_true(sub { !defined App::teai::Config::reader_lock($s, 1) });
}
sub idle ($s) { until_true(sub { !waiting($s) }) }
sub errmsg ($e) { ref $e ? App::teai::Err::msg($e) : $e }

my ($l, $m) = map { call('create_session', $_) } qw(claude codex);
my $le = $srv->env(TEAI_SESSION => $l);
my $me = $srv->env(TEAI_SESSION => $m);

sub send_m ($body) {
    my ($rc, $o, $e) = teai($le, 'send', "session:$m", $body);
    diag $e if $rc;
    return $o =~ /\A(\d+)\n\z/ ? $1 : undef;
}
sub replies () {
    my ($rc, $o, $e) = teai($le, 'inbox', '--json');
    return [map { JSON::PP::decode_json($_) } split /\n/, $o];
}
sub one_reply ($seq) {
    my $r = replies();
    is scalar @$r, 1, "one reply to #$seq";
    is $r->[0]{re}, $seq, "reply is re #$seq";
    return $r->[0] // {};
}

{
    ($rc, $out, $err) = teai($me, 'send', "session:$l", 'kept');
    is $rc, 0, 'a message stored before the restart' or diag $err;
    my $before = stream();
    my $bg = teai_bg($me, 'inbox', '--wait', 40);
    ok reader_up($m) && until_true(sub { waiting($m) }), 'inbox waits on the server';
    $srv->restart;
    is_deeply stream(), $before, 'stream survives the restart';
    ok info($m)->{config}, 'session consumer survives the restart';
    ($rc, $out, $err) = teai($le, 'inbox');
    like $out, qr/^kept$/m, 'message stored before the restart still delivered';
    my $seq = send_m('after restart');
    ok $seq, 'sent after the restart';
    my $t0 = time;
    ($rc, $out, $err) = $bg->wait;
    is $rc, 0, 'inbox exits 0' or diag $err;
    like $out, qr/\A--- #$seq \S+ \Q$l\E -> \Q$m\E msg\nafter restart\n\z/, 'message sent after the restart printed';
    cmp_ok time - $t0, '<', 20, 'well before the wait ends';
}

{
    # a KILL can lose an ack flushed just before it; a clean restart first keeps earlier blocks' acks
    $srv->restart;
    my $b = bus(1);
    my $probe = bus();
    my ($phase, @got) = (0);
    my $tick = EV::timer 0.05, 0.05, sub {
        if ($phase == 0) {
            $phase = 1;
            $probe->consumer_info($m, sub ($i, $e = undef) { $phase = ($i // {})->{num_waiting} ? 2 : 0 });
        }
        elsif ($phase == 2) {
            $probe->nats->disconnect;
            $srv->restart('KILL');
            $phase = 3;
        }
        elsif ($phase == 3 && $b->{disconnects} && $b->nats->is_connected) {
            $phase = 4;
            send_m('in-process after restart');
        }
    };
    my $t0 = time;
    my $n = eval { $b->await(sub ($done) {
        $b->receive(session => $m, wait => 40, want => sub ($r) { 1 },
            emit => sub ($r) { push @got, $r->{body}; 1 }, drain => 0, $done);
    }) };
    my $e = $@;
    my $took = time - $t0;
    undef $tick;
    $b->nats->disconnect;
    is $e, '', 'receive survives a broker crash' or diag errmsg($e);
    is $n, 1, 'satisfied';
    is_deeply \@got, ['in-process after restart'], 'record fetched after the reconnect';
    cmp_ok $b->{disconnects}, '>=', 1, 'the drop was counted';
    cmp_ok $took, '<', 20, 'next slice issued at the reconnect, not when the old one ran out';
}

{
    my $t0 = time;
    my $bg = teai_bg($me, 'inbox', '--wait', 3);
    ok reader_up($m) && until_true(sub { waiting($m) }), 'inbox waits on the server';
    $srv->halt;
    ($rc, $out, $err) = $bg->wait;
    my $took = time - $t0;
    $srv->resume;
    is $rc, 3, 'broker gone until the deadline exits 3';
    is $err, "teai: not connected\n", 'not connected';
    is $out, '', 'nothing printed';
    cmp_ok $took, '>=', 2.9, 'kept waiting until the deadline';
    cmp_ok $took, '<', 2 * (3 + 5.5), 'bounded by the wait, not a reconnect budget';
}

{
    my $bg = teai_bg($le, 'ask', "session:$m", '--timeout', 40, 'question');
    ok until_true(sub { waiting($l) }), 'ask waits for its reply';
    $srv->restart;
    ($rc, $out, $err) = teai($me, 'inbox');
    my ($seq) = $out =~ /^--- #(\d+) \S+ \Q$l\E -> \Q$m\E ask$/m;
    ok $seq, 'M reads the ask after the restart' or diag $out, $err;
    ($rc, $out, $err) = teai($me, 'reply', $seq // 0, 'answer after restart');
    is $rc, 0, 'reply sent after the restart' or diag $err;
    ($rc, $out, $err) = $bg->wait;
    is $rc, 0, 'ask exits 0' or diag $err;
    like $out, qr/^--- #\d+ \S+ \Q$m\E -> \Q$l\E reply re=$seq\nanswer after restart$/m, 'reply printed';
}

{
    my ($l, $m) = map { call('create_session', $_) } qw(claude codex);
    my $re = $srv->env(TEAI_SESSION => $l, TEAI_PROJECT => 'P');
    my $me = $srv->env(TEAI_SESSION => $m);
    ($rc, $out, $err) = teai({ %$re, STDIN => 'round brief' },
        'round', 'start', '--thread', 'reconnect', "m=$m");
    is $rc, 0, 'round started before the restart' or diag $err;
    my ($seq) = $out =~ /\Am \Q$m\E (\d+)\n\z/;
    ok $seq, 'member brief stored';
    my $bg = teai_bg($re, 'round', 'collect', 'reconnect', '--wait', 10);
    ok until_true(sub {
        my $cs = with_bus(sub ($b, $done) { $b->js->consumer_list('TEAI', $done) })->{consumers};
        scalar grep { $_->{name} !~ /\As_/ && ($_->{num_waiting} // 0) } @$cs;
    }, 5), 'round collect waits on the server';
    $srv->restart;
    ($rc, $out, $err) = teai($me, 'reply', $seq // 0, 'round answer after restart');
    is $rc, 0, 'member replied after the restart' or diag $err;
    my $reply = $out =~ /\A(\d+)\n\z/ ? $1 : 0;
    ($rc, $out, $err) = $bg->wait(12);
    is $rc, 0, 'round collect survives the restart' or diag $err;
    like $out, qr/\A--- #$reply \S+ \Q$m\E -> \Q$l\E reply re=$seq thread=reconnect\nround answer after restart\n\z/,
        'round collect prints the reply once';
}

{
    my $b = bus(1);
    my $t0 = time;
    my $tick = EV::timer 0.1, 0, sub { $srv->halt };
    my $e = eval { $b->await(sub ($done) {
        $b->scan(from => 'new', follow => App::teai::Bus::now() + 1,
            record => sub ($r) { 0 }, done => $done);
    }); 1 } ? undef : $@;
    my $took = time - $t0;
    undef $tick;
    $srv->resume;
    $b->nats->disconnect;
    is ref $e && App::teai::Err::code($e), 3, 'scan whose connection stays down exits with code 3';
    is errmsg($e), 'not connected', 'scan reports the connection loss at its deadline';
    cmp_ok $took, '>=', 0.9, 'scan waits through the outage until its deadline';
    cmp_ok $took, '<', 3, 'scan reconnect wait is bounded by its deadline';
}

{
    my $bg = teai_bg($base, 'exec', '--session', $m, '--wait', 40, '--', 'tr', 'a-z', 'A-Z');
    ok until_true(sub { waiting($m) }), 'exec waits for a brief';
    $srv->restart;
    my $seq = send_m('brief after restart');
    ($rc, $out, $err) = $bg->wait;
    is $rc, 0, 'exec exits 0' or diag $err;
    is one_reply($seq)->{body}, 'BRIEF AFTER RESTART', 'brief sent after the restart run and answered';
}

{
    my $seq = send_m('slow');
    my ($mark, $go) = map { $srv->dir . "/$_" } qw(cmd-started cmd-go);
    my $bg = teai_bg($base, 'exec', '--session', $m, '--', 'sh', '-c',
        "touch $mark; n=0; until [ -e $go ] || [ \$n -ge 600 ]; do sleep 0.05; n=\$((n+1)); done; echo done");
    ok until_true(sub { -e $mark }), 'CMD started';
    $srv->restart;
    open my $gf, '>', $go or die "$go: $!";
    close $gf;
    ($rc, $out, $err) = $bg->wait;
    is $rc, 0, 'exec exits 0' or diag $err;
    is one_reply($seq)->{body}, "done\n", 'reply reaches the asker';
}

{
    my $seq = send_m('outage');
    my ($started, $ended) = map { $srv->dir . "/$_" } qw(outage-started outage-ended);
    my $b = bus(1);
    $b->js->{timeout} = 1000;
    my ($phase, $queued) = (0);
    my $tick = EV::timer 0.05, 0.05, sub {
        if ($phase == 0 && -e $started) { $srv->halt; $phase = 1 }
        elsif ($phase == 1 && -e $ended && $b->nats->waiting_count) { $queued = time; $phase = 2 }
        elsif ($phase == 2 && time - $queued > 3) { $srv->resume; $phase = 3 }
    };
    my $x = eval {
        App::teai::Exec::run(bus => $b, session => $m, wait => 10,
            cmd => ['sh', '-c', "touch $started; sleep 1; echo done; touch $ended"]);
    };
    my $e = $@;
    undef $tick;
    $srv->resume if $phase < 3;
    $b->nats->disconnect;
    is $e, '', 'reply survives an outage longer than two publish timeouts' or diag errmsg($e);
    is $x, 0, 'exec returns 0';
    is $phase, 3, 'broker was down when CMD finished';
    is one_reply($seq)->{body}, "done\n", 'reply stored once';
}

{
    idle($m);
    my $seq = send_m('in hand');
    my $bg = teai_bg({ %$me, TEAI_TEST_PAUSE_EMIT => 3 }, 'inbox', '--wait', 30);
    ok reader_up($m) && until_true(sub { (info($m)->{num_ack_pending} // 0) == 1 }), 'record in hand';
    $srv->halt;
    ok !$bg->expect(qr/^in hand$/m, 0.2), 'not written before the broker was down';
    ok $bg->expect(qr/^in hand$/m), 'record written while the broker is down';
    $srv->resume;
    ($rc, $out, $err) = $bg->wait;
    is $rc, 0, 'inbox exits 0' or diag $err;
    is scalar(() = $out =~ /^--- #/mg), 1, 'printed once' or diag $out;
    ok until_true(sub { my $i = info($m); !$i->{num_ack_pending} && !$i->{num_pending} }),
        'ack queued during the outage reached the server';
}

{
    my $n = call('create_session', 'kimi');
    ($rc, $out, $err) = teai($le, 'send', "session:$n", 'lame duck');
    is $rc, 0, 'message for N' or diag $err;
    my $bg = teai_bg({ $srv->env(TEAI_SESSION => $n)->%*, TEAI_TEST_PAUSE_EMIT => 3 }, 'inbox', '--wait', 30);
    ok reader_up($n) && until_true(sub { (info($n)->{num_ack_pending} // 0) == 1 }), 'record in hand';
    $srv->halt('USR2');
    $srv->resume;
    ($rc, $out, $err) = $bg->wait;
    is $rc, 0, 'inbox survives a lame duck restart' or diag $err;
    like $out, qr/\A--- #\d+ [^\n]*\nlame duck\n\z/, 'printed once';
}

{
    idle($m);
    my $bg = teai_bg($me, 'inbox', '--wait', 40);
    ok reader_up($m) && until_true(sub { waiting($m) }), 'inbox waits on the server';
    $srv->halt;
    my $t0 = time;
    $bg->kill('INT');
    ($rc, $out, $err) = $bg->wait;
    my $took = time - $t0;
    $srv->resume;
    is $rc, 130, 'INT while waiting for the broker exits 130';
    is $err, "teai: interrupted\n", 'interrupted';
    cmp_ok $took, '<', 5, 'at once';
}

{
    my $bg = teai_bg({ %$le, TEAI_TEST_PAUSE_EMIT => 3 }, 'ask', "session:$m", '--timeout', 30, 'quick');
    ok until_true(sub { waiting($l) }), 'ask waits for its reply';
    ($rc, $out, $err) = teai($me, 'inbox');
    my ($seq) = $out =~ /^--- #(\d+) \S+ \Q$l\E -> \Q$m\E ask$/m;
    ($rc, $out, $err) = teai($me, 'reply', $seq // 0, 'reply in hand');
    is $rc, 0, 'reply sent' or diag $err;
    ok reader_up($l) && until_true(sub { (info($l)->{num_ack_pending} // 0) == 1 }), 'reply in hand';
    $srv->halt;
    ok !$bg->expect(qr/reply in hand/, 0.2), 'not printed before the broker was down';
    my $t0 = time;
    ($rc, $out, $err) = $bg->wait;
    my $took = time - $t0;
    $srv->resume;
    is $rc, 0, 'ask that printed its reply exits 0 though the ack could not be sent' or diag $err;
    like $out, qr/^--- #\d+ \S+ \Q$m\E -> \Q$l\E reply re=$seq\nreply in hand$/m, 'reply printed';
    cmp_ok $took, '<', 3 + 7, 'without waiting for the broker';
}

{
    my $b = bus(1);
    my @r;
    my ($fin, $done);
    $b->fetch($m, { expires => 20 }, sub ($rec, $e = undef) { @r = ($rec, $e); $fin = 1; $done->(1) if $done });
    ok until_true(sub { waiting($m) }), 'fetch parked on the server';
    $srv->halt;
    my $t0 = time;
    $b->await(sub ($d) { $fin ? $d->(1) : ($done = $d) });
    $srv->resume;
    is_deeply \@r, [undef, 'disconnected'], 'a dropped connection fails the fetch';
    cmp_ok time - $t0, '<', 5, 'at once';
    $b->nats->disconnect;
}

{
    my $b = bus(1);
    $b->js->{timeout} = 1000;
    $b->persist(4);
    $srv->halt;
    my $t0 = time;
    my $e = eval {
        $b->await(sub ($done) {
            $b->publish(App::teai::Wire::session_subject('shell-0000000000', $l), { kind => 'msg', body => 'lost' }, $done);
        });
        1;
    } ? undef : $@;
    my $took = time - $t0;
    $srv->resume;
    $b->nats->disconnect;
    is ref $e && App::teai::Err::code($e), 3, 'publish gives up when its window ends';
    like errmsg($e), qr/\Aunknown outcome: /, 'outcome unknown';
    cmp_ok $took, '>=', 3.9, 'retried until the window ended';
    cmp_ok $took, '<', 2 * (4 + 1), 'bounded by the window plus one attempt';
}

{
    my @headers;
    my @fail = ('disconnected', "not connected at lib/EV/Nats.pm line 1.\n");
    my $js = bless {}, 'FakeJS';
    no warnings 'once';
    local *FakeJS::js_publish_h = sub ($self, $subject, $header, $bytes, $cb) {
        push @headers, $header;
        my $e = shift @fail;
        die $e if $e =~ /\n\z/;
        $cb->(undef, $e);
    };
    my $b = bless { js => $js, disconnects => 0 }, 'App::teai::Bus';
    my @r;
    $b->publish(App::teai::Wire::session_subject($m, $l), { kind => 'msg', body => 'x' }, sub (@a) { @r = @a });
    is ref $r[1] && App::teai::Err::code($r[1]), 3, 'publish that lost its connection twice fails with 3';
    is errmsg($r[1]), 'unknown outcome: disconnected', 'outcome unknown, first error kept';
    is scalar @headers, 2, 'retried once';
    is $headers[0], $headers[1], 'under the same message id';

    @headers = ();
    @fail = ('disconnected');
    local *FakeJS::js_publish_h = sub ($self, $subject, $header, $bytes, $cb) {
        push @headers, $header;
        my $e = shift @fail;
        defined $e ? $cb->(undef, $e) : $cb->({ seq => 77 });
    };
    @r = ();
    $b->publish(App::teai::Wire::session_subject($m, $l), { kind => 'msg', body => 'x' }, sub (@a) { @r = @a });
    is_deeply \@r, [77], 'the retry stores it';

    @headers = ();
    @fail = ("not connected at lib/EV/Nats.pm line 1.\n") x 2;
    local *FakeJS::js_publish_h = sub ($self, $subject, $header, $bytes, $cb) {
        push @headers, $header;
        die shift @fail;
    };
    @r = ();
    $b->publish(App::teai::Wire::session_subject($m, $l), { kind => 'msg', body => 'x' }, sub (@a) { @r = @a });
    is scalar @headers, 2, 'a publish refused before it is sent is retried once';
    is ref $r[1] && App::teai::Err::code($r[1]), 3, 'then fails with 3';
    is errmsg($r[1]), 'not connected', 'not connected: nothing was sent, so the outcome is known';

    @fail = ("not connected at lib/EV/Nats.pm line 1.\n", 'request timeout');
    local *FakeJS::js_publish_h = sub ($self, $subject, $header, $bytes, $cb) {
        my $e = shift @fail;
        die $e if $e =~ /\n\z/;
        $cb->(undef, $e);
    };
    @r = ();
    $b->publish(App::teai::Wire::session_subject($m, $l), { kind => 'msg', body => 'x' }, sub (@a) { @r = @a });
    is errmsg($r[1]), 'unknown outcome: request timeout', 'unknown outcome names the error of the sent attempt';
}

{
    package FakeNats;
    sub is_connected ($self) { 1 }
    sub reconnect_enabled ($self) { 1 }
    package main;
    my $js = bless {}, 'FakeJS';
    my $b = bless { js => $js, nats => bless({}, 'FakeNats'), disconnects => 0 }, 'App::teai::Bus';
    my $gets = 0;
    no warnings 'once';
    local *FakeJS::stream_msg_get = sub ($self, $stream, $req, $cb) {
        $gets++;
        $b->_doom('ldm');
        $cb->(undef, 'no message found (10037)');
    };
    my $t0 = time;
    my $e = eval { App::teai::Exec::_brief_for($b, $m, 5, App::teai::Bus::now() + 3); 1 } ? undef : $@;
    is errmsg($e), 'no message #5', 'a definitive lookup error during a lame duck is final';
    is $gets, 1, 'not looked up again';
    cmp_ok time - $t0, '<', 1.5, 'at once';
}

{
    package FakeBus;
    sub await ($self, $start) { my @r; $start->(sub (@a) { @r = @a }); return \@r }
    sub when_up ($self, $deadline, $take, $fail) { $take->(); return }
    sub fetch ($self, $session, $o, $cb) { $cb->({ kind => 'msg', seq => 9 }) }
    sub nak ($self, $r) { $@ = 'not connected'; return 0 }
    sub flush ($self, $cb) { $main::flushed++; $cb->(1) }
    package main;
    our $flushed = 0;
    my $r = App::teai::Exec::_take(bless({}, 'FakeBus'), 's', time + 60, 5);
    is ref $r->[1] && App::teai::Err::code($r->[1]), 3, 'an unsent nak ends with 3';
    like errmsg($r->[1]), qr/\Anak for #9 not confirmed: not connected\z/, 'nak failure reported';
    is $flushed, 0, 'no flush after a failed nak';
}

{
    my $run = sub ($info, $fetches) {
        my $js = bless {}, 'FakeJS';
        no warnings 'once';
        local *FakeJS::fetch = sub ($self, $stream, $c, $req, $cb) { $$fetches++; $cb->(undef, 'NATS/1.0 503 No Responders'); 1 };
        local *FakeJS::consumer_info = $info;
        my $b = bless { js => $js, disconnects => 0 }, 'App::teai::Bus';
        $js->{bus} = $b;
        my @r;
        $b->fetch($m, { expires => 5 }, sub (@a) { @r = @a });
        return \@r;
    };
    my $n = 0;
    $run->(sub ($self, $st, $c, $cb) { $cb->({}, undef) }, \$n);
    is $n, 2, 'a repaired consumer is fetched again';

    $n = 0;
    my $r = $run->(sub ($self, $st, $c, $cb) { $self->{bus}->_doom('ldm'); $cb->({}, undef) }, \$n);
    is $n, 1, 'no new fetch after a lame duck during the repair';
    is_deeply $r, [undef, 'disconnected'], 'ends disconnected';

    $n = 0;
    $r = $run->(sub ($self, $st, $c, $cb) { die "boom\n" }, \$n);
    is_deeply $r, [undef, "boom\n"], 'a croak in the repair ends the fetch';
}

SKIP: {
    skip 'TEAI_LONG_TESTS not set', 5 unless $long;
    my $seq = send_m('never answered');
    my $mark = $srv->dir . '/long-started';
    my $bg = teai_bg($base, 'exec', '--session', $m, '--', 'sh', '-c', "touch $mark; sleep 1; echo lost");
    ok until_true(sub { -e $mark }), 'CMD started';
    $srv->halt;
    my $t0 = time;
    ($rc, $out, $err) = $bg->wait;
    my $took = time - $t0;
    $srv->resume;
    is $rc, 3, 'reply not stored within its window exits 3';
    like $err, qr/\Ateai: reply for #$seq not sent: [^\n]*; outcome unknown to the asker\n\z/, 'message';
    cmp_ok $took, '>=', 60, 'retried for 60 s after CMD';
    cmp_ok $took, '<', 2 * 66, 'then gave up';
}

{
    my $b = bus();
    $b->nats->disconnect;
    for my $m (qw(ack nak)) {
        my ($why, $r);
        my $lived = eval { $r = $b->$m({ reply => '$JS.ACK.TEAI.c.1.1.1.1.1' }); $why = $@; 1 };
        ok $lived, "$m while disconnected does not die";
        ok !$r, "$m while disconnected returns false";
        ok length $why, "$m while disconnected sets \$@";
    }
    for my $m (qw(ack nak)) {
        my $r = eval { $b->$m({ reply => '' }) };
        ok defined $r && !$r, "$m with an empty reply returns false";
    }
}

{
    my $s = call('create_session', 'grok');
    my $stub = bus();
    # the server drops a client publish whose reply subject starts with $JS.ACK.
    my $bad = '$JS.DOMAIN.ACK.hub.' . ('A' x 56) . ".TEAI.s_$s.1.1.1.1700000000000000000.0.token";
    my ($pulls, @acks) = (0);
    $stub->nats->subscribe($bad, sub ($subject, $payload, @) { push @acks, $payload });
    $stub->nats->subscribe("\$JS.API.CONSUMER.MSG.NEXT.TEAI.s_$s", sub ($subject, $payload, $reply = undef, @) {
        $stub->nats->publish($reply, '{"kind":"msg","body":"foreign"}', $bad) unless $pulls++;
    });
    $stub->await(sub ($done) { $stub->flush($done) });
    my $bg = teai_bg($srv->env(TEAI_SESSION => $s), 'inbox', '--wait', 5);
    my $limit = time + 20;
    $stub->await(sub ($done) {
        my $t;
        $t = EV::timer 0, 0.05, sub {
            return unless $pulls || time > $limit;
            undef $t;
            $stub->flush($done);
        };
    });
    ($rc, $out, $err) = $bg->wait(30);
    $stub->await(sub ($done) { $stub->flush($done) });
    $stub->nats->disconnect;
    is $pulls, 1, 'the stub answered the pull';
    is $rc, 3, 'a record with an unrecognised ack subject exits 3';
    is $err, 'teai: unrecognised ack subject from the server: ' . substr($bad, 0, 80) . "\n", 'names the subject';
    is $out, '', 'nothing printed';
    is_deeply \@acks, [], 'the record is not acknowledged';
}

{
    my $orig = \&EV::Nats::JetStream::js_publish_h;
    my @seen;
    no warnings 'redefine';
    local *EV::Nats::JetStream::js_publish_h = sub ($js, $subject, $header, $bytes, $cb) {
        $orig->($js, $subject, $header, $bytes, sub ($r, $e = undef, @) { push @seen, [$header, $e]; $cb->($r, $e) });
    };
    my $pub = sub ($b, $subject) {
        my $t0 = time;
        my $r = eval { $b->await(sub ($done) { $b->publish($subject, { kind => 'msg', body => 'x' }, $done) }) };
        return ($r, $@, time - $t0);
    };

    my $b = bus(1);
    my $probe = bus();
    my $stub;
    my $tick = EV::timer 0.05, 0.05, sub {
        return if $stub || !@seen;
        $stub = $probe->nats->subscribe('nores.a', sub ($subject, $payload, $reply = undef, @) {
            $probe->nats->publish($reply, '{"stream":"NORES","seq":42}');
        });
    };
    $b->persist(10);
    my ($seq, $e, $took) = $pub->($b, 'nores.a');
    undef $tick;
    is $e, '', 'a publish answered no responders is retried within the persist window' or diag errmsg($e);
    is $seq, 42, 'a retry is answered';
    is $seen[0][1], 'no responders', 'the first attempt had no responders';
    cmp_ok scalar @seen, '>=', 2, 'retried';
    is scalar(grep { $_->[0] eq $seen[0][0] } @seen), scalar @seen, 'under the same message id';
    cmp_ok $took, '<', 10, 'within the window';

    @seen = ();
    $b->persist(2.5);
    ($seq, $e, $took) = $pub->($b, 'nores.b');
    is ref $e && App::teai::Err::code($e), 3, 'no responders until the window ends fails with 3';
    is errmsg($e), 'unknown outcome: no responders', 'first error kept';
    cmp_ok scalar @seen, '>=', 2, 'retried within the window';
    cmp_ok $took, '>=', 1, 'kept retrying';
    cmp_ok $took, '<', 2.5 + 1, 'not past the window';

    @seen = ();
    my $plain = bus(1);
    ($seq, $e, $took) = $pub->($plain, 'nores.c');
    is ref $e && App::teai::Err::code($e), 3, 'without persist no responders fails with 3';
    is errmsg($e), 'no responders', 'as no responders';
    is scalar @seen, 1, 'not retried';
    $_->nats->disconnect for $b, $probe, $plain;
}

{
    idle($m);
    my $seq = send_m('sent before the hub went down');
    my ($port) = $srv->url =~ /:(\d+)\z/;
    $srv->halt;
    my $fake = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => $port, Listen => 8, ReuseAddr => 1)
        or die "listen on $port: $!";
    my $bg = teai_bg($me, 'inbox', '--wait', 30);
    my ($sel, $tries) = (IO::Select->new($fake), 0);
    while ($tries < 2 && $sel->can_read(10)) {
        my $c = $fake->accept or next;
        syswrite $c, "-ERR 'Maximum Connections Exceeded'\r\n";
        close $c;
        $tries++;
    }
    close $fake;
    $srv->resume;
    is $tries, 2, 'inbox --wait started while the hub is down keeps trying to connect';
    ($rc, $out, $err) = $bg->wait(60);
    is $rc, 0, 'and reads the mail once the hub is back' or diag $err;
    like $out, qr/^--- #$seq \S+ \Q$l\E -> \Q$m\E msg\nsent before the hub went down$/m, 'message printed';
}

{
    $srv->halt;
    for my $c (['send', "session:$m", 'x'], ['ask', "session:$m", '--async', 'x'], ['inbox']) {
        my $t0 = time;
        ($rc, $out, $err) = teai($le, @$c);
        is $rc, 3, "$c->[0] exits 3 with the broker down";
        like $err, qr/^teai: cannot connect to /m, 'cannot connect';
        cmp_ok time - $t0, '<', 2 * 6, 'within the connect timeout';
    }
}

{
    for my $c (['inbox', '--wait', 3], ['ask', "session:$m", '--timeout', 3, 'x'],
        ['exec', '--session', $m, '--wait', 3, '--', 'true']) {
        my $t0 = time;
        ($rc, $out, $err) = teai($le, @$c);
        my $took = time - $t0;
        is $rc, 3, "$c->[0] exits 3 when the broker stays down through its wait";
        like $err, qr/^teai: cannot connect to /m, 'cannot connect';
        cmp_ok $took, '>=', 1.5, 'kept trying to connect';
        cmp_ok $took, '<', 3 + 2, 'not past its wait';
    }
}

sub fake_hub ($scheme, $answer, $max) {
    my $fake = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 8, ReuseAddr => 1)
        or die "listen: $!";
    my $bg = teai_bg({ %$me, TEAI_URL => "$scheme://127.0.0.1:" . $fake->sockport }, 'inbox', '--wait', 4);
    my ($sel, $tries) = (IO::Select->new($fake), 0);
    while ($tries < $max && $sel->can_read(3)) {
        my $c = $fake->accept or next;
        $answer->($c);
        close $c;
        $tries++;
    }
    close $fake;
    my ($rc, undef, $err) = $bg->wait(30);
    return ($tries, $rc, $err);
}

{
    my $info = '{"server_id":"fake","version":"2.10.0","proto":1,"max_payload":4194304,"tls_required":true}';
    my ($tries, $rc, $err) = fake_hub('tls', sub ($c) {
        syswrite $c, "INFO $info\r\n";
        my $hello;
        sysread $c, $hello, 4096 if IO::Select->new($c)->can_read(3);
        syswrite $c, "HTTP/1.0 400 Bad Request\r\n\r\n";
    }, 2);
    is $tries, 2, 'a failed TLS handshake is retried';
    is $rc, 3, 'and exits 3 when the wait ends';
    like $err, qr/^teai: cannot connect to tls:/m, 'cannot connect';

    ($tries, $rc, $err) = fake_hub('nats', sub ($c) { syswrite $c, "-ERR 'Authorization Violation'\r\n" }, 2);
    is $tries, 1, 'a refused authorization is not retried';
    is $rc, 3, 'exits 3';
    like $err, qr/^teai: cannot connect to nats:.*Authorization Violation/m, 'names the refusal';

    ($tries, $rc, $err) = fake_hub('nats', sub ($c) { syswrite $c, "-ERR 'Authentication Timeout'\r\n" }, 2);
    is $tries, 2, 'an authentication timeout is retried';
    is $rc, 3, 'and exits 3 when the wait ends';

    for my $case (['Authentication Timeout', 0], ['Authorization Violation', 1], ['User Authentication Expired', 1]) {
        my ($text, $refused) = @$case;
        my $fake = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 8, ReuseAddr => 1)
            or die "listen: $!";
        my $port = $fake->sockport;
        my $pid = fork // die "fork: $!";
        if (!$pid) {
            my $c = IO::Select->new($fake)->can_read(10) && $fake->accept;
            syswrite $c, "-ERR '$text'\r\n" if $c;
            POSIX::_exit(0);
        }
        close $fake;
        my $ok = eval { App::teai::Bus->new(url => "nats://127.0.0.1:$port", host => '127.0.0.1', port => $port); 1 };
        my $e = $@;
        waitpid $pid, 0;
        like $ok ? '' : errmsg($e), qr/\Q$text\E/, "a first connect answered with $text fails with it";
        is App::teai::Bus::refused($e), $refused, "Bus::refused for $text: $refused";
    }

    ($tries, $rc, $err) = fake_hub('nats', sub ($c) { syswrite $c, "INFO $info\r\n" }, 2);
    is $tries, 1, 'a hub that requires TLS is not retried without it';
    like $err, qr/requires TLS/, 'names it';

    my $fake = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 8, ReuseAddr => 1)
        or die "listen: $!";
    my $sel = IO::Select->new($fake);
    my $t0 = time;
    my $bg = teai_bg({ %$me, TEAI_URL => 'tls://127.0.0.1:' . $fake->sockport, TEAI_TLS_CA => '/nonexistent' },
        'inbox', '--wait', 6);
    my $c = $sel->can_read(10) ? $fake->accept : undef;
    syswrite $c, "INFO $info\r\n" if $c;
    ($rc, undef, $err) = $bg->wait(30);
    my $took = time - $t0;
    my $again = $sel->can_read(0);
    close $c if $c;
    close $fake;
    ok $c, 'the client connected';
    ok !$again, 'a TLS setup that cannot work is not retried';
    is $rc, 3, 'exits 3';
    like $err, qr/^teai: cannot connect to tls:.*SSL setup failed/m, 'names the failure';
    cmp_ok $took, '<', 3, 'at once, not at the end of the wait';
}

{
    my $hole = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 16, ReuseAddr => 1)
        or die "listen: $!";
    my $url = 'nats://127.0.0.1:' . $hole->sockport;
    for my $c (['inbox', '--wait', 1], ['ask', "session:$m", '--timeout', 1, 'x'],
        ['exec', '--session', $m, '--wait', 1, '--', 'true']) {
        my $t0 = time;
        ($rc, $out, $err) = teai({ %$le, TEAI_URL => $url }, @$c);
        my $took = time - $t0;
        is $rc, 3, "$c->[0] exits 3 against a hub that accepts and never answers";
        like $err, qr/^teai: cannot connect to \Q$url\E: connection timed out$/m, 'connection timed out';
        cmp_ok $took, '<', 3, 'the first connect ends with the wait';
    }
    close $hole;
}

sub closing_hub () {
    my $l = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 16, ReuseAddr => 1)
        or die "listen: $!";
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        alarm 120;
        open STDIN, '<', '/dev/null';
        open STDOUT, '>', '/dev/null';
        open STDERR, '>&', \*STDOUT;
        while (1) { my $c = $l->accept or do { sleep 0.05; next }; close $c }
    }
    my $port = $l->sockport;
    close $l;
    return ($pid, $port);
}

{
    my ($pid, $port) = closing_hub();
    my $url = "nats://127.0.0.1:$port";
    my $t0 = time;
    ($rc, $out, $err) = teai({ %$le, TEAI_URL => $url }, 'pending');
    is $rc, 3, 'a hub that closes before INFO exits 3';
    cmp_ok time - $t0, '<', 2, 'at once';
    like $err, qr/^teai: cannot connect to nats:\/\/127\.0\.0\.1:$port: connection closed by the hub$/m,
        'connection closed by the hub';

    $t0 = time;
    ($rc, $out, $err) = teai({ %$le, TEAI_URL => $url }, 'inbox', '--wait', 3);
    my $took = time - $t0;
    is $rc, 3, 'inbox --wait against it exits 3';
    like $err, qr/^teai: cannot connect to \Q$url\E: connection closed by the hub$/m, 'the same text';
    cmp_ok $took, '>=', 1.5, 'tried again';
    cmp_ok $took, '<', 4, 'within its wait';

    {
        my $connect = \&EV::Nats::connect;
        no warnings 'redefine';
        local *EV::Nats::connect = sub ($n, @a) { $connect->($n, @a); sleep 0.1; return };
        local $ENV{TEAI_URL} = $url;
        $t0 = time;
        my $e = eval { bus(); 1 } ? undef : $@;
        is errmsg($e), "cannot connect to $url: connection closed by the hub",
            'a close read before the socket connect is seen complete ends the attempt too';
        cmp_ok time - $t0, '<', 2, 'at once';
    }
    kill 'KILL', $pid;
    waitpid $pid, 0;
}

{
    $srv->resume unless $srv->{pid};
    my $b = bus(1);
    my $keep;
    my $up = sub ($secs) {
        my $t0 = time;
        my $r = eval {
            $b->await(sub ($done) {
                $keep = $b->when_up(App::teai::Bus::now() + $secs, sub { $done->(1) }, sub ($e) { $done->(undef, $e) });
            });
        };
        undef $keep;
        return ($r, $@, time - $t0);
    };
    my ($ok, $e, $took);
    {
        my $api = \&App::teai::Bus::_api;
        my $asked = 0;
        no warnings 'redefine';
        local *App::teai::Bus::_api = sub ($self, $subject, $req, $cb) {
            return $self->$api($subject, $req, $cb) unless $subject eq 'INFO';
            $asked++;
            $cb->(undef, 'no responders');
        };
        $b->_doom('409');
        ($ok, $e, $took) = $up->(2.5);
        is errmsg($e), 'not connected', 'a 409 mark stays while JetStream does not answer';
        cmp_ok $took, '>=', 2.4, 'until the deadline';
        cmp_ok $asked, '>=', 2, 'JetStream asked again';
        cmp_ok $asked, '<=', 3, 'at most once a second';
    }
    ($ok, $e, $took) = $up->(5);
    is $ok, 1, 'a 409 mark is cleared once JetStream answers' or diag errmsg($e);
    cmp_ok $took, '<', 2, 'well before the deadline';
    $b->_doom('ldm');
    ($ok, $e, $took) = $up->(2);
    is errmsg($e), 'not connected', 'a lame duck mark lasts until the connection drops';
    cmp_ok $took, '>=', 1.9, 'until the deadline';
    $b->nats->disconnect;
}

{
    my $b = bus(1);
    my $h = $b->nats->on_error;
    my $fails = sub { eval { $b->await(sub ($done) { $done->(undef, 'boom') }) }; errmsg($@) };
    $h->($_) for 'Connection reset by peer', 'stale connection';
    is $fails->(), 'boom', 'errors of the link itself are not shown as server text';
    $h->('Slow Consumer');
    is $fails->(), 'boom (server: Slow Consumer)', 'a server error on the connection is shown with the failure';
    is $fails->(), 'boom', 'once';
    $h->('Slow Consumer');
    eval { $b->await(sub ($done) { $done->(undef, App::teai::Bus::removed_err('claude-0000000000')) }) };
    is errmsg($@), 'session claude-0000000000 was removed: run teai join for a new one',
        'an error with another code than 3 is left as it is';
    is $fails->(), 'boom (server: Slow Consumer)', 'and does not use up the server text';
    $h->('Slow Consumer');
    $b->nats->on_connect->();
    is $fails->(), 'boom', 'a new connection forgets it';
    $b->nats->disconnect;
    $h->($_) for 'connection failed', 'Authentication Timeout';
    is $fails->(), 'boom', 'while reconnecting only a refused authentication or authorization is kept';
    $h->('Authorization Violation');
    is $b->refused_link, 'Authorization Violation', 'refused_link names the refusal';
    for my $n (1, 2) {
        my ($keep, $t0) = (undef, time);
        eval {
            $b->await(sub ($done) {
                $keep = $b->when_up(App::teai::Bus::now() + 5, sub { $done->(1) }, sub ($e) { $done->(undef, $e) });
            });
        };
        is errmsg($@), 'not connected (server: Authorization Violation)', "when_up $n after a refused reconnect names it";
        cmp_ok time - $t0, '<', 1, 'and fails at once';
    }
    $b->nats->on_connect->();
    is $b->refused_link, undef, 'a new connection clears the refusal';
}

{
    package FakeDown;
    sub is_connected ($self) { 0 }
    sub reconnect_enabled ($self) { 1 }
    package main;
    no warnings 'once';
    local *FakeJS::js_publish_h = sub ($self, $subject, $header, $bytes, $cb) { $cb->(undef, 'disconnected') };
    my $b = bless { js => bless({}, 'FakeJS'), nats => bless({}, 'FakeDown'), disconnects => 0, said => 'Slow Consumer' },
        'App::teai::Bus';
    $b->persist(0.5);
    my @r;
    $b->await(sub ($done) {
        $b->publish(App::teai::Wire::session_subject($m, $l), { kind => 'msg', body => 'x' }, sub (@a) { @r = @a; $done->(1) });
    });
    is errmsg($r[1]), 'unknown outcome: disconnected (server: Slow Consumer)', 'a publish that gives up shows the server text';
}

{
    package StuckJS;
    package main;
    my $b = bus(1);
    my $h = $b->nats->on_error;
    my @sent;
    no warnings 'once';
    local *StuckJS::js_publish_h = sub ($self, $subject, $header, $bytes, $cb) { push @sent, $cb };
    local $b->{js} = bless {}, 'StuckJS';
    my $subject = App::teai::Wire::session_subject($m, $l);
    my @r;
    $b->publish($subject, { kind => 'msg', body => 'x' }, sub (@a) { push @r, [@a] });
    $h->('Permissions Violation for Publish to "teai.s.someone-else.claude-0000000000"');
    is scalar @r, 0, 'a denial of another subject leaves a publish waiting';
    $h->(qq{Permissions Violation for Publish to "$subject"});
    is scalar @r, 1, 'a denial of its subject ends it at once';
    is errmsg($r[0][1]), qq{Permissions Violation for Publish to "$subject"}, 'with the server text';
    is App::teai::Err::code($r[0][1]), 3, 'code 3';
    $_->(undef, 'request timeout') for splice @sent;
    is scalar @r, 1, 'the late end of the attempt is ignored';
    is scalar @sent, 0, 'and not retried';
    my $fails = sub { eval { $b->await(sub ($done) { $done->(undef, 'boom') }) }; errmsg($@) };
    is $fails->(), 'boom', 'the denial is not shown again with a later failure';
    $b->nats->disconnect;
}

{
    require App::teai;
    my $b = bus(1);
    my $h = $b->nats->on_error;
    my $fails = sub { eval { $b->await(sub ($done) { $done->(undef, 'boom') }) }; errmsg($@) };
    no warnings 'redefine';
    for my $case (['consumer_info', sub ($self, $s, $cb) { $cb->(undef, 'info failed') }],
        ['removed', sub ($self, $s, $cb) { $cb->(undef, 'kv down') }]) {
        my ($what, $mock) = @$case;
        $h->('Slow Consumer');
        my $said = '';
        {
            no strict 'refs';
            local *{"App::teai::Bus::$what"} = $mock;
            local *STDERR;
            open STDERR, '>', \$said or die $!;
            App::teai::_warn_no_inbox($b, 'codex-0000000000');
        }
        is $fails->(), 'boom (server: Slow Consumer)', "the inbox check failing in $what leaves the server text";
    }
    $b->nats->disconnect;
}

{
    my $admin = '{user: admin, password: a}';
    my $limited = '{user: limited, password: l, permissions: {publish: {deny: ["teai.s.>"]}}}';
    my $asrv = TempNats->start(conf => "authorization { users = [ $admin, $limited ] }");
    my $ae = $asrv->env(TEAI_USER => 'admin', TEAI_PASSWORD => 'a');
    ($rc, $out, $err) = teai($ae, 'init');
    is $rc, 0, 'init on a hub with users' or diag $err;
    my ($x, $y) = map { (teai($ae, 'session', 'new', '--agent', $_))[1] =~ s/\n\z//r } qw(claude codex);
    my $lim = $asrv->env(TEAI_USER => 'limited', TEAI_PASSWORD => 'l', TEAI_SESSION => $x);
    my $t_deny = time;
    ($rc, $out, $err) = teai($lim, 'send', "session:$y", 'denied');
    my $took_deny = time - $t_deny;
    is $rc, 3, 'a publish the server denies exits 3';
    is $err, qq{teai: Permissions Violation for Publish to "teai.s.$y.$x"\n}, 'with what the server said';
    cmp_ok $took_deny, '<', 3, 'at once, not after the request timeouts';

    local @ENV{qw(TEAI_URL TEAI_USER TEAI_PASSWORD)} = ($asrv->url, 'admin', 'a');
    my $bg = teai_bg($lim, 'inbox', '--wait', 30);
    ok until_true(sub { waiting($x) }), 'inbox waits as the limited user';
    my $t0 = time;
    $asrv->reload(conf => "authorization { users = [ $admin ] }");
    ($rc, $out, $err) = $bg->wait(30);
    my $took = time - $t0;
    is $rc, 3, 'a wait whose user is revoked exits 3';
    like $err, qr/^teai: not connected \(server: Authorization Violation\)$/m, 'names the refusal';
    cmp_ok $took, '<', 5, 'at once, not at the end of its wait';
}

{
    $srv->resume unless $srv->{pid};
    my ($ia, $ka, $kt, $ex) = map { call('create_session', $_) } qw(codex claude kimi codex);
    $srv->halt;
    my ($wait, $down) = (6, 3);
    my @bg = (
        [inbox => teai_bg($srv->env(TEAI_SESSION => $ia), 'inbox', '--wait', $wait)],
        [ask => teai_bg($srv->env(TEAI_SESSION => $ka), 'ask', "session:$kt", '--timeout', $wait, 'x')],
        [exec => teai_bg($le, 'exec', '--session', $ex, '--wait', $wait, '--', 'true')],
    );
    sleep $down;
    $srv->resume;
    my $back = time;
    for (@bg) {
        my ($name, $p) = @$_;
        ($rc, $out, $err) = $p->wait(30);
        is $rc, 1, "$name started with the hub down ends unsatisfied once it is back" or diag $err;
        cmp_ok time - $back, '<', 2 * ($wait - $down), "$name: the connect counts toward its wait";
    }
}

done_testing;
