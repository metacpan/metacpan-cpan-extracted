#!/usr/bin/env perl
# Gateway API v1.7.0 moves HTTPRoute.spec.rules[].retry into the Standard
# channel (attempts, backoff, codes; GEP-1731), and GatewayInfrastructure
# labels carry a value pattern upstream. Literals from the v1.7.0
# config/crd/standard/gateway.networking.k8s.io_httproutes.yaml and
# _gateways.yaml; no network needed.
use strict;
use warnings;
use Test::More;
use Test::Exception;

use IO::K8s;
use IO::K8s::GatewayAPI;

my $k8s = IO::K8s->new(with => ['IO::K8s::GatewayAPI']);

for my $ver (qw(V1 V1beta1)) {
    subtest "HTTPRoute rules[].retry round-trips ($ver)" => sub {
        my $class = "IO::K8s::GatewayAPI::$ver\::HTTPRoute";
        eval "require $class" or die $@;
        my $route = $class->new(
            metadata => { name => 'r', namespace => 'default' },
            spec => { rules => [ {
                retry => { attempts => 3, backoff => '250ms', codes => [502, 503] },
            } ] },
        );
        my $json = $k8s->object_to_json($route);
        like($json, qr/"attempts":3(?!")/, 'attempts is a JSON number');
        like($json, qr/"codes":\[502,503\]/, 'codes is a list of numbers');
        my $re = $k8s->inflate($json);
        isa_ok($re->spec->rules->[0]->retry, "IO::K8s::GatewayAPI::$ver\::HTTPRouteRetry");
        is($re->spec->rules->[0]->retry->backoff, '250ms', 'backoff survives');
        is_deeply($re->spec->rules->[0]->retry->codes, [502, 503], 'codes survive');

        my $rc = "IO::K8s::GatewayAPI::$ver\::HTTPRouteRetry";
        dies_ok { $rc->new(attempts => -1) } 'attempts has minimum 0';
        dies_ok { $rc->new(codes => [399]) } 'codes minimum 400';
        dies_ok { $rc->new(codes => [600]) } 'codes maximum 599';
        dies_ok { $rc->new(backoff => 'soon') } 'backoff must be a Gateway API Duration';
    };

    subtest "GatewayInfrastructure labels value pattern ($ver)" => sub {
        my $class = "IO::K8s::GatewayAPI::$ver\::GatewayInfrastructure";
        eval "require $class" or die $@;
        lives_ok { $class->new(labels => { team => 'a-b_c.d' }) } 'valid label value';
        dies_ok  { $class->new(labels => { team => 'not valid!' }) } 'invalid label value rejected';
    };
}

done_testing;
