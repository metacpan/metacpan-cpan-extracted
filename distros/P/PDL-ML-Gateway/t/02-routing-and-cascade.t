#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;

use_ok('PDL::ML::Gateway::Router::Heuristic');
use_ok('PDL::ML::Gateway::Cascade');

subtest 'Heuristic router' => sub {
    my $r = PDL::ML::Gateway::Router::Heuristic->new;
    my ($route, $reason) = $r->route('Please refactor this Perl subroutine');
    is($route,  'code',           'routes code prompts to code');
    is($reason, 'heuristic:code', 'reports heuristic reason');

    my ($cpp_route) = $r->route('Write C++ code');
    is($cpp_route, 'code', 'matches C++ at word/whitespace boundary');

    my ($math_route) = $r->route('Compute the eigenvalue of this matrix');
    is($math_route, 'math', 'routes math prompts to math');

    my ($route2, $reason2) = $r->route('Tell me a bedtime story');
    is($route2,  'general', 'falls back to default route');
    is($reason2, 'default', 'default reason reported');

    my ($undef_route) = $r->route(undef);
    is($undef_route, 'general', 'undef prompt falls back cleanly');

    my $custom = PDL::ML::Gateway::Router::Heuristic->new(
        default_route => 'fallback',
        rules         => [ { route => 'ops', pattern => qr/\bkubectl\b/i } ],
    );
    is(($custom->route('run kubectl get pods'))[0], 'ops',      'custom rule matched');
    is(($custom->route('hello'))[0],                'fallback', 'custom default_route used');
};

subtest 'Cascade fallback and error paths' => sub {
    eval { PDL::ML::Gateway::Cascade->new(tiers => []) };
    like($@, qr/tiers arrayref required/, 'empty tiers croaks');

    eval { PDL::ML::Gateway::Cascade->new(tiers => [ { name => 'bad' } ]) };
    like($@, qr/missing call coderef/, 'missing call coderef validated in new()');

    my $c = PDL::ML::Gateway::Cascade->new(
        tiers => [
            { name => 'local_gpu', call => sub { die "OOM\n" } },
            { name => 'undef_tier', call => sub { return undef } },
            { name => 'cloud_api', call => sub { return 'ok:' . $_[0] } },
        ],
    );
    my ($res, $tier) = $c->execute('hello');
    is($res,  'ok:hello',  'fell back past die and undef to third tier');
    is($tier, 'cloud_api', 'reported winning tier');

    # Falsy-but-defined values (0 and '') count as success
    my $cz = PDL::ML::Gateway::Cascade->new(
        tiers => [ { name => 'zero', call => sub { 0 } } ],
    );
    my ($zres, $ztier) = $cz->execute('x');
    is($zres,  0,      'defined 0 return succeeds');
    is($ztier, 'zero', 'winning tier is zero');

    # All tiers failing reports every tier error
    my $cf = PDL::ML::Gateway::Cascade->new(
        tiers => [
            { name => 't1', call => sub { die "err1\n" } },
            { name => 't2', call => sub { return undef } },
        ],
    );
    eval { $cf->execute('x') };
    like($@, qr/All cascade tiers failed.*t1:.*err1.*t2: undef/s, 'all-fail error lists all tiers');
};

done_testing();
