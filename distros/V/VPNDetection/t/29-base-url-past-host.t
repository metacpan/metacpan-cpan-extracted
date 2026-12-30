use strict;
use warnings;

use lib 't/lib';

use Test::More;
use VPNDetection;
use VPNDetectionTest;
use VPNDetectionTest::Origin;

# A `/`, `\`, `?` or `#` written as itself in a password ends the host early, and
# the API key would go to what is left of it. So `new` takes no `@` after a host,
# and no port past 65535, which a connection is made to modulo 65536.

my $AT = 'VPNDetection->new: base_url has an @ that cannot be read; write one after the host as %40, '
    . 'and percent-encode an @ / \\ ? or # in a password';
my $URL = 'VPNDetection->new: base_url must be an http or https URL';

my $origin = VPNDetectionTest::Origin->new(sub {
    my ($c) = @_;
    $c->render(json => { ip => '9.9.9.9', is_vpn => \0 });
});
my $port = $origin->{port};

# What `new` croaks, without the file and line: the whole message, so it can hold
# no part of the URL.
sub refusal {
    my ($base) = @_;
    eval { VPNDetection->new(base_url => $base, api_key => 'k') };
    (my $error = "$@") =~ s/ at \S+ line \d+\.\n\z//;
    return $error;
}

# Whether a base URL naming the origin is refused and nothing reaches it.
sub sends_nothing {
    my ($base, $message, $label) = @_;
    my $before = $origin->count;
    my $client = eval { VPNDetection->new(base_url => $base, api_key => 'k', retries => 0, timeout => 5) };
    eval { $client->lookup('9.9.9.9') } if $client;
    is($origin->count - $before, 0, "$label: nothing is sent");
    is(refusal($base), $message, "$label: refused");
}

my $cases = VPNDetectionTest::corpus()->{baseUrlLogin};

subtest 'the shared cases' => sub {
    is(refusal($_), $AT, "$_: refused") for @{ $cases->{refused} };
    ok(eval { VPNDetection->new(base_url => $_) }, "$_: taken") for @{ $cases->{accepted} };
};

subtest 'an @ after the host' => sub {
    for my $case (
        ['a path', '/456@api.vpndetection.io'],
        ['a query', '?456@api.vpndetection.io'],
        ['a fragment', '#456@api.vpndetection.io'],
        ['a backslash', '\\456@api.vpndetection.io'],
        ['a second line', "/456\n\@api.vpndetection.io"],
        ['a later segment', '/v1/@edge'],
    ) {
        my ($label, $rest) = @$case;
        sends_nothing("http://127.0.0.1:$port$rest", $AT, $label);
    }
    for my $base (
        'HTTPS://alice:123/456@proxy.example.test', 'https://alice:123//@gateway',
        'https://bob:p@ss@proxy.example.test', 'http+unix://%2Ftmp%2Fx.sock/@edge',
        'https://bob:p@[ss@proxy.example.test', 'https://bob:p@[s:s',
    ) {
        is(refusal($base), $AT, "$base: refused");
    }
};

subtest 'a login, or an @ written as %40, is taken' => sub {
    for my $base (
        'https://user:pass@proxy.example.test', 'https://user:pa%2Fss%40@proxy.example.test:8443/v1',
        'http://secret@[::1]:1', 'http+unix://%2Fhome%2Fann%40corp%2Fx.sock',
    ) {
        is(refusal($base), '', "$base: taken");
    }
};

subtest 'a port past 65535' => sub {
    sends_nothing('http://127.0.0.1:' . ($port + 65536), $URL, 'the origin plus 65536');
    for my $base ('https://proxy.example.test:65536', 'http://[::1]:70000', 'http://127.0.0.1:99999999999999999999') {
        is(refusal($base), $URL, "$base: refused");
    }
    is(refusal('http://127.0.0.1:65535'), '', '65535 is taken');
};

# Mojo::URL takes any script's digits for a port, and Perl compares such a string as 0.
# No connection can be made to one, so every call failed as a timeout.
subtest 'a port in digits other than 0-9' => sub {
    my $arabic_indic = join '', map { chr(0x660 + $_) } split //, $port;
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    for my $case (['Arabic-Indic', $arabic_indic], ['fullwidth', "\x{ff14}\x{ff14}\x{ff13}"]) {
        my ($label, $digits) = @$case;
        is(refusal("http://127.0.0.1:$digits"), $URL, "$label: refused");
    }
    is_deeply(\@warnings, [], 'and without a warning');
};

done_testing();
