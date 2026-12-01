use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;

plan skip_all => 'set TEAI_SYNC_INTERVAL=N to measure nats-server sync_interval: always against the default (N trials per mode)'
    unless $ENV{TEAI_SYNC_INTERVAL};
my $N = $ENV{TEAI_SYNC_INTERVAL};
die "TEAI_SYNC_INTERVAL must be a positive number of trials\n" unless $N =~ /\A[1-9]\d{0,4}\z/;

use Time::HiRes ();
use TempNats;
use App::teai::Bus;
use App::teai::Config;
use App::teai::Wire;

my $CYCLES = 200;
my @MODES = ([default => undef], [always => 'sync_interval: always']);

sub now () { Time::HiRes::time() }
sub median (@v) { @v = sort { $a <=> $b } @v; @v % 2 ? $v[$#v / 2] : ($v[@v / 2 - 1] + $v[@v / 2]) / 2 }

sub connect_bus ($cfg) { App::teai::Bus->new(%$cfg, reconnect => 0) }
sub call ($bus, $m, @a) { $bus->await(sub ($done) { $bus->$m(@a, $done) }) }

sub confirm ($bus, $rec) {
    $bus->await(sub ($done) {
        $bus->nats->request($rec->{reply}, '+ACK', sub ($body, $e = undef, $head = undef, @) {
            return $done->(undef, $e) if defined $e;
            my ($status) = ($head // '') =~ m{\ANATS/1\.0[ \t]+([45]\d\d[^\r\n]*)};
            return $done->(undef, $status) if defined $status;
            $done->(1);
        }, 5000);
    });
}

sub mode ($name, $text) {
    my $srv = TempNats->start(defined $text ? (jetstream => $text) : ());
    my $env = $srv->env;
    my ($rc, $out, $err) = teai($env, 'init');
    $rc == 0 or BAIL_OUT("init: $err");
    my $cfg = do {
        local %ENV = %ENV;
        delete @ENV{ grep { /^TEAI_/ } keys %ENV };
        @ENV{ keys %$env } = values %$env;
        App::teai::Config::load();
    };
    my $bus = connect_bus($cfg);
    my $from = call($bus, 'create_session', 'shell');
    my @sids = map { call($bus, 'create_session', 'shell') } 1 .. $N;
    undef $bus;
    $srv->restart('TERM');

    my %r = (name => $name, at_once => 0, after_wait => 0, gone => 0);
    my $t0 = now();
    for my $i (1 .. $N) {
        my $sid = $sids[$i - 1];
        $bus = connect_bus($cfg);
        my $seq = call($bus, 'publish', App::teai::Wire::session_subject($sid, $from), { kind => 'ask', body => "brief $i" });
        my $rec = call($bus, 'fetch', $sid, { expires => 5 });
        $rec && $rec->{seq} == $seq or BAIL_OUT("trial $i: brief #$seq not fetched");
        confirm($bus, $rec);
        $srv->halt('KILL');
        undef $bus;
        $srv->resume;
        $bus = connect_bus($cfg);
        my $again = call($bus, 'fetch', $sid, { no_wait => 1 });
        my $info = call($bus, 'consumer_info', $sid) // {};
        my $kept = eval { call($bus, 'message', $seq); 1 };
        if ($again && $again->{seq} == $seq) { $r{at_once}++ }
        elsif ($info->{num_ack_pending}) { $r{after_wait}++ }
        $r{gone}++ unless $kept;
        undef $bus;
    }
    $r{acks_lost} = $r{at_once} + $r{after_wait};
    $r{kept} = $N - $r{acks_lost};
    $r{loss_secs} = now() - $t0;

    $bus = connect_bus($cfg);
    my $sid = call($bus, 'create_session', 'shell');
    my (@pub, @ack, @cycle);
    for my $i (1 .. $CYCLES) {
        my $t1 = now();
        my $seq = call($bus, 'publish', App::teai::Wire::session_subject($sid, $from), { kind => 'msg', body => "cycle $i" });
        my $t2 = now();
        my $rec = call($bus, 'fetch', $sid, { expires => 5 });
        $rec && $rec->{seq} == $seq or BAIL_OUT("cycle $i: #$seq not fetched");
        my $t3 = now();
        confirm($bus, $rec);
        my $t4 = now();
        push @pub, ($t2 - $t1) * 1000;
        push @ack, ($t4 - $t3) * 1000;
        push @cycle, ($t4 - $t1) * 1000;
    }
    @r{qw(pub ack cycle)} = (median(@pub), median(@ack), median(@cycle));
    undef $bus;
    $srv->stop;
    return \%r;
}

my $bin = TempNats::_binary() or plan skip_all => 'no nats-server';
my ($version) = `'$bin' --version 2>&1` =~ /(v\d\S*)/;
my @rows = map { mode(@$_) } @MODES;

diag sprintf 'nats-server %s, %d trials per mode (KILL right after a confirmed +ACK), medians of %d publish + confirmed-ack cycles',
    $version // '?', $N, $CYCLES;
diag sprintf '%-8s %9s %5s %8s %10s %5s %10s %7s %9s %7s',
    qw(mode acks_lost kept at_once after_wait gone publish_ms ack_ms cycle_ms loss_s);
diag sprintf '%-8s %9d %5d %8d %10d %5d %10.2f %7.2f %9.2f %7.1f',
    @$_{qw(name acks_lost kept at_once after_wait gone pub ack cycle loss_secs)} for @rows;
diag 'acks_lost: confirmed acks the KILL undid, the brief came back at once (at_once) or awaits an ack and '
    . 'returns after ack_wait (after_wait); kept: the ack survived; gone: the brief is no longer in the stream';
pass "measured $N trials per mode";

done_testing;
