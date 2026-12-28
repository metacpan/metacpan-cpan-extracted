use strict;
use warnings;

use lib 't/lib';

use Test::More;
use VPNDetection;
use VPNDetectionTest;
use VPNDetectionTest::Origin;

# A residential or mobile proxy's detail says in `match` how the address matched:
# `address`, this address itself, or `block`, another address in its IPv6 /64. A
# datacenter proxy's never does.

my $body;
my $origin = VPNDetectionTest::Origin->new(sub { $_[0]->render(json => $body) });

sub client {
    return VPNDetection->new(base_url => $origin->url, api_key => 'k', retries => 0, cache_size => 0);
}

sub answer {
    my (%detail) = @_;
    return {
        ip => '9.9.9.9', is_vpn => \0,
        map { ($_ => { provider => 'p', last_seen => '2026-12-27', %{ $detail{$_} } }) } keys %detail,
    };
}

subtest 'a match is handed back as served, a value not known yet included' => sub {
    for my $match ('address', 'block', 'range', '') {
        for my $kind (qw(resproxy mobproxy)) {
            $body = answer($kind => { match => $match });
            my $result = eval { client()->lookup('9.9.9.9') };
            is($result && $result->$kind->{match}, $match, "$kind of '$match'");
        }
    }
};

subtest 'a match that is no string makes the answer unreadable' => sub {
    for my $case ([null => undef], [number => 1], [boolean => \1], [list => ['block']], [object => {}]) {
        my ($label, $match) = @$case;
        for my $kind (qw(resproxy mobproxy)) {
            $body = answer($kind => { match => $match });
            my $result = eval { client()->lookup('9.9.9.9') };
            my $error = $@;
            ok(!defined $result, "$kind, a $label: refused");
            is(ref $error && $error->kind, 'server_error', "$kind, a $label: as the server's failure");
        }
    }
};

subtest 'where none is served there is none to read' => sub {
    $body = answer(dcproxy => {});
    my $result = client()->lookup('9.9.9.9');
    ok(!exists $result->dcproxy->{match}, 'a datacenter proxy');
    my $bogon = client()->lookup('10.0.0.1');
    for my $kind (qw(resproxy dcproxy mobproxy)) {
        is_deeply($bogon->$kind, {}, "a bogon's $kind is empty");
    }
};

done_testing;
