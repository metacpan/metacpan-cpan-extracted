use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;
use JSON::PP ();
use Time::HiRes qw(time sleep);
use TempNats;
use App::teai::Config;
use App::teai::Bus;
use App::teai::Wire ();

my $srv = TempNats->start;
my $from = 'claude-aaaaaaaaaa';
my $to = 'codex-bbbbbbbbbb';
my $env = $srv->env(TEAI_SESSION => $from);
my $header = "# senders are not authenticated in teai v0\n";

my ($rc, $out, $err) = teai($env, 'log', '--thread', 'T');
is $rc, 3, 'no stream yet: broker error' or diag $err;

($rc, $out, $err) = teai($env, 'init');
is $rc, 0, 'init' or diag $err;

($rc, $out, $err) = teai($env, 'log', '--thread', 'T');
is $rc, 0, 'empty stream exits 0' or diag $err;
is $out, $header, 'only the header line';

local @ENV{keys %$env} = values %$env;
delete @ENV{grep { /^TEAI_/ && !exists $env->{$_} } keys %ENV};
my $bus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
sub call ($m, @a) { $bus->await(sub ($done) { $bus->$m(@a, $done) }) }

sub put ($body, $thread) {
    call('publish', App::teai::Wire::session_subject($to, $from),
        { kind => 'msg', body => $body, thread => $thread });
}
sub bg_consumers () {
    my $r = $bus->await(sub ($done) { $bus->js->consumer_list('TEAI', $done) });
    scalar @{ $r->{consumers} // [] };
}

my (@t, @seqs);
for my $i (1 .. 5) {
    push @t, put("t$i", 'T');
    put("u$i", 'U') if $i <= 4;
    $bus->nats->publish("teai.s.$to.$from", 'not json') if $i == 3;
    put('plain', undef) if $i == 2;
}
$bus->nats->publish("teai.s.$to.$from", JSON::PP->new->encode({ kind => 'msg', thread => ['T'], body => 'ref' }));
$bus->await(sub ($done) { $bus->flush($done) });

($rc, $out, $err) = teai($env, 'log', '--thread', 'T', '--json');
is $rc, 0, 'json exits 0' or diag $err;
is $err, '', 'no stderr';
my @recs = map { JSON::PP->new->utf8->decode($_) } split /\n/, $out;
is_deeply [map { $_->{seq} } @recs], \@t, 'five T records in order';
is_deeply [sort keys %{ $recs[0] }], [sort qw(seq time from to kind thread body)], 'fields';
is $recs[0]{from}, $from, 'from';
is $recs[0]{to}, $to, 'to';
is_deeply [map { $_->{body} } @recs], [map { "t$_" } 1 .. 5], 'bodies';
like $recs[0]{time}, qr/\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z\z/, 'time';

($rc, $out, $err) = teai($env, 'log', '--thread', 'T');
is $rc, 0, 'human exits 0';
ok index($out, $header) == 0, 'human output starts with the authentication line';
is scalar(() = $out =~ /^--- #/mg), 5, 'five human records';
is bg_consumers(), 0, 'throwaway consumers deleted';

($rc, $out, $err) = teai($env, 'log');
is $rc, 2, 'thread required';
($rc, $out, $err) = teai($env, 'log', '--thread', 'bad id');
is $rc, 2, 'invalid thread';

{
    my $path = "$srv->{dir}/pause";
    my $e = { %$env, TEAI_TEST_LOG_PAUSE => $path };
    my $bg = teai_bg($e, 'log', '--thread', 'T', '--json');
    my $t = time + 20;
    sleep 0.05 until -e "$path.mark" || time > $t;
    ok -e "$path.mark", 'log read its mark';
    put('late', 'T');
    open my $go, '>', "$path.go" or die $!;
    close $go;
    ($rc, $out, $err) = $bg->wait;
    is $rc, 0, 'paused log exits 0' or diag $err;
    my @r = split /\n/, $out;
    is scalar @r, 5, 'high-water: late message excluded';
}

my @many = map { put("m$_", 'M') } 1 .. 300;
{
    ($rc, $out, $err) = teai($env, 'log', '--thread', 'M', '--json');
    is $rc, 0, 'many exits 0' or diag $err;
    my @r = map { JSON::PP->new->utf8->decode($_) } split /\n/, $out;
    is_deeply [map { $_->{seq} } @r], \@many, '300 records over several batches';
    is bg_consumers(), 0, 'consumers deleted';
}

sub log_seqs ($thread) {
    my $r = eval { call('thread_log', $thread) };
    diag ref $@ ? App::teai::Err::msg($@) : $@ unless $r;
    $r ? [map { $_->{seq} } @$r] : undef;
}

{
    my $decode = \&App::teai::Wire::decode_payload;
    my $foreign = 0;
    no warnings 'redefine';
    local *App::teai::Wire::decode_payload = sub ($b) { $foreign++ if index($b, 'M') < 0; $decode->($b) };
    is_deeply log_seqs('M'), \@many, 'in-process log';
    is $foreign, 0, 'payloads without the thread id are not decoded';
}

{
    my $decode = \&App::teai::Wire::decode_payload;
    my $slow = 0;
    no warnings 'redefine';
    local *App::teai::Wire::decode_payload = sub ($b) { sleep 6 unless $slow++; $decode->($b) };
    is_deeply log_seqs('M'), \@many, 'a batch outlasting the default consumer inactivity threshold';
    is bg_consumers(), 0, 'consumer deleted after a slow batch';
}

{
    my $real = \&EV::Nats::JetStream::fetch;
    for my $case ([deleted => 1], [answered_503 => 0]) {
        my ($what, $delete) = @$case;
        my ($n, %names) = (0);
        no warnings 'redefine';
        local *EV::Nats::JetStream::fetch = sub ($js, $stream, $consumer, $opts, $cb) {
            $names{$consumer}++;
            return $real->($js, $stream, $consumer, $opts, $cb) unless ++$n == 2;
            return $cb->(undef, 'fetch failed: NATS/1.0 503') unless $delete;
            $js->consumer_delete($stream, $consumer, sub (@) { $real->($js, $stream, $consumer, $opts, $cb) });
            return;
        };
        is_deeply log_seqs('M'), \@many, "log over a consumer $what before its second batch: every record, once";
        is scalar(keys %names), 2, "$what: a second consumer read the rest";
        is bg_consumers(), 0, "$what: no consumer left";
    }
}

{
    my @p = map { put("p$_", 'P') } 1 .. 12;
    my $api = sub ($what, $body) {
        $bus->await(sub ($done) { $bus->nats->request("\$JS.API.STREAM.$what.TEAI", $body, $done, 5000) });
    };
    like $api->('PURGE', '{"keep":12}'), qr/"success":true/, 'purged all but the last 12';
    my $gone = splice @p, 5, 1;
    like $api->('MSG.DELETE', qq({"seq":$gone,"no_erase":true})), qr/"success":true/, 'deleted one inside';
    my $t0 = time;
    is_deeply log_seqs('P'), \@p, 'records after a purge and a deletion';
    my $t1 = time;
    is_deeply log_seqs('M'), [], 'purged thread is empty';
    my $t2 = time;
    cmp_ok $t1 - $t0, '<', 2.5, 'log over gaps does not wait out a fetch';
    cmp_ok $t2 - $t1, '<', 2.5, 'log of a purged thread does not wait out a fetch';
}

{
    call('publish', App::teai::Wire::session_subject($to, $from),
        { kind => 'reply', re => 3, body => 'r', thread => 'S', status => { exit => 1, signal => undef, stderr_tail => 'e' } });
    ($rc, $out, $err) = teai($env, 'log', '--thread', 'S', '--json');
    is $rc, 0, 'status log exits 0' or diag $err;
    my ($r) = map { JSON::PP->new->utf8->decode($_) } split /\n/, $out;
    is $r->{status}{exit}, 1, 'status kept in the log';
    is $r->{status}{stderr_tail}, 'e', 'status stderr_tail kept';
}

{
    my $subj = "teai.s.$to.$from";
    put('plain', 'Esc9');
    $bus->nats->publish($subj, '{"kind":"msg","thread":"\u0045\u0073\u0063\u0039","body":"escaped"}');
    $bus->nats->publish($subj, '{"kind":"msg","thread":"Esc\u0039x","body":"other thread"}');
    $bus->await(sub ($done) { $bus->flush($done) });
    ($rc, $out, $err) = teai($env, 'log', '--thread', 'Esc9', '--json');
    is $rc, 0, 'escaped thread log exits 0' or diag $err;
    my @r = map { JSON::PP->new->utf8->decode($_) } split /\n/, $out;
    is_deeply [map { $_->{body} } @r], ['plain', 'escaped'], 'a thread name written with JSON escapes is found';
    is_deeply [map { $_->{thread} } @r], ['Esc9', 'Esc9'], 'thread decoded';
}

{
    put("e$_", 'T') for 1 .. 3;
    {
        no warnings 'redefine';
        local *EV::Nats::JetStream::fetch = sub ($js, $stream, $consumer, $opts, $cb) { $cb->([]); return };
        my $r = eval { call('thread_log', 'T') };
        my $e = $@;
        ok !$r, 'a fetch that finds nothing while messages are still pending fails';
        is ref $e ? App::teai::Err::msg($e) : $e, 'log fetch returned nothing while messages were pending', 'and says so';
    }
    is bg_consumers(), 0, 'consumer deleted after the failure';
    my $create = \&EV::Nats::JetStream::consumer_create;
    no warnings 'redefine';
    local *EV::Nats::JetStream::consumer_create = sub ($js, $stream, $cfg, $cb) {
        $create->($js, $stream, $cfg, sub (@r) { $js->stream_purge('TEAI', sub (@) { $cb->(@r) }) });
    };
    is_deeply log_seqs('T'), [], 'mail gone before the first fetch: an empty log, no error';
    is bg_consumers(), 0, 'consumer deleted';
}

{
    my $s2 = TempNats->start;
    local $ENV{TEAI_URL} = $s2->url;
    my $sb = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
    my sub scall ($m, @a) { $sb->await(sub ($done) { $sb->$m(@a, $done) }) }
    $sb->await(sub ($done) { $sb->init($done) });
    my $inbox = scall('create_session', 'codex');
    my sub spin ($cond, $secs = 10) {
        my $t = time + $secs;
        my $tick = EV::timer 0.05, 0.05, sub {};
        EV::run(EV::RUN_ONCE) until $cond->() || time > $t;
        return $cond->();
    }
    my sub scans () {
        my $r = $sb->await(sub ($done) { $sb->js->consumer_list('TEAI', $done) });
        [grep { $_ !~ /\As_/ } map { $_->{name} } @{ $r->{consumers} // [] }];
    }
    my sub scan_all (%o) {
        my ($n, $e, @r);
        $sb->scan(%o, record => sub ($r) { push @r, $r; 0 }, done => sub ($c, $err = undef) { ($n, $e) = ($c, $err) });
        spin(sub { defined $n }, 20) or die "scan did not end\n";
        die $e if defined $e;
        is $n, scalar @r, 'done counts the records';
        return @r;
    }
    my $sput = sub ($to, $body) {
        scall('publish', App::teai::Wire::session_subject($to, 'x'), { kind => 'msg', body => $body, thread => 'S' });
    };
    my $sput_bg = sub ($to, $body) {
        $sb->publish(App::teai::Wire::session_subject($to, 'x'), { kind => 'msg', body => $body }, sub (@) {});
    };

    my (@a, @all, $after_third);
    for my $i (1 .. 6) {
        my $to = $i % 2 ? 'A' : 'B';
        my $seq = $sput->($to, "b$i");
        push @all, $seq;
        push @a, $seq if $to eq 'A';
        if ($i == 3) { sleep 0.01; $after_third = App::teai::Wire::utc_now(); sleep 0.01 }
    }
    is_deeply \@all, [1 .. 6], 'seqs 1..6';
    my @r = scan_all();
    is_deeply [map { $_->{seq} } @r], \@all, 'all by default';
    is_deeply [sort keys %{ $r[0] }], [sort qw(seq time from to kind re thread via body project agent role status)], 'record keys';
    is_deeply [@{ $r[1] }{qw(to from body thread kind)}], ['B', 'x', 'b2', 'S', 'msg'], 'record fields';
    like $r[0]{time}, qr/\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z\z/, 'record time';
    is_deeply [map { $_->{seq} } scan_all(filter => 'teai.s.A.>')], \@a, 'filter';
    is_deeply [map { $_->{seq} } scan_all(filter => 'teai.s.A.>', from => $a[1])], [@a[1, 2]], 'from seq';
    is_deeply [map { $_->{seq} } scan_all(from => { time => $after_third })], [4 .. 6], 'from time';
    is_deeply [scan_all(from => 'new')], [], 'from new without follow: nothing';
    is_deeply [map { $_->{seq} } scan_all(from => 99)], [], 'from past the end: nothing';
    is_deeply [map { $_->{seq} } scan_all(prefilter => sub ($s, $p) { $s =~ /\.B\./ || index($p, 'b5') >= 0 })], [2, 4, 5, 6],
        'prefilter';
    is_deeply scans(), [], 'no scan consumer left';

    {
        my ($n, $e, @seen);
        $sb->scan(record => sub ($r) { push @seen, $r->{seq}; 1 }, done => sub ($c, $err = undef) { ($n, $e) = ($c, $err) });
        spin(sub { defined $n });
        is $n, 1, 'a true record return stops the scan: done(1)';
        is $e, undef, 'without error';
        is_deeply \@seen, [1], 'after the first record';
        is_deeply scans(), [], 'and its consumer is deleted';
    }

    {
        my ($n, @got);
        my $t0 = time;
        $sb->scan(follow => App::teai::Bus::now() + 1.5, record => sub ($r) { push @got, [$r->{seq}, time - $t0]; 0 },
            done => sub ($c, $err = undef) { $n = [$c, $err, time - $t0] });
        my $pub = EV::timer 0.5, 0, sub { $sput_bg->(q(A), q(late)) };
        spin(sub { defined $n }, 10);
        my ($count, $err, $took) = @{ $n // [] };
        is $count, 7, 'follow with a deadline: done with the count';
        is $err, undef, 'without error';
        is_deeply [map { $_->[0] } @got], [1 .. 7], 'the old records, then the new one';
        cmp_ok $got[-1][1], '<', 1, 'the message published 0.5 s in arrives within 1 s' if @got == 7;
        cmp_ok $took, '>=', 1.4, 'done after the deadline';
        cmp_ok $took, '<', 2.5, 'and soon after it';
        is_deeply scans(), [], 'no consumer left';
    }

    {
        my ($done, @got);
        my $scan = $sb->scan(follow => 'forever', record => sub ($r) { push @got, $r->{seq}; 0 },
            done => sub (@) { $done = 1 });
        ok spin(sub { @got == 7 }), 'forever: the backlog';
        my ($name) = @{ scans() };
        ok defined $name, 'the scan has a consumer';
        $sb->await(sub ($d) { $sb->js->consumer_delete('TEAI', $name, $d) });
        my $s8 = $sput->('A', 'gone');
        ok spin(sub { @got >= 8 }), 'the next message arrives after its consumer is deleted';
        my $s9 = $sput->('B', 'next');
        ok spin(sub { @got >= 9 }), 'and the one after';
        my $wait = time + 0.5;
        spin(sub { time > $wait });
        is_deeply \@got, [1 .. 7, $s8, $s9], 'no gap, no repeat';
        my ($other) = @{ scans() };
        ok defined $other && $other ne $name, 'a new consumer';
        $scan->cancel;
        ok spin(sub { !@{ scans() } }), 'cancel deletes the consumer';
        $sput->('A', 'after cancel');
        $wait = time + 0.5;
        spin(sub { time > $wait });
        ok !$done, 'cancel does not call done';
        is scalar @got, 9, 'nothing after cancel';
    }

    {
        my ($done, @got);
        my $scan = $sb->scan(from => 'new', follow => 'forever', record => sub ($r) { push @got, $r->{seq}; 0 },
            done => sub (@) { $done = 1 });
        ok spin(sub { @{ scans() } == 1 }), 'from new, forever: a consumer';
        my ($name) = @{ scans() };
        $sb->await(sub ($d) { $sb->js->consumer_delete('TEAI', $name, $d) });
        my $seq = $sput->('A', 'after the delete');
        ok spin(sub { @got }), 'a consumer deleted before it delivered anything is made again';
        is_deeply \@got, [$seq], 'and starts after the messages that were there';
        $scan->cancel;
        ok spin(sub { !@{ scans() } }), 'cancel deletes it';
        ok !$done, 'done not called';
    }

    {
        my ($n, @got);
        my $last = scall('publish', App::teai::Wire::session_subject('A', 'x'), { kind => 'msg', body => 'before' });
        $sb->scan(from => 'new', follow => App::teai::Bus::now() + 1, record => sub ($r) { push @got, $r->{seq}; 0 },
            done => sub ($c, $err = undef) { $n = [$c, $err] });
        my $pub = EV::timer 0.3, 0, sub { $sput_bg->(q(B), q(new)) };
        spin(sub { defined $n });
        is_deeply $n, [1, undef], 'from new: done(1)';
        is_deeply \@got, [$last + 1], 'only the message published after the scan started';
    }

    {
        my ($n, $e);
        {
            no warnings 'redefine';
            local *EV::Nats::JetStream::fetch = sub ($js, $stream, $consumer, $opts, $cb) { $cb->(undef, 'boom'); return };
            $sb->scan(record => sub ($r) { 0 }, done => sub ($c, $err = undef) { ($n, $e) = ($c, $err) });
            spin(sub { defined $n });
        }
        is $n, 0, 'a fetch error: done(0, ERR)';
        is ref $e && $e->{code}, 3, 'code 3';
        is ref $e ? App::teai::Err::msg($e) : $e, 'boom', 'the error';
        ok spin(sub { !@{ scans() } }), 'consumer deleted';
    }

    for my $label (undef, 'round status') {
        my ($n, $e);
        {
            no warnings 'redefine';
            local *EV::Nats::JetStream::fetch = sub ($js, $stream, $consumer, $opts, $cb) { $cb->([]); return };
            $sb->scan((defined $label ? (label => $label) : ()), record => sub ($r) { 0 },
                done => sub ($c, $err = undef) { ($n, $e) = ($c, $err) });
            spin(sub { defined $n });
        }
        is ref $e ? App::teai::Err::msg($e) : $e, ($label // 'scan') . ' fetch returned nothing while messages were pending',
            'an empty fetch while messages are pending names the ' . ($label // 'default') . ' label';
    }

    {
        my $cfg = sub ($id) { scall('consumer_info', $id)->{config}{ack_wait} };
        {
            local $ENV{TEAI_TEST_ACK_WAIT} = 2;
            is $cfg->(scall('create_session', 'codex')), 2000000000, 'TEAI_TEST_ACK_WAIT=2: ack_wait 2 s';
        }
        for my $v (undef, '', '0', '-1', 'x', 'Inf') {
            local $ENV{TEAI_TEST_ACK_WAIT} = $v;
            delete $ENV{TEAI_TEST_ACK_WAIT} unless defined $v;
            is $cfg->(scall('create_session', 'codex')), 30000000000, 'ack_wait 30 s with TEAI_TEST_ACK_WAIT ' . ($v // 'unset');
        }
    }
}

done_testing;
