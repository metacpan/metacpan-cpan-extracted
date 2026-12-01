use v5.36;

use FindBin qw($Bin);
use lib "$Bin/../../src/lib";

use Test::More;
use File::Spec;

use_ok('Azure::SDK::Core::Page');
use_ok('Azure::SDK::Storage::Blobs::ConnectionString');
use_ok('Azure::SDK::Storage::Blobs::Uri');
use_ok('Azure::SDK::Storage::Blobs::BlobItem');
use_ok('Azure::SDK::Storage::Blobs::BlobPage');
use_ok('Azure::SDK::Storage::Blobs::Serializer');

# Fixtures under tests/fixtures/blob were captured from the Azurite emulator the
# Aspire AppHost manages (mcr.microsoft.com/azure-storage/azurite:3.35.0, pinned
# by Aspire.Hosting.Azure.Storage 13.4.6) with x-ms-version 2025-11-05.
# list-blobs-encoded-name.xml is the one hand-authored fixture: it models the
# Encoded="true" element real Azure returns, which Azurite cannot produce.
#
# These fixtures only prove the parsers are self-consistent. apphosts/scripts/
# blob-raw-protocol.pl re-runs the same operations against the live emulator and
# is what catches contract errors that fixtures cannot, such as an incorrect
# shared-key canonicalization. Run it with:
#   aspire start && aspire resource test-04-blob-raw-protocol start
sub fixture ($name) {
    my $path = File::Spec->catfile( $Bin, '..', 'fixtures', 'blob', $name );
    open my $fh, '<:raw', $path or die "cannot read fixture $path: $!";
    my $content = do { local $/; <$fh> };
    close $fh;
    return $content;
}

sub attempt ( $label, $code ) {
    my $value = eval { $code->() };
    my $error = $@;

    ok( defined $value, $label ) or diag($error);

    return $value;
}

sub listing_with_encoded_name ($encoded) {
    return '<?xml version="1.0" encoding="UTF-8"?>'
        . '<EnumerationResults ContainerName="phase3-fixtures">'
        . '<Prefix/><Marker/><MaxResults>5000</MaxResults>'
        . '<Blobs><Blob><Name Encoded="true">'
        . $encoded
        . '</Name><Properties><Etag>0x8DEADBEEFCAFE01</Etag>'
        . '<Content-Length>24</Content-Length></Properties></Blob></Blobs>'
        . '<NextMarker/></EnumerationResults>';
}

# The exact value Aspire injects as BLOBS_CONNECTIONSTRING and
# ConnectionStrings__blobs for its Azurite blob resource, with the port that
# Aspire allocates dynamically.
my $ASPIRE_CONNECTION_STRING =
      'DefaultEndpointsProtocol=http;AccountName=devstoreaccount1;'
    . 'AccountKey=Eby8vdM02xNOcqFlqUwJPLlmEtlCDXJ1OUzFT50uSRZ6IFsuFq2UVErCz4I6tq/K1SZFPTOtr/KBHBeksoGMGw==;'
    . 'BlobEndpoint=http://127.0.0.1:58354/devstoreaccount1;';

my $CONNECTION_STRING_CLASS = 'Azure::SDK::Storage::Blobs::ConnectionString';
my $URI_CLASS               = 'Azure::SDK::Storage::Blobs::Uri';
my $BLOB_ITEM_CLASS         = 'Azure::SDK::Storage::Blobs::BlobItem';
my $SERIALIZER_CLASS        = 'Azure::SDK::Storage::Blobs::Serializer';
my $KEY                     = 'QUJD';

subtest 'parses the connection string Aspire injects' => sub {
    my $connection = Azure::SDK::Storage::Blobs::ConnectionString->parse($ASPIRE_CONNECTION_STRING);

    is($connection->account_name, 'devstoreaccount1', 'account name parsed');
    is(
        $connection->blob_endpoint,
        'http://127.0.0.1:58354/devstoreaccount1',
        'blob endpoint parsed without trailing slash',
    );
    is($connection->endpoint_path, '/devstoreaccount1', 'endpoint path retained for canonicalization');

    my $credential = $connection->credential;
    isa_ok($credential, 'Azure::SDK::Core::Credential::SharedKey');
    is($credential->account_name, 'devstoreaccount1', 'credential carries the account name');
    is($connection->credential, $credential, 'credential is memoized');
};

subtest 'connection string parsing never leaks the account key' => sub {
    my $connection = Azure::SDK::Storage::Blobs::ConnectionString->parse($ASPIRE_CONNECTION_STRING);

    unlike($connection->to_string, qr/Eby8vdM02/, 'to_string omits the account key');
    like($connection->to_string, qr/\[REDACTED\]/, 'to_string marks the key redacted');

    eval {
        Azure::SDK::Storage::Blobs::ConnectionString->parse(
            'AccountName=devstoreaccount1;AccountKey=not!valid!base64;BlobEndpoint=http://127.0.0.1:1/dev'
        );
    };
    like($@, qr/AccountKey is not valid base64/, 'invalid key rejected');
    unlike($@, qr/not!valid!base64/, 'rejection message omits the supplied key');
};

subtest 'SAS connection string uses only a redacted SAS credential' => sub {
    my $connection = Azure::SDK::Storage::Blobs::ConnectionString->parse(
        'BlobEndpoint=https://account.blob.core.windows.net;SharedAccessSignature=sp=r&sig=secret-value'
    );
    isa_ok($connection->credential, 'Azure::SDK::Core::Credential::Sas');
    unlike($connection->to_string, qr/secret-value/, 'SAS omitted from string representation');
    like($connection->to_string, qr/\[REDACTED\]/, 'SAS redacted');

    my $derived = Azure::SDK::Storage::Blobs::ConnectionString->parse(
        'AccountName=account;SharedAccessSignature=sp=r&sig=secret-value'
    );
    is($derived->blob_endpoint, 'https://account.blob.core.windows.net',
        'SAS connection string derives the HTTPS service endpoint');

    eval { Azure::SDK::Storage::Blobs::ConnectionString->parse(
        'BlobEndpoint=https://account.blob.core.windows.net;AccountName=account;AccountKey=QUJD;SharedAccessSignature=sp=r&sig=secret-value'
    ) };
    like($@, qr/cannot be combined/, 'key plus SAS rejected');
    unlike($@, qr/secret-value/, 'rejection does not reveal the SAS');
};

subtest 'connection string validation rejects unsafe input' => sub {
    my %invalid = (
        # BlobEndpoint is deliberately absent from this list: standard account
        # endpoints are derived when an explicit endpoint is not supplied.
        'missing AccountKey' => [
            'AccountName=devstoreaccount1;BlobEndpoint=http://127.0.0.1:1/dev',
            qr/missing the required 'accountkey' field/,
        ],
        'missing AccountName' => [
            'AccountKey=QUJD;BlobEndpoint=http://127.0.0.1:1/dev',
            qr/missing the required 'accountname' field/,
        ],
        'repeated field' => [
            'AccountName=a1b2c3;AccountName=other1;AccountKey=QUJD;BlobEndpoint=http://127.0.0.1:1/dev',
            qr/repeats the 'AccountName' field/,
        ],
        'development storage shorthand' => [
            'UseDevelopmentStorage=true',
            qr/UseDevelopmentStorage is not supported/,
        ],
        'non-http endpoint' => [
            'AccountName=a1b2c3;AccountKey=QUJD;BlobEndpoint=file:///etc/passwd',
            qr/must be an absolute http or https URI/,
        ],
        'endpoint with userinfo' => [
            'AccountName=a1b2c3;AccountKey=QUJD;BlobEndpoint=http://user:pass@127.0.0.1:1/dev',
            qr/must not include userinfo/,
        ],
        'endpoint with query' => [
            'AccountName=a1b2c3;AccountKey=QUJD;BlobEndpoint=http://127.0.0.1:1/dev?sig=x',
            qr/must not include a query string/,
        ],
        'endpoint with traversal' => [
            'AccountName=a1b2c3;AccountKey=QUJD;BlobEndpoint=http://127.0.0.1:1/dev/../other',
            qr/must not contain relative segments/,
        ],
        'account name with separator' => [
            'AccountName=dev/store;AccountKey=QUJD;BlobEndpoint=http://127.0.0.1:1/dev',
            qr/AccountName must be 3-24 alphanumeric characters/,
        ],
        'embedded newline' => [
            "AccountName=a1b2c3;AccountKey=QUJD;BlobEndpoint=http://127.0.0.1:1/dev\nX=y",
            qr/contains control characters/,
        ],
    );

    for my $label ( sort keys %invalid ) {
        my ( $text, $pattern ) = @{ $invalid{$label} };
        eval { Azure::SDK::Storage::Blobs::ConnectionString->parse($text) };
        like($@, $pattern, "rejects $label");
    }
};

subtest 'derives the blob endpoint for a public-cloud connection string' => sub {
    my $connection = attempt(
        'a public-cloud connection string parses',
        sub {
            $CONNECTION_STRING_CLASS->parse(
                "DefaultEndpointsProtocol=https;AccountName=storagesample;AccountKey=$KEY"
            );
        },
    ) or return;

    is( $connection->account_name, 'storagesample', 'account name parsed' );
    is(
        $connection->blob_endpoint,
        'https://storagesample.blob.core.windows.net',
        'endpoint derived from the account name and the default suffix',
    );
    is(
        $connection->endpoint_path,
        '',
        'a host-style account contributes no path prefix',
    );
};

subtest 'honors EndpointSuffix for sovereign clouds' => sub {
    my $connection = attempt(
        'a sovereign-cloud connection string parses',
        sub {
            $CONNECTION_STRING_CLASS->parse(
                "DefaultEndpointsProtocol=https;AccountName=storagesample;AccountKey=$KEY;"
                    . 'EndpointSuffix=core.chinacloudapi.cn;'
            );
        },
    ) or return;

    is(
        $connection->blob_endpoint,
        'https://storagesample.blob.core.chinacloudapi.cn',
        'suffix replaces the public-cloud default',
    );
    is( $connection->endpoint_path, '', 'still host-style' );
};

subtest 'protocol handling for derived endpoints' => sub {
    my $implicit = attempt(
        'a connection string without DefaultEndpointsProtocol parses',
        sub { $CONNECTION_STRING_CLASS->parse("AccountName=storagesample;AccountKey=$KEY") },
    );
    is(
        $implicit ? $implicit->blob_endpoint : undef,
        'https://storagesample.blob.core.windows.net',
        'https is the default when DefaultEndpointsProtocol is absent',
    );

    my $explicit_http = attempt(
        'a connection string requesting http parses',
        sub {
            $CONNECTION_STRING_CLASS->parse(
                "DefaultEndpointsProtocol=http;AccountName=storagesample;AccountKey=$KEY"
            );
        },
    ) or return;
    is(
        $explicit_http->blob_endpoint,
        'http://storagesample.blob.core.windows.net',
        'an explicitly requested http endpoint is honored',
    );
};

subtest 'an explicit BlobEndpoint still overrides derivation' => sub {
    my $connection = $CONNECTION_STRING_CLASS->parse(
        'DefaultEndpointsProtocol=http;AccountName=devstoreaccount1;'
            . "AccountKey=$KEY;"
            . 'BlobEndpoint=http://127.0.0.1:58354/devstoreaccount1;'
    );

    is(
        $connection->blob_endpoint,
        'http://127.0.0.1:58354/devstoreaccount1',
        'explicit endpoint wins over any derived value',
    );
    is(
        $connection->endpoint_path,
        '/devstoreaccount1',
        'path-style emulator prefix is preserved',
    );
};

subtest 'rejects an unsafe EndpointSuffix' => sub {
    my %invalid = (
        'path separator' => 'core.windows.net/evil.example.com',
        'scheme'         => 'https://evil.example.com',
        'userinfo'       => 'user@evil.example.com',
        'port'           => 'core.windows.net:8443',
        'query'          => 'core.windows.net?sig=x',
        'leading dot'    => '.core.windows.net',
        'empty'          => '',
    );

    for my $label ( sort keys %invalid ) {
        my $suffix = $invalid{$label};
        eval {
            $CONNECTION_STRING_CLASS->parse(
                "DefaultEndpointsProtocol=https;AccountName=storagesample;"
                    . "AccountKey=$KEY;EndpointSuffix=$suffix"
            );
        };
        ok( $@, "rejects EndpointSuffix: $label" );
    }
};

subtest 'a production account needs no emulator-shaped configuration' => sub {
    my $connection = attempt(
        'a portal connection string parses',
        sub {
            $CONNECTION_STRING_CLASS->parse(
                "DefaultEndpointsProtocol=https;AccountName=storagesample;AccountKey=$KEY"
            );
        },
    ) or return;
    my $uri = $URI_CLASS->from_connection_string($connection);

    my $target = $uri->for_blob( 'phase3-files', 'alpha-blob.txt' );
    is(
        $target->{url},
        'https://storagesample.blob.core.windows.net/phase3-files/alpha-blob.txt',
        'request URL for a real account',
    );
    is(
        $target->{canonical_path},
        '/phase3-files/alpha-blob.txt',
        'canonical path carries no account prefix, so the signer adds it once',
    );

    my $parsed = $uri->parse( $target->{url} );
    is( $parsed->{container}, 'phase3-files',   'round-trips container' );
    is( $parsed->{blob},      'alpha-blob.txt', 'round-trips blob name' );
};

subtest 'builds safely encoded blob URIs' => sub {
    my $connection = Azure::SDK::Storage::Blobs::ConnectionString->parse($ASPIRE_CONNECTION_STRING);
    my $uri = Azure::SDK::Storage::Blobs::Uri->from_connection_string($connection);

    my $simple = $uri->for_blob('phase3-files', 'alpha-blob.txt');
    is(
        $simple->{url},
        'http://127.0.0.1:58354/devstoreaccount1/phase3-files/alpha-blob.txt',
        'simple blob url',
    );
    is(
        $simple->{canonical_path},
        '/devstoreaccount1/phase3-files/alpha-blob.txt',
        'canonical path includes the endpoint path prefix',
    );

    my $awkward = $uri->for_blob( 'phase3-files', "nested/path with space/\x{e5}\x{df}.txt" );
    is(
        $awkward->{url},
        'http://127.0.0.1:58354/devstoreaccount1/phase3-files/nested/path%20with%20space/%C3%A5%C3%9F.txt',
        'each path segment is encoded independently and UTF-8 escaped',
    );

    # Shared Key canonicalizes the *encoded* path. Signing the decoded path
    # makes every non-ASCII blob name fail with 403 against a live service.
    is(
        $awkward->{canonical_path},
        '/devstoreaccount1/phase3-files/nested/path%20with%20space/%C3%A5%C3%9F.txt',
        'canonical path keeps the percent-encoded form the signer needs',
    );

    my $listing = $uri->for_container(
        'phase3-files',
        { restype => 'container', comp => 'list', maxresults => 2 },
    );
    is(
        $listing->{url},
        'http://127.0.0.1:58354/devstoreaccount1/phase3-files?comp=list&maxresults=2&restype=container',
        'query parameters are sorted and encoded',
    );

    my $service = $uri->for_service({ comp => 'list' });
    is(
        $service->{canonical_path},
        '/devstoreaccount1/',
        'account-level path keeps the trailing slash the service canonicalizes',
    );
};

subtest 'continuation markers round-trip through the URI builder' => sub {
    my $connection = Azure::SDK::Storage::Blobs::ConnectionString->parse($ASPIRE_CONNECTION_STRING);
    my $uri = Azure::SDK::Storage::Blobs::Uri->from_connection_string($connection);

    my $marker = "nested/path with space/\x{e5}\x{df}.txt";
    my $target = $uri->for_container(
        'phase3-files',
        { restype => 'container', comp => 'list', marker => $marker },
    );

    like(
        $target->{url},
        qr/marker=nested%2Fpath%20with%20space%2F%C3%A5%C3%9F\.txt/,
        'marker is percent-encoded in the request line',
    );
    is(
        $target->{canonical_query}{marker},
        "nested/path with space/\xc3\xa5\xc3\x9f.txt",
        'marker is decoded to UTF-8 octets for canonicalization',
    );
};

# .NET needs IsHostIPEndPointStyle() and Python needs a localhost/127.0.0.1
# prefix check because both parse the account name out of the URL. We take the
# account name from the connection string instead, so the endpoint only has to
# contribute a path prefix. That prefix is derived from the endpoint itself, so
# a bare endpoint works for emulator and real-Azure shapes alike, with no
# connection string and no path-style heuristic.
subtest 'endpoint path is derived from the endpoint alone' => sub {
    my %expected = (
        'ip endpoint style'        => [ 'http://127.0.0.1:10000/devstoreaccount1',                     '/devstoreaccount1' ],
        'container hostname'       => [ 'http://docker_container:10000/devstoreaccount1',              '/devstoreaccount1' ],
        'named azurite host'       => [ 'http://azure-storage-emulator-azurite:10000/devstoreaccount1', '/devstoreaccount1' ],
        'trailing slash'           => [ 'http://127.0.0.1:10000/devstoreaccount1/',                    '/devstoreaccount1' ],
        'production endpoint'      => [ 'https://myacct.blob.core.windows.net',                        ''                  ],
        'production with slash'    => [ 'https://myacct.blob.core.windows.net/',                       ''                  ],
    );

    for my $label ( sort keys %expected ) {
        my ( $endpoint, $path ) = @{ $expected{$label} };
        my $uri = Azure::SDK::Storage::Blobs::Uri->new( endpoint => $endpoint );
        is( $uri->endpoint_path, $path, "derives endpoint path: $label" );
        is(
            $uri->for_blob( 'phase3-files', 'alpha.txt' )->{canonical_path},
            "$path/phase3-files/alpha.txt",
            "canonicalizes without a connection string: $label",
        );
    }
};

subtest 'Uri->new rejects unsafe endpoints' => sub {
    my %invalid = (
        'not absolute'      => 'example.test/base',
        'non-http scheme'   => 'file:///etc/passwd',
        'missing host'      => 'http:///base',
        'userinfo'          => 'https://user:pass@example.test/base',
        'query string'      => 'https://example.test/base?sig=secret',
        'fragment'          => 'https://example.test/base#frag',
        'relative segments' => 'https://example.test/base/../other',
    );

    for my $label ( sort keys %invalid ) {
        eval { $URI_CLASS->new( endpoint => $invalid{$label} ) };
        ok( $@, "rejects endpoint: $label" );
    }
};

subtest 'percent-encoding in an endpoint path is preserved, not rejected' => sub {
    my $uri = attempt(
        'a percent-encoded endpoint path constructs',
        sub { $URI_CLASS->new( endpoint => 'https://example.test/ba%2Fse' ) },
    ) or return;

    is( $uri->endpoint_path, '/ba%2Fse', 'the escape is neither decoded nor re-encoded' );

    my $target = $uri->for_blob( 'cont', 'b.txt' );
    is(
        $target->{url},
        'https://example.test/ba%2Fse/cont/b.txt',
        'the request URL carries the prefix unchanged',
    );
    is(
        $target->{canonical_path},
        '/ba%2Fse/cont/b.txt',
        'the signed path matches the request line exactly',
    );
};

subtest 'endpoint_path is derived, never supplied' => sub {
    my $mismatched = eval {
        $URI_CLASS->new(
            endpoint      => 'https://example.test/base',
            endpoint_path => '/other',
        );
    };
    ok( !$mismatched, 'a contradictory endpoint_path is not constructible' );

    my $restated = eval {
        $URI_CLASS->new(
            endpoint      => 'https://example.test/base',
            endpoint_path => '/base',
        );
    };
    ok( !$restated, 'endpoint_path is not a constructor parameter at all' );

    my $uri = attempt(
        'an endpoint alone constructs',
        sub { $URI_CLASS->new( endpoint => 'https://example.test/base' ) },
    ) or return;

    is( $uri->endpoint_path, '/base', 'the path is derived from the endpoint' );
};

subtest 'the request URL always contains the path that gets signed' => sub {
    my @endpoints = (
        'http://127.0.0.1:58354/devstoreaccount1',
        'https://storagesample.blob.core.windows.net',
        'http://azure-storage-emulator-azurite:10000/devstoreaccount1',
    );

    for my $endpoint (@endpoints) {
        my $uri = $URI_CLASS->new( endpoint => $endpoint );

        for my $name ( 'alpha-blob.txt', "nested/path with space/\x{e5}\x{df}.txt" ) {
            my $target = $uri->for_blob( 'phase3-files', $name );
            like(
                $target->{url},
                qr/\Q$target->{canonical_path}\E\z/,
                "url ends with the signed path for $endpoint",
            );
        }
    }
};

subtest 'URI builder rejects unsafe container and blob names' => sub {
    my $uri = Azure::SDK::Storage::Blobs::Uri->new(
        endpoint => 'http://127.0.0.1:58354/devstoreaccount1',
    );

    my %invalid_containers = (
        'uppercase'          => 'Phase3-Files',
        'too short'          => 'ab',
        'leading hyphen'     => '-files',
        'double hyphen'      => 'phase3--files',
        'path separator'     => 'phase3/files',
    );
    for my $label ( sort keys %invalid_containers ) {
        eval { $uri->for_container( $invalid_containers{$label} ) };
        like($@, qr/Container name must be/, "rejects container name: $label");
    }

    eval { $uri->for_blob( 'phase3-files', '../../etc/passwd' ) };
    like($@, qr/must not contain "\." or "\.\." path segments/, 'rejects traversal in blob name');

    eval { $uri->for_blob( 'phase3-files', "control\x01char.txt" ) };
    like($@, qr/must not contain control characters/, 'rejects control characters');

    eval { $uri->for_container( 'phase3-files', { 'bad name' => 'x' } ) };
    like($@, qr/Query parameter names must be/, 'rejects unsafe query parameter names');
};

# Azure stores blob names with leading, trailing, and repeated slashes. .NET
# ships a TrimBlobNameSlashes option because of it, and round-trips a blob named
# "///blob///client///" against a live container. A client that rejected these
# names could not address blobs the service already holds.
subtest 'URI builder accepts the slash forms Azure permits' => sub {
    my $uri = Azure::SDK::Storage::Blobs::Uri->new(
        endpoint => 'http://127.0.0.1:58354/devstoreaccount1',
    );

    is(
        $uri->for_blob( 'phase3-files', '/leading-slash.txt' )->{canonical_path},
        '/devstoreaccount1/phase3-files//leading-slash.txt',
        'leading slash is preserved as an empty first segment',
    );
    is(
        $uri->for_blob( 'phase3-files', 'trailing-slash/' )->{canonical_path},
        '/devstoreaccount1/phase3-files/trailing-slash/',
        'trailing slash is preserved',
    );
    is(
        $uri->for_blob( 'phase3-files', 'a//b.txt' )->{canonical_path},
        '/devstoreaccount1/phase3-files/a//b.txt',
        'repeated interior slashes are preserved',
    );
    is(
        $uri->for_blob( 'phase3-files', '///blob///client///' )->{canonical_path},
        '/devstoreaccount1/phase3-files////blob///client///',
        'the name .NET round-trips against a live container is addressable',
    );
};

subtest 'URI parsing round-trips every name the builder produces' => sub {
    my $connection = Azure::SDK::Storage::Blobs::ConnectionString->parse($ASPIRE_CONNECTION_STRING);
    my $uri = Azure::SDK::Storage::Blobs::Uri->from_connection_string($connection);

    # Parse-then-rebuild is the dominant shape in the .NET BlobUriBuilder suite,
    # because one assertion covers encoding, separators, and query handling at
    # once. "\x{6591}\x{9ede}" is the CJK pair .NET uses; it exercises
    # three-byte UTF-8, where a two-byte name like "\x{e5}\x{df}" does not.
    #
    # Labels are kept ASCII so the TAP stream stays byte-clean.
    my @names = (
        [ 'plain name'              => 'alpha-blob.txt' ],
        [ 'nested path'             => 'nested/path/child.txt' ],
        [ 'two-byte UTF-8 + space'  => "nested/path with space/\x{e5}\x{df}.txt" ],
        [ 'three-byte UTF-8'        => "\x{6591}\x{9ede}" ],
        [ 'three-byte UTF-8 nested' => "folder/\x{6591}\x{9ede}/file name.txt" ],
        [ 'leading slash'           => '/leading-slash.txt' ],
        [ 'trailing slash'          => 'trailing-slash/' ],
        [ 'repeated slash'          => 'a//b.txt' ],
        [ 'many slashes'            => '///blob///client///' ],
        [ 'reserved characters'     => 'percent%sign and +plus and ?question and #hash' ],
    );

    for my $case (@names) {
        my ( $label, $name ) = @{$case};
        my $parsed = $uri->parse( $uri->for_blob( 'phase3-files', $name )->{url} );
        is( $parsed->{container}, 'phase3-files', "round-trips container for: $label" );
        is( $parsed->{blob},      $name,          "round-trips blob name for: $label" );
    }

    is(
        $uri->for_blob( 'phase3-files', "\x{6591}\x{9ede}" )->{url},
        'http://127.0.0.1:58354/devstoreaccount1/phase3-files/%E6%96%91%E9%BB%9E',
        'three-byte UTF-8 is escaped the same way .NET escapes it',
    );

    my $container_only = $uri->parse( $uri->for_container('phase3-files')->{url} );
    is( $container_only->{container}, 'phase3-files', 'container-level URL parses' );
    is( $container_only->{blob},      undef,          'container-level URL has no blob' );

    my $service = $uri->parse( $uri->for_service->{url} );
    is( $service->{container}, undef, 'service-level URL has no container' );
    is( $service->{blob},      undef, 'service-level URL has no blob' );

    my $listed = $uri->parse(
        $uri->for_container( 'phase3-files',
            { restype => 'container', comp => 'list', marker => "a b/\x{6591}\x{9ede}" } )->{url}
    );
    is(
        $listed->{query}{marker},
        "a b/\x{6591}\x{9ede}",
        'query values decode back to characters, not octets',
    );
    is( $listed->{query}{restype}, 'container', 'other query parameters survive the round trip' );
};

subtest 'URI parsing refuses URLs outside this endpoint' => sub {
    my $uri = Azure::SDK::Storage::Blobs::Uri->new(
        endpoint => 'http://127.0.0.1:58354/devstoreaccount1',
    );

    # Parsing an attacker-supplied URL into a container and blob name would let
    # a caller sign a request aimed somewhere else entirely (CWE-918).
    for my $foreign (
        'http://evil.example.com/devstoreaccount1/phase3-files/x.txt',
        'https://127.0.0.1:58354/devstoreaccount1/phase3-files/x.txt',
        'http://127.0.0.1:58355/devstoreaccount1/phase3-files/x.txt',
        'http://127.0.0.1:58354/otheraccount/phase3-files/x.txt',
        )
    {
        eval { $uri->parse($foreign) };
        like($@, qr/does not belong to this endpoint/, "rejects foreign URL: $foreign");
    }

    # A prefix match alone would accept this, since it starts with the endpoint.
    eval { $uri->parse('http://127.0.0.1:58354/devstoreaccount1evil/c/x.txt') };
    like($@, qr/does not belong to this endpoint/, 'rejects an endpoint prefix collision');

    eval { $uri->parse('http://127.0.0.1:58354/devstoreaccount1/c/%ZZ') };
    like($@, qr/malformed percent-escape/, 'rejects a malformed escape');

    eval { $uri->parse('http://127.0.0.1:58354/devstoreaccount1/c/%FF%FE') };
    like($@, qr/invalid UTF-8/, 'rejects undecodable octets');
};

subtest 'parses a representative blob listing' => sub {
    my $serializer = Azure::SDK::Storage::Blobs::Serializer->new;
    my $page = $serializer->parse_blob_list( fixture('list-blobs-page-1.xml') );

    isa_ok($page, 'Azure::SDK::Storage::Blobs::BlobPage');
    is($page->container_name, 'phase3-fixtures', 'container name read from the root element');
    is($page->count, 2, 'both blobs parsed');
    ok($page->has_more, 'page reports a continuation marker');
    is(
        $page->next_marker,
        "nested/path with space/\x{e5}\x{df}.txt",
        'continuation marker decoded from UTF-8',
    );

    my ( $alpha, $awkward ) = @{ $page->items };

    is($alpha->name, 'alpha-blob.txt', 'first blob name');
    is($alpha->etag, '0x1DC96B8AA9DE930', 'listed etag parsed');
    is($alpha->content_length, 96, 'content length coerced to a number');
    is($alpha->content_type, 'text/plain', 'content type parsed');
    is($alpha->last_modified, 'Sun, 26 Jul 2026 05:26:02 GMT', 'last modified preserved verbatim');

    is(
        $awkward->name,
        "nested/path with space/\x{e5}\x{df}.txt",
        'blob names arrive decoded, not percent-encoded',
    );
};

subtest 'parses a continuation page and a page with no matches' => sub {
    my $serializer = Azure::SDK::Storage::Blobs::Serializer->new;

    my $page_two = $serializer->parse_blob_list( fixture('list-blobs-page-2.xml') );
    is($page_two->count, 2, 'continuation page parsed');
    is($page_two->next_marker, 'page-2.txt', 'continuation page carries the next marker');
    is_deeply(
        [ map { $_->name } @{ $page_two->items } ],
        [ 'page-1.txt', 'page-2.txt' ],
        'continuation page skips the blobs already returned',
    );

    my $empty = $serializer->parse_blob_list( fixture('list-blobs-no-matches.xml') );
    is($empty->count, 0, 'empty listing yields no items');
    ok(!$empty->has_more, 'empty NextMarker normalizes to no more pages');
    is($empty->next_marker, undef, 'empty NextMarker becomes undef');
    is($empty->prefix, 'no-such-prefix-', 'requested prefix echoed back');
};

# Paging is a Core concern in every comparison SDK: Page<T>/Pageable<T> in
# Azure.Core, ItemPaged in azure-core, Pager<T> in azure_core. Keeping the
# continuation state in Core means the next service to add a list operation
# inherits it instead of restating it.
subtest 'blob pages are Core pages' => sub {
    my $serializer = Azure::SDK::Storage::Blobs::Serializer->new;
    my $page = $serializer->parse_blob_list( fixture('list-blobs-page-2.xml') );

    isa_ok($page, 'Azure::SDK::Core::Page');
    is(
        $page->continuation_token,
        $page->next_marker,
        'next_marker is an alias for the inherited continuation_token',
    );

    my $generic = Azure::SDK::Core::Page->new( items => [ 1, 2, 3 ], continuation_token => '' );
    is($generic->count, 3, 'core page counts items');
    is($generic->continuation_token, undef, 'core page normalizes an empty token');
    ok(!$generic->has_more, 'core page reports no further pages');

    my $defaulted = Azure::SDK::Core::Page->new;
    is($defaulted->count, 0, 'core page defaults to no items');

    eval { Azure::SDK::Core::Page->new( items => 'not-a-list' ) };
    like($@, qr/items must be an array reference/, 'core page rejects a non-list');
};

subtest 'decodes blob names flagged Encoded="true"' => sub {
    my $serializer = Azure::SDK::Storage::Blobs::Serializer->new;
    my $page = $serializer->parse_blob_list( fixture('list-blobs-encoded-name.xml') );

    is($page->count, 1, 'encoded-name listing parsed');
    is(
        $page->items->[0]->name,
        "control\x01char\x02name.txt",
        'percent-encoded name decoded',
    );
};

subtest 'rejects malformed percent-escapes in an encoded blob name' => sub {
    my $serializer = $SERIALIZER_CLASS->new;

    eval { $serializer->parse_blob_list( listing_with_encoded_name('bad%ZZname') ) };
    ok( $@, 'an incomplete escape is not silently passed through' );
    like( "$@", qr/percent|escape/i, 'error names the malformed escape' );
};

subtest 'rejects invalid UTF-8 in an encoded blob name' => sub {
    my $serializer = $SERIALIZER_CLASS->new;

    eval { $serializer->parse_blob_list( listing_with_encoded_name('%FF%FE') ) };
    ok( $@, 'undecodable octets are not returned as a name' );
    like( "$@", qr/utf-?8/i, 'error names the encoding problem' );
};

subtest 'still decodes a well-formed encoded blob name' => sub {
    my $serializer = $SERIALIZER_CLASS->new;

    my $page = $serializer->parse_blob_list(
        listing_with_encoded_name('control%01char%02name.txt')
    );
    is( $page->count, 1, 'encoded-name listing parsed' );
    is(
        $page->items->[0]->name,
        "control\x01char\x02name.txt",
        'valid escapes still decode',
    );

    my $utf8 = $serializer->parse_blob_list(
        listing_with_encoded_name('%E6%96%91%E9%BB%9E')
    );
    is(
        $utf8->items->[0]->name,
        "\x{6591}\x{9ede}",
        'multi-byte escapes decode to characters',
    );
};

subtest 'normalizes etag quoting between headers and listings' => sub {
    my $class = 'Azure::SDK::Storage::Blobs::BlobItem';

    is($class->normalize_etag('"0x1DC96B8AA9DE930"'), '0x1DC96B8AA9DE930', 'quoted header etag unquoted');
    is($class->normalize_etag('0x1DC96B8AA9DE930'),   '0x1DC96B8AA9DE930', 'unquoted listing etag unchanged');
    is($class->normalize_etag('W/"0x1DC96B8AA9DE930"'), '0x1DC96B8AA9DE930', 'weak validator prefix stripped');
    is($class->normalize_etag(undef), undef, 'undef etag stays undef');
    is($class->normalize_etag(''),    undef, 'empty etag becomes undef');

    my $item = $class->new( name => 'x', etag => '"0xABC"' );
    is($item->etag, '0xABC', 'constructor normalizes the etag');
};

subtest 'retains weak validator strength' => sub {
    ok( $BLOB_ITEM_CLASS->can('etag_is_weak'), 'BlobItem reports validator strength' )
        or return;

    my $weak   = $BLOB_ITEM_CLASS->new( name => 'x', etag => 'W/"0x1DC96B8AA9DE930"' );
    my $strong = $BLOB_ITEM_CLASS->new( name => 'x', etag => '"0x1DC96B8AA9DE930"' );

    ok( $weak->etag_is_weak,    'a weak validator is reported as weak' );
    ok( !$strong->etag_is_weak, 'a strong validator is not reported as weak' );

    is(
        $weak->etag,
        '0x1DC96B8AA9DE930',
        'the opaque tag is still normalized for value comparison',
    );
    is(
        $strong->etag,
        '0x1DC96B8AA9DE930',
        'quoting differences between headers and listings still collapse',
    );
};

subtest 'an absent etag has no validator strength' => sub {
    ok( $BLOB_ITEM_CLASS->can('etag_is_weak'), 'BlobItem reports validator strength' )
        or return;

    my $item = $BLOB_ITEM_CLASS->new( name => 'x' );

    is( $item->etag, undef, 'missing etag stays undef' );
    ok( !$item->etag_is_weak, 'missing etag is not reported as weak' );
};

subtest 'parses blob error envelopes' => sub {
    my $serializer = Azure::SDK::Storage::Blobs::Serializer->new;

    my %expected = (
        'error-blob-not-found.xml'            => 'BlobNotFound',
        'error-container-not-found.xml'       => 'ContainerNotFound',
        'error-container-already-exists.xml'  => 'ContainerAlreadyExists',
        'error-condition-not-met.xml'         => 'ConditionNotMet',
    );

    for my $file ( sort keys %expected ) {
        my $error = $serializer->parse_error( fixture($file) );
        is($error->{code}, $expected{$file}, "$file code parsed");
        ok(length $error->{message}, "$file message parsed");
    }

    is($serializer->parse_error(''), undef, 'empty body yields undef, not an exception');
    is($serializer->parse_error('   '), undef, 'blank body yields undef');
    is($serializer->parse_error('<html>nope</html>'), undef, 'non-error document yields undef');
    is($serializer->parse_error('<Error>'), undef, 'malformed body yields undef');
};

subtest 'serializer refuses hostile XML' => sub {
    my $serializer = Azure::SDK::Storage::Blobs::Serializer->new;

    my $xxe = <<'XML';
<?xml version="1.0"?>
<!DOCTYPE EnumerationResults [ <!ENTITY xxe SYSTEM "file:///etc/passwd"> ]>
<EnumerationResults><Blobs><Blob><Name>&xxe;</Name></Blob></Blobs></EnumerationResults>
XML

    eval { $serializer->parse_blob_list($xxe) };
    ok($@, 'external entity document rejected');
    unlike("$@", qr/root:/, 'no file content surfaced');

    my $billion_laughs = <<'XML';
<?xml version="1.0"?>
<!DOCTYPE EnumerationResults [
  <!ENTITY a "aaaaaaaaaa">
  <!ENTITY b "&a;&a;&a;&a;&a;&a;&a;&a;&a;&a;">
  <!ENTITY c "&b;&b;&b;&b;&b;&b;&b;&b;&b;&b;">
]>
<EnumerationResults><Blobs><Blob><Name>&c;</Name></Blob></Blobs></EnumerationResults>
XML

    eval { $serializer->parse_blob_list($billion_laughs) };
    ok($@, 'entity expansion document rejected');

    my $bounded = Azure::SDK::Storage::Blobs::Serializer->new( max_bytes => 64 );
    eval { $bounded->parse_blob_list( fixture('list-blobs-page-1.xml') ) };
    like($@, qr/exceeds 64 bytes/, 'oversized body rejected before parsing');
    is($bounded->parse_error( fixture('error-blob-not-found.xml') ), undef, 'oversized error body yields undef');

    eval { $serializer->parse_blob_list('<NotResults/>') };
    like($@, qr/not an EnumerationResults document/, 'unexpected root element rejected');

    eval { Azure::SDK::Storage::Blobs::Serializer->new( max_bytes => 0 ) };
    like($@, qr/max_bytes must be a positive integer/, 'zero max_bytes rejected');
};

subtest 'serializer bounds responses by bytes, not characters' => sub {
    my $xml = '<EnumerationResults><Blobs><Blob><Name>'
        . ( "\x{100}" x 40 )
        . '</Name></Blob></Blobs><NextMarker/></EnumerationResults>';

    my $characters = length $xml;
    my $octets     = $xml;
    utf8::encode($octets);
    $octets = length $octets;

    cmp_ok( $octets, '>', $characters, 'fixture is larger in bytes than in characters' );

    my $serializer = $SERIALIZER_CLASS->new( max_bytes => $characters );
    eval { $serializer->parse_blob_list($xml) };
    ok( $@, 'a body over the byte budget is rejected' );
    like( "$@", qr/byte|octet/i, 'error names the size limit' );
};

subtest 'connection string is bounded by bytes, not characters' => sub {
    my $padding = "\x{100}" x 5000;
    my $text =
          "AccountName=storagesample;AccountKey=$KEY;"
        . 'BlobEndpoint=https://storagesample.blob.core.windows.net;'
        . "Padding=$padding";

    my $characters = length $text;
    my $octets     = $text;
    utf8::encode($octets);
    $octets = length $octets;

    cmp_ok( $characters, '<', 8 * 1024, 'fits the cap when counted as characters' );
    cmp_ok( $octets,     '>', 8 * 1024, 'exceeds the cap when counted as bytes' );

    eval { $CONNECTION_STRING_CLASS->parse($text) };
    ok( $@, 'an oversized connection string is rejected' );
    like( "$@", qr/byte|octet/i, 'error names the size limit' );
};

done_testing();
