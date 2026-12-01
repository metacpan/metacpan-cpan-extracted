use v5.36;
use feature 'class';
no warnings 'experimental::class';

use FindBin qw($Bin);
use lib "$Bin/../../src/lib";

use Test::More;
use Scalar::Util qw(blessed);

use Azure::SDK::Core::ClientOptions;
use Azure::SDK::Core::Credential::Sas;
use Azure::SDK::Core::Response;
use Azure::SDK::Storage::Blobs;
use Azure::SDK::Storage::Queues;
use Azure::SDK::Storage::Tables;

class DeniedSasTransport {
    field @urls;

    method send ($request) {
        push @urls, $request->url;
        return @urls == 1
            ? Azure::SDK::Core::Response->new(
                status  => 503,
                headers => { 'retry-after-ms' => '0' },
            )
            : Azure::SDK::Core::Response->new(
                status => 403,
                body   => '<?xml version="1.0" encoding="utf-8"?><Error>'
                    . '<Code>AuthorizationPermissionMismatch</Code>'
                    . '<Message>This request is not authorized.</Message></Error>',
            );
    }

    method urls () { return [@urls]; }
}

my $token = 'sv=2025-11-05&sp=r&sig=Disclosure%2BCanary%3D';
my $canary = qr/Disclosure(?:%2B|\+)?Canary|Canary/i;

my %services = (
    Blob => {
        class   => 'Azure::SDK::Storage::Blobs',
        field   => 'BlobEndpoint',
        host    => 'blob',
        operate => sub ($client) { $client->download_blob('sas-container', 'blob.txt') },
    },
    Queue => {
        class   => 'Azure::SDK::Storage::Queues',
        field   => 'QueueEndpoint',
        host    => 'queue',
        operate => sub ($client) { $client->peek_messages('sas-queue') },
    },
    Table => {
        class   => 'Azure::SDK::Storage::Tables',
        field   => 'TableEndpoint',
        host    => 'table',
        operate => sub ($client) { $client->get_entity('SasTable', 'partition', 'row') },
    },
);

for my $name (sort keys %services) {
    my $service  = $services{$name};
    my $endpoint = "https://account.$service->{host}.core.windows.net";

    subtest "$name SAS construction failures omit secrets" => sub {
        for my $case (
            [ 'SAS URL plus credential' => (
                endpoint   => "$endpoint/?sv=1&sig=CanaryA",
                credential => Azure::SDK::Core::Credential::Sas->new(token => 'sig=CanaryB'),
            ) ],
            [ 'repeated signature' => (endpoint => "$endpoint/?sig=CanaryA&sig=CanaryB") ],
            [ 'remote HTTP' => (endpoint => "http://account.$service->{host}.core.windows.net/?sig=CanaryA") ],
            [ 'fragment' => (endpoint => "$endpoint/?sig=CanaryA#fragment") ],
            [ 'userinfo' => (endpoint => "https://user:CanaryP\@account.$service->{host}.core.windows.net/?sig=CanaryA") ],
            [ 'invalid escape' => (endpoint => "$endpoint/?sig=CanaryA%ZZ") ],
            [ 'empty signature' => (endpoint => "$endpoint/?sv=CanaryA&sig=") ],
            [ 'key plus SAS' => (connection_string =>
                "$service->{field}=$endpoint;AccountName=account;AccountKey=QUJD;SharedAccessSignature=sig=CanaryA") ],
            [ 'invalid connection-string SAS' => (connection_string =>
                "$service->{field}=$endpoint;SharedAccessSignature=sig=CanaryA&sig=CanaryB") ],
            [ 'SAS in connection-string endpoint' => (connection_string =>
                "$service->{field}=$endpoint/?sig=CanaryQ;SharedAccessSignature=sig=CanaryA") ],
        ) {
            my ($label, %args) = $case->@*;
            my $client = eval { $service->{class}->new(%args) };
            ok(!$client && $@, "$label rejected");
            unlike("$@", $canary, "$label error omits the SAS");
        }
    };

    subtest "$name retried SAS denial keeps diagnostics and errors redacted" => sub {
        for my $input (
            [ 'endpoint plus credential' => (
                endpoint   => $endpoint,
                credential => Azure::SDK::Core::Credential::Sas->new(token => $token),
            ) ],
            [ 'SAS-bearing URL' => (endpoint => "$endpoint?$token") ],
            [ 'connection string' => (connection_string =>
                "$service->{field}=$endpoint;SharedAccessSignature=$token") ],
        ) {
            my ($label, %args) = $input->@*;
            my $transport = DeniedSasTransport->new;
            my @logs;
            my $client = $service->{class}->new(
                %args,
                options => Azure::SDK::Core::ClientOptions->new(
                    logger      => sub ($line) { push @logs, $line },
                    max_retries => 1,
                    transport   => $transport,
                ),
            );

            eval { $service->{operate}->($client) };
            my $error = $@;

            my $urls = $transport->urls;
            is(scalar @$urls, 2, "$label retries once");
            is(scalar(grep { /[?&]sig=Disclosure%2BCanary%3D(?:&|\z)/ } @$urls), 2,
                "$label sends the SAS on each attempt");

            ok(scalar @logs, "$label emits diagnostics");
            unlike(join("\n", @logs), $canary, "$label diagnostics omit the SAS");

            ok(blessed($error) && $error->isa('Azure::SDK::Core::Error'), "$label raises a Core error")
                or next;
            is($error->status, 403, "$label preserves the denial status");
            unlike(join("\n", grep { defined } $error->to_string, values $error->log_safe->%*),
                $canary, "$label error views omit the SAS");
        }
    };
}

done_testing();
