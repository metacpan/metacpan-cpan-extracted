use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;
use JSON::PP ();
use Time::HiRes qw(time sleep);
use TempNats;
use App::teai::Config;
use App::teai::Bus;

my $srv = TempNats->start;
my $base = $srv->env;
my $json = JSON::PP->new->utf8;

my ($rc, $out, $err) = teai($base, 'init');
is $rc, 0, 'init' or diag $err;

local @ENV{keys %$base} = values %$base;
delete @ENV{grep { /^TEAI_/ && !exists $base->{$_} } keys %ENV};

sub call ($m, @a) {
    my $bus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
    my $r = $bus->await(sub ($done) { $bus->$m(@a, $done) });
    $bus->nats->disconnect;
    return $r;
}
sub info ($s) { call('consumer_info', $s) // {} }
sub until_true ($cond, $secs = 20) {
    my $t = time + $secs;
    until ($cond->()) { return 0 if time > $t; sleep 0.05 }
    return 1;
}
sub lock_held ($s) { !defined App::teai::Config::reader_lock($s, 1) }
sub records ($o) { [map { $json->decode($_) } split /\n/, $o] }
sub seq_of ($o) { $o =~ /\A(\d+)\n\z/ ? $1 : undef }

($rc, $out, $err) = teai($base, 'join', '--agent', 'claude');
my ($l) = $out =~ /\Aexport TEAI_SESSION=(\S+)\n\z/ or die "no lead session: $out$err";
my $le = $srv->env(TEAI_SESSION => $l, TEAI_PROJECT => 'rounds', TEAI_ROLE => 'lead');
my ($ma, $mb) = map {
    my ($x, $o, $e) = teai($le, 'session', 'new', '--agent', $_);
    $o =~ /\A(\S+)\n\z/ ? $1 : die "session new: $o$e";
} qw(codex kimi);
my $ae = $srv->env(TEAI_SESSION => $ma);

sub brief ($to, $thread, $body) {
    my ($rc, $o, $e) = teai($le, 'send', "session:$to", '--thread', $thread, $body);
    is $rc, 0, "brief '$body' sent" or diag $e;
    return seq_of($o);
}
sub run_exec ($s, @a) { teai($base, 'exec', '--session', $s, '--wait', 20, @a) }

my $rel = $srv->dir . '/relB1';
my ($a1, $b1, $b1x, $a2, $b2, $bg);
END { if ($bg && $srv) { local $?; open my $f, '>', $rel; $bg->wait(30) } }

{
    $a1 = brief($ma, 'C-r1', 'round 1 for A');
    $b1 = brief($mb, 'C-r1', 'round 1 for B');
    ($rc, $out, $err) = run_exec($ma, '--seq', $a1, '--', 'sh', '-c', 'echo a1');
    is $rc, 0, 'A answers A1' or diag $err;
    $bg = teai_bg($base, 'exec', '--session', $mb, '--seq', $b1, '--wait', 20, '--',
        'sh', '-c', "until [ -e $rel ]; do sleep 0.1; done; echo b1-late");
    ok until_true(sub { my $i = info($mb); !$i->{num_pending} && !$i->{num_ack_pending} && lock_held($mb) }),
        "B's exec took B1 and holds B's reader lock";
    ($rc, $out, $err) = teai($le, 'inbox', '--thread', 'C-r1', '--re', "$a1,$b1", '--wait', 3);
    is $rc, 1, 'round 1 incomplete: exit 1';
    is $err, "teai: no reply yet to #$b1\n", 'names the missing brief';
    like $out, qr/\A--- #\d+ \S+ \Q$ma\E -> \Q$l\E reply re=$a1 thread=C-r1 status=\{[^\n]*\}\na1\n\z/,
        "A's reply printed";
}

{
    $b1x = brief($mb, 'C-r1', 'round 1 for B, again');
    $a2 = brief($ma, 'C-r2', 'round 2 for A');
    $b2 = brief($mb, 'C-r2', 'round 2 for B');
    ok $b1 < $b1x && $b1x < $a2 && $a2 < $b2, 'B1 < B1\' < A2 < B2';
    ($rc, $out, $err) = run_exec($ma, '--seq', $a2, '--', 'sh', '-c', 'echo a2; exit 1');
    is $rc, 0, 'A answers A2' or diag $err;
    ($rc, $out, $err) = teai($ae, 'reply', $a2, 'dup');
    is $rc, 0, 'A sends a second reply to A2' or diag $err;
    my $dup = seq_of($out);
    open my $f, '>', $rel or die "$rel: $!";
    close $f;
    ($rc, $out, $err) = $bg->wait(30);
    undef $bg;
    is $rc, 0, "B's round-1 exec ends after the release" or diag $err;
    is $err, '', 'quietly';
    ok until_true(sub { (info($l)->{num_pending} // 0) == 3 }, 10), "late reply in L's inbox";
    ok !lock_held($mb), "B's reader lock free";

    ($rc, $out, $err) = teai($le, 'inbox', '--thread', 'C-r2', '--re', "$a2,$b2", '--wait', 3, '--json');
    is $rc, 1, 'round 2 incomplete: exit 1';
    is $err, "teai: no reply yet to #$b2\n", 'duplicate and late reply fill no slot';
    my $got = records($out);
    is_deeply [map { [@$_{qw(from kind re thread body)}] } @$got], [
        [$ma, 'reply', $a2, 'C-r2', "a2\n"],
        [$ma, 'reply', $a2, 'C-r2', 'dup'],
        [$mb, 'reply', $b1, 'C-r1', "b1-late\n"],
    ], 'reply, duplicate and late reply all printed';
    is $got->[1]{seq}, $dup, 'duplicate is the one A sent';
}

{
    ($rc, $out, $err) = run_exec($mb, '--seq', $b2, '--', 'sh', '-c', 'echo b2');
    is $rc, 0, 'B answers B2' or diag $err;
    is $err, "teai: skipped stale brief #$b1x\n", 'stale re-sent brief skipped';
    ok until_true(sub { my $i = info($mb); !$i->{num_pending} && !$i->{num_ack_pending} }, 5), "B's inbox empty";
    ($rc, $out, $err) = teai($le, 'inbox', '--thread', 'C-r2', '--re', $b2, '--wait', 20, '--json');
    is $rc, 0, 'round 2 complete' or diag $err;
    is_deeply [map { [@$_{qw(from kind re thread body)}] } @{ records($out) }],
        [[$mb, 'reply', $b2, 'C-r2', "b2\n"]], "B's reply to B2";
}

{
    ($rc, $out, $err) = teai($le, 'log', '--thread', 'C-r1', '--json');
    is $rc, 0, 'log C-r1' or diag $err;
    my $log = records($out);
    my @replies = grep { $_->{kind} eq 'reply' } @$log;
    is_deeply [map { [@$_{qw(from re)}] } @replies], [[$ma, $a1], [$mb, $b1]], 'two replies on C-r1';
    is_deeply [map { ref $_->{status} && $_->{status}{exit} } @replies], [0, 0], 'both carry status';
    my ($first) = grep { $_->{seq} == $a1 } @$log;
    is_deeply [@{ $first // {} }{qw(project agent role)}], ['rounds', 'claude', 'lead'],
        'brief carries project, agent and role';

    ($rc, $out, $err) = teai($le, 'log', '--thread', 'C-r2', '--json');
    is $rc, 0, 'log C-r2' or diag $err;
    my ($ra2) = grep { $_->{kind} eq 'reply' && $_->{re} == $a2 && $_->{status} } @{ records($out) };
    is $ra2 && $ra2->{status}{exit}, 1, "A's reply to A2: status.exit 1";
}

done_testing;
