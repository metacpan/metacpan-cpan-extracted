use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;
use IO::Socket::INET;
use JSON::PP ();
use Time::HiRes ();
use Time::Local ();
use TempNats;
use MCPClient;
use App::teai::Config;
use App::teai::Bus;
use App::teai::Wire ();
use File::Path qw(make_path);
use POSIX ();
my (@unlinked, $record_unlink);
BEGIN { *CORE::GLOBAL::unlink = sub :prototype(@) (@f) { push @unlinked, @f if $record_unlink; CORE::unlink(@f) } }
use App::teai ();

my $srv = TempNats->start;
my $env = $srv->env;

my ($rc, $out, $err) = teai($env, 'init');
is $rc, 0, 'init' or diag $err;

local @ENV{keys %$env} = values %$env;
delete @ENV{grep { /^TEAI_/ && !exists $env->{$_} } keys %ENV};
my $bus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
sub call ($m, @a) { $bus->await(sub ($done) { $bus->$m(@a, $done) }) }
sub exists_s ($id) { call('consumer_info', $id) ? 1 : 0 }
sub until_true ($cond, $secs = 10) {
    my $t = time + $secs;
    until ($cond->()) { return 0 if time > $t; Time::HiRes::sleep(0.05) }
    return 1;
}
sub ids ($text) { [ map { /\A(\S+)/ } split /\n/, $text ] }
sub recent ($t) {
    my ($y, $mo, $d, $h, $mi, $s) = $t =~ /\A(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)\.\d{3}Z\z/ or return 0;
    abs(time - Time::Local::timegm_modern($s, $mi, $h, $d, $mo - 1, $y)) < 120;
}
my $sender = 'claude-aaaaaaaaaa';
my %live;
sub hold_lock ($session) {
    pipe my ($r, $w) or die "pipe: $!";
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        close $r;
        my $fh = App::teai::Config::reader_lock($session, 1) or POSIX::_exit(1);
        syswrite $w, "held\n";
        sleep 20;
        POSIX::_exit(0);
    }
    close $w;
    my $line = <$r>;
    die "lock holder did not start\n" unless ($line // "") eq "held\n";
    return $pid;
}
sub mark ($id) { my $v = call('kv_get', 'teai_removed', $id); defined $v ? JSON::PP::decode_json($v) : undef }
sub in_use ($id, $parts) { "teai: session $id is in use ($parts); add --force to remove it\n" }
sub in_process (@args) {
    my ($of, $ef) = map { $srv->dir . "/in_process.$_" } qw(out err);
    open my $so, '>&', \*STDOUT or die $!;
    open my $se, '>&', \*STDERR or die $!;
    open STDOUT, '>', $of or die $!;
    open STDERR, '>', $ef or die $!;
    my $rc = App::teai::run(@args);
    open STDOUT, '>&', $so or die $!;
    open STDERR, '>&', $se or die $!;
    my ($o, $e) = map { open my $f, '<', $_ or die $!; local $/; <$f> // '' } $of, $ef;
    return ($rc, $o, $e);
}

($rc, $out, $err) = teai($env, 'session', 'list');
is $rc, 0, 'list with no sessions exits 0 without TEAI_SESSION' or diag $err;
is $out, '', 'nothing listed';

my $busy = call('create_session', 'codex');
my $idle = call('create_session', 'grok');
$live{$_} = 1 for $busy, $idle;
call('publish', "teai.s.$busy.$sender", { kind => 'msg', body => "m$_" }) for 1 .. 3;
ok call('fetch', $busy, { expires => 5 }), 'one record held';
$bus->await(sub ($d) { $bus->js->consumer_create('TEAI', { durable_name => 'other', ack_policy => 'explicit' }, $d) });
$bus->await(sub ($d) {
    $bus->js->consumer_create('TEAI', { ack_policy => 'none', filter_subject => 'teai.>',
        inactive_threshold => App::teai::Wire::ns(300) }, $d);
});
my $seen = App::teai::Wire::utc_now();
call('kv_put', 'teai_peers', "h.$busy.1-1", qq({"kind":"wait","ts":"$seen"}));
my $older = '2000-01-01T00:00:00.000Z';
call('kv_put', 'teai_peers', "h.$busy.2-1", qq({"kind":"mcp","cwd":"/p/one","ts":"$older"}));
call('kv_put', 'teai_peers', 'h.shell-nosuchsess.1-1', qq({"kind":"mcp","ts":"$seen"}));

($rc, $out, $err) = teai($env, 'session', 'list');
is $rc, 0, 'list exits 0' or diag $err;
is $err, '', 'list is quiet on stderr';
is_deeply ids($out), [ sort { $a cmp $b } $busy, $idle ], 'sessions only, sorted by id';
my %line = map { /\A(\S+)/ ? ($1 => $_) : () } split /\n/, $out;
like $line{$busy}, qr/\A\Q$busy\E pending=2 held=1 last=(\S+) live=mcp,wait\z/, 'counts, last delivery and the live kinds of two keys';
ok recent(($line{$busy} // '') =~ /last=(\S+)/ ? $1 : ''),'last delivery is a recent UTC time';
is $line{$idle}, "$idle pending=0 held=0 last=never live=no", 'never delivered, not live';

($rc, $out, $err) = teai($env, 'session', 'list', '--json');
is $rc, 0, 'list --json exits 0' or diag $err;
my @recs = map { JSON::PP::decode_json($_) } split /\n/, $out;
is_deeply [ map { $_->{session} } @recs ], [ sort { $a cmp $b } $busy, $idle ], 'one object per session, sorted';
my %rec = map { $_->{session} => $_ } @recs;
is_deeply [ sort keys %{ $rec{$busy} } ], [qw(agent created entries held last_delivery live pending project role seen session)], 'keys';
is_deeply [ map { $rec{$busy}{$_} } qw(agent project role) ], [ 'codex', undef, undef ], 'agent, project and role null';
is_deeply $rec{$busy}{live}, [qw(mcp wait)], 'live kinds';
is $rec{$busy}{seen}, $seen, 'seen is the newest ts';
ok recent($rec{$busy}{seen}), 'seen is a recent UTC time';
is_deeply $rec{$idle}{live}, [], 'live empty without keys';
is_deeply $rec{$idle}{entries}, [], 'entries empty without keys';
ok exists $rec{$idle}{seen} && !defined $rec{$idle}{seen}, 'seen null without keys';
is $rec{$busy}{pending}, 2, 'pending';
is $rec{$busy}{held}, 1, 'held';
ok recent($rec{$busy}{last_delivery}), 'last_delivery';
ok recent($rec{$busy}{created}), 'created';
ok exists $rec{$idle}{last_delivery} && !defined $rec{$idle}{last_delivery}, 'last_delivery null when never delivered';
like $out, qr/"pending":2\b/, 'counts are JSON numbers';

{
    my $key = "h.$busy.3-1";
    call('kv_put', 'teai_peers', $key, qq({"kind":"mcp","cwd":"/p/two","ts":"$seen"}));
    my $warning = "teai: session $busy is served by 2 teai mcp processes (2\@h:/p/one, 3\@h:/p/two)\n";
    ($rc, $out, $err) = teai($env, 'session', 'list');
    is $rc, 0, 'list exits 0 with shared MCP';
    like $out, qr/^\Q$busy\E .* live=mcp\(2\),wait$/m, 'list shows two MCP entries';
    is $err, $warning, 'list warns once for the shared MCP session';
    ($rc, $out, $err) = teai($env, 'session', 'list', '--json');
    is_deeply [ $rc, $err ], [ 0, $warning ], 'list --json warns once on stderr';
    my ($shown) = grep { $_->{session} eq $busy } map { JSON::PP::decode_json($_) } split /\n/, $out;
    is_deeply $shown->{entries}, [
        { kind => 'wait', host => 'h', pid => 1, cwd => undef, seen => $seen },
        { kind => 'mcp', host => 'h', pid => 2, cwd => '/p/one', seen => $older },
        { kind => 'mcp', host => 'h', pid => 3, cwd => '/p/two', seen => $seen },
    ], 'list --json shows both MCP entries and the wait entry';
    call('kv_delete', 'teai_peers', $key);
}

{
    my ($rc, $err) = teai_closed_stdout($env, 'session', 'list');
    is $rc, 3, 'list on closed stdout exits 3';
    like $err, qr/^teai: write failed: /m, 'list reports write failed';
}

my $gone = call('create_session', 'muse');
($rc, $out, $err) = teai($env, 'session', 'rm', $gone);
is $rc, 0, 'rm exits 0' or diag $err;
is $out, "removed $gone\n", 'rm reports the removal';
is $err, '', 'rm is quiet on stderr';
is exists_s($gone), 0, 'consumer deleted';
is call('removed', $gone), 1, 'rm wrote the removal mark';
my $m = mark($gone) // {};
is_deeply [ sort keys %$m ], [qw(by ts)], 'the mark holds by and ts';
ok exists $m->{by} && !defined $m->{by}, 'by is null without TEAI_SESSION';
ok recent($m->{ts}), 'ts is a recent UTC time';
($rc, $out) = teai($env, 'session', 'list');
ok !grep({ $_ eq $gone } @{ ids($out) }), 'removed session no longer listed';

my $later = call('create_session', 'muse');
($rc, $out, $err) = teai($env, 'session', 'rm', 'shell-nosuchsess', $later, $later);
is $rc, 1, 'a missing session makes the exit 1';
is $out, "removed $later\n", 'the others are still removed, a repeated id once';
is $err, "teai: no session shell-nosuchsess\n", 'missing session reported';
is exists_s($later), 0, 'session after the missing one deleted';
is call('removed', 'shell-nosuchsess'), 0, 'no mark for a missing session';

my $kept = call('create_session', 'kimi');
$live{$kept} = 1;
($rc, $out, $err) = teai($env, 'session', 'rm', $kept, 'a.b');
is $rc, 2, 'invalid id exits 2';
is $out, '', 'nothing reported removed';
like $err, qr/^teai: invalid id 'a\.b'$/m, 'invalid id named';
is exists_s($kept), 1, 'nothing deleted before the invalid id';

my $mine = call('create_session', 'claude');
my $own = $srv->env(TEAI_SESSION => $mine);
($rc, $out, $err) = teai($own, 'session', 'rm', $kept, $mine);
is $rc, 2, 'own session refused';
is $out, '', 'nothing removed with the own session refused';
like $err, qr/^teai: \Q$mine\E is this session \(TEAI_SESSION\); add --self to remove it$/m, 'refusal names --self';
is exists_s($kept) + exists_s($mine), 2, 'nothing deleted on the refusal';
($rc, $out, $err) = teai($own, 'session', 'rm', '--self', $mine);
is $rc, 0, 'own session removed with --self' or diag $err;
is $out, "removed $mine\n", '--self removal reported';
is exists_s($mine), 0, 'own consumer deleted';
is((mark($mine) // {})->{by}, $mine, "by is the caller's TEAI_SESSION");
my $anon = call('create_session', 'muse');
($rc, $out, $err) = teai($srv->env(TEAI_SESSION => 'a.b'), 'session', 'rm', $anon);
is $rc, 0, 'rm under an invalid TEAI_SESSION' or diag $err;
my $am = mark($anon);
ok $am && exists $am->{by} && !defined $am->{by}, 'by is null for an invalid TEAI_SESSION';

my $mailed = call('create_session', 'agy');
my $menv = $srv->env(TEAI_SESSION => $mailed);
call('publish', "teai.s.$mailed.$sender", { kind => 'msg', body => 'read' });
($rc, $out) = teai($menv, 'inbox');
like $out, qr/^read$/m, 'mail read before the removal';
call('publish', "teai.s.$mailed.$sender", { kind => 'msg', body => 'unread' });
($rc, $out, $err) = teai($env, 'session', 'rm', $mailed);
is $rc, 0, 'session with mail removed' or diag $err;
($rc, $out, $err) = teai($menv, 'pending');
is $rc, 0, 'pending for a removed session exits 0' or diag $err;
is $out, "0\n", 'pending for a removed session is 0';
($rc, $out, $err) = teai($srv->env(TEAI_SESSION => $sender), 'send', "session:$mailed", 'after');
is $rc, 0, 'send to a removed session exits 0' or diag $err;
is $err, "teai: session $mailed was removed; nothing will read this message\n", 'send warns that nothing will read it';
is exists_s($mailed), 0, 'pending and send do not recreate it';
($rc, $out, $err) = teai($menv, 'inbox');
is $rc, 2, 'a later read as a removed session exits 2';
is $err, "teai: session $mailed was removed: run teai join for a new one\n", 'and says it was removed';
is $out, '', 'none of its mail is delivered again';
is exists_s($mailed), 0, 'the read does not create it again';

{
    my $reading = call('create_session', 'codex');
    my $bg = teai_bg($srv->env(TEAI_SESSION => $reading), 'inbox', '--wait', '30');
    ok until_true(sub { (call('consumer_info', $reading) // {})->{num_waiting} }), 'the reader is waiting on a pull';
    ($rc, $out, $err) = teai($env, 'session', 'rm', $reading);
    is $rc, 1, 'a session with a reader waiting is in use';
    is $out, '', 'and not removed';
    is $err, in_use($reading, 'waiting=1 reader'), 'in use: waiting, and its reader lock is held';
    is exists_s($reading), 1, 'consumer kept';
    is call('removed', $reading), 0, 'no mark for a session in use';
    ($rc, $out, $err) = teai($env, 'session', 'rm', '--force', $reading);
    is $rc, 0, 'session removed under its reader with --force' or diag $err;
    is $out, "removed $reading\n", '--force removal reported';
    my ($brc, $bout, $berr) = $bg->wait(20);
    is $brc, 3, 'a read in progress on a removed session exits 3';
    like $berr, qr/Consumer Deleted/, 'and says the consumer was deleted';
    is exists_s($reading), 0, 'it does not create the session again';
}

{
    my $member = call('create_session', 'codex');
    my $brief = call('publish', "teai.s.$member.$sender", { kind => 'ask', body => 'brief' });
    my $ran = $srv->dir . '/ran';
    my @exec = ('exec', '--session', $member, '--seq', $brief, '--wait', '10', '--',
        'sh', '-c', "cat >/dev/null; echo ran >> '$ran'");
    ($rc, $out, $err) = teai($env, @exec);
    is $rc, 0, 'exec serves the brief' or diag $err;
    ($rc, $out, $err) = teai($env, 'session', 'rm', $member);
    is $rc, 0, 'member session removed' or diag $err;
    ($rc, $out, $err) = teai($env, @exec);
    is $rc, 2, 'exec of a removed member session exits 2';
    like $err, qr/^teai: session \Q$member\E was removed: run teai join for a new one$/m, 'and says it was removed';
    is exists_s($member), 0, 'exec does not create it again';
    open my $fh, '<', $ran or die "$ran: $!";
    is scalar(() = <$fh>), 1, 'the acknowledged brief ran once';
}

{
    my ($held, $peer, $free, $both) = map { call('create_session', $_) } qw(codex claude kimi agy);
    for my $s ($held, $both) {
        call('publish', "teai.s.$s.$sender", { kind => 'msg', body => 'h' });
        ok call('fetch', $s, { expires => 5 }), "a record of $s held";
    }
    my $ts = '2026-11-27T00:00:00.000Z';
    call('kv_put', 'teai_peers', "h.$peer.1-1", qq({"kind":"mcp","ts":"$ts"}));
    call('kv_put', 'teai_peers', "h.$both.1-1", qq({"kind":"wait","ts":"$ts"}));
    call('kv_put', 'teai_peers', "h.$both.2-1", qq({"kind":"mcp","ts":"$ts"}));
    ($rc, $out, $err) = teai($env, 'session', 'rm', $held, $peer, $free, $both);
    is $rc, 1, 'sessions in use make the exit 1';
    is $out, "removed $free\n", 'the others in the same call are still removed';
    is $err, in_use($held, 'held=1') . in_use($peer, 'live=mcp') . in_use($both, 'held=1 live=mcp,wait'),
        'each session in use reported with what holds it';
    is exists_s($held) + exists_s($peer) + exists_s($both), 3, 'their consumers kept';
    is exists_s($free), 0, 'the free one removed';
    ($rc, $out, $err) = teai($env, 'session', 'rm', '--force', $held, $peer, $both);
    is $rc, 0, '--force removes sessions in use' or diag $err;
    is $out, "removed $held\nremoved $peer\nremoved $both\n", 'each removal reported';
    is $err, '', '--force is quiet';
    is exists_s($held) + exists_s($peer) + exists_s($both), 0, 'their consumers deleted';
    is call('removed', $peer), 1, 'and marked';
    ok defined call('kv_get', 'teai_peers', "h.$peer.1-1"), 'presence is never removed';
}

{
    my $run = "$env->{XDG_RUNTIME_DIR}/teai";
    make_path($run, { mode => 0700 });
    my @suffix = qw(reader wake wake.lock waiter);
    my $left = sub ($s) { [ grep { -e "$run/$s.$_" } @suffix ] };
    my ($clean, $locked) = map { call('create_session', 'shell') } 1, 2;
    for my $s ($clean, $locked) {
        for (@suffix) { open my $fh, '>', "$run/$s.$_" or die "$run/$s.$_: $!"; close $fh }
    }
    ($rc, $out, $err) = teai($env, 'session', 'rm', $clean);
    is $rc, 0, 'rm with runtime files exits 0' or diag $err;
    is $err, '', 'and is quiet';
    is_deeply $left->($clean), [], 'its runtime files are gone';
    my $holder = hold_lock($locked);
    ($rc, $out, $err) = teai($env, 'session', 'rm', $locked);
    is $rc, 1, 'a held reader lock: the session is in use';
    is $out, '', 'and not removed';
    is $err, in_use($locked, 'reader'), 'in use: reader';
    is exists_s($locked), 1, 'its consumer kept';
    is call('removed', $locked), 0, 'and not marked';
    ($rc, $out, $err) = teai($env, 'session', 'rm', '--force', $locked);
    kill 'KILL', $holder;
    waitpid $holder, 0;
    is $rc, 0, 'a held reader lock does not fail rm --force' or diag $err;
    is $out, "removed $locked\n", 'the session is removed';
    is $err, "teai: left the runtime files of $locked: another process holds its reader lock\n", 'and says why the files stay';
    is_deeply $left->($locked), \@suffix, 'its runtime files are kept';
    my $all = call('create_session', 'shell');
    call('publish', "teai.s.$all.$sender", { kind => 'msg', body => 'h' });
    ok call('fetch', $all, { expires => 5 }), 'a record held';
    call('kv_put', 'teai_peers', "h.$all.1-1", qq({"kind":"mcp","ts":"2026-11-27T00:00:00.000Z"}));
    $holder = hold_lock($all);
    ($rc, $out, $err) = teai($env, 'session', 'rm', $all);
    kill 'KILL', $holder;
    waitpid $holder, 0;
    is $rc, 1, 'held, live and a held reader lock: in use';
    is $err, in_use($all, 'held=1 live=mcp reader'), 'the reader part comes last';
    ($rc, $out, $err) = teai($env, 'session', 'rm', '--force', $all);
    is $rc, 0, 'and removed with --force' or diag $err;
    my $bare = call('create_session', 'shell');
    call('publish', "teai.s.$bare.$sender", { kind => 'msg', body => 'h' });
    ok call('fetch', $bare, { expires => 5 }), 'a record held';
    ($rc, $out, $err) = teai($env, 'session', 'rm', $bare);
    is $err, in_use($bare, 'held=1'), 'no reader file: in use for the held record only';
    is_deeply $left->($bare), [], 'and rm creates no runtime file for a session it keeps';
    ($rc, $out, $err) = teai($env, 'session', 'rm', '--force', $bare);
    is $rc, 0, 'removed with --force' or diag $err;
    is_deeply $left->($bare), [], 'still no runtime file';
    my $probed = call('create_session', 'shell');
    for (@suffix) { open my $fh, '>', "$run/$probed.$_" or die "$run/$probed.$_: $!"; close $fh }
    {
        my ($lock, $mark, $delete) = (\&App::teai::Config::reader_lock, \&App::teai::Bus::mark_removed,
            \&App::teai::Bus::remove_session);
        my ($taken, %held) = (0);
        no warnings 'redefine';
        local *App::teai::Config::reader_lock = sub (@a) { $taken++; $lock->(@a) };
        local *App::teai::Bus::mark_removed = sub ($self, $id, $by, $cb) {
            $held{mark} = $lock->($id, 1) ? 0 : 1;
            $self->$mark($id, $by, $cb);
        };
        local *App::teai::Bus::remove_session = sub ($self, $id, $cb) {
            $held{delete} = $lock->($id, 1) ? 0 : 1;
            $self->$delete($id, $cb);
        };
        ($rc, $out, $err) = in_process('session', 'rm', $probed);
        is $rc, 0, 'rm in process exits 0' or diag $err;
        is_deeply \%held, { mark => 1, delete => 1 }, 'rm holds the reader lock through the mark and the delete';
        is $taken, 1, 'and takes it once, for the runtime files too';
        is_deeply $left->($probed), [], 'its runtime files are gone';
    }
    my $ordered = call('create_session', 'shell');
    for (@suffix) { open my $fh, '>', "$run/$ordered.$_" or die "$run/$ordered.$_: $!"; close $fh }
    $record_unlink = 1;
    ($rc, $out, $err) = in_process('session', 'rm', $ordered);
    $record_unlink = 0;
    is $rc, 0, 'rm in process exits 0' or diag $err;
    is_deeply [ map { m{/\Q$ordered\E\.(.+)\z} ? $1 : () } @unlinked ], [qw(wake wake.lock waiter reader)],
        'the reader file is removed last';
    my $odd = call('create_session', 'shell');
    {
        no warnings 'redefine';
        local *App::teai::Config::reader_lock = sub (@) { die "boom at lib/x.pm line 3.\n" };
        ($rc, $out, $err) = in_process('session', 'rm', $odd);
    }
    is $rc, 0, 'a plain error from the reader lock does not fail rm';
    is $out, "removed $odd\n", 'the session is removed';
    is $err, "teai: left the runtime files of $odd: boom\n", 'and the error is named';
    my $norun = $srv->dir . '/norun';
    my $nr = call('create_session', 'shell');
    ($rc, $out, $err) = teai($srv->env(XDG_RUNTIME_DIR => $norun), 'session', 'rm', $nr);
    is $rc, 0, 'rm without a runtime dir exits 0' or diag $err;
    is $out, "removed $nr\n", 'the session is removed';
    is $err, '', 'nothing said about runtime files';
    ok !-e $norun, 'no runtime dir created';
}

{
    my $s = call('create_session', 'shell');
    $live{$s} = 1;
    {
        no warnings 'redefine';
        local *App::teai::Bus::mark_removed = sub ($self, $id, $by, $cb) { $cb->(undef, 'boom') };
        ($rc, $out, $err) = in_process('session', 'rm', $s);
    }
    is $rc, 3, 'a failed mark exits 3';
    is $out, '', 'nothing removed';
    is $err, "teai: boom\n", 'the error is shown';
    is exists_s($s), 1, 'the consumer is kept';
}

{
    my ($p1, $p2) = map { call('create_session', 'shell') } 1, 2;
    $live{$p2} = 1;
    no warnings 'redefine';
    {
        local *App::teai::Bus::kv_entries = sub ($self, $bucket, $cb) { $cb->(undef, 'boom') };
        ($rc, $out, $err) = in_process('session', 'rm', $p1, $p2);
    }
    is $rc, 3, 'rm exits 3 when presence cannot be read';
    is $out, '', 'and removes nothing';
    is $err, "teai: cannot read presence (boom); add --force to remove without the live check\n",
        'it names the error and --force';
    is exists_s($p1) + exists_s($p2), 2, 'both consumers kept';
    is call('removed', $p1) + call('removed', $p2), 0, 'neither marked';
    {
        local *App::teai::Bus::kv_entries = sub ($self, $bucket, $cb) { $cb->(undef, 'boom') };
        ($rc, $out, $err) = in_process('session', 'rm', '--force', $p1);
    }
    is $rc, 0, 'rm --force does not read presence' or diag $err;
    is $out, "removed $p1\n", 'and removes the session';

    my ($q1, $q2) = map { call('create_session', 'shell') } 1, 2;
    $live{$_} = 1 for $q1, $q2;
    my $ts = App::teai::Wire::utc_now();
    call('kv_put', 'teai_peers', "h.$q1.1-1", qq({"kind":"mcp","ts":"$ts"}));
    call('kv_put', 'teai_peers', "h.$q2.1-1", qq({"kind":"wait","ts":"$ts"}));
    my $get = \&App::teai::Bus::kv_get;
    local *App::teai::Bus::kv_get = sub ($self, $bucket, $key, $cb) {
        return $cb->(undef, 'get failed') if $key eq "h.$q1.1-1";
        $self->$get($bucket, $key, $cb);
    };
    ($rc, $out, $err) = in_process('session', 'list');
    is $rc, 0, 'list with an entry that cannot be read exits 0' or diag $err;
    my %line = map { /\A(\S+)/ ? ($1 => $_) : () } split /\n/, $out;
    like $line{$q1}, qr/ live=\?\z/, 'that session is live=?';
    like $line{$q2}, qr/ live=wait\z/, 'the others are listed as they are';
    ($rc, $out, $err) = in_process('session', 'list', '--json');
    my ($r) = grep { $_->{session} eq $q1 } map { JSON::PP::decode_json($_) } split /\n/, $out;
    is_deeply [ sort keys %{ $r // {} } ], [qw(agent created entries held last_delivery live pending project role seen session)], '--json keys';
    ok $r && exists $r->{live} && !defined $r->{live} && !defined $r->{seen}, '--json live and seen null';
    ($rc, $out, $err) = in_process('session', 'rm', $q1);
    is $rc, 3, 'rm of a session whose entry cannot be read exits 3';
    is $out, '', 'and removes nothing';
    is $err, "teai: cannot read presence (get failed); add --force to remove without the live check\n",
        'it names the error';
    is exists_s($q1), 1, 'the consumer is kept';
}

{
    my @calls;
    my $named = sub (@ids) { [ map { { name => "s_$_", num_pending => 1 } } @ids ] };
    local *EV::Nats::JetStream::consumer_list = sub ($js, $stream, $cb) {
        push @calls, $stream;
        $cb->({ consumers => [ @{ $named->(qw(c a)) }, { name => "other" }, { name => "s_bad id" }, @{ $named->("b") } ] }, undef);
    };
    my $list = call("sessions");
    is_deeply [ map { $_->{session} } @$list ], [qw(a b c)], "sessions come from consumer_list, filtered and sorted";
    is_deeply \@calls, ["TEAI"], "one consumer_list call on the stream";
    is $list->[0]{pending}, 1, "record fields are filled";
    local *EV::Nats::JetStream::consumer_list = sub ($js, $stream, $cb) { $cb->(undef, "boom") };
    my $ok = eval { call("sessions"); 1 };
    my $err = $@;
    ok !$ok && ref $err && $err->isa("App::teai::Err") && $err->code == 3 && $err->msg eq "boom", "a listing error is passed on";
}

{
    my $attrs = sub ($id) { App::teai::Bus::attrs_of(((call('consumer_info', $id) // {})->{config} // {})->{metadata}) };
    my $joined = sub ($o) { my $id = $o =~ /\Aexport TEAI_SESSION=(\S+)\n\z/ ? $1 : ''; $live{$id} = 1; $id };
    my $made = sub ($o) { my $id = $o =~ /\A(\S+)\n\z/ ? $1 : ''; $live{$id} = 1; $id };

    ($rc, $out, $err) = teai($env, 'join', '--agent', 'codex', '--project', 'P', '--role', 'rev');
    is $rc, 0, 'join with --project and --role' or diag $err;
    my $s = $joined->($out);
    like $s, qr/\Acodex-[a-z0-9]{10}\z/, 'join prints the export line';
    is_deeply $attrs->($s), { agent => 'codex', project => 'P', role => 'rev' }, 'join stores agent, project and role';
    my $meta = (call('consumer_info', $s) // {})->{config}{metadata} // {};
    ok grep({ /\A_nats\./ } keys %$meta), 'the server adds its own keys to the metadata';
    is_deeply App::teai::Bus::attrs_of({ %$meta, other => 'x' }), { agent => 'codex', project => 'P', role => 'rev' },
        'attrs_of keeps agent, project and role only';
    is_deeply App::teai::Bus::attrs_of({ agent => 'bogus', project => 'a.b', role => ['x'] }), {}, 'attrs_of drops invalid values';
    is_deeply App::teai::Bus::attrs_of(undef), {}, 'attrs_of without metadata';

    ($rc, $out, $err) = teai($srv->env(TEAI_PROJECT => 'Q', TEAI_ROLE => 'lead'), 'join');
    is $rc, 0, 'join with TEAI_PROJECT and TEAI_ROLE' or diag $err;
    is_deeply $attrs->($joined->($out)), { agent => 'shell', project => 'Q', role => 'lead' }, 'their defaults are stored';
    ($rc, $out, $err) = teai($srv->env(TEAI_PROJECT => 'Q', TEAI_ROLE => 'lead'), 'join', '--project', '', '--role', '');
    is $rc, 0, 'join with empty --project and --role' or diag $err;
    is_deeply $attrs->($joined->($out)), { agent => 'shell' }, 'an empty value stores none';
    ($rc, $out, $err) = teai($env, 'join');
    is_deeply $attrs->($joined->($out)), { agent => 'shell' }, 'no project and no role: agent only';

    ($rc, $out, $err) = teai($env, 'session', 'new', '--project', 'P', '--role', 'w');
    is $rc, 0, 'session new with --project and --role' or diag $err;
    is_deeply $attrs->($made->($out)), { agent => 'shell', project => 'P', role => 'w' }, 'session new stores them';
    ($rc, $out, $err) = teai($srv->env(TEAI_PROJECT => 'Q', TEAI_ROLE => 'lead'), 'session', 'new', '--agent', 'kimi');
    is_deeply $attrs->($made->($out)), { agent => 'kimi', project => 'Q' }, 'session new: the project default, no role from TEAI_ROLE';

    call('publish', "teai.s.$s.$sender", { kind => 'msg', body => 'kept' });
    my $before = call('consumer_info', $s);
    ($rc, $out, $err) = teai($env, 'session', 'set', $s, '--role', 'writer');
    is_deeply [ $rc, $out, $err ], [ 0, '', '' ], 'session set --role exits 0 quietly';
    is_deeply $attrs->($s), { agent => 'codex', project => 'P', role => 'writer' }, 'role changed, agent and project kept';
    my $after = call('consumer_info', $s);
    is $after->{created}, $before->{created}, 'the consumer is updated, not made again';
    is $after->{num_pending}, 1, 'its mail is still pending';
    is_deeply [ map { $after->{config}{$_} } qw(filter_subject ack_wait inactive_threshold) ],
        [ map { $before->{config}{$_} } qw(filter_subject ack_wait inactive_threshold) ], 'and its settings kept';
    ($rc, $out, $err) = teai($env, 'session', 'set', $s, '--project', '');
    is $rc, 0, 'session set --project empty' or diag $err;
    is_deeply $attrs->($s), { agent => 'codex', role => 'writer' }, 'an empty project deletes it';
    ($rc, $out, $err) = teai($env, 'session', 'set', '--project', 'P2', '--role', 'r2', $s);
    is $rc, 0, 'options before the id' or diag $err;
    is_deeply $attrs->($s), { agent => 'codex', project => 'P2', role => 'r2' }, 'both set at once';

    my $raw = 'kimi-rawrawrawra';
    $live{$raw} = 1;
    $bus->await(sub ($d) { $bus->js->consumer_create('TEAI', App::teai::Bus::_consumer_config($raw), $d) });
    is_deeply call('session_attrs', $raw), {}, 'session_attrs of a consumer without metadata';
    is call('session_attrs', 'kimi-nonenonenn'), undef, 'session_attrs of no consumer';
    is_deeply call('session_attrs', $s), { agent => 'codex', project => 'P2', role => 'r2' }, 'session_attrs';
    ($rc, $out) = teai($env, 'session', 'list', '--json');
    my %rec = map { $_->{session} => $_ } map { JSON::PP::decode_json($_) } split /\n/, $out;
    is_deeply [ map { $rec{$raw}{$_} } qw(agent project role) ], [ 'kimi', undef, undef ],
        'list --json: no metadata, agent from the id, project and role null';
    is_deeply [ map { $rec{$s}{$_} } qw(agent project role) ], [qw(codex P2 r2)], 'list --json: the attributes';
    ($rc, $out) = teai($env, 'session', 'list');
    like $out, qr/^\Q$s\E pending=1 held=0 last=never live=no$/m, 'the list line is unchanged';
    ($rc, $out, $err) = teai($env, 'session', 'set', $raw, '--role', 'old');
    is_deeply [ $rc, $out, $err ], [ 2, '', "teai: session $raw has no project: add --project P\n" ],
        'set on a session without metadata, no presence entry and no caller project: exit 2';
    is_deeply $attrs->($raw), {}, 'and nothing set';
    my $pj = JSON::PP->new->canonical;
    my $peer = sub ($id, $pid, %v) { call('kv_put', 'teai_peers', "h1.$id.$pid-1", $pj->encode({ kind => 'wait', pid => $pid, %v })) };
    $peer->($raw, 400, project => 'PO', role => 'older', ts => '2026-11-27T09:00:00.000Z');
    $peer->($raw, 401, project => 'PS', role => 'shown', ts => '2026-11-27T10:00:00.000Z');
    ($rc, $out, $err) = teai($srv->env(TEAI_PROJECT => 'C'), 'session', 'set', $raw, '--role', 'old');
    is $rc, 0, 'session set on a session without metadata' or diag $err;
    is_deeply $attrs->($raw), { agent => 'kimi', project => 'PS', role => 'old' },
        'adds the agent of its id and the project of its newest presence entry';
    my ($r2, $r3, $r4) = map { "kimi-raw${_}raw${_}raw${_}" } 2 .. 4;
    for my $r ($r2, $r3, $r4) {
        $live{$r} = 1;
        $bus->await(sub ($d) { $bus->js->consumer_create('TEAI', App::teai::Bus::_consumer_config($r), $d) });
    }
    $peer->($r2, 402, project => 'PS', role => 'shown', ts => '2026-11-27T10:00:00.000Z');
    ($rc, $out, $err) = teai($env, 'session', 'set', $r2, '--project', 'X');
    is $rc, 0, 'session set --project on a session without metadata' or diag $err;
    is_deeply $attrs->($r2), { agent => 'kimi', project => 'X', role => 'shown' }, 'the role of its newest presence entry kept';
    ($rc, $out, $err) = teai($srv->env(TEAI_PROJECT => 'C', TEAI_ROLE => 'mine'), 'session', 'set', $r3, '--role', 'r');
    is $rc, 0, 'session set without a presence entry, with a caller project' or diag $err;
    is_deeply $attrs->($r3), { agent => 'kimi', project => 'C', role => 'r' }, "the caller's project, not its role";
    ($rc, $out, $err) = teai($env, 'session', 'set', $r4, '--project', '', '--role', 'r');
    is $rc, 0, 'session set --project empty on a session without metadata' or diag $err;
    is_deeply $attrs->($r4), { agent => 'kimi', role => 'r' }, 'an empty project sets none';
    ($rc, $out, $err) = teai($srv->env(TEAI_PROJECT => 'C'), 'session', 'set', $r4, '--role', 'r2');
    is $rc, 0, 'session set on a session with attributes' or diag $err;
    is_deeply $attrs->($r4), { agent => 'kimi', role => 'r2' }, 'takes no default project';

    my $gone = call('create_session', 'codex');
    ($rc, $out, $err) = teai($env, 'session', 'rm', '--force', $gone);
    is $rc, 0, 'removed' or diag $err;
    ($rc, $out, $err) = teai($env, 'session', 'set', $gone, '--role', 'x');
    is_deeply [ $rc, $out, $err ], [ 1, '', "teai: no session $gone\n" ], 'set of a removed session exits 1';
    is exists_s($gone), 0, 'and does not create it again';
    my $del = call('create_session', 'codex');
    call('remove_session', $del);
    ($rc, $out, $err) = teai($env, 'session', 'set', $del, '--project', 'P');
    is_deeply [ $rc, $out, $err ], [ 1, '', "teai: no session $del\n" ], 'set of a deleted, unmarked session exits 1';
    is exists_s($del), 0, 'and does not create it';
    my $raced = call('create_session', 'codex');
    my $stale = call('consumer_info', $raced);
    call('remove_session', $raced);
    {
        no warnings 'redefine';
        local *App::teai::Bus::consumer_info = sub ($self, $id, $cb) { $cb->($stale) };
        ($rc, $out, $err) = in_process('session', 'set', $raced, '--role', 'x');
    }
    is_deeply [ $rc, $out, $err ], [ 1, '', "teai: no session $raced\n" ], 'deleted between the read and the update: exit 1';
    is exists_s($raced), 0, 'the update does not create it';
    is call('set_session_attrs', $raced, { role => 'x' }), 0, 'set_session_attrs of no consumer calls back with 0';
    is call('set_session_attrs', $s, { role => '' }), 1, 'set_session_attrs calls back with 1';
    is_deeply $attrs->($s), { agent => 'codex', project => 'P2' }, 'and an empty string deletes the key';

    for my $case ([ [$s], 'usage: teai session set ID [--project P] [--role R]' ],
        [ [], 'usage: teai session set ID [--project P] [--role R]' ],
        [ [ '--role', 'r' ], 'usage: teai session set ID [--project P] [--role R]' ],
        [ [ $s, $s, '--role', 'r' ], 'usage: teai session set ID [--project P] [--role R]' ],
        [ [ 'a.b', '--role', 'r' ], "invalid id 'a.b'" ],
        [ [ $s, '--role', 'a.b' ], "invalid role 'a.b'" ],
        [ [ $s, '--project', 'a.b' ], "invalid project id 'a.b'" ]) {
        ($rc, $out, $err) = teai($env, 'session', 'set', @{ $case->[0] });
        is_deeply [ $rc, $out, $err ], [ 2, '', "teai: $case->[1]\n" ], "session set @{ $case->[0] }: exit 2";
    }
    is_deeply $attrs->($s), { agent => 'codex', project => 'P2' }, 'nothing changed by the refusals';
    ($rc, $out, $err) = teai($env, 'session', 'set', $s, '--bogus');
    is $rc, 2, 'session set --bogus exits 2';
    like $err, qr/^teai: usage: teai session set ID \[--project P\] \[--role R\]$/m, 'with the usage';

    for my $case ([ ['join'], 'usage: teai join [--agent AGENT] [--project P] [--role R] [--lead [--take]]' ],
        [ [ 'session', 'new' ], 'usage: teai session new [--agent AGENT] [--project P] [--role R]' ]) {
        ($rc, $out, $err) = teai($env, @{ $case->[0] }, '--bogus');
        is $rc, 2, "@{ $case->[0] } --bogus exits 2";
        like $err, qr/^teai: \Q$case->[1]\E$/m, "@{ $case->[0] } usage";
        ($rc, $out, $err) = teai($env, @{ $case->[0] }, 'extra');
        is_deeply [ $rc, $out, $err ], [ 2, '', "teai: unexpected argument 'extra'\n" ], "@{ $case->[0] } extra argument";
        ($rc, $out, $err) = teai($srv->env(TEAI_ROLE => 'a.b'), @{ $case->[0] });
        if ($case->[0][0] eq 'join') {
            is_deeply [ $rc, $out, $err ], [ 2, '', "teai: invalid role 'a.b'\n" ], 'join with an invalid TEAI_ROLE';
        }
        else {
            is $rc, 0, 'session new does not read TEAI_ROLE' or diag $err;
            is_deeply $attrs->($made->($out)), { agent => 'shell' }, 'and records no role';
        }
        ($rc, $out, $err) = teai($srv->env(TEAI_ROLE => 'a.b', TEAI_PROJECT => 'a.b'), @{ $case->[0] }, '--project', 'P', '--role', 'R');
        is $rc, 0, "@{ $case->[0] }: options override invalid defaults" or diag $err;
        $case->[0][0] eq 'join' ? $joined->($out) : $made->($out);
    }
}

{
    my $s = call('new_session', { agent => 'codex', project => 'P' });
    $live{$s} = 1;
    my (@t, $set, $seq);
    my $t0 = Time::HiRes::time();
    my $rec = eval {
        $bus->await(sub ($done) {
            $bus->fetch($s, { expires => 4 }, $done);
            push @t, EV::timer 0.3, 0, sub { $bus->set_session_attrs($s, { role => 'w' }, sub ($ok, @) { $set = $ok }) };
            push @t, EV::timer 0.8, 0, sub {
                $bus->publish("teai.s.$s.$sender", { kind => 'msg', body => 'during' }, sub ($n, @) { $seq = $n });
            };
        });
    };
    my $e = $@;
    is $e, '', 'a pull waiting through a metadata update does not fail';
    is $set, 1, 'the update was made while the pull waited';
    ok $seq, 'the message was published after it';
    is +($rec // {})->{body}, 'during', 'the waiting pull still gets the message';
    cmp_ok Time::HiRes::time() - $t0, '<', 3, 'before its 4 s expiry';
    is_deeply App::teai::Bus::attrs_of((call('consumer_info', $s) // {})->{config}{metadata}),
        { agent => 'codex', project => 'P', role => 'w' }, 'and the update was applied';
}

for my $case (['session'], ['session', 'bogus'], ['session', 'list', 'x'], ['session', 'list', '--bogus'],
    ['session', 'rm'], ['session', 'rm', '--bogus', $kept]) {
    ($rc, $out, $err) = teai($env, @$case);
    is $rc, 2, "@$case exits 2";
    like $err, qr/^teai: usage: teai session /m, "@$case prints usage";
}
like((teai($env, 'session'))[2], qr/\bnew\b.*\blist\b.*\brm\b/, 'session usage names new, list and rm');
is((teai($env, 'session'))[2],
    "teai: usage: teai session <new [--agent AGENT] [--project P] [--role R]|list [--json]|set ID [--project P] [--role R]|lead P [--take]|rm [--self] [--force] ID...>\n",
    'session usage');
like((teai($env, 'session'))[2], qr/\brm \[--self\] \[--force\] ID\.\.\./, 'session usage names --force');
like((teai($env, 'session', 'rm'))[2], qr/^teai: usage: teai session rm \[--self\] \[--force\] ID\.\.\.$/m, 'rm usage names --force');
is exists_s($kept), 1, 'rm usage error deletes nothing';

{
    my @many = map { call('create_session', 'shell') } 1 .. 300;
    $live{$_} = 1 for @many;
    ($rc, $out, $err) = teai($env, 'session', 'list');
    is $rc, 0, 'list of many exits 0' or diag $err;
    is_deeply ids($out), [ sort { $a cmp $b } keys %live ], 'every session listed past the first API page';
    ($rc, $out) = teai($env, 'session', 'list', '--json');
    is scalar(@{ [ split /\n/, $out ] }), scalar(keys %live), 'every session in --json';
}

{
    my $l = IO::Socket::INET->new(Listen => 1, LocalAddr => '127.0.0.1', LocalPort => 0) or die $!;
    my $port = $l->sockport;
    close $l;
    my $down = $srv->env(TEAI_URL => "nats://127.0.0.1:$port");
    ($rc, $out, $err) = teai($down, 'session', 'list');
    is $rc, 3, 'list against an unreachable hub exits 3';
    ($rc, $out, $err) = teai($down, 'session', 'rm', $kept);
    is $rc, 3, 'rm against an unreachable hub exits 3';
    my $bare = TempNats->start;
    ($rc, $out, $err) = teai($bare->env, 'session', 'list');
    is $rc, 3, 'list without the stream exits 3';
    like $err, qr/^teai: .*stream not found/m, 'broker error shown';
    ($rc, $out, $err) = teai($bare->env, 'session', 'rm', $kept);
    is $rc, 3, 'rm without the stream exits 3';
}

{
    my $old = TempNats->start;
    my $obus = do { local $ENV{TEAI_URL} = $old->url; App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0) };
    $obus->await(sub ($done) { $obus->js->stream_create(App::teai::Bus::stream_config(), $done) });
    my $s = $obus->await(sub ($done) { $obus->create_session('codex', $done) });
    my $oenv = $old->env;
    ($rc, $out, $err) = teai($oenv, 'session', 'list');
    is $rc, 0, 'list on a hub without buckets exits 0' or diag $err;
    is $out, "$s pending=0 held=0 last=never live=?\n", 'presence unknown';
    is $err, '', 'quiet on stderr';
    ($rc, $out, $err) = teai($oenv, 'session', 'list', '--json');
    my $r = eval { JSON::PP::decode_json($out) } // {};
    ok exists $r->{live} && !defined $r->{live}, '--json live null';
    ok exists $r->{seen} && !defined $r->{seen}, '--json seen null';
    ($rc, $out, $err) = teai($oenv, 'session', 'rm', $s);
    is $rc, 3, 'rm on a hub without buckets exits 3';
    is $out, '', 'nothing removed';
    is $err, "teai: the hub has no teai_peers bucket: run teai init\n", 'it cannot check presence and asks for teai init';
    ($rc, $out, $err) = teai($oenv, 'session', 'rm', '--force', $s);
    is $rc, 3, 'rm --force on a hub without the removal bucket exits 3';
    is $out, '', 'nothing removed';
    is $err, "teai: the hub has no teai_removed bucket: run teai init\n", 'asks for teai init';
    ok $obus->await(sub ($done) { $obus->consumer_info($s, $done) }), 'consumer kept';
    $obus->await(sub ($done) { $obus->_kv('teai_removed')->create_bucket(App::teai::Bus::buckets()->{teai_removed}, $done) });
    ($rc, $out, $err) = teai($oenv, 'session', 'rm', $s);
    is $rc, 3, 'rm on a hub with teai_removed but no teai_peers exits 3';
    is $out, '', 'nothing removed';
    is $err, "teai: the hub has no teai_peers bucket: run teai init\n", 'asks for teai init';
    ok $obus->await(sub ($done) { $obus->consumer_info($s, $done) }), 'consumer kept';
    is $obus->await(sub ($done) { $obus->removed($s, $done) }), 0, 'and not marked';
    ($rc, $out, $err) = teai($oenv, 'session', 'list');
    is $out, "$s pending=0 held=0 last=never live=?\n", 'list: presence unknown';
    ($rc, $out, $err) = teai($oenv, 'session', 'rm', '--force', $s);
    is $rc, 0, 'rm --force removes it there' or diag $err;
    is $out, "removed $s\n", 'and says so';
}

{
    my $s = call('create_session', 'claude');
    my $gone = "session $s was removed: run teai join for a new one";
    my $c = MCPClient->spawn($srv->env(TEAI_SESSION => $s), $^X, '-Ilib', 'bin/teai', 'mcp');
    $c->send({ jsonrpc => '2.0', id => 'i', method => 'initialize',
        params => { protocolVersion => '2025-06-18', capabilities => {}, clientInfo => { name => 't', version => '1' } } });
    is +($c->recv(10) // {})->{id}, 'i', 'e2e: teai mcp answers initialize';
    my $live = sub {
        my (undef, $o) = teai($env, 'session', 'list', '--json');
        my ($r) = grep { $_->{session} eq $s } map { JSON::PP::decode_json($_) } split /\n/, $o;
        return $r ? $r->{live} : undef;
    };
    ok until_true(sub { "@{ $live->() // [] }" eq 'mcp' }, 8), 'e2e: session list --json shows the mcp live';
    is_deeply $live->(), ['mcp'], 'e2e: live is [mcp]';
    ($rc, $out, $err) = teai($env, 'session', 'rm', $s);
    is $rc, 1, 'e2e: rm of a session with a live mcp exits 1';
    is $out, '', 'e2e: nothing removed';
    is $err, in_use($s, 'live=mcp'), 'e2e: it is in use, live=mcp';
    ($rc, $out, $err) = teai($env, 'session', 'rm', '--force', $s);
    is $rc, 0, 'e2e: rm --force exits 0' or diag $err;
    is $out, "removed $s\n", 'e2e: rm --force removes it';
    $c->send({ jsonrpc => '2.0', id => 't', method => 'tools/call', params => { name => 'teai_inbox', arguments => {} } });
    my $r = $c->recv(30) // {};
    ok $r->{result}{isError}, 'e2e: teai_inbox is a tool error';
    is $r->{result}{content}[0]{text}, $gone, 'e2e: the removal error';
    ($rc, $out, $err) = teai($srv->env(TEAI_SESSION => $s), 'wait', '--timeout', 10);
    is $rc, 2, 'e2e: teai wait exits 2';
    is $err, "teai: $gone\n", 'e2e: with the removal error';
    is exists_s($s), 0, 'e2e: the inbox is not created again';
    $c->close_in;
    is $c->wait(10), 0, 'e2e: teai mcp exits 0 at EOF';
}

{
    my $id = call('create_session', 'shell');
    my $project = 'RmRace';
    my $run = "$env->{XDG_RUNTIME_DIR}/teai";
    make_path($run, { mode => 0700 });
    open my $fh, '>', "$run/$id.wake" or die "$run/$id.wake: $!";
    close $fh;
    call('kv_put', 'teai_leads', $project, JSON::PP::encode_json({
        session => $id, epoch => 1, since => App::teai::Wire::utc_now(),
    }));
    is JSON::PP::decode_json(call('kv_get', 'teai_leads', $project))->{session}, $id, 'the session holds a lease';
    my $delete = \&App::teai::Bus::remove_session;
    no warnings 'redefine';
    local *App::teai::Bus::remove_session = sub ($self, $sid, $cb) {
        $self->$delete($sid, sub ($gone, $e = undef) {
            defined $e ? $cb->(undef, $e) : $cb->(0);
        });
    };
    ($rc, $out, $err) = in_process('session', 'rm', $id);
    is $rc, 0, 'inbox gone after the mark: rm exits 0' or diag $err;
    is $out, "removed $id\n", 'reports removed';
    is $err, '', 'and is quiet';
    is exists_s($id), 0, 'the inbox is gone';
    ok mark($id), 'the removal mark stays';
    is call('kv_get', 'teai_leads', $project), undef, 'its lease is gone';
    ok !-e "$run/$id.wake", 'its runtime file is removed';
}

done_testing;
