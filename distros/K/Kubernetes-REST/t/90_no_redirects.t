#!/usr/bin/env perl
# No request that carries credentials follows a redirect. A 3xx answer is an
# APIError naming the status and the origin of the target, never a result.
# Real loopback servers: the API on 127.0.0.1 answers every request with a
# redirect to a second server on 127.0.0.2, which records what arrives there.
use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Config;
use IO::Socket::INET;
use Path::Tiny qw( path );
use LWP::UserAgent;
use HTTP::Tiny;

use Kubernetes::REST;
use Kubernetes::REST::LWPIO;
use Kubernetes::REST::HTTPTinyIO;
use Kubernetes::REST::HTTPRequest;

plan skip_all => 'fork is emulated or missing here: the forked test server cannot be stopped'
    if $Config{d_pseudofork} || !$Config{d_fork};

sub listener {
    my ($host) = @_;
    return IO::Socket::INET->new(LocalAddr => $host, LocalPort => 0, Listen => 20);
}

my $api_sock = listener('127.0.0.1')
    or plan skip_all => 'cannot listen on 127.0.0.1';
my $other_sock = listener('127.0.0.2')
    or plan skip_all => 'cannot listen on 127.0.0.2';

my $api_port   = $api_sock->sockport;
my $other_port = $other_sock->sockport;
my $target     = "http://127.0.0.2:$other_port";

my $seen = Path::Tiny->tempfile;    # request lines the redirect target got

sub serve {
    my ($sock, $answer) = @_;
    my $pid = fork() // die "fork: $!";
    return $pid if $pid;
    $SIG{PIPE} = 'IGNORE';
    while (my $client = $sock->accept) {
        my $head = '';
        while (my $line = <$client>) {
            $head .= $line;
            last if $line =~ /\A\r?\n\z/;
        }
        next unless length $head;
        read($client, my $body, $1) if $head =~ /^Content-Length:\s*(\d+)/mi && $1;
        print {$client} $answer->($head);
        close $client;
    }
    require POSIX;
    POSIX::_exit(0);
}

sub reply {
    my ($status, $body, @headers) = @_;
    return join "\r\n", "HTTP/1.1 $status X", 'Connection: close',
        'Content-Type: application/json', 'Content-Length: ' . length($body),
        @headers, '', $body;
}

my @pids = (
    # The first path segment names the status to answer with.
    serve($api_sock, sub {
        my ($head) = @_;
        my ($code) = $head =~ m{\A\S+ /c(\d+)/};
        return reply($code, '{}', 'WWW-Authenticate: Basic realm="api"')
            if $code == 401;
        return reply(407, '{}', 'Proxy-Authenticate: Basic realm="api"')
            if $code == 407;
        return reply($code, '<a href="/stolen">here</a>',
            "Location: http://someone:secretpw\@127.0.0.2:$other_port/stolen/path?token=secretq");
    }),
    serve($other_sock, sub {
        my ($head) = @_;
        $seen->append($head);
        return reply(200, '{"kind":"Pod","apiVersion":"v1","metadata":{"name":"x"}}');
    }),
);
END { local $?; kill 'KILL', @pids if @pids; waitpid $_, 0 for @pids }

sub api_for {
    my ($code, $io) = @_;
    return Kubernetes::REST->new(
        server      => { endpoint => "http://127.0.0.1:$api_port/c$code" },
        credentials => { token => 'SecretToken' },
        resource_map_from_cluster => 0,
        io          => $io,
    );
}

sub is_refused {
    my ($code, $name, $run) = @_;
    my $ok = eval { $run->(); 1 };
    my $err = $@;
    ok(!$ok, "$name: dies") or return;
    isa_ok($err, 'Kubernetes::REST::APIError', "$name: error") or return diag $err;
    is($err->code, $code, "$name: code $code");
    like("$err", qr{\Q redirect to $target not followed\E}, "$name: names the target origin");
    unlike("$err", qr{secretpw|secretq|stolen|someone}, "$name: no userinfo, path or query");
}

sub untouched {
    my ($name) = @_;
    is(-s $seen ? $seen->slurp : '', '', "$name: nothing reached the redirect target");
    $seen->spew('');
}

my @backends = (
    [ LWPIO      => 'Kubernetes::REST::LWPIO', 'LWP::UserAgent' ],
    [ HTTPTinyIO => 'Kubernetes::REST::HTTPTinyIO', 'HTTP::Tiny' ],
);

for my $backend (@backends) {
    my ($label, $io_class, $ua_class) = @$backend;
    for my $code (301, 302, 303, 307, 308) {
        subtest "$label $code" => sub {
            my $api = api_for($code, $io_class->new);
            my $secret = sub {
                $api->new_object(Secret => metadata => { name => 's', namespace => 'default' },
                    stringData => { password => 'hunter2' });
            };
            my %call = (
                get    => sub { $api->get('Pod', 'x', namespace => 'default') },
                list   => sub { $api->list('Pod', namespace => 'default') },
                create => sub { $api->create($secret->()) },
                update => sub { $api->update($secret->()) },
                patch  => sub { $api->patch('Pod', 'x', namespace => 'default',
                        patch => { metadata => { labels => { a => 'b' } } }) },
                delete => sub { $api->delete('Pod', 'x', namespace => 'default') },
                ensure => sub { $api->ensure($secret->()) },
                log    => sub { $api->log('Pod', 'x', namespace => 'default') },
                'log stream' => sub { $api->log('Pod', 'x', namespace => 'default',
                        on_line => sub { fail 'no log line from a redirect' }) },
                watch  => sub { $api->watch('Pod', namespace => 'default',
                        on_event => sub { fail 'no event from a redirect' }) },
            );
            for my $name (sort keys %call) {
                is_refused($code, $name, $call{$name});
                untouched($name);
            }
            is($api->cluster_version, 'unknown', 'cluster_version is unknown');
            untouched('cluster_version');
        };
    }

    subtest "$label: a ua handed in does not follow and keeps its setting" => sub {
        for my $code (302, 303) {
            my $ua = $ua_class->new(max_redirect => 4);
            my $io = $io_class->new(ua => $ua);
            my $api = api_for($code, $io);
            is_refused($code, "get $code",
                sub { $api->get('Pod', 'x', namespace => 'default') });
            is_refused($code, "watch $code", sub {
                $api->watch('Pod', namespace => 'default', on_event => sub { });
            });
            untouched($code);
            is($ua->{max_redirect}, 4, 'max_redirect of the ua is unchanged');
        }
    };

    subtest "$label: the ua it builds does not follow" => sub {
        is($io_class->new->ua->{max_redirect}, 0, 'max_redirect is 0');
    };

    subtest "$label: call hands the 3xx back to the caller" => sub {
        my $res = $io_class->new->call(Kubernetes::REST::HTTPRequest->new(
            method => 'GET', url => "http://127.0.0.1:$api_port/c302/x",
            headers => { Authorization => 'Bearer SecretToken' },
        ));
        is($res->status, 302, 'status');
        like($res->headers->{location}[0], qr{\Q127.0.0.2\E}, 'Location is there');
        untouched('call');
    };
}

# max_redirect 0 is also what stops LWP from answering a challenge: its
# request() counts that retry as a redirect. Kept that way; documented.
subtest 'LWPIO: no second request after a 401 or 407' => sub {
    my $ua = LWP::UserAgent->new;
    $ua->credentials("127.0.0.1:$api_port", 'api', 'user', 'password');
    my $sent = 0;
    $ua->add_handler(request_send => sub { $sent++; return });
    my $io = Kubernetes::REST::LWPIO->new(ua => $ua);
    for my $code (401, 407) {
        $sent = 0;
        my $res = $io->call(Kubernetes::REST::HTTPRequest->new(
            method => 'GET', url => "http://127.0.0.1:$api_port/c$code/x", headers => {},
        ));
        is($res->status, $code, "$code comes back");
        is($sent, 1, "$code: one request");
        # The challenge is one LWP would answer, were it not for max_redirect.
        $sent = 0;
        $ua->get("http://127.0.0.1:$api_port/c$code/x");
        is($sent, $code == 401 ? 2 : 1, "$code: the ua on its own");
    }
};

subtest 'a slash at the end of the endpoint gives no "//"' => sub {
    for my $base ('http://k8s.example:6443', 'http://k8s.example:6443/k8s/clusters/c-abc') {
        for my $slashes ('', '/', '//') {
            my $api = Kubernetes::REST->new(
                server      => { endpoint => $base . $slashes },
                credentials => { token => 'SecretToken' },
                resource_map_from_cluster => 0,
            );
            is($api->prepare_request('GET', '/api/v1/pods')->url,
                "$base/api/v1/pods", $base . $slashes);
        }
    }
};

subtest 'check_response: what the message says of each Location' => sub {
    my $api = api_for(302, Kubernetes::REST::LWPIO->new);
    require Kubernetes::REST::HTTPResponse;
    my %expect = (
        'https://u:p@evil.example:8443/a?b=c' => 'redirect to https://evil.example:8443 not followed',
        'HTTP://[::1]:80/a'                   => 'redirect to http://[::1]:80 not followed',
        '//evil.example/a'                    => 'redirect to //evil.example not followed',
        '/api/v1/pods/?token=s'               => 'redirect to the same origin not followed',
    );
    for my $location (sort keys %expect) {
        eval { $api->check_response(Kubernetes::REST::HTTPResponse->new(
            status => 301, headers => { location => [$location] }), 'get Pod') };
        like("$@", qr{\QKubernetes API error (get Pod): 301 $expect{$location} at \E}, $location);
    }
    eval { $api->check_response(Kubernetes::REST::HTTPResponse->new(status => 304), 'get Pod') };
    like("$@", qr{304 redirect not followed \(no Location\)}, 'no Location');
};

done_testing;
