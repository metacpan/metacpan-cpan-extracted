#!/usr/bin/env perl
use strict;
use warnings;

use Test::More;
use IO::Async::Loop;
use Net::Async::HTTP;

use Net::Async::Zitadel;
use Net::Async::Zitadel::OIDC;
use Net::Async::Zitadel::Management;

use IO::Socket::INET;
use File::Temp qw(tempfile);
use JSON::MaybeXS qw(encode_json);
use POSIX ();

plan skip_all => 'needs a real fork' if $^O eq 'MSWin32';

my (undef, $log) = tempfile(UNLINK => 1);
my @children;

sub answer {
    my ($status, $body, @headers) = @_;
    return join "\r\n", "HTTP/1.1 $status", @headers, 'Content-Length: ' . length($body),
        'Connection: close', '', $body;
}

# A server in a child process: $handler gets head and body of a request.
sub serve {
    my ($address, $handler) = @_;
    my $socket = IO::Socket::INET->new(
        LocalAddr => $address, LocalPort => 0, Listen => 50) or return;
    my $port = $socket->sockport;
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        alarm 120;
        while (my $client = $socket->accept) {
            my $head = '';
            while (defined(my $line = <$client>)) {
                $head .= $line;
                last if $line =~ /^\r?\n\z/;
            }
            my $body = '';
            read $client, $body, $1 if $head =~ /^Content-Length:\s*(\d+)/mi;
            print {$client} $handler->($head, $body, "http://$address:$port");
            close $client;
        }
        POSIX::_exit(0);
    }
    close $socket;
    push @children, [ $pid, $$ ];
    return "http://$address:$port";
}

END { local $?; for (@children) { next unless $_->[1] == $$; kill 'TERM', $_->[0]; waitpid $_->[0], 0 } }

# The other host: writes down what reaches it. 127.0.0.2 where it is there.
my $other_handler = sub {
    my ($head, $body, $base) = @_;
    my ($line) = $head =~ /\A([^\r\n]*)/;
    if ($line !~ m{ /(?:doc|keys) }) {
        open my $fh, '>>', $log or die;
        print {$fh} "$head$body\n";
        close $fh;
    }
    return answer('200 OK', $line =~ m{ /doc }
        ? encode_json({ jwks_uri => "$base/keys" })
        : '{"keys":[],"sub":"from the other host"}', 'Content-Type: application/json');
};
my $other = serve('127.0.0.2', $other_handler) // serve('127.0.0.1', $other_handler)
    // die "no local socket: $!";

# The server the client is configured for: it redirects everything.
sub redirecting {
    my ($code) = @_;
    my $location = $other;
    $location =~ s{//}{//user:pw\@};
    return serve('127.0.0.1', sub {
        my ($head, undef, $base) = @_;
        return answer('200 OK', encode_json({
            issuer                 => $base,
            token_endpoint         => "$base/token",
            userinfo_endpoint      => "$base/userinfo",
            introspection_endpoint => "$base/introspect",
        }), 'Content-Type: application/json') if $head =~ m{\A\S+ /\.well-known/};
        return answer("$code Moved", '', "Location: $location/steal?query=1");
    });
}

sub reached {
    open my $fh, '<', $log or die "$log: $!";
    my $text = do { local $/; <$fh> };
    truncate $log, 0;
    return $text // '';
}

my @calls = (
    [ 'get_user'     => sub { $_[1]->get_user_f('u1') } ],
    [ 'set_password' => sub { $_[1]->set_password_f('u1', password => 'FAKE-pw') } ],
    [ 'delete_user'  => sub { $_[1]->delete_user_f('u1') } ],
    [ 'token'        => sub { $_[0]->token_f(grant_type => 'client_credentials',
        client_id => 'i', client_secret => 'FAKE-cs') } ],
    [ 'introspect'   => sub { $_[0]->introspect_f('FAKE-tok', client_id => 'i', client_secret => 'FAKE-cs') } ],
    [ 'userinfo'     => sub { $_[0]->userinfo_f('FAKE-at') } ],
);

for my $code (301, 302, 303, 307, 308) {
    my $base = redirecting($code);
    for my $ua_name ('own HTTP client', 'user HTTP client') {
        my $loop = IO::Async::Loop->new;
        my $http;
        if ($ua_name eq 'own HTTP client') {
            my $zitadel = Net::Async::Zitadel->new(issuer => $base);
            $loop->add($zitadel);
            $http = $zitadel->http;
        }
        else {
            # Follows redirects, as Net::Async::HTTP does by default.
            $http = Net::Async::HTTP->new(timeout => 10);
            $loop->add($http);
        }
        my $oidc = Net::Async::Zitadel::OIDC->new(issuer => $base, http => $http);
        my $mgmt = Net::Async::Zitadel::Management->new(
            base_url => $base, token => 'FAKE-pat', http => $http);
        for my $case (@calls) {
            my ($name, $call) = @$case;
            my $what = "$code $name, $ua_name";
            my $f = $call->($oidc, $mgmt);
            $f->await;
            is reached(), '', "$what: nothing reaches the other host";
            my ($err) = $f->is_failed ? $f->failure : ();
            ok ref $err && $err->isa('Net::Async::Zitadel::Error::API'), "$what: Error::API";
            next unless ref $err && $err->isa('Net::Async::Zitadel::Error::API');
            is $err->http_status, "$code Moved", "$what: http_status";
            is $err->api_message, "redirect to $other not followed", "$what: names the origin only";
            like "$err", qr/\Q$code Moved\E.*\Qredirect to $other not followed\E/, "$what: message";
        }
    }
}

done_testing;
