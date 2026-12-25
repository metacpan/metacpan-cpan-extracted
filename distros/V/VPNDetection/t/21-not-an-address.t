use strict;
use warnings;

use lib 't/lib';

use Data::Dumper ();
use Test::More;
use VPNDetection;
use VPNDetectionTest;
use VPNDetectionTest::Origin;

# The address is a path of its own on the API, so text that is no address is
# another call: `myip` was sent, and answered for the caller's own address.

my $corpus = VPNDetectionTest::corpus();
my $refusal = $corpus->{notAddresses}{expect};

# Answers any lookup, and a batch entry only where it is one of these.
my %known = map { $_ => 1 } qw(8.8.8.8 9.9.9.9);
my $origin = VPNDetectionTest::Origin->new(sub {
    my ($c) = @_;
    my $json = $c->req->json;
    return $c->render(json => { ip => '203.0.113.7', is_vpn => \0 }) unless $json;
    my (%results, %errors);
    for my $ip (@{ $json->{ips} }) {
        if ($known{$ip}) { $results{$ip} = { ip => $ip, is_vpn => \1 } }
        else { $errors{$ip} = { status => 400, error => 'not a valid IP address' } }
    }
    $c->render(json => { results => \%results, errors => \%errors });
});

sub client {
    return VPNDetection->new(base_url => $origin->url, api_key => 'k', retries => 0, @_);
}

sub shown {
    return Data::Dumper->new([shift])->Terse(1)->Indent(0)->Useqq(1)->Dump;
}

sub refused {
    my ($call, $label) = @_;
    my $answer = eval { $call->() };
    my $error = $@;
    ok(!defined $answer, "$label: the call fails") or return;
    isa_ok($error, 'VPNDetection::Error', "$label: the error") or return;
    is($error->kind, $refusal->{kind}, "$label: kind");
    is($error->retryable, $refusal->{retryable} ? 1 : 0, "$label: retryable");
    is($error->status, undef, "$label: no status");
    is($error->message, $refusal->{message}, "$label: the API's words and not the text");
}

my @texts = (
    @{ $corpus->{notAddresses}{texts} },
    "8.8.8.8\n", "[8.8.8.8]", "8.8.8.8\0x", "::ffff:8.8.8.8\0x", "2606:4700:4700::1111\0",
    "2606:4700:4700::1111%eth0\0x", "8.8.8.\x{384}", "\x{2603}", "caf\x{e9}",
);

subtest 'text that is no address is refused with nothing sent' => sub {
    for my $text (@texts) {
        my $label = shown($text);
        $origin->reset;
        refused(sub { client()->lookup($text) }, "lookup($label)");
        refused(sub {
            my ($answer, $error);
            client()->lookup_p($text)->then(sub { $answer = shift }, sub { $error = shift })->wait;
            die $error if $error;
            return $answer;
        }, "lookup_p($label)");
        is($origin->count, $refusal->{requests}, "$label: nothing was sent");
    }
};

subtest 'the options are still checked first' => sub {
    for my $case (
        [retries => -1, qr/retries must be a whole number/],
        [timeout => -1, qr/timeout must be a number/],
        [user_agent => {}, qr/user_agent must be a string/],
    ) {
        my ($name, $value, $says) = @$case;
        eval { client()->lookup('myip', $name => $value) };
        like($@, $says, "a bad $name is what is reported");
    }
};

# The isBogon cases that are no address at all.
my %no_address = map { $_ => 1 } (
    '10.0.0.1%eth0', '0x0a.0.0.1', '1e1.0.0.1', ' 10.0.0.1', "10.0.0.1\n", '::1:', ':1::2', '10.1',
    '9009', '1.2.3', '10.0.0.01e0',
);

subtest 'every address of the shared cases is still taken' => sub {
    my @addresses = (
        (grep { !$no_address{$_} } map { $_->{ip} } @{ $corpus->{isBogon} }),
        (map { ($_->{carries}, @{ $_->{ips} }) } @{ $corpus->{ipv6Spellings} }),
        (map { $_->{body}{ip} } @{ $corpus->{lookup} }),
        qw(0.0.0.0 9.10.99.100 199.200.249.255 ::ffff:8.8.8.8 ::FFFF:808:808 ::8.8.8.8 ::),
        'fe80::1%eth0', '2606:4700:4700::1111%eth0', '2606:4700:4700::1111%12',
    );
    my $client = client();
    my @refused = grep { !eval { $client->lookup($_); 1 } && $@->kind eq 'bad_request' } @addresses;
    is_deeply(\@refused, [], scalar(@addresses) . ' addresses, none refused');

    $origin->reset;
    my @taken = grep { eval { $client->lookup($_) } } sort keys %no_address;
    is_deeply(\@taken, [], 'and the cases that are no address are');
    is($origin->count, 0, 'refused unsent');
};

subtest 'a batch still sends such an entry, and hands back its error' => sub {
    my $client = client();
    $origin->reset;
    my $answers = eval { $client->lookup_batch(['9.9.9.9', 'myip', 'example.com']) };
    is($origin->count, 1, 'one request');
    is($answers->{'9.9.9.9'}->is_vpn, 1, 'the address is answered');
    for my $text (qw(myip example.com)) {
        is($answers->{$text}->kind, 'bad_request', "$text: its own error");
        is($answers->{$text}->status, 400, "$text: the API's status");
    }
};

# An answer to an agent is cached under the address, a NUL and the agent, which a
# batch entry can spell out.
subtest 'a batch entry that is no address takes nothing from the cache' => sub {
    my $client = client();
    $client->lookup('8.8.8.8', user_agent => 'curl/8');
    $origin->reset;
    my $text = "8.8.8.8\0curl/8";
    my $answers = eval { $client->lookup_batch([$text]) };
    is($origin->count, 1, 'it is sent');
    isa_ok($answers->{$text}, 'VPNDetection::Error', 'and answered as the API answers it');
};

subtest 'and leaves nothing in it' => sub {
    local $known{"8.8.8.8\0curl/8"} = 1;
    my $client = client();
    $client->lookup_batch(["8.8.8.8\0curl/8"]);
    $origin->reset;
    $client->lookup('8.8.8.8', user_agent => 'curl/8');
    is($origin->count, 1, 'the lookup of that address and agent is asked for itself');
};

done_testing();
