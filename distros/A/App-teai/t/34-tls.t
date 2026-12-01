use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;
use Time::HiRes qw(time sleep);
use TempNats;
use App::teai::Bus;
use App::teai::Config;

my $srv = TempNats->start(tls => 1, conf => 'debug: true');
my $base = $srv->env;
my $bg;
END { if ($bg) { local $?; $bg->kill('KILL'); $bg->wait(5) } }

sub run_teai ($env, $label, @args) {
    my ($rc, $out, $err) = teai($env, @args);
    is $rc, 0, $label or diag $err;
    return $out;
}

sub join_session ($agent) {
    my $out = run_teai($base, "$agent joins over TLS", 'join', '--agent', $agent);
    my ($id) = $out =~ /\Aexport TEAI_SESSION=(\Q$agent\E-[a-z0-9]{10})\n\z/;
    ok defined $id, "$agent gets a session ID" or die "join did not return a session: $out";
    return ($id, { %$base, TEAI_SESSION => $id });
}

sub seq ($out) {
    my ($seq) = $out =~ /\A([1-9]\d*)\n\z/;
    defined $seq or die "send did not return a sequence: $out";
    return $seq;
}

like $base->{TEAI_URL}, qr{\Atls://127\.0\.0\.1:\d+\z}, 'test hub uses TLS on loopback';
like run_teai($base, 'init over TLS', 'init'), qr/^stream TEAI ready$/m, 'init reports a ready stream';
my ($a, $ae) = join_session('claude');
my ($b, $be) = join_session('codex');

my $msg = seq(run_teai($ae, 'send over TLS', 'send', "session:$b", 'tls message'));
my $out = run_teai($be, 'receive over TLS', 'inbox');
like $out, qr/\A--- #$msg \S+ \Q$a\E -> \Q$b\E msg\ntls message\n\z/, 'inbox prints the sent message';
my $reply = seq(run_teai($be, 'reply over TLS', 'reply', $msg, 'tls reply'));
$out = run_teai($ae, 'read the reply over TLS', 'inbox', '--re', $msg);
like $out, qr/\A--- #$reply \S+ \Q$b\E -> \Q$a\E reply re=$msg\ntls reply\n\z/, 'reply names the original message';

$bg = teai_bg($ae, 'ask', "session:$b", '--timeout', 10, 'tls question');
$out = run_teai($be, 'read the ask over TLS', 'inbox', '--wait', 5);
my ($ask) = $out =~ /\A--- #(\d+) /;
defined $ask or die "ask did not reach the inbox: $out";
like $out, qr/\A--- #$ask \S+ \Q$a\E -> \Q$b\E ask\ntls question\n\z/, 'inbox prints the question';
$reply = seq(run_teai($be, 'answer the ask over TLS', 'reply', $ask, 'tls answer'));
my ($rc, $answer, $err) = $bg->wait(12);
undef $bg;
is $rc, 0, 'ask completes' or diag $err;
like $answer, qr/\A--- #$reply \S+ \Q$b\E -> \Q$a\E reply re=$ask\ntls answer\n\z/, 'ask prints the matching answer';

sub connections () {
    open my $log, '<', $srv->dir . '/server.log' or die "server.log: $!";
    return scalar grep /Client connection created/, <$log>;
}

my %untrusted = %$be;
delete $untrusted{TEAI_TLS_CA};
my $plain = { %$be, TEAI_URL => $srv->url =~ s/\Atls:/nats:/r };
for my $case (
    ['untrusted CA', \%untrusted, qr/certificate verify failed/],
    ['plaintext', $plain, qr/requires TLS/],
) {
    my ($label, $env, $reason) = @$case;
    my $before = connections();
    my $start = time;
    my ($rc, $out, $err) = teai($env, 'inbox', '--wait', 8);
    cmp_ok time - $start, '<', 4, "$label fails promptly";
    is $rc, 3, "$label exits 3";
    like $err, qr/\Ateai: cannot connect to \Q$env->{TEAI_URL}\E: .*?$reason/m, "$label reports the refusal";
    is connections() - $before, 1, "$label is tried once";
}

$bg = teai_bg($be, 'inbox', '--wait', 12);
my $cfg = do { local %ENV = %$base; App::teai::Config::load() };
my $bus = App::teai::Bus->new(%$cfg);
my $until = time + 5;
my $waiting;
until ($waiting || time >= $until) {
    my $info = $bus->await(sub ($done) { $bus->consumer_info($b, $done) });
    $waiting = $info->{num_waiting};
    sleep 0.05 unless $waiting;
}
ok $waiting, 'TLS inbox is waiting on the hub before the restart';
$bus->nats->disconnect;
$srv->restart;
$msg = seq(run_teai($ae, 'send after restarting the TLS hub', 'send', "session:$b", 'after TLS restart'));
($rc, $out, $err) = $bg->wait(12);
undef $bg;
is $rc, 0, 'the waiting TLS inbox survives the restart' or diag $err;
like $out, qr/\A--- #$msg \S+ \Q$a\E -> \Q$b\E msg\nafter TLS restart\n\z/, 'the waiting inbox prints the post-restart message';

done_testing;
