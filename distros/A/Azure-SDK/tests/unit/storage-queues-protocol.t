use v5.36;
use feature 'class';
no warnings 'experimental::class';

use FindBin qw($Bin);
use lib "$Bin/../../src/lib";

use Test::More;
use File::Spec;
use MIME::Base64 qw(encode_base64);

use Azure::SDK::Core::ClientOptions;
use Azure::SDK::Core::Credential::SharedKey;
use Azure::SDK::Core::Request;
use Azure::SDK::Core::Response;
use Azure::SDK::Storage::Queues;
use Azure::SDK::Storage::Queues::ConnectionString;
use Azure::SDK::Storage::Queues::Message;
use Azure::SDK::Storage::Queues::QueueItem;
use Azure::SDK::Storage::Queues::QueuePage;
use Azure::SDK::Storage::Queues::QueueProperties;
use Azure::SDK::Storage::Queues::Serializer;
use Azure::SDK::Storage::Queues::SharedKey;
use Azure::SDK::Storage::Queues::Uri;

class QueueFixtureTransport {
    field $responses :param = [];

    method send ($request) {
        return shift $responses->@*
            // Azure::SDK::Core::Response->new(status => 204);
    }
}

# Captured from Aspire-managed Azurite with x-ms-version 2025-11-05. Regenerate
# through `aspire resource tool-queue-protocol-capture start`; fixture tests
# prove parser stability while the Queue integration test proves service behavior.
sub fixture ($name) {
    my $path = File::Spec->catfile($Bin, '..', 'fixtures', 'queue', $name);
    open my $handle, '<:raw', $path or die "cannot read fixture $path: $!";
    my $content = do { local $/; <$handle> };
    close $handle;
    return $content;
}

my $account_key = encode_base64('queue-test-key', '');
my $connection_string = join ';',
    'DefaultEndpointsProtocol=http',
    'AccountName=devstoreaccount1',
    "AccountKey=$account_key",
    'QueueEndpoint=http://127.0.0.1:58355/devstoreaccount1';

subtest 'parses and redacts Aspire Queue connection strings' => sub {
    my $connection = Azure::SDK::Storage::Queues::ConnectionString->parse($connection_string);

    is($connection->account_name, 'devstoreaccount1', 'account name parsed');
    is(
        $connection->queue_endpoint,
        'http://127.0.0.1:58355/devstoreaccount1',
        'QueueEndpoint parsed',
    );
    is($connection->endpoint_path, '/devstoreaccount1', 'emulator account path retained');
    isa_ok($connection->credential, 'Azure::SDK::Core::Credential::SharedKey');
    is($connection->credential, $connection->credential, 'credential memoized');
    like($connection->to_string, qr/AccountKey=\[REDACTED\]/, 'key redacted');
    unlike($connection->to_string, qr/queue-test-key/, 'key bytes not exposed');

    my $derived = Azure::SDK::Storage::Queues::ConnectionString->parse(
        "DefaultEndpointsProtocol=https;AccountName=myaccount;AccountKey=$account_key"
    );
    is(
        $derived->queue_endpoint,
        'https://myaccount.queue.core.windows.net',
        'standard Queue endpoint derived',
    );
};

subtest 'Queue SAS connection strings redact and reject mixed credentials' => sub {
    my $connection = Azure::SDK::Storage::Queues::ConnectionString->parse(
        'QueueEndpoint=https://account.queue.core.windows.net;SharedAccessSignature=sp=r&sig=secret-value'
    );
    isa_ok($connection->credential, 'Azure::SDK::Core::Credential::Sas');
    unlike($connection->to_string, qr/secret-value/, 'SAS omitted from string representation');

    my $derived = Azure::SDK::Storage::Queues::ConnectionString->parse(
        'AccountName=account;SharedAccessSignature=sp=r&sig=secret-value'
    );
    is($derived->queue_endpoint, 'https://account.queue.core.windows.net',
        'SAS connection string derives the HTTPS service endpoint');

    eval { Azure::SDK::Storage::Queues::ConnectionString->parse(
        "QueueEndpoint=https://account.queue.core.windows.net;AccountName=account;AccountKey=$account_key;SharedAccessSignature=sp=r&sig=secret-value"
    ) };
    like($@, qr/cannot be combined/, 'key plus SAS rejected');
    unlike($@, qr/secret-value/, 'rejection does not reveal the SAS');
};

subtest 'connection string rejects ambiguous and unsafe input' => sub {
    my %invalid = (
        'missing key' => [
            'AccountName=devstoreaccount1;QueueEndpoint=http://127.0.0.1:1/devstoreaccount1',
            qr/missing the required 'accountkey' field/,
        ],
        'duplicate account' => [
            "AccountName=devstoreaccount1;AccountName=otheraccount;AccountKey=$account_key",
            qr/repeats the 'AccountName' field/,
        ],
        'development shorthand' => [
            'UseDevelopmentStorage=true',
            qr/UseDevelopmentStorage is not supported/,
        ],
        'unsafe suffix' => [
            "AccountName=devstoreaccount1;AccountKey=$account_key;EndpointSuffix=example.test/path",
            qr/EndpointSuffix must be a bare DNS suffix/,
        ],
        'userinfo endpoint' => [
            "AccountName=devstoreaccount1;AccountKey=$account_key;QueueEndpoint=http://user:pass\@127.0.0.1:1/dev",
            qr/must not include userinfo/,
        ],
        'endpoint traversal' => [
            "AccountName=devstoreaccount1;AccountKey=$account_key;QueueEndpoint=http://127.0.0.1:1/dev/../other",
            qr/must not contain relative segments/,
        ],
        'control character' => [
            "AccountName=devstoreaccount1;AccountKey=$account_key\nQueueEndpoint=http://127.0.0.1:1/dev",
            qr/contains control characters/,
        ],
    );

    for my $label (sort keys %invalid) {
        my ($value, $pattern) = $invalid{$label}->@*;
        eval { Azure::SDK::Storage::Queues::ConnectionString->parse($value) };
        like($@, $pattern, "rejects $label");
    }
};

subtest 'builds Queue service, queue, and message URIs safely' => sub {
    my $connection = Azure::SDK::Storage::Queues::ConnectionString->parse($connection_string);
    my $uri = Azure::SDK::Storage::Queues::Uri->from_connection_string($connection);

    is(
        $uri->for_service({ comp => 'list', marker => 'opaque+/= token' })->{url},
        'http://127.0.0.1:58355/devstoreaccount1?comp=list&marker=opaque%2B%2F%3D%20token',
        'service query encoded without adding a path segment',
    );
    is(
        $uri->for_queue('phase4-queue')->{canonical_path},
        '/devstoreaccount1/phase4-queue',
        'queue canonical path includes emulator prefix',
    );
    is(
        $uri->for_messages('phase4-queue', { numofmessages => 2 })->{url},
        'http://127.0.0.1:58355/devstoreaccount1/phase4-queue/messages?numofmessages=2',
        'messages collection URI built',
    );
    is(
        $uri->for_message(
            'phase4-queue',
            'message+/= id',
            { popreceipt => 'receipt+/= value' },
        )->{url},
        'http://127.0.0.1:58355/devstoreaccount1/phase4-queue/messages/message%2B%2F%3D%20id?popreceipt=receipt%2B%2F%3D%20value',
        'opaque message id and pop receipt encoded independently',
    );

    for my $name ('ab', 'Uppercase', '-leading', 'double--hyphen', 'path/name') {
        eval { $uri->for_queue($name) };
        like($@, qr/Queue name must be/, "rejects invalid queue name: $name");
    }

    eval { $uri->for_message('phase4-queue', "id\x01", {}) };
    like($@, qr/Message id must not contain control characters/, 'rejects control in message id');
    eval { $uri->for_messages('phase4-queue', { 'bad name' => 'value' }) };
    like($@, qr/Query parameter names must be/, 'rejects unsafe query name');
};

subtest 'signs Queue requests using the final encoded URI' => sub {
    my $credential = Azure::SDK::Core::Credential::SharedKey->new(
        account_name => 'devstoreaccount1',
        account_key  => $account_key,
    );
    my $policy = Azure::SDK::Storage::Queues::SharedKey->new(
        credential => $credential,
        clock      => sub { 0 },
    );
    my $request = Azure::SDK::Core::Request->new(
        method  => 'GET',
        url     => 'http://127.0.0.1:58355/devstoreaccount1?maxresults=2&comp=list',
        headers => {
            'x-ms-date'    => 'Thu, 01 Jan 1970 00:00:00 GMT',
            'x-ms-version' => '2025-11-05',
        },
    );
    my $expected = "GET\n\n\n\n\n\n\n\n\n\n\n\n"
        . "x-ms-date:Thu, 01 Jan 1970 00:00:00 GMT\n"
        . "x-ms-version:2025-11-05\n"
        . "/devstoreaccount1/devstoreaccount1\n"
        . "comp:list\nmaxresults:2";

    is($policy->string_to_sign($request), $expected, 'Queue canonical string matches Shared Key rules');
};

subtest 'serializes message text and parses Queue payloads' => sub {
    my $serializer = Azure::SDK::Storage::Queues::Serializer->new;
    my $body = $serializer->serialize_message("alpha <beta> & \x{e5}");

    like($body, qr{<MessageText>alpha &lt;beta&gt; &amp; }, 'XML metacharacters escaped');
    like(unpack('H*', $body), qr/c3a53c2f4d657373616765546578743e/, 'message encoded as UTF-8 bytes');

    my $page = $serializer->parse_queue_list(<<'XML');
<EnumerationResults ServiceEndpoint="http://127.0.0.1:10001/devstoreaccount1">
  <Prefix>phase4-</Prefix>
  <Queues>
    <Queue><Name>phase4-alpha</Name><Metadata><Color>blue</Color></Metadata></Queue>
    <Queue><Name>phase4-beta</Name><Metadata/></Queue>
  </Queues>
  <NextMarker>opaque-next</NextMarker>
</EnumerationResults>
XML
    isa_ok($page, 'Azure::SDK::Storage::Queues::QueuePage');
    isa_ok($page, 'Azure::SDK::Core::Page');
    is($page->count, 2, 'both queues parsed');
    is($page->items->[0]->name, 'phase4-alpha', 'queue name parsed');
    is_deeply($page->items->[0]->metadata, { color => 'blue' }, 'metadata keys normalized');
    is($page->next_marker, 'opaque-next', 'continuation marker parsed');
    is($page->prefix, 'phase4-', 'prefix parsed');

    my $messages = $serializer->parse_messages(<<'XML');
<QueueMessagesList>
  <QueueMessage>
    <MessageId>message-1</MessageId>
    <InsertionTime>Mon, 24 Aug 2026 00:00:00 GMT</InsertionTime>
    <ExpirationTime>Mon, 31 Aug 2026 00:00:00 GMT</ExpirationTime>
    <PopReceipt>opaque+/=receipt</PopReceipt>
    <TimeNextVisible>Mon, 24 Aug 2026 00:00:30 GMT</TimeNextVisible>
    <DequeueCount>2</DequeueCount>
    <MessageText>alpha &amp; beta</MessageText>
  </QueueMessage>
</QueueMessagesList>
XML
    is(scalar $messages->@*, 1, 'one message parsed');
    isa_ok($messages->[0], 'Azure::SDK::Storage::Queues::Message');
    is($messages->[0]->message_id, 'message-1', 'message id parsed');
    is($messages->[0]->message_text, 'alpha & beta', 'message text decoded');
    is($messages->[0]->pop_receipt, 'opaque+/=receipt', 'pop receipt preserved');
    is($messages->[0]->dequeue_count, 2, 'dequeue count numeric');
};

subtest 'parses captured paged queue listings' => sub {
    my $serializer = Azure::SDK::Storage::Queues::Serializer->new;
    my $first = $serializer->parse_queue_list(fixture('list-queues-page-1.xml'));
    my $second = $serializer->parse_queue_list(fixture('list-queues-page-2.xml'));

    is_deeply(
        [ map { $_->name } $first->items->@* ],
        ['phase4-fixture-alpha'],
        'first captured page queue parsed',
    );
    is_deeply(
        $first->items->[0]->metadata,
        { purpose => 'protocol-fixture', sequence => '1' },
        'first captured page metadata parsed',
    );
    is($first->next_marker, '1', 'captured continuation marker preserved');
    ok($first->has_more, 'first captured page reports continuation');
    is_deeply(
        [ map { $_->name } $second->items->@* ],
        ['phase4-fixture-beta'],
        'second captured page queue parsed',
    );
    is($second->next_marker, undef, 'empty captured marker normalizes to undef');
    ok(!$second->has_more, 'second captured page is terminal');
};

subtest 'parses captured send peek and receive responses' => sub {
    my $serializer = Azure::SDK::Storage::Queues::Serializer->new;
    my $sent = $serializer->parse_messages(fixture('send-message.xml'))->[0];
    my $peeked = $serializer->parse_messages(fixture('peek-messages.xml'))->[0];
    my $received = $serializer->parse_messages(fixture('receive-messages.xml'))->[0];

    like($sent->message_id, qr/\A[0-9a-f-]{36}\z/, 'captured send message id parsed');
    ok(defined $sent->pop_receipt && length $sent->pop_receipt, 'captured send receipt parsed');
    is($sent->message_text, undef, 'send response does not invent message text');
    is($peeked->message_id, $sent->message_id, 'peek returns sent message id');
    is($peeked->message_text, 'captured <message> & queue', 'peek text XML-decoded');
    is($peeked->pop_receipt, undef, 'peek response has no pop receipt');
    is($peeked->dequeue_count, 0, 'peek dequeue count is zero');
    is($received->message_id, $sent->message_id, 'receive returns sent message id');
    is($received->message_text, $peeked->message_text, 'receive preserves message text');
    ok(defined $received->pop_receipt && length $received->pop_receipt, 'receive receipt parsed');
    isnt($received->pop_receipt, $sent->pop_receipt, 'receive replaces send receipt');
    is($received->dequeue_count, 1, 'first receive increments dequeue count');
    ok(defined $received->time_next_visible, 'receive supplies next-visible time');
};

subtest 'normalizes captured Queue service errors through Core' => sub {
    my @cases = (
        [
            409,
            'error-queue-already-exists.xml',
            'QueueAlreadyExists',
            sub ($client) { $client->create_queue('phase4-fixture-alpha') },
        ],
        [
            404,
            'error-queue-not-found.xml',
            'QueueNotFound',
            sub ($client) { $client->receive_messages('phase4-fixture-missing') },
        ],
    );

    for my $case (@cases) {
        my ($status, $file, $expected_code, $operation) = $case->@*;
        my $transport = QueueFixtureTransport->new(
            responses => [
                Azure::SDK::Core::Response->new(
                    status => $status,
                    body   => fixture($file),
                ),
            ],
        );
        my $client = Azure::SDK::Storage::Queues->new(
            connection_string => $connection_string,
            options => Azure::SDK::Core::ClientOptions->new(
                diagnostics_enabled => 0,
                max_retries         => 0,
                transport           => $transport,
            ),
        );

        eval { $operation->($client) };
        my $error = $@;
        isa_ok($error, 'Azure::SDK::Core::Error');
        is($error->status, $status, "$file status preserved");
        is($error->code, $expected_code, "$file code parsed");
        like($error->message, qr/queue/i, "$file message parsed");
    }
};

subtest 'queue properties validate and copy service values' => sub {
    my $metadata = { purpose => 'phase4' };
    my $properties = Azure::SDK::Storage::Queues::QueueProperties->new(
        approximate_message_count => '12',
        metadata                  => $metadata,
    );
    $metadata->{purpose} = 'changed';

    is($properties->approximate_message_count, 12, 'count coerced to a number');
    is_deeply($properties->metadata, { purpose => 'phase4' }, 'constructor metadata copied');

    for my $count (undef, '', '-1', '1.5', 'one') {
        eval {
            Azure::SDK::Storage::Queues::QueueProperties->new(
                approximate_message_count => $count,
            );
        };
        like($@, qr/non-negative approximate message count/, 'rejects malformed count');
    }

    eval {
        Azure::SDK::Storage::Queues::QueueProperties->new(
            approximate_message_count => 0,
            metadata                  => [],
        );
    };
    like($@, qr/metadata must be a hash reference/, 'rejects malformed metadata');
};

subtest 'serializer rejects unsafe or excessive XML' => sub {
    my $serializer = Azure::SDK::Storage::Queues::Serializer->new(max_bytes => 128);

    eval { $serializer->serialize_message("bad\x01text") };
    like($@, qr/XML 1.0/, 'message rejects XML-illegal controls');

    eval { Azure::SDK::Storage::Queues::Serializer->new->serialize_message('x' x (64 * 1024 + 1)) };
    like($@, qr/exceeds 65536 bytes/, 'message enforces service size limit');

    eval { $serializer->parse_queue_list('<EnumerationResults>' . ('x' x 200) . '</EnumerationResults>') };
    like($@, qr/exceeds 128 bytes/, 'response size bounded before parsing');

    eval {
        Azure::SDK::Storage::Queues::Serializer->new->parse_messages(
            '<!DOCTYPE x [<!ENTITY y "boom">]><QueueMessagesList>&y;</QueueMessagesList>'
        );
    };
    like($@, qr/document type declaration|entity/, 'DTD payload rejected');
};

subtest 'serializer rejects malformed Queue response shapes' => sub {
    my $serializer = Azure::SDK::Storage::Queues::Serializer->new;
    my @cases = (
        [
            'wrong listing root',
            sub { $serializer->parse_queue_list('<Queues/>') },
            qr/not an EnumerationResults document/,
        ],
        [
            'queue without name',
            sub { $serializer->parse_queue_list('<EnumerationResults><Queues><Queue/></Queues></EnumerationResults>') },
            qr/missing required Name/,
        ],
        [
            'case-colliding metadata',
            sub {
                $serializer->parse_queue_list(
                    '<EnumerationResults><Queues><Queue><Name>phase4-queue</Name>'
                    . '<Metadata><Color>blue</Color><color>red</color></Metadata>'
                    . '</Queue></Queues></EnumerationResults>'
                );
            },
            qr/metadata repeats 'color'/,
        ],
        [
            'wrong messages root',
            sub { $serializer->parse_messages('<Messages/>') },
            qr/not a QueueMessagesList document/,
        ],
        [
            'message without id',
            sub {
                $serializer->parse_messages(
                    '<QueueMessagesList><QueueMessage><MessageText>x</MessageText>'
                    . '</QueueMessage></QueueMessagesList>'
                );
            },
            qr/missing required MessageId/,
        ],
        [
            'negative dequeue count',
            sub {
                $serializer->parse_messages(
                    '<QueueMessagesList><QueueMessage><MessageId>id</MessageId>'
                    . '<DequeueCount>-1</DequeueCount></QueueMessage></QueueMessagesList>'
                );
            },
            qr/dequeue_count must be a non-negative integer/,
        ],
    );

    for my $case (@cases) {
        my ($label, $action, $pattern) = $case->@*;
        eval { $action->() };
        like($@, $pattern, "rejects $label");
    }
};

done_testing();