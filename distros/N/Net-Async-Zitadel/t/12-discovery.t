#!/usr/bin/env perl
use strict;
use warnings;

use Test::More;
use IO::Async::Loop;
use Net::Async::HTTP;

use Net::Async::Zitadel;
use Net::Async::Zitadel::OIDC;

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


# The other host: writes down every request and offers a whole set of
# endpoints of its own.
my $configured;   # the issuer a forged document claims
my $other = serve('127.0.0.1', sub {
    my ($head, $body, $base) = @_;
    open my $fh, '>>', $log or die;
    print {$fh} "$head$body\n";
    close $fh;
    my ($claim) = $head =~ m{\A\S+ /doc\?claim=(\S+)};
    return answer('200 OK', encode_json($claim
        ? { issuer => $claim, token_endpoint => "$base/token", jwks_uri => "$base/keys" }
        : { keys => [] }), 'Content-Type: application/json');
}) // die "no local socket: $!";

sub reached {
    open my $fh, '<', $log or die "$log: $!";
    my $text = do { local $/; <$fh> };
    truncate $log, 0;
    return $text // '';
}

# A configured server: %route maps a path to [ status, body or undef, headers ]
# or to a hashref, sent as the JSON document; {base} stands for its own URL.
sub configured {
    my (%route) = @_;
    return serve('127.0.0.1', sub {
        my ($head, undef, $base) = @_;
        my ($path) = $head =~ m{\A\S+ (\S+)};
        my $route = $route{$path} or return answer('404 Not Found', '');
        if (ref $route eq 'HASH') {
            my %doc = %$route;
            s/\{base\}/$base/g for grep { defined && !ref } values %doc;
            return answer('200 OK', encode_json(\%doc), 'Content-Type: application/json');
        }
        my ($status, @headers) = @$route;
        s/\{base\}/$base/g for @headers;
        return answer($status, '', @headers);
    });
}

my $well_known = '/.well-known/openid-configuration';
my %document = (
    issuer         => '{base}',
    token_endpoint => '{base}/token',
    jwks_uri       => '{base}/keys',
);

# Once with the client of the dist and once with one of the user.
our $OWN_CLIENT;

sub oidc_f {
    my ($issuer, $call) = @_;
    my $loop = IO::Async::Loop->new;
    my $oidc;
    if ($OWN_CLIENT) {
        my $zitadel = Net::Async::Zitadel->new(issuer => $issuer);
        $loop->add($zitadel);
        $oidc = $zitadel->oidc;
        my $f = $call->($oidc);
        $f->await;
        return $f;
    }
    my $http = Net::Async::HTTP->new(timeout => 10);
    $loop->add($http);
    $oidc = Net::Async::Zitadel::OIDC->new(issuer => $issuer, http => $http);
    my $f = $call->($oidc);
    $f->await;
    return $f;
}

sub error_of { my ($f) = @_; return $f->is_failed ? ($f->failure)[0] : undef }

sub token_error {
    error_of(oidc_f($_[0], sub { $_[0]->token_f(grant_type => 'client_credentials',
        client_id => 'i', client_secret => 'FAKE-cs') }));
}

sub jwks_error { error_of(oidc_f($_[0], sub { $_[0]->jwks_f })) }

sub jwks_of {
    my $f = oidc_f($_[0], sub { $_[0]->jwks_f });
    return $f->is_failed ? '' . ($f->failure)[0] : $f->get;
}

sub cases {

sub refused {
    my ($err, $class, $what) = @_;
    ok ref $err && $err->isa("Net::Async::Zitadel::Error::$class"), "$what: Error::$class";
    is reached(), '', "$what: nothing reaches the other host";
}

# A redirect to another origin is not followed, so its document never counts.
for my $code (301, 302, 303, 307, 308) {
    my $claim;
    my $base = serve('127.0.0.1', sub {
        my ($head, undef, $own) = @_;
        return answer("$code Moved", '', "Location: $other/doc?claim=$own");
    });
    my $err = token_error($base);
    refused($err, 'API', "$code discovery to another origin");
    is ref $err && $err->can('api_message') && $err->api_message,
        "redirect to $other not followed", "$code discovery: names the target origin";

    $base = configured(
        $well_known => \%document,
        '/keys'     => [ "$code Moved", "Location: $other/keys" ],
    );
    $err = jwks_error($base);
    refused($err, 'API', "$code JWKS to another origin");
    is ref $err && $err->can('api_message') && $err->api_message,
        "redirect to $other not followed", "$code JWKS: names the target origin";

    # Within the origin a redirect is followed, relative or absolute.
    $base = configured(
        $well_known => [ "$code Moved", 'Location: /moved' ],
        '/moved'    => [ "$code Moved", 'Location: {base}/doc' ],
        '/doc'      => \%document,
        '/keys'     => [ "$code Moved", 'Location: keys2' ],
        '/keys2'    => { keys => [] },
    );
    is_deeply jwks_of($base), { keys => [] }, "$code within the origin is followed";
}

{
    my $base = configured($well_known => [ '302 Moved', "Location: $well_known" ]);
    refused(token_error($base), 'API', 'a redirect that never ends');
}

# The document has to name the configured issuer.
{
    my $base = configured($well_known => {
        issuer => $other, token_endpoint => "$other/token", jwks_uri => "$other/keys",
    });
    refused(token_error($base), 'Validation', 'another issuer, foreign token_endpoint');
    refused(jwks_error($base), 'Validation', 'another issuer, foreign jwks_uri');

    $base = configured($well_known => { token_endpoint => "$other/token" });
    refused(token_error($base), 'Validation', 'no issuer');

    $base = configured($well_known => { %document, issuer => '{base}/tenant', token_endpoint => "$other/token" });
    refused(token_error($base), 'Validation', 'a longer issuer');
}

# A slash at the end is no difference, on either side.
{
    my $base = configured($well_known => { %document, issuer => '{base}/' }, '/keys' => { keys => [] });
    is_deeply jwks_of($base), { keys => [] }, 'the document ends in a slash';
    $base = configured($well_known => \%document, '/keys' => { keys => [] });
    is_deeply jwks_of("$base/"), { keys => [] }, 'the configured issuer ends in a slash';
}

}

for my $own (1, 0) {
    local $OWN_CLIENT = $own;
    note $own ? "own HTTP client" : "user HTTP client";
    cases();
}

done_testing;
