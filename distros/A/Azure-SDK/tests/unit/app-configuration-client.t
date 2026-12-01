use v5.36;
use feature 'class';
no warnings 'experimental::class';

use FindBin qw($Bin);
use lib "$Bin/../../src/lib";

use File::Spec ();
use JSON::PP ();
use Test::More;

use Azure::SDK::AppConfiguration;
use Azure::SDK::AppConfiguration::ConfigurationSnapshot;
use Azure::SDK::AppConfiguration::CreateSnapshotOperation;
use Azure::SDK::AppConfiguration::SnapshotFilter;
use Azure::SDK::Core::ClientOptions;
use Azure::SDK::Core::Response;

class AppConfigurationRecordingTransport {
    field $responses :param = [];
    field @seen;

    method send ($request) {
        push @seen, $request;
        return shift $responses->@*
            // Azure::SDK::Core::Response->new(status => 204);
    }

    method seen () { return [@seen]; }
}

sub fixture ($name) {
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
    return JSON::PP->new->utf8->decode($bytes);
}

sub captured_response ($name) {
    my $response = fixture($name)->{response};
    return Azure::SDK::Core::Response->new(
        status  => $response->{status},
        headers => $response->{headers} // {},
        body    => defined $response->{body}
            ? JSON::PP->new->canonical->encode($response->{body})
            : undef,
    );
}

sub response_setting (%overrides) {
    my %data = (
        key           => 'app/message',
        label         => 'production east',
        value         => 'hello',
        content_type  => 'text/plain',
        etag          => 'etag-1',
        last_modified => '2026-03-01T10:20:30+00:00',
        locked        => JSON::PP::false,
        tags          => { region => 'east' },
        %overrides,
    );
    return JSON::PP->new->canonical->encode(\%data);
}

sub response_snapshot (%overrides) {
    my %data = (
        name             => 'release-2026-08',
        status           => 'ready',
        filters          => [{ key => 'app/*', label => 'production' }],
        composition_type => 'key_label',
        created          => '2026-08-27T12:00:00+00:00',
        expires          => undef,
        retention_period => 3600,
        size             => 42,
        items_count      => 1,
        tags             => { release => '2026-08' },
        etag             => 'snapshot-etag-1',
        %overrides,
    );
    return JSON::PP->new->canonical->encode(\%data);
}

sub client_with ($transport) {
    return Azure::SDK::AppConfiguration->new(
        connection_string => join(';',
            'Endpoint=http://127.0.0.1:8483',
            'Id=owner',
            'Secret=ZmFrZS1lbXVsYXRvci1zZWNyZXQ=',
        ),
        options => Azure::SDK::Core::ClientOptions->new(
            diagnostics_enabled => 0,
            max_retries         => 0,
            transport           => $transport,
        ),
    );
}

subtest 'captures merges and replays sync tokens' => sub {
    my $transport = AppConfigurationRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(
                status  => 200,
                headers => {
                    'sync-token' => 'alpha=old;sn=1, beta=current;sn=3',
                },
                body => response_setting(),
            ),
            Azure::SDK::Core::Response->new(
                status  => 200,
                headers => {
                    'sync-token' => 'alpha=new;sn=2,beta=stale;sn=2,invalid',
                },
                body => response_setting(),
            ),
            Azure::SDK::Core::Response->new(
                status  => 400,
                headers => { 'sync-token' => 'gamma=error;sn=99999999999999999999' },
                body    => '{"error":{"message":"bad request"}}',
            ),
            Azure::SDK::Core::Response->new(
                status => 200,
                body   => response_setting(),
            ),
        ],
    );
    my $client = client_with($transport);

    $client->get_configuration_setting('first');
    $client->get_configuration_setting('second');
    eval { $client->get_configuration_setting('third') };
    my $error = $@;
    $client->get_configuration_setting('fourth');

    is($transport->seen->[0]->header('sync-token'), undef, 'first request has no token');
    is(
        $transport->seen->[1]->header('sync-token'),
        'alpha=old;sn=1,beta=current;sn=3',
        'response tokens replayed on the next request',
    );
    is(
        $transport->seen->[2]->header('sync-token'),
        'alpha=new;sn=2,beta=current;sn=3',
        'newer tokens replace matching IDs and stale tokens are ignored',
    );
    isa_ok($error, 'Azure::SDK::Core::Error');
    is(
        $transport->seen->[3]->header('sync-token'),
        'alpha=new;sn=2,beta=current;sn=3,gamma=error;sn=99999999999999999999',
        'tokens from error responses are retained without numeric precision loss',
    );
};

subtest 'sets and parses a typed setting with encoded identity and conditions' => sub {
    my $transport = AppConfigurationRecordingTransport->new(
        responses => [
            captured_response('set-key-value.json'),
        ],
    );
    my $setting = client_with($transport)->set_configuration_setting(
        'phase5-fixture-alpha',
        'captured alpha',
        content_type  => 'text/plain',
        tags          => { purpose => 'protocol-fixture' },
        if_none_match => '*',
    );
    my $request = $transport->seen->[0];

    is($request->method, 'PUT', 'set uses PUT');
    is(
        $request->url,
        'http://127.0.0.1:8483/kv/phase5-fixture-alpha?api-version=1.0',
        'captured key path targets the key-value API',
    );
    is(
        $request->header('content-type'),
        'application/vnd.microsoft.appconfig.kv+json',
        'key-value media type sent',
    );
    is($request->header('if-none-match'), '*', 'create-only condition sent');
    is($request->header('content-length'), length($request->body), 'body byte length sent');
    is($request->header('authorization'), undef, 'loopback emulator remains anonymous');
    is_deeply(
        JSON::PP->new->decode($request->body),
        {
            content_type => 'text/plain',
            tags         => { purpose => 'protocol-fixture' },
            value        => 'captured alpha',
        },
        'write body contains mutable attributes only',
    );
    isa_ok($setting, 'Azure::SDK::AppConfiguration::ConfigurationSetting');
    is($setting->key, 'phase5-fixture-alpha', 'captured response key parsed');
    is($setting->etag, '"fixture-etag"', 'captured quoted ETag preserved for conditions');
    is_deeply($setting->tags, { purpose => 'protocol-fixture' }, 'captured tags parsed');
};

subtest 'gets and deletes with explicit absence and cache semantics' => sub {
    my $transport = AppConfigurationRecordingTransport->new(
        responses => [
            captured_response('conditional-not-modified.json'),
            captured_response('error-key-not-found.json'),
            captured_response('error-key-not-found.json'),
        ],
    );
    my $client = client_with($transport);

    is(
        $client->get_configuration_setting('app', if_none_match => '"etag-1"'),
        undef,
        '304 returns undef for conditional get',
    );
    is(
        $client->get_configuration_setting('missing', if_exists => 1),
        undef,
        'requested missing get returns undef',
    );
    is(
        $client->delete_configuration_setting(
            'missing',
            if_exists => 1,
            if_match  => '"etag-1"',
        ),
        undef,
        'requested missing delete returns undef',
    );
    is($transport->seen->[0]->header('if-none-match'), '"etag-1"', 'get ETag sent');
    is($transport->seen->[2]->header('if-match'), '"etag-1"', 'delete ETag sent');
};

subtest 'lists lazily through an opaque continuation and empty terminal page' => sub {
    my $capture = fixture('list-key-values-page-1.json');
    my $next_link = $capture->{response}{body}{'@nextLink'};
    my $transport = AppConfigurationRecordingTransport->new(
        responses => [
            captured_response('list-key-values-page-1.json'),
            Azure::SDK::Core::Response->new(
                status => 200,
                body   => '{"items":[]}',
            ),
        ],
    );
    my $pager = client_with($transport)->list_configuration_settings_pager(
        key_filter   => 'phase5-fixture-*',
        label_filter => '*',
    );

    is(scalar $transport->seen->@*, 0, 'pager construction is lazy');
    is($pager->next_item->value, 'captured alpha', 'captured first item parsed');
    is(
        $transport->seen->[0]->url,
        'http://127.0.0.1:8483/kv?key=phase5-fixture-*&label=*&api-version=1.0',
        'captured filter operators are preserved',
    );
    is($pager->continuation_token, $next_link, 'relative next link remains opaque');
    is($pager->next_item, undef, 'empty terminal page exhausts pager');
    is(
        $transport->seen->[1]->url,
        'http://127.0.0.1:8483/kv?key=phase5-fixture-*&label=*&api-version=1.0&after=%3Ccontinuation%3E',
        'sanitized continuation placeholder is safely encoded on request',
    );
    is(scalar $transport->seen->@*, 2, 'terminal page requested exactly once');
};

subtest 'lists settings without labels using the null-label sentinel' => sub {
    my $transport = AppConfigurationRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(
                status => 200,
                body   => '{"items":[]}',
            ),
            Azure::SDK::Core::Response->new(
                status => 200,
                body   => '{"items":[]}',
            ),
        ],
    );

    my $client = client_with($transport);
    $client->list_configuration_settings(label_filter => "\0");
    $client->list_configuration_settings(label_filter => '%00');

    is(
        $transport->seen->[0]->url,
        'http://127.0.0.1:8483/kv?label=%00&api-version=1.0',
        'NUL label sentinel is encoded as the service null-label filter',
    );
    is(
        $transport->seen->[1]->url,
        'http://127.0.0.1:8483/kv?label=%2500&api-version=1.0',
        'literal percent text remains encoded as label data',
    );
};

subtest 'lists typed labels through a confined continuation' => sub {
    my $capture = fixture('list-labels.json');
    my $next_link = $capture->{response}{body}{'@nextLink'};
    my $transport = AppConfigurationRecordingTransport->new(
        responses => [
            captured_response('list-labels.json'),
            Azure::SDK::Core::Response->new(
                status => 200,
                body   => '{"items":[{"name":"integration-east"}]}',
            ),
        ],
    );
    my $pager = client_with($transport)->list_labels_pager(
        name_filter => 'integration',
    );

    is($pager->next_item->name, 'integration', 'first typed label returned');
    is(
        $transport->seen->[0]->url,
        'http://127.0.0.1:8483/labels?name=integration&api-version=1.0',
        'captured label filter sent',
    );
    is($pager->next_item->name, 'integration-east', 'continuation label returned');
    is(
        $transport->seen->[1]->url,
        'http://127.0.0.1:8483/labels?name=integration&api-version=1.0&after=%3Ccontinuation%3E',
        'sanitized label continuation remains confined and safely encoded',
    );
    is($pager->next_item, undef, 'label pager exhausts');
};

subtest 'creates and polls a snapshot on the stable snapshot API' => sub {
    my $transport = AppConfigurationRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(
                status  => 201,
                headers => {
                    etag => '"snapshot-etag-0"',
                    'operation-location' =>
                        'http://127.0.0.1:8483/operations?snapshot=release-2026-08&api-version=2023-10-01',
                },
                body => response_snapshot(
                    status => 'provisioning',
                    etag   => 'snapshot-etag-0',
                    size   => 0,
                    items_count => 0,
                ),
            ),
            Azure::SDK::Core::Response->new(
                status => 200,
                body   => '{"id":"release-2026-08","status":"Succeeded","error":null}',
            ),
            Azure::SDK::Core::Response->new(
                status  => 200,
                headers => { etag => '"snapshot-etag-1"' },
                body    => response_snapshot(),
            ),
        ],
    );
    my $operation = client_with($transport)->create_snapshot(
        'release-2026-08',
        filters => [{ key => 'app/*', label => 'production' }],
        composition_type => 'key_label',
        retention_period => 3600,
        tags => { release => '2026-08' },
    );

    isa_ok($operation, 'Azure::SDK::AppConfiguration::CreateSnapshotOperation');
    is($operation->snapshot->status, 'provisioning', 'initial snapshot is provisioning');
    ok(!$operation->completed, 'operation initially incomplete');
    my $create = $transport->seen->[0];
    is($create->method, 'PUT', 'snapshot create uses PUT');
    is(
        $create->url,
        'http://127.0.0.1:8483/snapshots/release-2026-08?api-version=2023-10-01',
        'snapshot create uses separate stable snapshot API version',
    );
    is(
        $create->header('content-type'),
        'application/vnd.microsoft.appconfig.snapshot+json',
        'snapshot media type sent',
    );
    is_deeply(
        JSON::PP->new->decode($create->body),
        {
            filters => [{ key => 'app/*', label => 'production' }],
            composition_type => 'key_label',
            retention_period => 3600,
            tags => { release => '2026-08' },
        },
        'snapshot create attributes serialized',
    );

    my $snapshot = $operation->wait_for_completion(
        poll_interval => 0,
        timeout       => 1,
    );
    ok($operation->completed, 'operation completes after successful poll');
    is($snapshot->status, 'ready', 'final snapshot fetched');
    is($snapshot->etag, '"snapshot-etag-1"', 'final quoted ETag retained');
    is(
        $transport->seen->[1]->url,
        'http://127.0.0.1:8483/operations?snapshot=release-2026-08&api-version=2023-10-01',
        'poll follows confined operation location',
    );
    is($transport->seen->[2]->method, 'GET', 'successful poll fetches final snapshot');
};

subtest 'normalizes failed snapshot operations and confines polling' => sub {
    my $failed_transport = AppConfigurationRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(
                status  => 201,
                headers => {
                    'operation-location' =>
                        '/operations?snapshot=release-2026-08&api-version=2023-10-01',
                },
                body => response_snapshot(status => 'provisioning'),
            ),
            Azure::SDK::Core::Response->new(
                status => 200,
                body   => '{"status":"Failed","error":{"code":"SnapshotConflict","message":"Snapshot already exists"}}',
            ),
        ],
    );
    my $operation = client_with($failed_transport)->create_snapshot(
        'release-2026-08',
        filters => [{ key => 'app/*' }],
    );
    my $error = eval { $operation->update_status; undef } // $@;
    isa_ok($error, 'Azure::SDK::Core::Error');
    is($error->code, 'SnapshotConflict', 'operation error code normalized');
    is($error->message, 'Snapshot already exists', 'operation error message normalized');
    is(scalar @{$failed_transport->seen}, 2, 'failed operation does not fetch snapshot');

    my $foreign_transport = AppConfigurationRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(
                status  => 201,
                headers => {
                    'operation-location' =>
                        'https://attacker.invalid/operations?snapshot=release-2026-08&api-version=2023-10-01',
                },
                body => response_snapshot(status => 'provisioning'),
            ),
        ],
    );
    my $foreign_error = eval {
        client_with($foreign_transport)->create_snapshot(
            'release-2026-08',
            filters => [{ key => 'app/*' }],
        );
        '';
    };
    $foreign_error = $@ unless length $foreign_error;
    like($foreign_error, qr/operation location changed origin/, 'foreign poll target rejected');
    is(scalar @{$foreign_transport->seen}, 1, 'foreign operation location is never called');
};

subtest 'snapshot polling stops at its deadline without a full interval overshoot' => sub {
    my $now = 100;
    my @delays;
    my $polls = 0;
    my $operation = Azure::SDK::AppConfiguration::CreateSnapshotOperation->new(
        snapshot => Azure::SDK::AppConfiguration::ConfigurationSnapshot->new(
            name    => 'release-timeout',
            status  => 'provisioning',
            etag    => '"timeout-etag"',
            filters => [
                Azure::SDK::AppConfiguration::SnapshotFilter->new(key => '*'),
            ],
        ),
        poll_operation => sub {
            $polls++;
            return { status => 'Running' };
        },
        get_snapshot => sub { die 'completed timeout operation unexpectedly' },
        clock        => sub { return $now },
        sleeper      => sub ($seconds) {
            push @delays, $seconds;
            $now += $seconds;
        },
    );

    eval {
        $operation->wait_for_completion(
            poll_interval => 10,
            timeout       => 2,
        );
    };

    like($@, qr/snapshot creation timed out/, 'deadline raises a timeout');
    is($polls, 1, 'no poll starts after the deadline');
    is_deeply(\@delays, [2], 'sleep is capped to the remaining timeout');
};

subtest 'archives recovers and pages typed snapshots' => sub {
    my $next_link = '/snapshots?name=release-*&status=ready,archived&api-version=2023-10-01&after=bmV4dA';
    my $transport = AppConfigurationRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(
                status  => 200,
                headers => { etag => '"snapshot-etag-2"' },
                body    => response_snapshot(status => 'archived', etag => 'snapshot-etag-2'),
            ),
            Azure::SDK::Core::Response->new(
                status  => 200,
                headers => { etag => '"snapshot-etag-3"' },
                body    => response_snapshot(status => 'ready', etag => 'snapshot-etag-3'),
            ),
            Azure::SDK::Core::Response->new(
                status => 200,
                body   => JSON::PP->new->encode({
                    items => [JSON::PP->new->decode(response_snapshot())],
                    '@nextLink' => $next_link,
                }),
            ),
            Azure::SDK::Core::Response->new(status => 200, body => '{"items":[]}'),
        ],
    );
    my $client = client_with($transport);
    my $archived = $client->archive_snapshot(
        'release-2026-08',
        if_match => '"snapshot-etag-1"',
    );
    is($archived->status, 'archived', 'archive response parsed');
    is($transport->seen->[0]->method, 'PATCH', 'archive uses PATCH');
    is($transport->seen->[0]->header('if-match'), '"snapshot-etag-1"', 'archive condition sent');
    is_deeply(
        JSON::PP->new->decode($transport->seen->[0]->body),
        { status => 'archived' },
        'archive body sets status only',
    );

    my $recovered = $client->recover_snapshot(
        'release-2026-08',
        if_match => $archived->etag,
    );
    is($recovered->status, 'ready', 'recover response parsed');
    is_deeply(
        JSON::PP->new->decode($transport->seen->[1]->body),
        { status => 'ready' },
        'recover body sets ready status',
    );

    my $pager = $client->list_snapshots_pager(
        name_filter => 'release-*',
        status      => [qw(ready archived)],
    );
    is($pager->next_item->name, 'release-2026-08', 'typed snapshot listed');
    is(
        $transport->seen->[2]->url,
        'http://127.0.0.1:8483/snapshots?name=release-*&status=ready,archived&api-version=2023-10-01',
        'snapshot filters and API version encoded',
    );
    is($pager->next_item, undef, 'snapshot continuation page exhausts');
    is(
        $transport->seen->[3]->url,
        'http://127.0.0.1:8483' . $next_link,
        'snapshot continuation remains confined',
    );
};

subtest 'pages settings captured by a snapshot' => sub {
    my $next_link = '/kv?snapshot=release-2026-08&api-version=2023-10-01&after=bmV4dA';
    my $transport = AppConfigurationRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(
                status => 200,
                body   => JSON::PP->new->encode({
                    items => [JSON::PP->new->decode(response_setting())],
                    '@nextLink' => $next_link,
                }),
            ),
            Azure::SDK::Core::Response->new(status => 200, body => '{"items":[]}'),
        ],
    );
    my $pager = client_with($transport)->list_snapshot_settings_pager(
        'release-2026-08',
    );
    is($pager->next_item->key, 'app/message', 'snapshot setting parsed');
    is(
        $transport->seen->[0]->url,
        'http://127.0.0.1:8483/kv?snapshot=release-2026-08&api-version=2023-10-01',
        'snapshot setting query uses snapshot API version',
    );
    is($pager->next_item, undef, 'snapshot setting pager exhausts');
    is($transport->seen->[1]->url, 'http://127.0.0.1:8483' . $next_link, 'next link followed');
};

subtest 'rejects unsafe conditions sizes and continuations before transport' => sub {
    my $transport = AppConfigurationRecordingTransport->new;
    my $client = client_with($transport);
    my @cases = (
        [
            'conflicting conditions',
            sub {
                $client->set_configuration_setting(
                    'app', 'value', if_match => '*', if_none_match => '*',
                );
            },
            qr/mutually exclusive/,
        ],
        [
            'oversized write',
            sub { $client->set_configuration_setting('app', 'x' x (11 * 1024)) },
            qr/exceed 10 KiB/,
        ],
        [
            'foreign continuation',
            sub {
                $client->list_configuration_settings(
                    continuation_token => 'https://attacker.invalid/kv?api-version=1.0&after=x',
                );
            },
            qr/must be relative/,
        ],
        [
            'wrong continuation path',
            sub {
                $client->list_configuration_settings(
                    continuation_token => '/secrets?api-version=1.0&after=x',
                );
            },
            qr/must target \/kv/,
        ],
        [
            'unknown option',
            sub { $client->get_configuration_setting('app', surprise => 1) },
            qr/Unknown App Configuration operation option/,
        ],
        [
            'oversized snapshot name',
            sub { $client->get_snapshot('x' x 257) },
            qr/exceeds 256 characters/,
        ],
        [
            'missing snapshot filters',
            sub { $client->create_snapshot('release') },
            qr/filters must be an array reference/,
        ],
        [
            'too many snapshot filters',
            sub {
                $client->create_snapshot(
                    'release',
                    filters => [map { +{ key => "app$_*" } } 1 .. 4],
                );
            },
            qr/one to three filters/,
        ],
        [
            'short snapshot retention',
            sub {
                $client->create_snapshot(
                    'release', filters => [{ key => '*' }], retention_period => 60,
                );
            },
            qr/between 3600 and 7776000/,
        ],
        [
            'invalid snapshot status filter',
            sub { $client->list_snapshots(status => 'deleted') },
            qr/status filter is invalid/,
        ],
        [
            'embedded NUL label filter',
            sub { $client->list_configuration_settings(label_filter => "prod\0") },
            qr/label_filter contains control characters/,
        ],
    );

    for my $case (@cases) {
        my ($name, $operation, $pattern) = @{$case};
        eval { $operation->() };
        like($@, $pattern, $name);
    }
    is(scalar $transport->seen->@*, 0, 'invalid operations never reach transport');
};

done_testing;