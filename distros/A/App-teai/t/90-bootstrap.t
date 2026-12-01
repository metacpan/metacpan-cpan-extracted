use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;
use JSON::PP ();
use Time::HiRes qw(time sleep);
use TempNats;
use App::teai::Config;
use App::teai::Bus;

my $long = $ENV{TEAI_LONG_TESTS};
my $external = defined $ENV{TEAI_TEST_URL};
my $srv = TempNats->start(external_ok => 1, max_payload => '4MB', ping_interval => '1s', ping_max => 2);
my $base = $srv->env;
my $T = "T-$$-" . int time;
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
sub records ($o) { [map { $json->decode($_) } split /\n/, $o] }
sub seq_of ($o) { $o =~ /\A(\d+)\n\z/ ? $1 : undef }

my $spy = $srv->dir . '/spy';
mkdir $spy or die "$spy: $!";
open my $fh, '>', "$spy/BusSpy.pm" or die "$spy/BusSpy.pm: $!";
print $fh <<'EOS';
package BusSpy;
use v5.36;
use App::teai::Bus;
my @buses;
my $new = \&App::teai::Bus::new;
{ no warnings 'redefine'; *App::teai::Bus::new = sub { push @buses, $new->(@_); $buses[-1] } }
END { print STDERR 'disconnects=', join(',', map { $_->{disconnects} } @buses), "\n" }
1;
EOS
close $fh or die "$spy/BusSpy.pm: $!";

($rc, $out, $err) = teai($base, 'join', '--agent', 'claude');
is $rc, 0, 'L joins' or diag $err;
my ($l) = $out =~ /\Aexport TEAI_SESSION=(claude-[a-z0-9]{10})\n\z/;
die "no lead session: $out$err" unless $l;
my $le = $srv->env(TEAI_SESSION => $l);
my $by = App::teai::Config::new_session_id('shell');
my $bye = $srv->env(TEAI_SESSION => $by);

sub brief ($to, $body) {
    my ($rc, $o, $e) = teai({ %$le, STDIN => $body }, 'send', "session:$to", '--thread', $T, '-');
    is $rc, 0, "brief to $to" or diag $e;
    return (seq_of($o), $e);
}
sub exec_bg ($env, $session, @cmd) { teai_bg($env, 'exec', '--session', $session, '--wait', 60, '--', @cmd) }

my (@m, @body1, @seq1, @body2, @seq2);

$m[0] = App::teai::Config::new_session_id('codex');
ok !call('consumer_info', $m[0]), 'member 1 has no session yet';
$body1[0] = "R1-1 sent before the session existed\n";
($seq1[0], $err) = brief($m[0], $body1[0]);
like $err, qr/^teai: session \Q$m[0]\E has no inbox yet; the message waits until it is created$/m,
    'brief to a session that does not exist yet is kept';
{
    local *App::teai::Config::new_session_id = sub ($agent) { $m[0] };
    is call('create_session', 'codex'), $m[0], 'session new creates member 1 afterwards';
}
is info($m[0])->{num_pending}, 1, 'the early brief waits for member 1';

for my $agent (qw(agy kimi)) {
    ($rc, $out, $err) = teai($le, 'session', 'new', '--agent', $agent);
    is $rc, 0, "session new --agent $agent" or diag $err;
    push @m, $out =~ /\A($agent-[a-z0-9]{10})\n\z/ ? $1 : undef;
}
is scalar(keys %{{ map { $_ => 1 } grep { defined } @m }}), 3, 'three distinct member sessions';

for my $i (1, 2) {
    my $marker = 'R1-' . ($i + 1) . ' ';
    $body1[$i] = $marker . 'x' x (850000 - length $marker);
    ($seq1[$i], $err) = brief($m[$i], $body1[$i]);
    is $err, '', "850000-byte brief to member @{[$i + 1]}";
}

($rc, $out, $err) = teai($bye, 'send', "session:$l", 'unrelated news');
is $rc, 0, 'unrelated message to L' or diag $err;
my $unrelated = seq_of($out);

{
    my @x = (
        exec_bg({ %$le, PERL5OPT => "-I$spy -MBusSpy" }, $m[0], 'sh', '-c', 'sleep 5; head -c 20'),
        exec_bg($le, $m[1], 'sh', '-c', 'echo review; exit 1'),
        exec_bg($le, $m[2], $^X, '-e', 'print "y" x 1100000'),
    );
    ($rc, $out, $err) = teai($le, 'inbox', '--thread', $T, '--count', 3, '--wait', 120, '--json');
    my @res = map { [$_->wait] } @x;
    is $rc, 0, 'round 1 collected' or diag $err;
    is $err, '', 'inbox quiet';
    for my $i (0 .. 2) {
        is $res[$i][0], 0, "member @{[$i + 1]} exec exits 0" or diag $res[$i][2];
    }
    is $res[1][2], '', 'member 2 exec quiet';
    is $res[2][2], '', 'member 3 exec quiet';
    my ($disc) = $res[0][2] =~ /\Adisconnects=(\d+)\n\z/;
    ok defined $disc, 'member 1 exec quiet' or diag $res[0][2];
    SKIP: {
        skip 'external server: ping interval not under test control', 1 if $external;
        is $disc, 0, 'member 1 exec answered pings through its 5 s command';
    }

    my $got = records($out);
    is scalar @$got, 4, 'unrelated message and three replies';
    is_deeply [map { @$_{qw(seq from to kind thread)} } $got->[0] // {}], [$unrelated, $by, $l, 'msg', undef],
        'unrelated message printed, not lost';
    my %reply = map { $_->{from} => $_ } grep { $_->{kind} eq 'reply' } @$got;
    is_deeply [sort keys %reply], [sort @m], 'one reply from each member';
    for my $i (0 .. 2) {
        my $r = $reply{ $m[$i] } // {};
        is $r->{re}, $seq1[$i], "member @{[$i + 1]} reply answers its brief";
        is $r->{thread}, $T, "member @{[$i + 1]} reply on thread T";
        is $r->{to}, $l, "member @{[$i + 1]} reply to L";
        is $r->{agent}, App::teai::Config::agent_of($m[$i]), "member @{[$i + 1]} reply carries its agent";
    }
    is $reply{ $m[0] }{body}, substr($body1[0], 0, 20), 'member 1: head of its brief';
    like $reply{ $m[0] }{body}, qr/R1-1/, 'member 1 marker';
    is $reply{ $m[1] }{body}, "review\n", 'member 2: review kept';
    is $reply{ $m[1] }{status}{exit}, 1, 'member 2: exit 1';
    is $reply{ $m[2] }{status}{error}, 'size', 'member 3: size error';
    is $reply{ $m[2] }{status}{bytes}, 1100000, 'member 3: stdout size';
    like $reply{ $m[2] }{body}, qr/\Ay+\z/, 'member 3: head of stdout';
}

{
    for my $i (0 .. 2) {
        $body2[$i] = 'R2-' . ($i + 1) . " round two brief\n";
        ($seq2[$i]) = brief($m[$i], $body2[$i]);
    }
    my @x = map { exec_bg($le, $_, 'head', '-c', 20) } @m;
    for my $i (0 .. 2) {
        my ($xrc, $xo, $xe) = $x[$i]->wait;
        is $xrc, 0, "round 2 member @{[$i + 1]} exec exits 0" or diag $xe;
    }
    ($rc, $out, $err) = teai($le, 'inbox', '--thread', $T, '--count', 3, '--json');
    is $rc, 0, 'round 2 collected' or diag $err;
    my $got = records($out);
    is scalar @$got, 3, 'three replies';
    my %reply = map { $_->{from} => $_ } @$got;
    for my $i (0 .. 2) {
        my $r = $reply{ $m[$i] } // {};
        is $r->{re}, $seq2[$i], "round 2 member @{[$i + 1]} reply answers its brief";
        is $r->{body}, substr($body2[$i], 0, 20), "round 2 member @{[$i + 1]} body";
        like $r->{body}, qr/\AR2-@{[$i + 1]} /, "round 2 marker R2-@{[$i + 1]}";
    }
}

sub queue_for_l ($body) {
    my ($rc, $o, $e) = teai($bye, 'send', "session:$l", $body);
    is $rc, 0, "queue $body for L" or diag $e;
    return seq_of($o);
}
sub reader_in_hand () {
    my $bg = teai_bg({ %$le, TEAI_TEST_PAUSE_EMIT => 120 }, 'inbox');
    ok until_true(sub { (info($l)->{num_ack_pending} // 0) == 1 }), 'reader holds a record between fetch and ack';
    return $bg;
}

{
    my $k = queue_for_l('K1');
    my $bg = reader_in_hand();
    $bg->kill('TERM');
    ($rc, $out, $err) = $bg->wait;
    is $rc, 143, 'TERMed reader exits 143';
    is $out, '', 'nothing written';
    my $t0 = time;
    ($rc, $out, $err) = teai($le, 'inbox', '--wait', 20);
    is $rc, 0, 'record of the TERMed reader returns' or diag $err;
    like $out, qr/\A--- #$k \S+ \Q$by\E -> \Q$l\E msg delivered=2\nK1\n\z/, 'K1 redelivered';
    cmp_ok time - $t0, '<', 20, 'well before ack_wait';
}

SKIP: {
    skip 'TEAI_LONG_TESTS not set', 7 unless $long;
    my $k = queue_for_l('K2');
    my $bg = reader_in_hand();
    my $t0 = time;
    $bg->kill('KILL');
    ($rc) = $bg->wait;
    is $rc, 137, 'reader killed';
    ($rc, $out, $err) = teai($le, 'inbox');
    is $rc, 1, 'record of the killed reader does not return at once';
    ($rc, $out, $err) = teai($le, 'inbox', '--wait', 60);
    is $rc, 0, 'record returns after ack_wait' or diag $err;
    like $out, qr/\A--- #$k \S+ \Q$by\E -> \Q$l\E msg delivered=2\nK2\n\z/, 'K2 redelivered';
    cmp_ok time - $t0, '>=', 20, 'only after ack_wait';
}

my @briefs = (map({ [$seq1[$_], $l, $m[$_], 'msg', undef, $body1[$_]] } 0 .. 2),
    map({ [$seq2[$_], $l, $m[$_], 'msg', undef, $body2[$_]] } 0 .. 2));
{
    ($rc, $out, $err) = teai($le, 'log', '--thread', $T, '--json');
    is $rc, 0, 'log' or diag $err;
    my $log = records($out);
    is scalar @$log, 12, 'log holds exactly the 12 round messages';
    my @seqs = map { $_->{seq} } @$log;
    is_deeply \@seqs, [sort { $a <=> $b } @seqs], 'in sequence order';
    is scalar(keys %{{ map { $_ => 1 } @seqs }}), 12, 'no record twice';
    my %by_seq = map { $_->{seq} => $_ } @$log;
    for my $x (@briefs) {
        my $r = $by_seq{ $x->[0] } // {};
        is_deeply [@$r{qw(from to kind re thread)}], [@$x[1 .. 4], $T], "brief #$x->[0] attributed L -> $x->[2]";
        ok defined $r->{body} && $r->{body} eq $x->[5], "brief #$x->[0] body intact";
    }
    my @replies = grep { $_->{kind} eq 'reply' } @$log;
    is scalar @replies, 6, 'six replies';
    my %brief_to = map { $_->[0] => $_->[2] } @briefs;
    for my $r (@replies) {
        is_deeply [@$r{qw(from to thread)}], [$brief_to{ $r->{re} // '' }, $l, $T],
            "reply #$r->{seq} from the member its brief went to";
    }
    my @re = map { $_->{re} } @replies;
    is scalar(keys %{{ map { $_ => 1 } @re }}), 6, 'six distinct re values';
    is_deeply [sort { $a <=> $b } @re], [sort { $a <=> $b } @seq1, @seq2], 'every brief answered exactly once';
}

for my $i (0 .. 2) {
    my $c = info($m[$i]);
    is $c->{delivered}{consumer_seq}, 2, "member @{[$i + 1]}: two deliveries, no brief redelivered";
    is $c->{num_pending} + $c->{num_ack_pending}, 0, "member @{[$i + 1]}: nothing left to run";
}

done_testing;
