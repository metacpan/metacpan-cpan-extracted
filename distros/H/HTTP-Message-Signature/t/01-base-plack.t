use Test2::V0 -no_srand;
use Test2::Require::Module 'Plack::Request' => '0.99';

use HTTP::Message::Signature;

subtest "base from PSGI" => sub {

    my $env = {
        METHOD               => 'GET',
        PATH_INFO            => '/robots.txt',
        HTTP_HOST            => 'www.example.net',
        HTTP_SIGNATURE_AGENT => '"https://example.com"',
        HTTP_SIGNATURE_INPUT =>
'sig1=("@authority" "signature-agent");created=1794878989;expires=1794879049;keyid="VGVzdERhdGE=";alg="ed25519";tag="web-bot-auth"',
        HTTP_SIGNATURE => 'sig1=:NEZha2U0RGF0YTQ=:',
    };

    ok my $sig = HTTP::Message::Signature->new( message => $env );

    isa_ok $sig->message, 'Plack::Request';

    ok $sig->has_signature, 'has_signature';

    ok my $base = $sig->_generate_signature_base( { label => 'sig1' } ), '_generate_signature_base';

    is $base, "\"\@authority\": www.example.net
\"signature-agent\": \"https://example.com\"
\"\@signature-params\": (\"\@authority\" \"signature-agent\");created=1794878989;expires=1794879049;keyid=\"VGVzdERhdGE=\";alg=\"ed25519\";tag=\"web-bot-auth\"";

};

done_testing;
