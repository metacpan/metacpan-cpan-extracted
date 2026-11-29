#!perl
use 5.010;
use strict;
use warnings;
use FindBin ();
use lib "$FindBin::Bin/lib";
use Test::More;

BEGIN {
    plan skip_all => 'Hyperman required for the wire tests'
        unless eval { require Hyperman; 1 };
    plan skip_all => 'DBI and DBD::SQLite required (workers share the store)'
        unless eval { require DBI; require DBD::SQLite; 1 };
}
use File::Temp ();
use HTTP::Tiny;
use IO::Socket::INET ();
use Socket ();
use Time::HiRes ();

# The device grant's attempt limit through Punk's OWN limiter - $c->rate_hit
# over Hyperman's shared arena - which an in-process test cannot reach. Two
# prefork workers, so the count is only right if it is shared between them.
#
# Which worker takes a connection is the kernel's choice, and it may give
# every one to the same worker. So the test chooses: a request to /hold keeps
# its worker busy until it is let go, and while one of the two is held the
# other is the only one that can answer. Every response names its worker.
#
# A stall dies rather than hangs, so the END block can stop the server.
my $pid;
$SIG{ALRM} = sub { die "t/55-device-wire.t stalled\n" };
alarm 60;
END { kill 'KILL', $pid if $pid }

my $port = do {
    socket(my $s, Socket::PF_INET(), Socket::SOCK_STREAM(), 0) or die $!;
    bind($s, Socket::pack_sockaddr_in(0, Socket::inet_aton('127.0.0.1')))
        or die $!;
    my $p = (Socket::unpack_sockaddr_in(getsockname $s))[0];
    close $s;
    $p;
};
my $base   = "http://127.0.0.1:$port";
my $dbfile = "/tmp/pox-devwire-$$.db";
unlink $dbfile;
END { unlink $dbfile if $dbfile }
my $holds = File::Temp->newdir(TEMPLATE => 'podevholdXXXXXX', TMPDIR => 1);

my @inc = ("$FindBin::Bin/lib", "$FindBin::Bin/../lib", grep { !ref } @INC);
my $inc = join ",\n    ", map { "'$_'" } @inc;
my $script = File::Temp->new(TEMPLATE => 'podevXXXXXX', TMPDIR => 1,
                             SUFFIX => '.pl');
print {$script} <<"EOF";
use strict; use warnings;
use lib (
    $inc
);
use Punk::OAuth2::Server::Store;
my \$store = Punk::OAuth2::Server::Store->new(dsn => 'dbi:SQLite:dbname=$dbfile');
\$store->client_put({ client_id => 'tv', scopes => 'read', public => 1,
    grant_types => 'urn:ietf:params:oauth:grant-type:device_code' });
{
    package WireDev;
    use Punk;
    use Punk::Plugin::OAuth2;
    plugin 'OAuth2';
    oauth2_server '/oauth' => {
        issuer => '$base', store => \$store,
        authenticate => sub { 'alice' },
        device => 1,      # the default: Punk's rate_hit
    };
    # every response says which worker made it
    hook after_dispatch => sub {
        my (\$c, \$resp) = \@_;
        push \@{ \$resp->[1] }, 'X-Worker', \$\$;
        return;
    };
    # keeps this worker busy: says who it is, then waits to be let go
    get '/hold/:name' => sub {
        my (\$c) = \@_;
        my \$file = '$holds/' . \$c->param('name');
        open my \$fh, '>', "\$file.tmp" or die "\$file.tmp: \$!";
        print {\$fh} \$\$;
        close \$fh;
        rename "\$file.tmp", "\$file.held" or die "\$file.held: \$!";
        for (1 .. 2000) {
            last if -e "\$file.go";
            select undef, undef, undef, 0.01;
        }
        \$c->text(\$\$);
    };
}
require Hyperman;
Hyperman->run(app => WireDev->to_app, host => '127.0.0.1', port => $port,
              workers => 2);
EOF
close $script;

my $out = File::Temp->new(TEMPLATE => 'podevoutXXXXXX', TMPDIR => 1);
$pid = fork // die "fork: $!";
if (!$pid) {
    open STDOUT, '>&', $out or die;
    open STDERR, '>&', $out or die;
    exec $^X, "$script" or die "exec: $!";
}
for (1 .. 200) {
    last if IO::Socket::INET->new(PeerAddr => "127.0.0.1:$port");
    Time::HiRes::sleep(0.05);
}

# no keep-alive, so each request is a new connection
my $http = HTTP::Tiny->new(timeout => 10, keep_alive => 0);
my $res = $http->post_form("$base/oauth/device_authorization",
                           { client_id => 'tv', scope => 'read' });
is $res->{status}, 200, 'device authorization over the wire';
my ($user_code) = $res->{content} =~ /"user_code":"([A-Z-]+)"/;
ok $user_code, 'a user code';

# Holds whichever worker takes the request, and returns once that worker has
# said who it is: from then on it answers nothing else until release().
my $held = 0;
sub hold {
    my $name = 'hold' . ++$held;
    my $sock = IO::Socket::INET->new(PeerAddr => "127.0.0.1:$port")
        or die "connect: $!";
    print {$sock} "GET /hold/$name HTTP/1.1\r\nHost: 127.0.0.1\r\n",
                  "Connection: close\r\n\r\n";
    $sock->flush;
    for (1 .. 1000) {
        last if -e "$holds/$name.held";
        Time::HiRes::sleep(0.01);
    }
    open my $fh, '<', "$holds/$name.held" or die "$name never started";
    my $worker = <$fh>;
    return { name => $name, sock => $sock, worker => $worker };
}

# Lets a held worker go, and waits for its response: it has left the handler
sub release {
    my ($hold) = @_;
    open my $fh, '>', "$holds/$hold->{name}.go" or die "release: $!";
    close $fh;
    my $sock = $hold->{sock};
    1 while defined(my $line = <$sock>);
    close $sock;
    return;
}

# Holds the worker asked for and leaves the other free. A hold lands on
# whichever worker takes it, and when that is the wrong one the next can only
# land on the other.
sub hold_worker {
    my ($worker) = @_;
    my $first = hold();
    return $first if $first->{worker} == $worker;
    my $second = hold();
    release($first);
    return $second;
}

# One code tried at the verification page: the status, and who looked it up
sub attempt {
    my ($code) = @_;
    my $got = $http->get("$base/oauth/device?user_code=$code");
    return ($got->{status}, $got->{headers}{'x-worker'} // 'no worker');
}

my $hold = hold();
my $one  = $hold->{worker};
my (@status, %looked_up);
for (1 .. 3) {
    my ($status, $worker) = attempt('BCDF-BCDF');
    push @status, $status;
    $looked_up{$worker}++;
}
release($hold);
my ($other) = keys %looked_up;
ok keys(%looked_up) == 1 && $other =~ /\A\d+\z/ && $other != $one,
    'with one worker held, the other looks up three wrong codes'
    or diag explain { held => $one, looked_up => \%looked_up };

$hold = hold_worker($other);
for (1 .. 2) {
    my ($status, $worker) = attempt('BCDF-BCDF');
    push @status, $status;
    $looked_up{$worker}++;
}
is_deeply \@status, [(400) x 5],
    'Punk\'s limiter is live: five wrong codes are looked up (not 503)';
is_deeply \%looked_up, { $other => 3, $one => 2 },
    'three by one worker and two by the other';
my ($status, $worker) = attempt('BCDF-BCDF');
is $status, 429, 'the sixth attempt is refused';
is $worker, $one,
    '... by the worker that saw only two of the five: the count is shared';
release($hold);

$hold = hold_worker($one);
($status, $worker) = attempt($user_code);
is $status, 429, 'and so is the right code once the limit is reached';
is $worker, $other, '... at the other worker';
release($hold);

kill 'TERM', $pid;
for (1 .. 200) { last if waitpid($pid, 1) == $pid; Time::HiRes::sleep(0.05) }
kill 'KILL', $pid if kill 0, $pid;
$pid = 0;
my $log = do { open my $fh, '<', "$out" or die; local $/; <$fh> };
unlike $log, qr/not enforcing/, 'no fail-closed warning under Hyperman';

done_testing();
