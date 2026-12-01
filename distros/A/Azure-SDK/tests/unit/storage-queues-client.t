use v5.36;
use feature 'class';
no warnings 'experimental::class';

use FindBin qw($Bin);
use lib "$Bin/../../src/lib";

use Test::More;
use MIME::Base64 qw(encode_base64);

use Azure::SDK::Core::ClientOptions;
use Azure::SDK::Core::Credential::Sas;
use Azure::SDK::Core::Response;
use Azure::SDK::Storage::Queues;

class QueueRecordingTransport {
    field $responses :param = [];
    field @seen;

    method send ($request) {
        push @seen, $request;
        return shift $responses->@*
            // Azure::SDK::Core::Response->new(status => 201);
    }

    method seen () { return [@seen]; }
}

my $account_key = encode_base64('queue-client-key', '');
my $connection_string = join ';',
    'QueueEndpoint=http://127.0.0.1:10001/devstoreaccount1',
    'AccountName=devstoreaccount1',
    "AccountKey=$account_key";

sub client_with ($transport) {
    return Azure::SDK::Storage::Queues->new(
        connection_string => $connection_string,
        options => Azure::SDK::Core::ClientOptions->new(
            diagnostics_enabled => 0,
            max_retries         => 0,
            transport           => $transport,
        ),
    );
}

subtest 'creates a signed queue with metadata' => sub {
    my $transport = QueueRecordingTransport->new;
    my $response = client_with($transport)->create_queue(
        'phase4-queue',
        metadata => { Purpose => 'tests', owner_id => 'phase4' },
    );
    my $request = $transport->seen->[0];

    is($response->status, 201, 'successful response returned');
    is($request->method, 'PUT', 'create uses PUT');
    is(
        $request->url,
        'http://127.0.0.1:10001/devstoreaccount1/phase4-queue',
        'create targets queue URI',
    );
    is($request->header('x-ms-meta-purpose'), 'tests', 'metadata header applied');
    is($request->header('x-ms-meta-owner_id'), 'phase4', 'identifier metadata accepted');
    is($request->header('x-ms-version'), '2025-11-05', 'service version pinned');
    like(
        $request->header('authorization'),
        qr/\ASharedKey devstoreaccount1:[A-Za-z0-9+\/=]+\z/,
        'request signed',
    );
};

subtest 'SAS inputs authenticate Queue requests without Shared Key' => sub {
    for my $input (
        {
            endpoint => 'http://127.0.0.1:10001/devstoreaccount1',
            credential => Azure::SDK::Core::Credential::Sas->new(token => 'sv=2025&sig=a%2Bb'),
        },
        { endpoint => 'http://127.0.0.1:10001/devstoreaccount1?sv=2025&sig=a%2Bb' },
        { connection_string =>
            'QueueEndpoint=http://127.0.0.1:10001/devstoreaccount1;SharedAccessSignature=sv=2025&sig=a%2Bb' },
    ) {
        my $transport = QueueRecordingTransport->new;
        my $client = Azure::SDK::Storage::Queues->new(
            $input->%*,
            options => Azure::SDK::Core::ClientOptions->new(
                diagnostics_enabled => 0,
                max_retries => 0,
                transport => $transport,
            ),
        );
        $client->create_queue('phase4-queue');
        my $seen = $transport->seen->[0];
        is($seen->url,
            'http://127.0.0.1:10001/devstoreaccount1/phase4-queue?sv=2025&sig=a%2Bb',
            'preserves the encoded SAS');
        is($seen->header('authorization'), undef, 'does not send a Shared Key header');
        is($seen->header('x-ms-version'), '2025-11-05', 'sets service version');
    }
    eval { Azure::SDK::Storage::Queues->new(
        connection_string => $connection_string,
        endpoint => 'http://127.0.0.1:10001/devstoreaccount1?sig=x',
    ) };
    like($@, qr/cannot be combined/, 'ambiguous authentication rejected');
};

subtest 'queue lifecycle suppresses only requested absence or conflict' => sub {
    my $exists = '<Error><Code>QueueAlreadyExists</Code><Message>Exists.</Message></Error>';
    my $missing = '<Error><Code>QueueNotFound</Code><Message>Missing.</Message></Error>';
    my $transport = QueueRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(status => 409, body => $exists),
            Azure::SDK::Core::Response->new(status => 404, body => $missing),
        ],
    );
    my $client = client_with($transport);

    is($client->create_queue('phase4-queue', if_not_exists => 1), undef, 'existing queue ignored');
    is($client->delete_queue('phase4-queue', if_exists => 1), undef, 'missing queue ignored');
    is($transport->seen->[1]->method, 'DELETE', 'delete uses DELETE');

    my $denied = '<Error><Code>AuthorizationFailure</Code><Message>Denied.</Message></Error>';
    my $failing = QueueRecordingTransport->new(
        responses => [ Azure::SDK::Core::Response->new(status => 403, body => $denied) ],
    );
    eval { client_with($failing)->delete_queue('phase4-queue', if_exists => 1) };
    my $error = $@;
    ok(ref $error && $error->isa('Azure::SDK::Core::Error'), 'other failures stay Core errors');
    is($error->code, 'AuthorizationFailure', 'service error code preserved');
};

subtest 'conditional delete preserves successful responses while deletion proceeds' => sub {
    my $transport = QueueRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(status => 204),
            Azure::SDK::Core::Response->new(status => 204),
            Azure::SDK::Core::Response->new(
                status => 404,
                body => '<Error><Code>QueueNotFound</Code><Message>Missing.</Message></Error>',
            ),
        ],
    );
    my $client = client_with($transport);

    is($client->delete_queue('phase4-queue')->status, 204, 'initial delete accepted');
    is($client->delete_queue('phase4-queue', if_exists => 1)->status, 204,
        'accepted repeated delete remains a successful response');
    is($client->delete_queue('phase4-queue-missing', if_exists => 1), undef,
        'genuinely missing queue suppressed');
};

subtest 'gets queue properties and replaces metadata' => sub {
    my $transport = QueueRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(
                status  => 200,
                headers => {
                    'x-ms-approximate-messages-count' => '7',
                    'x-ms-meta-Purpose'               => 'phase4',
                    'x-ms-meta-owner_id'              => 'perl-sdk',
                },
            ),
            Azure::SDK::Core::Response->new(status => 204),
        ],
    );
    my $client = client_with($transport);

    my $properties = $client->get_queue_properties('phase4-queue');

    isa_ok($properties, 'Azure::SDK::Storage::Queues::QueueProperties');
    is($properties->approximate_message_count, 7, 'approximate message count parsed');
    is_deeply(
        $properties->metadata,
        { purpose => 'phase4', owner_id => 'perl-sdk' },
        'response metadata normalized to lowercase',
    );
    is($transport->seen->[0]->method, 'GET', 'properties use GET');
    is(
        $transport->seen->[0]->url,
        'http://127.0.0.1:10001/devstoreaccount1/phase4-queue?comp=metadata',
        'properties target metadata subresource',
    );

    my $response = $client->set_queue_metadata(
        'phase4-queue',
        { Purpose => 'updated', revision => 2 },
    );

    is($response->status, 204, 'metadata replacement response returned');
    is($transport->seen->[1]->method, 'PUT', 'metadata replacement uses PUT');
    is(
        $transport->seen->[1]->url,
        'http://127.0.0.1:10001/devstoreaccount1/phase4-queue?comp=metadata',
        'metadata replacement targets metadata subresource',
    );
    is($transport->seen->[1]->header('x-ms-meta-purpose'), 'updated', 'metadata header applied');
    is($transport->seen->[1]->header('x-ms-meta-revision'), '2', 'numeric metadata stringified');
};

subtest 'clears metadata and rejects malformed property responses' => sub {
    my $transport = QueueRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(status => 204),
            Azure::SDK::Core::Response->new(
                status  => 200,
                headers => { 'x-ms-approximate-messages-count' => 'seven' },
            ),
            Azure::SDK::Core::Response->new(status => 200),
        ],
    );
    my $client = client_with($transport);

    is($client->set_queue_metadata('phase4-queue', {})->status, 204, 'empty metadata clears all values');
    is_deeply(
        [ grep { /^x-ms-meta-/ } keys $transport->seen->[0]->headers->%* ],
        [],
        'clear request sends no metadata headers',
    );

    eval { $client->get_queue_properties('phase4-queue') };
    like($@, qr/non-negative approximate message count/, 'rejects nonnumeric count');
    eval { $client->get_queue_properties('phase4-queue') };
    like($@, qr/non-negative approximate message count/, 'rejects missing count');
};

subtest 'lists typed queue pages and traverses lazily from a saved marker' => sub {
    my $first = <<'XML';
<EnumerationResults ServiceEndpoint="http://127.0.0.1:10001/devstoreaccount1">
  <Prefix>phase4-</Prefix><Queues>
    <Queue><Name>phase4-alpha</Name><Metadata><Purpose>tests</Purpose></Metadata></Queue>
  </Queues><NextMarker>opaque+/= next</NextMarker>
</EnumerationResults>
XML
    my $second = <<'XML';
<EnumerationResults ServiceEndpoint="http://127.0.0.1:10001/devstoreaccount1">
  <Prefix>phase4-</Prefix><Queues><Queue><Name>phase4-beta</Name></Queue></Queues><NextMarker/>
</EnumerationResults>
XML
    my $transport = QueueRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(status => 200, body => $first),
            Azure::SDK::Core::Response->new(status => 200, body => $second),
        ],
    );
    my $pager = client_with($transport)->list_queues_pager(
        marker           => 'saved marker',
        prefix           => 'phase4-',
        max_results      => 1,
        include_metadata => 1,
    );

    is(scalar $transport->seen->@*, 0, 'pager construction is lazy');
    is($pager->next_item->name, 'phase4-alpha', 'first queue returned');
    is(
        $transport->seen->[0]->url,
        'http://127.0.0.1:10001/devstoreaccount1?comp=list&include=metadata&marker=saved%20marker&maxresults=1&prefix=phase4-',
        'list options encoded on resumed first request',
    );
    is($pager->next_item->name, 'phase4-beta', 'continuation page fetched');
    like(
        $transport->seen->[1]->url,
        qr/[?&]marker=opaque%2B%2F%3D%20next(?:&|\z)/,
        'opaque service marker round-tripped',
    );
    is($pager->next_item, undef, 'pager exhausts');
    is(scalar $transport->seen->@*, 2, 'one request per consumed page');
};

subtest 'list_all_queues eagerly combines pages for compatibility' => sub {
    my $transport = QueueRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(
                status => 200,
                body   => '<EnumerationResults><Queues><Queue><Name>phase4-alpha</Name>'
                    . '</Queue></Queues><NextMarker>next</NextMarker></EnumerationResults>',
            ),
            Azure::SDK::Core::Response->new(
                status => 200,
                body   => '<EnumerationResults><Queues><Queue><Name>phase4-beta</Name>'
                    . '</Queue></Queues><NextMarker/></EnumerationResults>',
            ),
        ],
    );

    my $items = client_with($transport)->list_all_queues(max_results => 1);

    is_deeply(
        [ map { $_->name } $items->@* ],
        [qw(phase4-alpha phase4-beta)],
        'all pages combined',
    );
    is(scalar $transport->seen->@*, 2, 'eager helper consumes both pages');
};

subtest 'sends UTF-8 message text and returns the send receipt' => sub {
    my $receipt = <<'XML';
<QueueMessagesList><QueueMessage>
  <MessageId>message-1</MessageId>
  <InsertionTime>Mon, 24 Aug 2026 00:00:00 GMT</InsertionTime>
  <ExpirationTime>Mon, 31 Aug 2026 00:00:00 GMT</ExpirationTime>
  <PopReceipt>receipt+/=one</PopReceipt>
  <TimeNextVisible>Mon, 24 Aug 2026 00:00:05 GMT</TimeNextVisible>
</QueueMessage></QueueMessagesList>
XML
    my $transport = QueueRecordingTransport->new(
        responses => [ Azure::SDK::Core::Response->new(status => 201, body => $receipt) ],
    );
    my $message = client_with($transport)->send_message(
        'phase4-queue',
        "hello & \x{e5}",
        visibility_timeout => 5,
        message_ttl        => -1,
    );
    my $request = $transport->seen->[0];

    isa_ok($message, 'Azure::SDK::Storage::Queues::Message');
    is($message->message_id, 'message-1', 'message id returned');
    is($message->pop_receipt, 'receipt+/=one', 'send pop receipt returned');
    is($request->method, 'POST', 'send uses POST');
    is(
        $request->url,
        'http://127.0.0.1:10001/devstoreaccount1/phase4-queue/messages?messagettl=-1&visibilitytimeout=5',
        'message timing query encoded',
    );
    is($request->header('content-type'), 'application/xml; charset=utf-8', 'XML content type set');
    is($request->header('content-length'), length($request->body), 'byte content length set');
    like($request->body, qr/hello &amp; /, 'message text XML-escaped');
    like(unpack('H*', $request->body), qr/c3a5/, 'message body is UTF-8 bytes');
};

subtest 'peek and receive enforce distinct visibility semantics' => sub {
    my $peeked = <<'XML';
<QueueMessagesList><QueueMessage>
  <MessageId>message-peek</MessageId><DequeueCount>0</DequeueCount><MessageText>peeked</MessageText>
</QueueMessage></QueueMessagesList>
XML
    my $received = <<'XML';
<QueueMessagesList><QueueMessage>
  <MessageId>message-get</MessageId><PopReceipt>receipt-get</PopReceipt>
  <TimeNextVisible>Mon, 24 Aug 2026 00:00:45 GMT</TimeNextVisible>
  <DequeueCount>1</DequeueCount><MessageText>received</MessageText>
</QueueMessage></QueueMessagesList>
XML
    my $transport = QueueRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(status => 200, body => $peeked),
            Azure::SDK::Core::Response->new(status => 200, body => $received),
        ],
    );
    my $client = client_with($transport);

    my $peek = $client->peek_messages('phase4-queue', max_messages => 2);
    my $get = $client->receive_messages(
        'phase4-queue',
        max_messages       => 2,
        visibility_timeout => 45,
    );

    is($peek->[0]->message_text, 'peeked', 'peeked message parsed');
    is($peek->[0]->pop_receipt, undef, 'peek supplies no pop receipt');
    is($get->[0]->message_text, 'received', 'received message parsed');
    is($get->[0]->pop_receipt, 'receipt-get', 'receive supplies pop receipt');
    like($transport->seen->[0]->url, qr/numofmessages=2&peekonly=true/, 'peekonly query used');
    like(
        $transport->seen->[1]->url,
        qr/numofmessages=2&visibilitytimeout=45/,
        'receive visibility query used',
    );
};

subtest 'updates, deletes, and clears messages using opaque receipts' => sub {
    my $transport = QueueRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(
                status  => 204,
                headers => {
                    'x-ms-popreceipt'       => 'new+/=receipt',
                    'x-ms-time-next-visible' => 'Mon, 24 Aug 2026 00:00:30 GMT',
                },
            ),
            Azure::SDK::Core::Response->new(status => 204),
            Azure::SDK::Core::Response->new(status => 204),
        ],
    );
    my $client = client_with($transport);
    my $updated = $client->update_message(
        'phase4-queue',
        'message+/=id',
        'old+/=receipt',
        visibility_timeout => 30,
        message_text       => 'changed & ready',
    );

    is($updated->message_id, 'message+/=id', 'updated message id retained');
    is($updated->pop_receipt, 'new+/=receipt', 'replacement receipt returned');
    is(
        $updated->time_next_visible,
        'Mon, 24 Aug 2026 00:00:30 GMT',
        'next-visible time returned',
    );
    is($transport->seen->[0]->method, 'PUT', 'update uses PUT');
    like(
        $transport->seen->[0]->url,
        qr{/messages/message%2B%2F%3Did\?popreceipt=old%2B%2F%3Dreceipt&visibilitytimeout=30\z},
        'message id and receipt encoded',
    );
    like($transport->seen->[0]->body, qr/changed &amp; ready/, 'replacement text serialized');

    $client->delete_message('phase4-queue', $updated->message_id, $updated->pop_receipt);
    $client->clear_messages('phase4-queue');

    is($transport->seen->[1]->method, 'DELETE', 'message delete uses DELETE');
    like($transport->seen->[1]->url, qr/popreceipt=new%2B%2F%3Dreceipt\z/, 'new receipt used');
    is(
        $transport->seen->[2]->url,
        'http://127.0.0.1:10001/devstoreaccount1/phase4-queue/messages',
        'clear targets message collection',
    );
};

subtest 'rejects invalid options and bounds before transport' => sub {
    my $transport = QueueRecordingTransport->new;
    my $client = client_with($transport);
    my @cases = (
        [ 'unknown option', sub { $client->create_queue('phase4-queue', surprise => 1) }, qr/Unknown Queue operation option/ ],
        [ 'invalid metadata name', sub { $client->create_queue('phase4-queue', metadata => { 'bad-name' => 'x' }) }, qr/metadata name/ ],
        [ 'metadata control', sub { $client->create_queue('phase4-queue', metadata => { Good => "bad\nvalue" }) }, qr/metadata value/ ],
        [ 'invalid replacement metadata', sub { $client->set_queue_metadata('phase4-queue', []) }, qr/metadata must be a hash reference/ ],
        [ 'case-colliding metadata', sub { $client->set_queue_metadata('phase4-queue', { Purpose => 1, purpose => 2 }) }, qr/metadata repeats 'purpose'/ ],
        [ 'zero list size', sub { $client->list_queues(max_results => 0) }, qr/max_results must be between 1 and 5000/ ],
        [ 'large list size', sub { $client->list_queues(max_results => 5001) }, qr/max_results must be between 1 and 5000/ ],
        [ 'negative send visibility', sub { $client->send_message('phase4-queue', 'x', visibility_timeout => -1) }, qr/visibility_timeout must be between 0 and 604800/ ],
        [ 'invalid ttl', sub { $client->send_message('phase4-queue', 'x', message_ttl => 0) }, qr/message_ttl must be -1 or a positive integer/ ],
        [ 'visibility reaches ttl', sub { $client->send_message('phase4-queue', 'x', visibility_timeout => 30, message_ttl => 30) }, qr/must be less than message_ttl/ ],
        [ 'zero receive count', sub { $client->receive_messages('phase4-queue', max_messages => 0) }, qr/max_messages must be between 1 and 32/ ],
        [ 'large peek count', sub { $client->peek_messages('phase4-queue', max_messages => 33) }, qr/max_messages must be between 1 and 32/ ],
        [ 'zero receive visibility', sub { $client->receive_messages('phase4-queue', visibility_timeout => 0) }, qr/visibility_timeout must be between 1 and 604800/ ],
        [ 'missing update visibility', sub { $client->update_message('phase4-queue', 'id', 'receipt') }, qr/requires visibility_timeout/ ],
        [ 'large update visibility', sub { $client->update_message('phase4-queue', 'id', 'receipt', visibility_timeout => 604801) }, qr/visibility_timeout must be between 0 and 604800/ ],
        [ 'missing update receipt', sub { $client->update_message('phase4-queue', 'id', undef, visibility_timeout => 30) }, qr/requires a pop_receipt/ ],
        [ 'missing delete receipt', sub { $client->delete_message('phase4-queue', 'id', undef) }, qr/requires a pop_receipt/ ],
    );

    for my $case (@cases) {
        my ($label, $action, $pattern) = $case->@*;
        eval { $action->() };
        like($@, $pattern, "rejects $label");
    }
    is(scalar $transport->seen->@*, 0, 'invalid calls send no requests');
};

done_testing();