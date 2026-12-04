#!/usr/bin/env perl
# Another process of the application (a job, say) that emits on the channel
# directly, whether or not the web server is up. Retries each tick until
# the database confirms it. Prints "ok <i>" per confirmed tick.
use v5.44;
use Mojo::IOLoop;
use Mojo::Pg;
use BoardStreams::Hub;

my ($channel) = @ARGV;
my $pg = Mojo::Pg->new($ENV{BOARDSTREAMS_PG});
$pg->search_path([$ENV{BOARDSTREAMS_SCHEMA}]);
my $hub = BoardStreams::Hub->new(pg => $pg, log => Mojo::Log->new(level => 'fatal'));
$hub->channel('chaos:*', initial_state => { count => 0, tail => [] });

$| = 1;
my ($i, $stop) = (0, 0);
$SIG{TERM} = sub { $stop = 1 };
my $next; $next = sub {
    return Mojo::IOLoop->stop if $stop;
    my $n  = ++$i;
    my $id = "tick-$n";
    my $try; $try = sub {
        my $p = eval {
            $hub->update($channel, sub ($u) {
                my $state = $u->state;
                $state->{count}++;
                push $state->{tail}->@*, $id;
                shift $state->{tail}->@* while $state->{tail}->@* > 5;
                $u->emit(tick => { id => $id });
            });
        } // Mojo::Promise->reject($@);
        $p->then(
            sub { say "ok $id"; Mojo::IOLoop->timer(0.005 + rand(0.03) => $next) },
            sub { return Mojo::IOLoop->stop if $stop; Mojo::IOLoop->timer(0.05 => $try) },
        );
    };
    $try->();
};
$next->();
Mojo::IOLoop->start;
say "done $i";
