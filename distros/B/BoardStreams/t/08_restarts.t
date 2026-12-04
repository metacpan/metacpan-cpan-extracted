# A stress test, run only when asked for. Restarts PostgreSQL and/or the
# BoardStreams server (t/stress/server.pl under Mojo::Server::Prefork) at
# about the same time, over and over, while a Perl client and, if there is
# one, the JavaScript client listen to a channel and send actions and
# requests, and a third process emits on the channel directly. At the
# end, compares what each client received with what the database holds.
#
#   TEST_STRESS=30                       how many rounds of restarts; this turns the test on
#   TEST_ONLINE=postgresql://...         a PostgreSQL that the test may stop and start
#   TEST_PG_STOP="<command>"             stops that PostgreSQL and returns when it is down
#   TEST_PG_START="<command>"            starts it and returns when it accepts connections
#   TEST_PG_CRASH="<command>"            optional: stops it the hard way (pg_ctl stop -m immediate)
#   TEST_STRESS_GAP=0.1                  optional: seconds between the messages of each client, on average
#   TEST_STRESS_SEED=<number>            optional: repeats the run that reported this seed
#   TEST_STRESS_ONLY=<pg>,<server>       optional: every round the same; pg is none, restart or crash,
#                                        server is none, TERM, QUIT, KILL or WORKER
#   TEST_STRESS_JS=<path>                optional: the built JavaScript client (dist/index.js);
#                                        by default ../js/dist/index.js next to this distribution.
#                                        Needs node. Without it only the Perl client takes part
#
# A round takes about four seconds on average. The logs of the processes
# are kept, in a temporary directory that the test names, if it fails.
use v5.44;
use Test::More;

plan skip_all => 'a stress test: set TEST_STRESS to a number of rounds, and TEST_ONLINE, TEST_PG_STOP and TEST_PG_START'
    unless $ENV{TEST_STRESS} and $ENV{TEST_ONLINE} and $ENV{TEST_PG_STOP} and $ENV{TEST_PG_START};

use File::Temp qw(tempdir);
use File::Path ();
use FindBin;
use Mojo::IOLoop;
use Mojo::IOLoop::Server;
use Mojo::JSON qw(decode_json from_json);
use Mojo::Pg;
use Mojo::Promise;
use POSIX qw(WNOHANG setpgid);
use Time::HiRes qw(time);
use BoardStreams::Client;

my $rounds = $ENV{TEST_STRESS};
my $seed   = $ENV{TEST_STRESS_SEED} // time % 100000;
my $only   = $ENV{TEST_STRESS_ONLY};
my $gap    = $ENV{TEST_STRESS_GAP} // 0.1;
srand $seed;
my $dir     = "$FindBin::Bin/stress";
my $lib     = "$FindBin::Bin/../lib";
my $schema  = "bs_stress_$$";
my $channel = 'chaos:one';
my $out     = tempdir('boardstreams-stress-XXXXXX', TMPDIR => 1, CLEANUP => 0);
my $js_dist = $ENV{TEST_STRESS_JS} // "$FindBin::Bin/../../js/dist/index.js";
my $with_js = (-e $js_dist and !system('node --version >/dev/null 2>&1'));
diag "seed $seed, $rounds rounds, logs in $out" . ($with_js ? '' : '; no JavaScript client (see TEST_STRESS_JS)');
$ENV{TEST_STRESS_GAP} = $gap;

$ENV{BOARDSTREAMS_PG}     = $ENV{TEST_ONLINE};
$ENV{BOARDSTREAMS_SCHEMA} = $schema;
$ENV{MOJO_LOG_LEVEL}      = 'warn';
Mojo::Pg->new($ENV{TEST_ONLINE})->db->query("create schema $schema");

my $port = Mojo::IOLoop::Server->generate_port;
my $url  = "ws://127.0.0.1:$port/boardstreams";
my (%children, $server);

sub spawn ($stdout, @command) {
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        setpgid 0, 0;
        open STDOUT, '>>', $stdout or die $!;
        open STDERR, '>>', "$out/stderr.log" or die $!;
        exec @command;
        die "exec: $!";
    }
    $children{$pid} = 1;
    return $pid;
}
sub start_server { $server = spawn("$out/server.log", $^X, "-I$lib", "$dir/server.pl", 'prefork', '-w', 2, '-l', "http://127.0.0.1:$port") }
sub gone ($pid) { return 1 unless $children{$pid}; return 0 unless waitpid($pid, WNOHANG) == $pid; delete $children{$pid}; 1 }
END { kill KILL => map { -$_ } keys %children if %children }

sub wait_for ($condition, $seconds = 30) {
    my $deadline = time + $seconds;
    my $tick     = Mojo::IOLoop->recurring(0.005 => sub { });
    Mojo::IOLoop->one_tick until $condition->() or time > $deadline;
    Mojo::IOLoop->remove($tick);
    return $condition->();
}
sub pause ($seconds) { my $until = time + $seconds; wait_for(sub { time >= $until }, $seconds + 1) }

# --- the cast
start_server();
my $emitter = spawn("$out/emitter.log", $^X, "-I$lib", "$dir/emitter.pl", $channel);
pipe(my $js_out, my $js_in) or die $!;
my $js = !$with_js ? undef : do {
    my $pid = fork // die $!;
    if (!$pid) {
        open STDIN, '<&', $js_out or die $!;
        close $js_in;
        open STDOUT, '>', "$out/js.json" or die $!;
        open STDERR, '>>', "$out/stderr.log" or die $!;
        exec 'node', "$dir/listener.mjs", $js_dist, $url, $channel, 'js';
        die "exec: $!";
    }
    $children{$pid} = 1;
    $pid;
};
close $js_out;
$js_in->autoflush(1);

my $bs   = BoardStreams::Client->new(url => $url, min_delay => 0.05, max_delay => 0.5);
my $room = $bs->join($channel);
my %perl = (events => [], gaps => 0, actions => [], requests => {}, statuses => []);
$room->events_o->subscribe(sub ($e) { push $perl{events}->@*, [$e->{seq}, $e->{name}, $e->{payload}{id}] });
$room->gaps_o->subscribe(sub { $perl{gaps}++ });
$room->status_o->subscribe(sub ($s) { push $perl{statuses}->@*, $s });
my ($n, $sending) = (0, 1);
my $send; $send = sub {
    return unless $sending;
    my $id = 'perl-a' . ++$n;
    push $perl{actions}->@*, $id;
    $room->action(mark => { id => $id });
    my $rid = "perl-r$n";
    $perl{requests}{$rid} = 'pending';
    $room->request(put => { id => $rid })->then(
        sub ($response) { $perl{requests}{$rid} = !defined $response ? "blank" : $response->{id} eq $rid ? "ok" : "odd" },
        sub ($error)    { $perl{requests}{$rid} = 'error:' . $error->reason });
    Mojo::IOLoop->timer($gap * (0.5 + rand) => $send);
};
$send->();

wait_for(sub { $perl{events}->@* > 20 }) or BAIL_OUT 'nothing happens even before the first restart';

# --- the restarts
my @pg_kinds     = qw(none restart crash);
my @server_kinds = qw(none TERM QUIT KILL WORKER);
for my $round (1 .. $rounds) {
    my ($pg_kind, $server_kind);
    @pg_kinds = grep { $_ ne 'crash' } @pg_kinds unless $ENV{TEST_PG_CRASH};
    do { $pg_kind = $pg_kinds[rand @pg_kinds]; $server_kind = $server_kinds[rand @server_kinds] }
        while $pg_kind eq 'none' and $server_kind eq 'none';
    ($pg_kind, $server_kind) = split /,/, $only if $only;
    my $offset      = rand(1) - 0.5;    # server acts this long after PostgreSQL (before, if negative)
    my $pg_down     = rand() < 0.3 ? 0 : rand 1.5;
    my $server_down = rand() < 0.3 ? 0 : rand 1.5;
    my $rest        = rand() < 0.4 ? rand 0.8 : 1 + rand 5;
    diag sprintf 'round %d: PostgreSQL %s (down %.2fs), server %s (down %.2fs) %+.2fs apart, then %.1fs; %d events so far',
        $round, $pg_kind, $pg_down, $server_kind, $server_down, $offset, $rest, scalar $perl{events}->@*;

    my ($pg_job, $server_done) = (undef, $server_kind eq 'none');
    my $lead = $offset < 0 ? -$offset : 0;
    Mojo::IOLoop->timer($lead => sub {
        return if $pg_kind eq 'none';
        my $stop = $ENV{ $pg_kind eq 'crash' ? 'TEST_PG_CRASH' : 'TEST_PG_STOP' };
        $pg_job = spawn("$out/pg.log", 'sh', '-c', "$stop; sleep $pg_down; $ENV{TEST_PG_START}");
    });
    Mojo::IOLoop->timer($lead + $offset => sub {
        return if $server_kind eq 'none';
        if ($server_kind eq 'WORKER') {
            my @workers = grep { /\d/ } split ' ', `pgrep -P $server`;
            kill KILL => $workers[rand @workers] if @workers;
            return $server_done = 1;
        }
        my $old = $server;
        kill $server_kind => ($server_kind eq 'KILL' ? -$old : $old);
        my $poll; $poll = Mojo::IOLoop->recurring(0.02 => sub {
            return unless gone($old);
            Mojo::IOLoop->remove($poll);
            kill KILL => -$old;    # any stragglers
            Mojo::IOLoop->timer($server_down => sub { start_server(); $server_done = 1 });
        });
    });
    wait_for(sub { $server_done and ($pg_kind eq 'none' or ($pg_job and gone($pg_job))) }, 60)
        or BAIL_OUT "round $round: the restart itself did not finish";
    pause($rest);
}

# --- quiet down, and let everything arrive
diag 'restarts over; waiting for everything to settle';
$sending = 0;
print $js_in "quiesce\n";
pause(1);
kill TERM => $emitter;
wait_for(sub { gone($emitter) }, 20) or diag 'the emitter did not stop';

my $admin  = Mojo::Pg->new($ENV{TEST_ONLINE})->search_path([$schema]);
my $db_seq = sub { eval { $admin->db->query('select seq from bs_channel where name = ?', $channel)->array->[0] } // -1 };
my ($last, $since) = (-1, time);
my $settled = wait_for(sub {
    state $checked = 0; state $result = 0;
    return $result if time - $checked < 0.25;
    $checked = time;
    my $seq = $db_seq->();
    ($last, $since) = ($seq, time) if $seq != $last;
    my $pending = grep { $_ eq 'pending' } values $perl{requests}->%*;
    return $result = (!$pending and $perl{events}->@* and $perl{events}[-1][0] == $seq and time - $since > 4) ? 1 : 0;
}, 90);
ok $settled, 'everything settled within 90 seconds of the last restart';
pause(3);
print $js_in "report\n";
!$js or wait_for(sub { gone($js) }, 20) or diag 'the JavaScript listener did not report';
$perl{state} = $room->state;
$bs->close;
kill TERM => $server;

# --- the comparison
my $rows  = $admin->db->query('select seq, events::text as events from bs_event where channel = ? order by seq', $channel)->hashes;
my @truth = map { my $row = $_; map { [$row->{seq} + 0, $_->{name}, $_->{payload}{id}] } from_json($row->{events})->@* } @$rows;
my $state = from_json($admin->db->query('select state::text from bs_channel where name = ?', $channel)->array->[0]);
my %times; $times{ $_->[2] }++ for @truth;
diag sprintf 'the database holds %d events', scalar @truth;
is_deeply [map { $_->[0] } @truth], [1 .. @truth], 'the database has one event per sequence number, without holes';
is $state->{count}, scalar @truth, '...and a state that counted each of them';

my $js_seen = eval { decode_json(do { local $/; open my $fh, '<', "$out/js.json" or die $!; <$fh> }) } // {};
for my $case (['the Perl client', \%perl], $with_js ? ['the JavaScript client', $js_seen] : ()) {
    my ($who, $seen) = @$case;
    subtest $who => sub {
        my @got = ($seen->{events} // [])->@*;
        my %got; $got{ $_->[0] }++ for @got;
        my $from = @got ? $got[0][0] : 1;    # it joined here; earlier events were never due
        my @due = grep { $_->[0] >= $from } @truth;
        my @missing = grep { !$got{ $_->[0] } } @due;
        note sprintf "%d events were due, from number %d on; statuses: %d changes", scalar @due, $from, scalar(($seen->{statuses} // [])->@*);
        my @twice   = grep { $got{$_} > 1 } sort { $a <=> $b } keys %got;
        my @disorder = grep { $got[$_][0] <= $got[$_ - 1][0] } 1 .. $#got;
        is scalar(@missing), 0, 'no event is missing' or diag 'missing: ' . join ' ', map { "$_->[0]($_->[2])" } @missing[0 .. ($#missing > 30 ? 30 : $#missing)];
        is scalar(@twice), 0, 'no event arrived twice' or diag "twice: @twice[0 .. ($#twice > 30 ? 30 : $#twice)]";
        is scalar(@disorder), 0, 'the events arrived in order';
        is_deeply \@got, \@due, 'what arrived is exactly what the database holds' if !@missing && !@twice && !@disorder;
        is $seen->{gaps}, 0, 'no gap was reported';
        is_deeply $seen->{state}, $state, 'the state is the one in the database';

        my @actions = ($seen->{actions} // [])->@*;
        my @lost    = grep { !$times{$_} } @actions;
        my @doubled = grep { ($times{$_} // 0) > 1 } @actions;
        is scalar(@lost), 0, sprintf 'each of the %d actions took effect', scalar @actions or diag "lost: @lost";
        is scalar(@doubled), 0, 'no action took effect twice' or diag "doubled: @doubled";

        my %requests = ($seen->{requests} // {})->%*;
        my %outcome; $outcome{ $requests{$_} =~ s/:.*//r }{ $times{$_} // 0 }++ for keys %requests;
        diag "requests, by outcome and by how often they took effect: " . Mojo::JSON::encode_json(\%outcome);
        is scalar(grep { $requests{$_} =~ /^(ok|blank)$/ and ($times{$_} // 0) != 1 } keys %requests), 0, 'each request that succeeded (answer blank: its answer was lost) took effect exactly once';
        is scalar(grep { ($times{$_} // 0) > 1 } keys %requests), 0, 'no request took effect twice';
        my @failed = grep { $requests{$_} =~ /^error/ } sort keys %requests;
        is scalar(@failed), 0, 'no request failed' or diag join ' ', map { "$_=$requests{$_}(x" . ($times{$_} // 0) . ')' } @failed[0 .. ($#failed > 20 ? 20 : $#failed)];
        is scalar(grep { $requests{$_} =~ /^error/ and $times{$_} } keys %requests), 0, 'no request that failed took effect';
        is scalar(grep { $_ eq 'pending' } values %requests), 0, 'no request is still unanswered';
        is scalar(grep { $_ =~ /^odd/ } values %requests), 0, 'every answer was the answer to its own request';
    };
}

my $log = do { local $/; open my $fh, "<", "$out/stderr.log" or die $!; <$fh> };
diag sprintf "server log: %d x too many clients, %d x connection refused or lost, %d handler deaths", scalar(() = $log =~ /too many clients/g), scalar(() = $log =~ /Connection refused|server closed|terminating connection|starting up|shutting down|recovery mode/g), scalar(() = $log =~ /handler .* died/g);
my @confirmed = map { /^ok (\S+)/ ? $1 : () } do { open my $fh, '<', "$out/emitter.log" or die $!; <$fh> };
is scalar(grep { !$times{$_} } @confirmed), 0, sprintf 'each of the %d events that the emitter had confirmed is in the database', scalar @confirmed;
diag sprintf '%d emitter events are in the database more than once (its own retries after an unconfirmed commit)',
    scalar grep { $times{$_} > 1 } grep { /^tick/ } keys %times;

if (Test::More->builder->is_passing) {
    Mojo::Pg->new($ENV{TEST_ONLINE})->db->query("drop schema $schema cascade");
    File::Path::remove_tree($out);
}
else { diag "the logs are in $out, the tables in schema $schema" }
done_testing;
