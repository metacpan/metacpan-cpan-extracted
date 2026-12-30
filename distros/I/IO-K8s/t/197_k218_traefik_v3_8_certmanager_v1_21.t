#!/usr/bin/env perl
# k218: IO::K8s::Traefik tracks Traefik v3.8.2 and IO::K8s::CertManager
# cert-manager v1.21.3. The tap middleware and its services (whose middlewares
# are MiddlewareRef, as everywhere else in the provider), the router
# respondingTimeouts, the buffering and mirroring switches and the ServersTransport
# TLS settings are modelled; CertificateACMEARIStatus carries certID.
use strict;
use warnings;
use Test::More;
use File::Find;

use IO::K8s;
use IO::K8s::Resource;
use IO::K8s::Traefik;
use IO::K8s::CertManager;

my $T   = 'IO::K8s::Traefik::V1alpha1';
my $reg = \%IO::K8s::Resource::_attr_registry;

my @classes;
find({ no_chdir => 1, wanted => sub {
    return unless /\.pm$/;
    (my $c = $File::Find::name) =~ s{^.*?lib/}{};
    $c =~ s{/}{::}g; $c =~ s{\.pm$}{};
    push @classes, $c;
} }, 'lib/IO/K8s/Traefik', 'lib/IO/K8s/CertManager');
require_ok($_) for sort @classes;

subtest 'pins' => sub {
    is(IO::K8s::Traefik->upstream_version, 'v3.8.2', 'Traefik');
    is(IO::K8s::CertManager->upstream_version, 'v1.21.3', 'CertManager');
    like(IO::K8s::Traefik->crd_sources->{base}, qr{/v3\.8\.2/}, 'Traefik crd_sources follow the pin');
};

my $k8s = IO::K8s->new(with => ['IO::K8s::Traefik']);

subtest 'tap middleware' => sub {
    my $service = sub { +{
        name        => 'recorder',
        port        => 8080,
        middlewares => [ { name => 'auth', namespace => 'edge' } ],
        sticky      => { cookie => { name => 'tap', secure => \1 } },
        healthCheck => { path => '/health', interval => '10s' },
    } };
    my $mw = $k8s->new_object('Middleware',
        metadata => { name => 'record', namespace => 'edge' },
        spec     => { tap => {
            request  => {
                service             => $service->(),
                path                => '/records',
                timeout             => '5s',
                rejectOnRecordError => \1,
                recordBody          => \1,
                maxRecordBodySize   => -1,
            },
            response => {
                service        => $service->(),
                requestHeaders => [qw(Host User-Agent)],
            },
        } },
    );
    isa_ok($mw->spec->tap, "$T\::Tap");
    isa_ok($mw->spec->tap->request, "$T\::TapRequest");
    isa_ok($mw->spec->tap->response, "$T\::TapResponse");
    for my $side (qw(request response)) {
        my $svc = $mw->spec->tap->$side->service;
        isa_ok($svc, "$T\::Service", "$side service");
        isa_ok($svc->middlewares->[0], "$T\::MiddlewareRef", "$side service middlewares");
        isa_ok($svc->sticky->cookie, "$T\::Cookie", "$side sticky cookie");
        isa_ok($svc->healthCheck, "$T\::ServerHealthCheck", "$side health check");
    }
    is($mw->spec->tap->response->requestHeaders->[1], 'User-Agent', 'requestHeaders');

    my $json = $mw->TO_JSON;
    is($json->{spec}{tap}{request}{path}, '/records', 'request path on the wire');
    is_deeply($json->{spec}{tap}{request}{service}{middlewares}, [ { name => 'auth', namespace => 'edge' } ],
        'service middlewares on the wire');
    is($json->{spec}{tap}{request}{maxRecordBodySize}, -1, 'maxRecordBodySize accepts -1');
    my $back = $k8s->inflate($mw->to_json);
    isa_ok($back, "$T\::Middleware", 'inflate by kind');
    is_deeply($back->TO_JSON, $json, 'JSON round trip');

    eval { "$T\::TapRequest"->new(maxRecordBodySize => -2) };
    like($@, qr/maxRecordBodySize|minimum/i, 'maxRecordBodySize has minimum -1');
};

subtest 'every middlewares field of the tap services is a MiddlewareRef' => sub {
    my @bad;
    for my $class (sort grep { /^\Q$T\E::/ } keys %$reg) {
        my $f = $reg->{$class}{middlewares} or next;
        push @bad, "$class.middlewares: $f->{class}"
            unless ($f->{class} // '') eq "$T\::MiddlewareRef" || $class =~ /TCP|UDP/;
    }
    is_deeply(\@bad, [], 'no HTTP middlewares field is typed as a look-alike core class');
};

subtest 'router respondingTimeouts' => sub {
    my $route = "$T\::Route"->new(match => 'Host(`a`)', respondingTimeouts => { readTimeout => '30s', writeTimeout => 60 });
    isa_ok($route->respondingTimeouts, "$T\::RouterRespondingTimeouts");
    is($route->TO_JSON->{respondingTimeouts}{readTimeout}, '30s', 'readTimeout');
    is($route->TO_JSON->{respondingTimeouts}{writeTimeout}, 60, 'writeTimeout');
};

subtest 'smaller additions' => sub {
    my $b = "$T\::Buffering"->new(disableRequestBuffer => \1, disableResponseBuffer => \0);
    ok($b->TO_JSON->{disableRequestBuffer}, 'Buffering disableRequestBuffer');
    ok(exists $b->TO_JSON->{disableResponseBuffer}, 'Buffering disableResponseBuffer');
    is("$T\::ForwardingTimeouts"->new(readTimeout => '1m', writeTimeout => '2m')->TO_JSON->{writeTimeout}, '2m',
        'ForwardingTimeouts read and write timeouts');
    ok("$T\::Mirroring"->new(name => 'm', streamBody => \1)->TO_JSON->{streamBody}, 'Mirroring streamBody');

    my $st = "$T\::ServersTransportSpec"->new(
        curvePreferences => [qw(CurveP256 X25519)],
        peerCertSANs     => [ { type => 'DNS', value => 'backend.example.com' } ],
    );
    isa_ok($st->peerCertSANs->[0], "$T\::SAN");
    is_deeply($st->TO_JSON->{curvePreferences}, [qw(CurveP256 X25519)], 'curvePreferences');

    my $tls = "$T\::TLSClientConfig"->new(
        cipherSuites     => ['TLS_AES_128_GCM_SHA256'],
        curvePreferences => ['X25519'],
        minVersion       => 'VersionTLS12',
        maxVersion       => 'VersionTLS13',
        peerCertSANs     => [ { type => 'URI', value => 'spiffe://example.org/backend' } ],
    );
    is($tls->TO_JSON->{minVersion}, 'VersionTLS12', 'TLSClientConfig minVersion');
    isa_ok($tls->peerCertSANs->[0], "$T\::SAN");
};

subtest 'CertManager ARI status' => sub {
    my $st = IO::K8s::CertManager::V1::CertificateACMEARIStatus->new(certID => 'aYhba4dGQEHhs3uEe2cm', lastError => 'x');
    is($st->certID, 'aYhba4dGQEHhs3uEe2cm', 'certID');
    is($st->TO_JSON->{certID}, 'aYhba4dGQEHhs3uEe2cm', 'certID on the wire');
};

done_testing;
