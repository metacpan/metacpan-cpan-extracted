#!perl
use 5.008003;
use strict;
use warnings;
use IO::Socket::INET;
use IO::Select;
use Time::HiRes ();
use Test::More;
use File::Spec ();
use Fetch;

# ->get called from a callback of a Hyperman loop that is already running,
# which is where a server's request handler calls it. The loop must still be
# running when ->get returns, and a second ->get made while the first is
# waiting must last until its own response, whichever is answered first.

plan skip_all => 'Hyperman not installed'
    unless eval { require Hyperman; require Hyperman::Loop; 1 };

my $srv = IO::Socket::INET->new(
    LocalHost => '127.0.0.1', LocalPort => 0, Listen => 32, ReuseAddr => 1,
) or plan skip_all => "cannot listen: $!";
my $port = $srv->sockport;
my $base = "http://127.0.0.1:$port";

my $pid = fork;
plan skip_all => "cannot fork: $!" unless defined $pid;
if (!$pid) {
    # Never hold the harness TAP pipe open, and never outlive the run.
    open STDOUT, ">", File::Spec->devnull();
    open STDERR, ">", File::Spec->devnull();
    alarm 120;
    $SIG{TERM} = sub { exit 0 };
    # /wait/N is answered N milliseconds after it is asked for, and the
    # requests are held side by side so a later one can be answered first.
    my $sel = IO::Select->new($srv);
    my (%buf, @due);
    while (1) {
        my $now  = Time::HiRes::time();
        my $wait = @due ? $due[0][0] - $now : 5;
        $wait = 0 if $wait < 0;
        for my $fh ($sel->can_read($wait)) {
            if ($fh == $srv) {
                my $c = $srv->accept or next;
                $sel->add($c);
                $buf{$c} = '';
                next;
            }
            my $n = sysread $fh, $buf{$fh}, 4096, length $buf{$fh};
            if (!$n) { $sel->remove($fh); delete $buf{$fh}; close $fh; next }
            next unless $buf{$fh} =~ /\r\n\r\n/;
            my ($ms) = $buf{$fh} =~ m{^GET /wait/(\d+)};
            $sel->remove($fh);
            delete $buf{$fh};
            push @due, [ Time::HiRes::time() + ($ms || 0) / 1000, $fh, $ms || 0 ];
            @due = sort { $a->[0] <=> $b->[0] } @due;
        }
        $now = Time::HiRes::time();
        while (@due && $due[0][0] <= $now) {
            my (undef, $fh, $ms) = @{ shift @due };
            my $b = "waited $ms";
            syswrite $fh, "HTTP/1.1 200 OK\r\nContent-Length: " . length($b)
                        . "\r\nConnection: close\r\n\r\n$b";
            close $fh;
        }
    }
    exit 0;
}
close $srv;
select(undef, undef, undef, 0.2);

plan tests => 6;

# ---- the loop a ->get was made in is still running afterwards ---------------
{
    my $loop = Hyperman::Loop->new;
    my $ua   = Fetch->new(loop => $loop, timeout => 5);
    my ($got, $err, $after);
    $loop->timer(0.01, sub {
        $got = eval { $ua->get("$base/wait/50")->get->content };
        $err = $@;
        $loop->timer(0.2, sub { $after = 1; $loop->stop });
    });
    $loop->run;
    is($got, 'waited 50', '->get from a callback of a running loop returns the response')
        or diag $err;
    ok($after, 'and the loop is still running after it: a timer armed next fires');
}

# ---- a ->get made under another lasts until its own response ----------------
{
    my $loop = Hyperman::Loop->new;
    my $ua   = Fetch->new(loop => $loop, timeout => 5);
    my (%got, %err, $after);
    $loop->timer(0.01, sub {
        $got{first} = eval { $ua->get("$base/wait/150")->get->content };
        $err{first} = $@;
    });
    $loop->timer(0.05, sub {
        $got{second} = eval { $ua->get("$base/wait/450")->get->content };
        $err{second} = $@;
    });
    $loop->timer(1.2, sub { $after = 1; $loop->stop });
    $loop->run;
    is($got{second}, 'waited 450',
        'a ->get made while another waits is not ended by the other being answered first')
        or diag $err{second};
    is($got{first}, 'waited 150', 'the one it was made under returns its own response')
        or diag $err{first};
    ok($after, 'and the loop is still running after both');
}

# ---- a chained future waits the same way -------------------------------------
{
    my $loop = Hyperman::Loop->new;
    my $ua   = Fetch->new(loop => $loop, timeout => 5);
    my ($got, $after);
    $loop->timer(0.01, sub {
        $got = eval {
            $ua->get("$base/wait/30")->then(sub { 'then:' . $_[0]->content })->get;
        };
        $loop->timer(0.2, sub { $after = 1; $loop->stop });
    });
    $loop->run;
    ok(defined $got && $got eq 'then:waited 30' && $after,
        'a ->then chain waited on from a callback leaves the loop running');
}

kill 'TERM', $pid;
waitpid $pid, 0;
