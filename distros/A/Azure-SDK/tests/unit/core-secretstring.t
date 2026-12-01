use v5.36;

use FindBin qw($Bin);
use lib "$Bin/../../src/lib";

use Test::More;
use Data::Dumper;

use_ok('Azure::SDK::Core::SecretString');

subtest 'reveal returns the raw secret' => sub {
    my $secret = Azure::SDK::Core::SecretString->new(value => 'topsecret');
    is($secret->reveal, 'topsecret', 'reveal exposes the raw value');
};

subtest 'stringification is redacted' => sub {
    my $secret = Azure::SDK::Core::SecretString->new(value => 'topsecret');
    is("$secret", '[REDACTED]', 'interpolation yields [REDACTED]');
    unlike("$secret", qr/topsecret/, 'interpolation never contains the secret');
};

subtest 'the object is always boolean-true' => sub {
    my $empty = Azure::SDK::Core::SecretString->new(value => '');
    ok($empty, 'even an empty secret is truthy');
    is($empty->reveal, '', 'reveal still returns the exact empty value');
};

subtest 'comparison uses stored values without exposing them' => sub {
    my $left      = Azure::SDK::Core::SecretString->new(value => 'topsecret');
    my $same      = Azure::SDK::Core::SecretString->new(value => 'topsecret');
    my $different = Azure::SDK::Core::SecretString->new(value => 'othersecret');

    ok($left->equals($same), 'explicit comparison accepts equal wrapped values');
    ok(!$left->equals($different), 'explicit comparison distinguishes wrapped values');
    ok(!$left->equals('[REDACTED]'), 'explicit comparison rejects unwrapped text');
    ok($left eq $same, 'eq delegates to stored-value comparison');
    ok($left ne $different, 'ne delegates to stored-value comparison');
    ok(!($left eq '[REDACTED]'), 'redacted display text is not the secret value');
    is("$left", '[REDACTED]', 'comparison does not change redacted stringification');
};

subtest 'Data::Dumper cannot reach the secret' => sub {
    my $secret = Azure::SDK::Core::SecretString->new(value => 'topsecret');
    my $dump;
    {
        # Data::Dumper cannot introspect core class fields and warns while
        # trying; silence that expected noise.
        local $SIG{__WARN__} = sub {};
        $dump = Dumper($secret);
    }
    unlike($dump, qr/topsecret/, 'Dumper output omits the secret');
};

subtest 'a value is required' => sub {
    eval { Azure::SDK::Core::SecretString->new(value => undef); };
    like($@, qr/requires a value/, 'undef value is rejected');
};

done_testing();
