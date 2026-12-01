use v5.36;

use FindBin qw($Bin);

use File::Spec ();
use JSON::PP ();
use Test::More;

my @fixture_names = qw(
    set-key-value.json
    get-key-value.json
    conditional-not-modified.json
    conditional-precondition-failed.json
    list-key-values-page-1.json
    list-key-values-page-2.json
    list-labels.json
    error-key-not-found.json
    snapshot-emulator-unsupported.json
);

sub fixture_bytes ($name) {
    my $path = File::Spec->catfile(
        $Bin,
        '..',
        'fixtures',
        'app-configuration',
        $name,
    );
    open my $handle, '<:raw', $path
        or die "Unable to read App Configuration fixture '$path': $!";
    local $/;
    my $bytes = <$handle> // '';
    close $handle
        or die "Unable to close App Configuration fixture '$path': $!";
    return $bytes;
}

sub fixture ($name) {
    return JSON::PP->new->utf8->decode(fixture_bytes($name));
}

subtest 'fixtures are deterministic and credential-free' => sub {
    for my $name (@fixture_names) {
        my $bytes = fixture_bytes($name);
        unlike(
            $bytes,
            qr/(?:localhost|127\.0\.0\.1|Authorization|Credential|Secret|CONFIGURATION_CONNECTIONSTRING|ConnectionStrings__configuration)/i,
            "$name contains no endpoint or credential material",
        );
        unlike(
            $bytes,
            qr/after=(?!<continuation>)/,
            "$name contains no opaque continuation token",
        );
    }
};

subtest 'set and get preserve key-value and ETag wire shapes' => sub {
    my $set = fixture('set-key-value.json');
    is($set->{request}{method}, 'PUT', 'set uses PUT');
    is(
        $set->{request}{headers}{'content-type'},
        'application/vnd.microsoft.appconfig.kv+json',
        'set sends the key-value media type',
    );
    is($set->{response}{status}, 200, 'set returns 200');
    is($set->{response}{body}{key}, 'phase5-fixture-alpha', 'set returns key');
    is($set->{response}{body}{label}, undef, 'omitted label returns null');
    is($set->{response}{body}{etag}, 'fixture-etag', 'body ETag is unquoted');
    is($set->{response}{headers}{etag}, '"fixture-etag"', 'header ETag is quoted');
    is($set->{response}{body}{content_type}, 'text/plain', 'content type round-trips');
    is_deeply(
        $set->{response}{body}{tags},
        { purpose => 'protocol-fixture' },
        'tags round-trip',
    );

    my $get = fixture('get-key-value.json');
    is($get->{request}{method}, 'GET', 'get uses GET');
    is($get->{response}{status}, 200, 'get returns 200');
    is_deeply($get->{response}{body}, $set->{response}{body}, 'get returns set representation');
    is($get->{response}{headers}{etag}, '"fixture-etag"', 'get retains quoted header ETag');
};

subtest 'conditional requests use empty non-success bodies' => sub {
    my $not_modified = fixture('conditional-not-modified.json');
    is(
        $not_modified->{request}{headers}{'if-none-match'},
        '"fixture-etag"',
        'conditional get sends quoted ETag',
    );
    is($not_modified->{response}{status}, 304, 'matching If-None-Match returns 304');
    is($not_modified->{response}{body}, undef, '304 response body is empty');

    my $precondition = fixture('conditional-precondition-failed.json');
    is($precondition->{request}{headers}{'if-match'}, '"fixture-etag"', 'conditional set sends quoted ETag');
    is($precondition->{response}{status}, 412, 'stale If-Match returns 412');
    is($precondition->{response}{body}, undef, '412 response body is empty');
};

subtest 'key-value and label lists expose relative continuation links' => sub {
    my $first = fixture('list-key-values-page-1.json');
    my $second = fixture('list-key-values-page-2.json');
    is($first->{response}{status}, 200, 'first key-value page returns 200');
    is($first->{response}{body}{items}[0]{key}, 'phase5-fixture-alpha', 'first page contains alpha');
    is($first->{response}{body}{items}[0]{label}, undef, 'first page contains unlabeled variant');
    like($first->{response}{body}{'@nextLink'}, qr{\A/kv\?.*after=<continuation>\z}, 'body carries relative next link');
    like($first->{response}{headers}{link}, qr{\A</kv\?.*after=<continuation>>; rel="next"\z}, 'header carries relative next link');

    is(
        $second->{request}{path_and_query},
        '/kv?key=phase5-fixture-*&label=*&api-version=1.0&after=<continuation>',
        'next page follows the service-provided query',
    );
    is($second->{response}{body}{items}[0]{label}, 'integration', 'second page contains labeled variant');

    my $labels = fixture('list-labels.json');
    is_deeply(
        $labels->{response}{body}{items},
        [{ name => 'integration' }],
        'label listing returns the filtered label',
    );
    like($labels->{response}{body}{'@nextLink'}, qr{\A/labels\?.*after=<continuation>\z}, 'full label page carries continuation');
};

subtest 'missing key is a bodyless 404' => sub {
    my $missing = fixture('error-key-not-found.json');
    is($missing->{response}{status}, 404, 'missing key returns 404');
    is($missing->{response}{body}, undef, 'missing-key response body is empty');
};

subtest 'emulator 1.0.2 records snapshots as unsupported' => sub {
    my $unsupported = fixture('snapshot-emulator-unsupported.json');
    is($unsupported->{request}{method}, 'PUT', 'snapshot capability probe uses PUT');
    is(
        $unsupported->{request}{path_and_query},
        '/snapshots/phase5-fixture-snapshot?api-version=2023-10-01',
        'emulator probe uses the stable snapshot API version',
    );
    ok(!exists $unsupported->{request}{body}{description}, 'probe sends no unsupported description');
    is($unsupported->{response}{status}, 500, 'missing emulator route returns 500');
    is($unsupported->{response}{body}, undef, 'missing route response is bodyless');
};

done_testing();