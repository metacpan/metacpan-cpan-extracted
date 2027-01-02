use strictures 2;

use Digest::SHA qw(sha256_hex);
use Test::More;

use Net::Blossom::Server;
use Net::Blossom::Server::Backend::Postgres;

my $PUBKEY = '79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798';
my $DBH = _test_dbh();

sub dies(&) {
    my ($code) = @_;
    my $ok = eval { $code->(); 1 };
    return $ok ? undef : $@;
}

sub storage {
    _reset_schema($DBH);
    my $storage = Net::Blossom::Server::Backend::Postgres->new(
        dbh      => $DBH,
        base_url => 'https://cdn.example.test/files',
    );
    $storage->deploy_schema;
    return $storage;
}

subtest 'dollar-only placeholders are rejected before configuring a borrowed handle' => sub {
    my $dbh = _test_dbh();
    $dbh->{RaiseError} = 0;
    $dbh->{PrintError} = 1;
    $dbh->{pg_enable_utf8} = 1;
    $dbh->{pg_placeholder_dollaronly} = 1;
    for my $class (qw(
        Net::Blossom::Server::Backend::Postgres
        Net::Blossom::Server::Backend::Postgres::MetadataStore
        Net::Blossom::Server::Backend::Postgres::BlobStore
    )) {
        my %args = (dbh => $dbh);
        $args{base_url} = 'https://cdn.example.test' if $class =~ /::Postgres$/;
        like(dies { $class->new(%args) }, qr/pg_placeholder_dollaronly/, "$class rejects dollar-only mode");
    }
    ok(!$dbh->{RaiseError} && $dbh->{PrintError} && $dbh->{pg_enable_utf8},
        'rejection preserves caller settings');
    like(dies {
        Net::Blossom::Server::Backend::Postgres->new(
            dsn           => $ENV{NET_BLOSSOM_POSTGRES_DSN},
            username      => $ENV{NET_BLOSSOM_POSTGRES_USER},
            password      => $ENV{NET_BLOSSOM_POSTGRES_PASSWORD},
            base_url      => 'https://cdn.example.test',
            connect_attrs => { pg_placeholder_dollaronly => 1 },
        );
    }, qr/pg_placeholder_dollaronly/, 'reject incompatible connect_attrs');
};

subtest 'download clones use the current compatible placeholder mode' => sub {
    # DBI clone can reuse the original connect attributes, even after the
    # caller has corrected the primary handle.
    my $dbh = _test_dbh(pg_placeholder_dollaronly => 1);
    $dbh->{pg_placeholder_dollaronly} = 0;
    _reset_schema($dbh);
    my $storage = Net::Blossom::Server::Backend::Postgres->new(
        dbh => $dbh, base_url => 'https://cdn.example.test',
    );
    $storage->deploy_schema;
    my $body = "clone\0payload";
    Net::Blossom::Server->new(storage => $storage)->receive_blob($body);
    my $blob = eval { $storage->get_blob(sha256_hex($body)) };
    ok($blob, 'clone accepts question marks') or diag $@;
    is(_read_stream($blob->body, 5), $body, 'clone reads stored bytes') if $blob;
};

subtest 'changed placeholder mode cannot reach queries or callbacks' => sub {
    my $storage = storage();
    my $metadata = $storage->metadata_store;
    my $data = $storage->blob_store;
    my $hash = sha256_hex('test');
    my $called = 0;
    $DBH->{pg_placeholder_dollaronly} = 1;
    for my $component ($storage, $metadata, $data) {
        like(dies { $component->deploy_schema }, qr/pg_placeholder_dollaronly/,
            ref($component) . ' checks placeholder mode before deployment');
    }
    like(dies { $metadata->with_transaction(sub { ++$called }) }, qr/pg_placeholder_dollaronly/,
        'transaction refuses dollar-only mode');
    is($called, 0, 'callback was skipped');
    like(dies { $storage->head_blob($hash) }, qr/pg_placeholder_dollaronly/, 'metadata lookup');
    like(dies { $metadata->owner_count($hash) }, qr/pg_placeholder_dollaronly/, 'owner lookup');
    like(dies { $metadata->list_blobs($PUBKEY) }, qr/pg_placeholder_dollaronly/, 'owner listing');
    like(dies { $data->get_blob($hash) }, qr/pg_placeholder_dollaronly/, 'stream lookup');
    ok($DBH->{pg_placeholder_dollaronly}, 'caller setting preserved');
    $DBH->{pg_placeholder_dollaronly} = 0;
    like(dies {
        $metadata->with_transaction(sub {
            local $DBH->{pg_placeholder_dollaronly} = 1;
            $metadata->lock_blob($hash);
        });
    }, qr/pg_placeholder_dollaronly/, 'recheck inside a transaction');
    ok($DBH->{AutoCommit} && $DBH->pg_ping == 1, 'connection remains idle');
    is($metadata->owner_count($hash), 0, 'lookup succeeds when question marks are restored');
};

subtest 'blob descriptors use base URL and Postgres metadata' => sub {
    my $storage = storage();
    my $server = Net::Blossom::Server->new(storage => $storage, clock => sub { 1725107000 });
    my $body = "postgres backend blob\0\n";
    my $sha256 = sha256_hex($body);

    my $upload = $server->receive_blob($body, type => 'application/octet-stream', pubkey => $PUBKEY);
    is($upload->descriptor->url, "https://cdn.example.test/files/$sha256", 'upload descriptor URL');

    my $head = $storage->head_blob($sha256);
    isa_ok($head, 'Net::Blossom::BlobDescriptor');
    is($head->url, "https://cdn.example.test/files/$sha256", 'head descriptor URL');
    is($head->type, 'application/octet-stream', 'head descriptor type');

    my ($body_oid) = $DBH->selectrow_array(
        'SELECT body_oid FROM blossom_blob_data WHERE storage_key = ?',
        undef,
        $sha256,
    );
    ok($body_oid, 'blob row stores a large-object OID');
    is_deeply(_large_object_oids($DBH), [$body_oid], 'upload creates one PostgreSQL large object');

    my $connections = _connection_count($DBH);
    my $range = $storage->get_blob_range($sha256, offset => 9, length => 7);
    is(_connection_count($DBH), $connections + 1,
        'active range download owns a dedicated connection');
    is(_read_stream($range, 100), 'backend',
        'backend range retrieval returns only requested bytes');
    is(_connection_count($DBH), $connections,
        'range boundary releases the dedicated connection');

    my $result = $storage->get_blob($sha256);
    isa_ok($result, 'Net::Blossom::Server::BlobResult');
    my $stream = $result->body;
    ok(ref($stream), 'get_blob returns a stream instead of a scalar');
    can_ok($stream, qw(read getline close));

    SKIP: {
        skip 'stream methods are required for chunked retrieval', 3
            unless ref($stream) && $stream->can('read');
        is(_connection_count($DBH), $connections + 1, 'active download owns a dedicated connection');
        is(_read_stream($stream, 3), $body, 'stream returns stored binary bytes in bounded reads');
        is(_connection_count($DBH), $connections, 'EOF closes the dedicated connection');
    }
};

subtest 'duplicate owner uploads stay unique and update list metadata' => sub {
    my $storage = storage();
    my $body = "same owner duplicate\n";
    my $sha256 = sha256_hex($body);

    Net::Blossom::Server->new(storage => $storage, clock => sub { 1725107000 })
        ->receive_blob($body, type => 'text/plain', pubkey => $PUBKEY);
    my ($first_oid) = $DBH->selectrow_array(
        'SELECT body_oid FROM blossom_blob_data WHERE storage_key = ?',
        undef,
        $sha256,
    );
    my $second = Net::Blossom::Server->new(storage => $storage, clock => sub { 1725107100 })
        ->receive_blob($body, type => 'application/octet-stream', pubkey => $PUBKEY);

    is($second->created, 0, 'duplicate bytes are not stored again');
    is($second->descriptor->type, 'application/octet-stream', 'duplicate result uses current upload type');

    my $listed = $storage->list_blobs($PUBKEY, limit => 10);
    is(scalar @$listed, 1, 'owner sees one descriptor for duplicate hash');
    is($listed->[0]->sha256, $sha256, 'listed duplicate hash');
    is($listed->[0]->type, 'application/octet-stream', 'owner list metadata was updated');
    is($listed->[0]->uploaded, 1725107100, 'owner list uploaded time was updated');
    is_deeply(_large_object_oids($DBH), [$first_oid], 'duplicate upload does not create another large object');
};

subtest 'anonymous blobs can be deleted without owner scope' => sub {
    my $storage = storage();
    my $body = "anonymous blob\n";
    my $sha256 = sha256_hex($body);

    Net::Blossom::Server->new(storage => $storage, clock => sub { 1725107000 })
        ->receive_blob($body, type => 'text/plain');

    my ($body_oid) = $DBH->selectrow_array(
        'SELECT body_oid FROM blossom_blob_data WHERE storage_key = ?',
        undef,
        $sha256,
    );
    isa_ok($storage->head_blob($sha256), 'Net::Blossom::BlobDescriptor', 'anonymous blob stored');
    ok(!$storage->delete_blob($sha256, pubkey => $PUBKEY), 'owner-scoped delete does not remove anonymous blob');
    ok($storage->delete_blob($sha256), 'unscoped delete removes anonymous blob');
    is($storage->get_blob($sha256), undef, 'anonymous blob removed');
    my $remaining = grep { $_ == $body_oid } @{_large_object_oids($DBH)};
    ok(!$remaining, 'unscoped delete unlinks the large object');
};

subtest 'final owner deletion unlinks the large object' => sub {
    my $storage = storage();
    my $body = "owner-scoped blob\n";
    my $sha256 = sha256_hex($body);

    Net::Blossom::Server->new(storage => $storage)
        ->receive_blob($body, pubkey => $PUBKEY);
    my ($body_oid) = $DBH->selectrow_array(
        'SELECT body_oid FROM blossom_blob_data WHERE storage_key = ?',
        undef,
        $sha256,
    );

    ok($storage->delete_blob($sha256, pubkey => $PUBKEY), 'final owner relationship deleted');
    my $remaining = grep { $_ == $body_oid } @{_large_object_oids($DBH)};
    ok(!$remaining, 'final owner deletion unlinks the large object');
};

subtest 'direct blob preparation requires a metadata transaction' => sub {
    my $storage = storage();
    my $upload = $storage->blob_store->begin_upload;
    my $before = _large_object_oids($DBH);
    $upload->write('uncoordinated body');

    like(
        dies { $upload->prepare(sha256 => sha256_hex('uncoordinated body')) },
        qr/blob preparation requires an active transaction/,
        'prepare outside the coordinator transaction is rejected',
    );
    $storage->dbh->begin_work;
    like(dies { $upload->prepare(sha256 => sha256_hex('uncoordinated body')) },
        qr/blob preparation requires an active transaction/,
        'manual begin_work does not authorize blob preparation');
    $storage->dbh->rollback;
    is(
        $DBH->selectrow_array(q{SELECT COUNT(*) FROM blossom_blob_data}),
        0,
        'rejected preparation leaves no blob-data row',
    );
    is_deeply(_large_object_oids($DBH), $before,
        'rejected preparation leaves no large object');
    ok($upload->abort, 'rejected preparation can be aborted');
};

subtest 'direct blob deletion requires a metadata transaction' => sub {
    my $storage = storage();
    my $body = 'coordinated body';
    my $sha256 = sha256_hex($body);
    Net::Blossom::Server->new(storage => $storage)->receive_blob($body);
    my ($body_oid) = $DBH->selectrow_array(
        q{SELECT body_oid FROM blossom_blob_data WHERE storage_key = ?},
        undef,
        $sha256,
    );

    like(
        dies { $storage->blob_store->delete_blob($sha256) },
        qr/blob deletion requires an active transaction/,
        'delete outside the coordinator transaction is rejected',
    );
    $storage->dbh->begin_work;
    like(dies { $storage->blob_store->delete_blob($sha256) },
        qr/blob deletion requires an active transaction/,
        'manual begin_work does not authorize blob deletion');
    $storage->dbh->rollback;
    isa_ok($storage->get_blob($sha256), 'Net::Blossom::Server::BlobResult',
        'rejected deletion preserves metadata and bytes');
    my $remaining = grep { $_ == $body_oid } @{_large_object_oids($DBH)};
    ok($remaining, 'rejected deletion preserves the large object');
};

subtest 'schema errors reach the caller even with a DBI error handler' => sub {
    my $storage = storage();
    my $dbh = $storage->dbh;
    $dbh->do('DROP TABLE blossom_owners');
    $dbh->do('CREATE TABLE blossom_owners (wrong_column integer)');
    my $handler = sub { 1 };
    $dbh->{HandleError} = $handler;
    local $dbh->{RaiseError} = 0;
    like(dies { $storage->metadata_store->deploy_schema }, qr/pubkey/,
        'a failed index creation is reported');
    is($dbh->{HandleError}, $handler, 'the handler is restored after deployment');
    ok(!$dbh->{RaiseError}, 'the caller error mode is restored after deployment');
    $dbh->{HandleError} = undef;
};

subtest 'a callback that rolls back cannot report a successful commit' => sub {
    my $storage = storage();
    my $error = dies {
        $storage->metadata_store->with_transaction(sub {
            $storage->dbh->rollback;
            return 1;
        });
    };
    like($error, qr/PostgreSQL transaction ended/, 'the coordinator lost its transaction');
};

subtest 'the caller retains ownership of the primary connection' => sub {
    my $dbh = _test_dbh();
    my $storage = Net::Blossom::Server::Backend::Postgres->new(
        dbh => $dbh, base_url => 'https://cdn.example.test',
    );
    $storage->deploy_schema;
    my $metadata = $storage->metadata_store;
    $dbh->begin_work;
    for my $component ($storage, $metadata, $storage->blob_store) {
        like(dies { $component->deploy_schema }, qr/schema deployment requires AutoCommit/,
            ref($component) . ' refuses schema changes during caller work');
    }
    like(dies { $metadata->lock_blob('a' x 64) }, qr/metadata change requires an active transaction/,
        'manual begin_work does not authorize metadata changes');
    my $called = 0;
    like(dies { $metadata->with_transaction(sub { $called++ }) }, qr/AutoCommit/,
        'cannot nest inside caller work');
    is($called, 0, 'the nested callback was skipped');
    ok(!$dbh->{AutoCommit}, 'the caller still owns its transaction');
    $dbh->rollback;
    undef $metadata;
    undef $storage;
    is($dbh->selectrow_array('SELECT 1'), 1, 'destroying the store leaves the handle open');
    $dbh->disconnect;
    like(dies { Net::Blossom::Server::Backend::Postgres->new(
        dbh => $dbh, base_url => 'https://cdn.example.test',
    ) }, qr/active DBI handle/, 'a disconnected handle is rejected up front');
};

subtest 'caller error settings cannot hide a failed write' => sub {
    my $storage = storage();
    my $dbh = $storage->dbh;
    my $metadata = $storage->metadata_store;
    my $handler = sub { 1 };
    $dbh->{HandleError} = $handler;
    local $dbh->{RaiseError} = 0;
    my $error = dies {
        $metadata->with_transaction(sub {
            $dbh->do(q{INSERT INTO blossom_blobs VALUES ('partial', 'key', 1, 'text/plain', 1)});
            $dbh->do('INSERT INTO blossom_missing_table VALUES (1)');
        });
    };
    like($error, qr/blossom_missing_table/, 'the statement error reaches the caller');
    is(scalar $metadata->find_blob('partial'), undef, 'the earlier write rolled back');
    is($dbh->{HandleError}, $handler, 'the caller error handler is restored');
    ok(!$dbh->{RaiseError}, 'the caller error mode is restored');
    $dbh->{HandleError} = undef;
};

subtest 'SQL BEGIN on a borrowed handle is never joined or committed' => sub {
    my $storage = storage();
    my $dbh = $storage->dbh;
    $dbh->do('CREATE TEMP TABLE caller_work (id integer)');
    $dbh->do('BEGIN');
    $dbh->do('INSERT INTO caller_work VALUES (1)');
    ok($dbh->{AutoCommit}, 'DBI does not see SQL BEGIN');
    for my $class (ref($storage), ref($storage->metadata_store), ref($storage->blob_store)) {
        my %args = $class eq ref($storage) ? (base_url => 'https://cdn.example.test') : ();
        like(dies { $class->new(dbh => $dbh, %args) }, qr/idle PostgreSQL/,
            "$class rejects an occupied connection");
    }
    for my $component ($storage, $storage->metadata_store, $storage->blob_store) {
        like(dies { $component->deploy_schema }, qr/idle PostgreSQL/,
            ref($component) . ' refuses deployment inside SQL BEGIN');
    }
    my $calls = 0;
    like(dies { $storage->metadata_store->with_transaction(sub { $calls++ }) },
        qr/idle PostgreSQL/, 'rejects caller transaction before begin_work');
    is($calls, 0, 'callback never ran');
    is($dbh->pg_ping, 3, 'the caller transaction is still open');
    $dbh->do('ROLLBACK') if $dbh->pg_ping == 3;
    is($dbh->selectrow_array('SELECT count(*) FROM caller_work'), 0,
        'the caller can still roll back its own work');
};

subtest 'an aborted transaction cannot report success' => sub {
    my $storage = storage();
    my $metadata = $storage->metadata_store;
    my $error = dies {
        $metadata->with_transaction(sub {
            eval { $storage->dbh->do('SELECT 1 / 0') };
            return 'success';
        });
    };
    like($error, qr/aborted PostgreSQL transaction/, 'a caught SQL error still aborts the transaction');
    is($storage->dbh->pg_ping, 1, 'connection returned to idle');
    my @result = $metadata->with_transaction(sub { return (1, 2) });
    is_deeply(\@result, [1, 2], 'a later transaction returns its list result');
};

subtest 'server disconnect during commit does not replay the transaction' => sub {
    my $reader = storage();
    my $dbh = _test_dbh();
    my $metadata = Net::Blossom::Server::Backend::Postgres::MetadataStore->new(dbh => $dbh);

    # The deferred trigger runs inside COMMIT and only terminates its own
    # disposable session. All trigger objects disappear with that connection.
    $dbh->do('CREATE TEMP TABLE disconnect_on_commit (id integer)');
    $dbh->do(q{
        CREATE FUNCTION pg_temp.end_session() RETURNS trigger LANGUAGE plpgsql AS $$
        BEGIN
            PERFORM pg_terminate_backend(pg_backend_pid());
            RETURN NEW;
        END
        $$
    });
    $dbh->do(q{
        CREATE CONSTRAINT TRIGGER end_session AFTER INSERT ON disconnect_on_commit
        DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION pg_temp.end_session()
    });

    my $sha = sha256_hex('lost connection');
    my $calls = 0;
    my $error = dies {
        $metadata->with_transaction(sub {
            $calls++;
            $metadata->insert_blob(sha256 => $sha, storage_key => $sha,
                size => 15, type => 'text/plain', uploaded => 1725107000);
            $dbh->do('INSERT INTO disconnect_on_commit VALUES (1)');
        });
    };
    like($error, qr/commit failed/i, 'the driver reported the connection loss at commit');
    ok(!$dbh->ping, 'the server closed the writer connection');
    is($calls, 1, 'the callback was not replayed');
    is(scalar $reader->head_blob($sha), undef, 'termination before commit left no visible row');
    like(dies { $metadata->with_transaction(sub { $calls++ }) },
        qr/active DBI handle|idle PostgreSQL/, 'the broken connection is rejected');
    is($calls, 1, 'the next callback never ran');
};

subtest 'a deferred failure at commit rolls back without replay' => sub {
    my $storage = storage();
    my $metadata = $storage->metadata_store;
    my $dbh = $storage->dbh;
    $dbh->do(q{ALTER TABLE blossom_owners ALTER CONSTRAINT blossom_owners_sha256_fkey
        DEFERRABLE INITIALLY DEFERRED});
    my $calls = 0;
    my $error = dies {
        $metadata->with_transaction(sub {
            $calls++;
            $metadata->upsert_owner(pubkey => $PUBKEY, sha256 => 'b' x 64,
                type => 'text/plain', uploaded => 1725107000);
        });
    };
    like($error, qr/commit failed.*foreign key/is, 'preserves the deferred constraint error');
    is($calls, 1, 'callback ran exactly once');
    ok($dbh->{AutoCommit}, 'DBI restored AutoCommit');
    is($dbh->pg_ping, 1, 'PostgreSQL is idle');
    is($metadata->owner_count('b' x 64), 0, 'the failed write is absent');
    is(scalar $metadata->with_transaction(sub { return 42 }), 42, 'the handle remains usable');
};

subtest 'direct metadata mutation requires a transaction' => sub {
    my $storage = storage();
    my $body = 'protected metadata';
    my $sha256 = sha256_hex($body);
    Net::Blossom::Server->new(storage => $storage)->receive_blob($body);

    like(
        dies { $storage->metadata_store->delete_blob($sha256) },
        qr/metadata change requires an active transaction/,
        'metadata deletion outside with_transaction is rejected',
    );
    like(
        dies { $storage->metadata_store->lock_blob($sha256) },
        qr/metadata change requires an active transaction/,
        'advisory lock outside with_transaction is rejected',
    );
    isa_ok($storage->get_blob($sha256), 'Net::Blossom::Server::BlobResult',
        'rejected metadata deletion preserves the blob');
};

subtest 'owner insert failure rolls back imported large object' => sub {
    my $storage = storage();
    $DBH->do(q{
        CREATE OR REPLACE FUNCTION blossom_reject_owner()
        RETURNS trigger
        LANGUAGE plpgsql
        AS $$
        BEGIN
            RAISE EXCEPTION 'owner insert rejected';
        END
        $$
    });
    $DBH->do(q{
        CREATE TRIGGER blossom_reject_owner
        BEFORE INSERT ON blossom_owners
        FOR EACH ROW
        EXECUTE FUNCTION blossom_reject_owner()
    });
    my $server = Net::Blossom::Server->new(storage => $storage);
    my $before = _large_object_oids($DBH);

    like(dies { $server->receive_blob('body', pubkey => $PUBKEY) },
        qr/owner insert rejected/i,
        'database failure is preserved');
    is_deeply(_large_object_oids($DBH), $before, 'rollback leaves no orphaned large object');
    is($storage->get_blob(sha256_hex('body')), undef, 'failed blob is not visible');
};

subtest 'empty and abandoned download streams release their connections' => sub {
    my $storage = storage();
    my $empty_sha256 = sha256_hex('');
    Net::Blossom::Server->new(storage => $storage)->receive_blob('');

    my $connections = _connection_count($DBH);
    my $empty = $storage->get_blob($empty_sha256)->body;
    is(_connection_count($DBH), $connections + 1, 'empty stream owns a connection before its first read');
    is(_read_stream($empty, 2), '', 'empty large object reaches EOF');
    is(_connection_count($DBH), $connections, 'empty stream EOF releases its connection');

    my $body = 'abandoned stream body';
    my $sha256 = sha256_hex($body);
    Net::Blossom::Server->new(storage => $storage)->receive_blob($body);
    my $stream = $storage->get_blob($sha256)->body;
    my $chunk = '';
    is($stream->read($chunk, 4), 4, 'partial stream read succeeds');
    is($chunk, 'aban', 'partial stream read returns bounded bytes');
    is(_connection_count($DBH), $connections + 1, 'partial stream keeps its connection');
    ok($stream->close, 'stream closes before EOF');
    ok($stream->close, 'stream close is idempotent');
    is(_connection_count($DBH), $connections, 'early close releases its connection');
    like(dies { $stream->read($chunk, 4) }, qr/stream is closed/, 'closed stream cannot be read');

    my $abandoned = $storage->get_blob($sha256)->body;
    is(_connection_count($DBH), $connections + 1, 'second stream owns a connection');
    undef $abandoned;
    is(_connection_count($DBH), $connections, 'stream destruction releases its connection');
};

subtest 'DSN connection streams through a cloned reader' => sub {
    _reset_schema($DBH);
    my $storage = Net::Blossom::Server::Backend::Postgres->new(
        dsn           => $ENV{NET_BLOSSOM_POSTGRES_DSN},
        username      => $ENV{NET_BLOSSOM_POSTGRES_USER},
        password      => $ENV{NET_BLOSSOM_POSTGRES_PASSWORD},
        base_url      => 'https://cdn.example.test/files',
        connect_attrs => { AutoCommit => 0, PrintError => 1 },
    );
    $storage->deploy_schema;

    ok($storage->dbh->{AutoCommit}, 'backend forces AutoCommit for its primary connection');
    ok(!$storage->dbh->{PrintError}, 'backend disables DBI PrintError');

    my $body = 'DSN-backed stream';
    my $sha256 = sha256_hex($body);
    Net::Blossom::Server->new(storage => $storage)->receive_blob($body);
    is(_read_stream($storage->get_blob($sha256)->body, 4), $body,
        'cloned reader uses the DSN credentials');
};

subtest 'storage remains bound to the schema active at construction' => sub {
    _reset_schema($DBH);
    my $schema = 'Net Blossom Test';
    my $quoted_schema = $DBH->quote_identifier($schema);
    $DBH->do("DROP SCHEMA IF EXISTS $quoted_schema CASCADE");
    $DBH->do("CREATE SCHEMA $quoted_schema");
    $DBH->do("SET search_path TO $quoted_schema");

    my $storage = Net::Blossom::Server::Backend::Postgres->new(
        dbh      => $DBH,
        base_url => 'https://cdn.example.test/files',
    );
    $storage->deploy_schema;

    my $body = 'custom schema stream';
    my $sha256 = sha256_hex($body);
    Net::Blossom::Server->new(storage => $storage)
        ->receive_blob($body, pubkey => $PUBKEY);

    my ($get_error, $result);
    $get_error = dies { $result = $storage->get_blob($sha256) };
    is($get_error, undef, 'cloned reader uses the captured schema');
    isa_ok($result, 'Net::Blossom::Server::BlobResult');
    is(_read_stream($result->body, 4), $body, 'cloned reader streams from the captured schema')
        if defined $result;

    $DBH->do('SET search_path TO public');
    isa_ok($storage->head_blob($sha256), 'Net::Blossom::BlobDescriptor',
        'metadata lookup uses the captured schema');
    is(scalar @{$storage->list_blobs($PUBKEY)}, 1,
        'owner listing uses the captured schema');
    ok($storage->delete_blob($sha256, pubkey => $PUBKEY),
        'deletion uses the captured schema');

    $DBH->do("DROP SCHEMA $quoted_schema CASCADE");
};

subtest 'post-commit temp cleanup failure does not fail committed upload' => sub {
    my $storage = storage();
    my $body = "cleanup failure after commit\n";
    my $sha256 = sha256_hex($body);
    my $cleanup_calls = 0;

    {
        no warnings 'redefine';
        local *Net::Blossom::Server::Backend::Postgres::_Upload::_cleanup = sub {
            $cleanup_calls++;
            die "cleanup failed\n";
        };

        my $result = Net::Blossom::Server->new(storage => $storage)
            ->receive_blob($body, pubkey => $PUBKEY);
        isa_ok($result, 'Net::Blossom::Server::UploadResult', 'upload result');
    }

    ok($cleanup_calls, 'cleanup was attempted');
    isa_ok($storage->head_blob($sha256), 'Net::Blossom::BlobDescriptor', 'committed blob remains visible');
};

done_testing;

sub _test_dbh {
    my %attrs = @_;
    my $dsn = $ENV{NET_BLOSSOM_POSTGRES_DSN}
        or plan skip_all => 'NET_BLOSSOM_POSTGRES_DSN is not set';

    eval 'use DBI (); use DBD::Pg (); 1'
        or die $@;

    return DBI->connect(
        $dsn,
        $ENV{NET_BLOSSOM_POSTGRES_USER},
        $ENV{NET_BLOSSOM_POSTGRES_PASSWORD},
        {
            AutoCommit    => 1,
            RaiseError    => 1,
            PrintError    => 0,
            pg_enable_utf8 => 0,
            %attrs,
        },
    );
}

sub _reset_schema {
    my ($dbh) = @_;
    $dbh->do('SET search_path TO public');
    $dbh->do('DROP TABLE IF EXISTS blossom_owners');
    $dbh->do('DROP TABLE IF EXISTS blossom_blobs');
    $dbh->do('DROP TABLE IF EXISTS blossom_blob_data');
    $dbh->do('DROP FUNCTION IF EXISTS blossom_reject_owner()');
    $dbh->do('SELECT lo_unlink(oid) FROM pg_largeobject_metadata');
    return;
}

sub _large_object_oids {
    my ($dbh) = @_;
    return [map { 0 + $_->[0] } @{$dbh->selectall_arrayref(
        'SELECT oid FROM pg_largeobject_metadata ORDER BY oid'
    )}];
}

sub _connection_count {
    my ($dbh) = @_;
    my ($count) = $dbh->selectrow_array(q{
        SELECT COUNT(*)
          FROM pg_stat_activity
         WHERE datname = current_database()
           AND usename = current_user
           AND backend_type = 'client backend'
    });
    return 0 + $count;
}

sub _read_stream {
    my ($stream, $read_size) = @_;
    my $body = '';

    while (1) {
        my $chunk = '';
        my $read = $stream->read($chunk, $read_size);
        die "stream read failed\n" unless defined $read;
        last if $read == 0;
        cmp_ok(length($chunk), '<=', $read_size, 'stream read stays within requested size');
        $body .= $chunk;
    }

    return $body;
}
