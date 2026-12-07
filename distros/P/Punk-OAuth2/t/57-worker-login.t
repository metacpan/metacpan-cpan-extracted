#!perl
use 5.010;
use strict;
use warnings;
use FindBin ();
use lib "$FindBin::Bin/lib";
use Test::More;

BEGIN {
    plan skip_all => 'Hyperman required for the worker tests'
        unless eval { require Hyperman; 1 };
    plan skip_all => 'Fetch 0.31 required: before it a wait on $c->ua '
                   . 'in a handler made the worker exit'
        unless eval { require Fetch; Fetch->VERSION('0.31'); 1 };
}
use HTTP::Tiny;
use POSpawn;

# A login as an application has it by default: no `ua` given, so discovery,
# the token exchange and the key set all go out on $c->ua, from inside a
# request handler, on the loop of the Hyperman worker serving the request.
# Every other test hands the provider an agent of its own.
#
# Two servers of one worker each, with one session secret, are two workers
# the test can choose between. Each answer names the process that made it.
#
# A stall dies rather than hangs, so the END block can stop the servers.
my @servers;
$SIG{ALRM} = sub { die "t/57-worker-login.t stalled\n" };
alarm 90;
END { kill 'KILL', map { $_->{pid} } grep { !$_->{stopped} } @servers }

my $idp = idp_start(workers => 1);
push @servers, $idp;

my $source = <<'EOF';
{
    package WorkerApp;
    use Punk;
    use Punk::Plugin::OAuth2;
    session secret => 'worker-login-secret';
    plugin 'OAuth2';
    oauth2 idp => {
        preset        => 'oidc',
        issuer        => 'ISSUER',
        discovery     => 1,
        client_id     => 'test-client',
        client_secret => 'test-secret',
        allow_local   => 1,
        algs          => ['ES256'],
    };
    oauth2_login '/auth' => {
        on_login => sub {
            my ($c, $identity) = @_;
            $c->session->{sub} = $identity->{sub};
            return;
        },
        base_url => 'http://app.local',
    };
    get '/who' => sub {
        my ($c) = @_;
        $c->text("$$ " . ($c->session->{sub} // 'nobody'));
    };
}
require Hyperman;
Hyperman->run(app => WorkerApp->to_app, host => '127.0.0.1', port => PORT,
              workers => 1);
EOF
$source =~ s/ISSUER/$idp->{issuer}/;
my $first  = app_start($source);
my $second = app_start($source);
push @servers, $first, $second;

# no keep-alive, so a server that has gone refuses the next request
my $http = HTTP::Tiny->new(timeout => 10, keep_alive => 0, max_redirect => 0);

sub request {
    my ($server, $path, $jar) = @_;
    my $res = $http->get("$server->{origin}$path",
        { headers => { %$jar ? (Cookie => join '; ',
              map { "$_=$jar->{$_}" } sort keys %$jar) : () } });
    my $set = $res->{headers}{'set-cookie'} // [];
    for my $cookie (ref $set ? @$set : $set) {
        my ($name, $value) = $cookie =~ /\A([^=]+)=([^;]*)/ or next;
        if (length $value) { $jar->{$name} = $value }
        else               { delete $jar->{$name} }
    }
    return $res;
}

sub who {
    my ($server, $jar) = @_;
    my $res = request($server, '/who', $jar);
    return $res->{status} == 200 ? split(/ /, $res->{content}, 2)
                                 : ("no answer ($res->{status})", '');
}

# Begins a login on $begin and has the provider send the browser back.
# Returns the callback's path and query.
sub begin_login {
    my ($begin, $jar) = @_;
    my $res = request($begin, '/auth/idp', $jar);
    is $res->{status}, 302, 'the login begins: discovery went out on $c->ua'
        or diag $res->{content};
    my $authorize = $res->{headers}{location} // '';
    like $authorize, qr/\A\Q$idp->{issuer}\E\/authorize\?/,
        'and redirects to the endpoint discovery named';
    $res = $http->get($authorize);
    (my $callback = $res->{headers}{location} // '')
        =~ s/\Ahttp:\/\/app\.local//;
    return $callback;
}

# ---- a whole login on one worker ---------------------------------------------
{
    my %jar;
    my ($pid) = who($first, \%jar);
    like $pid, qr/\A\d+\z/, 'the first worker answers';

    my $callback = begin_login($first, \%jar);
    is_deeply [ (who($first, \%jar))[0] ], [$pid],
        'the worker that waited on $c->ua is still serving';

    my $res = request($first, $callback, \%jar);
    is $res->{status}, 302,
        'the callback completes: the exchange and the key set went out on $c->ua'
        or diag $res->{content};
    is_deeply [ who($first, \%jar) ], [ $pid, 'user-1' ],
        'the same worker serves the signed-in session afterwards';
}

# ---- begun on one worker, completed on another --------------------------------
{
    my %jar;
    my ($pid) = who($second, \%jar);
    like $pid, qr/\A\d+\z/, 'the second worker answers, having begun no login';

    my $callback = begin_login($first, \%jar);
    my $res = request($second, $callback, \%jar);
    is $res->{status}, 302,
        'a callback on the worker that began no login completes'
        or diag $res->{content};
    is_deeply [ who($second, \%jar) ], [ $pid, 'user-1' ],
        'and that worker is still serving, with the session signed in';
}

# ---- logins begun together on a worker that has discovered nothing ------------
{
    my $third = app_start($source);
    push @servers, $third;
    my ($pid) = who($third, {});

    # Each request is written before any answer is read, so the worker
    # takes the later ones while the first is waiting on discovery.
    require IO::Socket::INET;
    my @socks = map {
        my $sock = IO::Socket::INET->new(PeerAddr => "127.0.0.1:$third->{port}")
            or die "connect: $!";
        print {$sock} "GET /auth/idp HTTP/1.1\r\nHost: 127.0.0.1\r\n",
                      "Connection: close\r\n\r\n";
        $sock->flush;
        $sock;
    } 1 .. 4;
    my @status = map {
        my $sock = $_;
        local $/;
        my $answer = <$sock> // '';
        $answer =~ m{\AHTTP/1\.1 (\d+)} ? $1 : 'no answer';
    } @socks;
    is_deeply \@status, [ (302) x 4 ],
        'four logins begun together on a cold worker all get their redirect';
    is_deeply [ (who($third, {}))[0] ], [$pid], 'and the worker is still serving';
}

for my $server (reverse @servers) {
    my $log = app_stop($server);
    $server->{stopped} = 1;
    unlike $log // '', qr/Traceback|panic|Segmentation/,
        'a server log free of crashes';
}

done_testing();
