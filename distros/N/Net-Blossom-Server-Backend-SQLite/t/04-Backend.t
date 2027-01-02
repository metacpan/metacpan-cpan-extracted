use strictures 2;

use DBI ();
use DBD::SQLite::Constants qw(SQLITE_DENY SQLITE_OK SQLITE_TRANSACTION);
use Digest::SHA qw(sha256_hex);
use File::Temp qw(tempdir);
use Test::More;

use Net::Blossom::Server;
use Net::Blossom::Server::Backend::SQLite;
use Net::Blossom::Server::Backend::SQLite::BlobStore;

my $PUBKEY = '79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798';

sub dies(&) {
    my ($code) = @_;
    my $ok = eval { $code->(); 1 };
    return $ok ? undef : $@;
}

sub storage {
    my $dir = tempdir(CLEANUP => 1);
    my $storage = Net::Blossom::Server::Backend::SQLite->new(
        database => "$dir/blossom.sqlite",
        base_url => 'https://cdn.example.test/files',
    );
    $storage->deploy_schema;
    return $storage;
}

subtest 'blob descriptors use base URL and SQLite metadata' => sub {
    my $storage = storage();
    my $server = Net::Blossom::Server->new(storage => $storage, clock => sub { 1725107000 });
    my $body = "sqlite backend blob\n";
    my $sha256 = sha256_hex($body);

    my $upload = $server->receive_blob($body, type => 'text/plain', pubkey => $PUBKEY);
    is($upload->descriptor->url, "https://cdn.example.test/files/$sha256", 'upload descriptor URL');

    my $head = $storage->head_blob($sha256);
    isa_ok($head, 'Net::Blossom::BlobDescriptor');
    is($head->url, "https://cdn.example.test/files/$sha256", 'head descriptor URL');
    is($head->type, 'text/plain', 'head descriptor type');

    my $result = $storage->get_blob($sha256);
    isa_ok($result, 'Net::Blossom::Server::BlobResult');
    is($result->body, $body, 'get_blob returns stored bytes');

    is(
        $storage->get_blob_range($sha256, offset => 7, length => 7),
        'backend',
        'backend range retrieval returns requested bytes',
    );
};

subtest 'binary ranges use byte offsets' => sub {
    my $storage = storage();
    my $body = pack 'C*', 0xc3, 0xa9, 0x41;
    my $sha256 = sha256_hex($body);

    Net::Blossom::Server->new(storage => $storage)->receive_blob($body);

    is(
        $storage->dbh->selectrow_array(
            q{SELECT typeof(body) FROM blossom_blob_data WHERE storage_key = ?},
            undef,
            $sha256,
        ),
        'blob',
        'uploaded bytes are stored as a SQLite BLOB',
    );
    is(
        unpack('H*', $storage->get_blob_range($sha256, offset => 1, length => 1)),
        'a9',
        'range offsets count bytes rather than UTF-8 characters',
    );
};

subtest 'blob store retrieves ranges inside SQLite' => sub {
    my $dbh = Local::RangeDBH->new(body => 'backend');
    my $store = Net::Blossom::Server::Backend::SQLite::BlobStore->new(
        dbh => $dbh,
    );

    is(
        $store->get_blob_range('storage-key', offset => 7, length => 7, size => 20),
        'backend',
        'blob store returns the database range result',
    );
    like(
        $dbh->{select_calls}[0][0],
        qr/SELECT substr\(CAST\(body AS BLOB\), \?, \?\)/,
        'blob store asks SQLite for a BLOB substring',
    );
    is_deeply(
        [@{$dbh->{select_calls}[0]}[2 .. 4]],
        [8, 7, 'storage-key'],
        'SQLite receives one-based offset, length, and storage key',
    );
};

subtest 'duplicate owner uploads stay unique and update list metadata' => sub {
    my $storage = storage();
    my $body = "same owner duplicate\n";
    my $sha256 = sha256_hex($body);

    Net::Blossom::Server->new(storage => $storage, clock => sub { 1725107000 })
        ->receive_blob($body, type => 'text/plain', pubkey => $PUBKEY);
    my $second = Net::Blossom::Server->new(storage => $storage, clock => sub { 1725107100 })
        ->receive_blob($body, type => 'application/octet-stream', pubkey => $PUBKEY);

    is($second->created, 0, 'duplicate bytes are not stored again');
    is($second->descriptor->type, 'application/octet-stream', 'duplicate result uses current upload type');

    my $listed = $storage->list_blobs($PUBKEY, limit => 10);
    is(scalar @$listed, 1, 'owner sees one descriptor for duplicate hash');
    is($listed->[0]->sha256, $sha256, 'listed duplicate hash');
    is($listed->[0]->type, 'application/octet-stream', 'owner list metadata was updated');
    is($listed->[0]->uploaded, 1725107100, 'owner list uploaded time was updated');
    is(
        $storage->dbh->selectrow_array(
            q{SELECT COUNT(*) FROM blossom_blob_data WHERE storage_key = ?},
            undef,
            $sha256,
        ),
        1,
        'duplicate upload keeps one physical blob row',
    );
};

subtest 'empty and binary bodies remain distinguishable from missing blobs' => sub {
    my $storage = storage();
    my $server = Net::Blossom::Server->new(storage => $storage);
    my $binary = "binary\0body";

    $server->receive_blob($binary);
    $server->receive_blob('');

    is($storage->get_blob(sha256_hex($binary))->body, $binary,
        'binary body round trips unchanged');
    is($storage->get_blob(sha256_hex(''))->body, '',
        'empty body is returned as an empty scalar');
    is($storage->get_blob('f' x 64), undef,
        'missing blob remains undef');
};

subtest 'anonymous blobs can be deleted without owner scope' => sub {
    my $storage = storage();
    my $body = "anonymous blob\n";
    my $sha256 = sha256_hex($body);

    Net::Blossom::Server->new(storage => $storage, clock => sub { 1725107000 })
        ->receive_blob($body, type => 'text/plain');

    isa_ok($storage->get_blob($sha256), 'Net::Blossom::Server::BlobResult', 'anonymous blob stored');
    ok(!$storage->delete_blob($sha256, pubkey => $PUBKEY), 'owner-scoped delete does not remove anonymous blob');
    ok($storage->delete_blob($sha256), 'unscoped delete removes anonymous blob');
    is($storage->get_blob($sha256), undef, 'anonymous blob removed');
};

subtest 'direct blob preparation requires a metadata transaction' => sub {
    my $storage = storage();
    my $upload = $storage->blob_store->begin_upload;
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
        $storage->dbh->selectrow_array(q{SELECT COUNT(*) FROM blossom_blob_data}),
        0,
        'rejected preparation leaves no blob-data row',
    );
    ok($upload->abort, 'rejected preparation can be aborted');
};

subtest 'direct blob deletion requires a metadata transaction' => sub {
    my $storage = storage();
    my $body = 'coordinated body';
    my $sha256 = sha256_hex($body);
    Net::Blossom::Server->new(storage => $storage)->receive_blob($body);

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
    my $result = $storage->get_blob($sha256);
    isa_ok($result, 'Net::Blossom::Server::BlobResult',
        'rejected deletion preserves metadata');
    is(defined $result ? $result->body : undef, $body,
        'rejected deletion preserves bytes');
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

subtest 'a Unicode-enabled caller connection preserves binary uploads' => sub {
    my $dbh = DBI->connect('dbi:SQLite:dbname=:memory:', '', '', {
        RaiseError => 1, PrintError => 0, sqlite_unicode => 1,
    });
    my $storage = Net::Blossom::Server::Backend::SQLite->new(
        dbh => $dbh, base_url => 'https://cdn.example.test',
    );
    $storage->deploy_schema;
    my $bytes = pack 'C*', 0xff, 0x00, 0xc3, 0xa9;
    my $sha256 = sha256_hex($bytes);
    Net::Blossom::Server->new(storage => $storage)->receive_blob($bytes);
    is($storage->get_blob($sha256)->body, $bytes, 'bytes match the uploaded hash');
    is($storage->get_blob_range($sha256, offset => 1, length => 2), substr($bytes, 1, 2),
        'range boundaries count the original bytes');
    is($dbh->selectrow_array(q{SELECT CAST(x'C3A9' AS TEXT)}), "\x{e9}",
        'the caller keeps Unicode text handling');
};

subtest 'the caller retains ownership of the primary connection' => sub {
    my $dbh = DBI->connect('dbi:SQLite:dbname=:memory:', '', '', { RaiseError => 1, PrintError => 0 });
    my $storage = Net::Blossom::Server::Backend::SQLite->new(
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
    like(dies { Net::Blossom::Server::Backend::SQLite->new(
        dbh => $dbh, base_url => 'https://cdn.example.test',
    ) }, qr/active DBI handle/, 'a disconnected handle is rejected up front');
};

subtest 'reject incompatible SQLite handles before configuring them' => sub {
    for my $setting (qw(HandleSetErr count_changes)) {
        my $dbh = DBI->connect('dbi:SQLite:dbname=:memory:', '', '', { RaiseError => 0, PrintError => 1 });
        if ($setting eq 'HandleSetErr') {
            $dbh->{HandleSetErr} = sub { 1 };
        }
        else {
            $dbh->do('PRAGMA count_changes = ON');
        }
        for my $class (qw(
            Net::Blossom::Server::Backend::SQLite
            Net::Blossom::Server::Backend::SQLite::MetadataStore
            Net::Blossom::Server::Backend::SQLite::BlobStore
        )) {
            my %args = (dbh => $dbh);
            $args{base_url} = 'https://cdn.example.test' if $class =~ /::SQLite$/;
            like(dies { $class->new(%args) }, qr/$setting/, "$class rejects $setting");
        }
        ok(!$dbh->{RaiseError} && $dbh->{PrintError}, 'rejection preserves caller error settings');
    }
};

subtest 'HandleSetErr cannot turn a rejected owner into a partial upload' => sub {
    my $storage = storage();
    my $dbh = $storage->dbh;
    my $server = Net::Blossom::Server->new(storage => $storage);
    $dbh->do(q{
        CREATE TRIGGER reject_owner BEFORE INSERT ON blossom_owners
        BEGIN SELECT RAISE(ABORT, 'owner refused'); END
    });
    my $handler = sub { 1 };
    $dbh->{HandleSetErr} = $handler;
    like(dies { $storage->deploy_schema }, qr/HandleSetErr/, 'deployment refuses the handler');
    like(dies { $server->receive_blob('a', pubkey => $PUBKEY) }, qr/HandleSetErr/,
        'upload refuses the handler before writing');
    is($dbh->{HandleSetErr}, $handler, 'the caller retains the handler');
    $dbh->{HandleSetErr} = undef;
    like(dies { $server->receive_blob('a', pubkey => $PUBKEY) }, qr/owner refused/,
        'without the handler the owner error propagates');
    for my $table (qw(blossom_blob_data blossom_blobs blossom_owners)) {
        is($dbh->selectrow_array("SELECT count(*) FROM $table"), 0, "no partial write to $table");
    }
    ok($dbh->{AutoCommit} && $dbh->sqlite_get_autocommit, 'handle remains idle');
};

subtest 'count_changes cannot misreport an upload or duplicate owner' => sub {
    my $storage = storage();
    my $dbh = $storage->dbh;
    my $server = Net::Blossom::Server->new(storage => $storage);
    $dbh->do('PRAGMA count_changes = ON');
    like(dies { $storage->deploy_schema }, qr/count_changes/, 'deployment refuses count_changes');
    like(dies { $server->receive_blob('a', pubkey => $PUBKEY) }, qr/count_changes/,
        'refuse to report a fresh upload as a duplicate');
    is($dbh->selectrow_array('PRAGMA count_changes'), 1, 'caller pragma unchanged');
    is($dbh->selectrow_array('SELECT count(*) FROM blossom_blobs'), 0, 'no blob committed');
    $dbh->do('PRAGMA count_changes = OFF');
    ok($server->receive_blob('a', pubkey => $PUBKEY)->created, 'first upload creates a blob');
    $dbh->do('PRAGMA count_changes = ON');
    like(dies { $server->receive_blob('a', pubkey => $PUBKEY) }, qr/count_changes/,
        'duplicate upload fails before a spurious owner insert');
    $dbh->do('PRAGMA count_changes = OFF');
    ok(!$server->receive_blob('a', pubkey => $PUBKEY)->created, 'duplicate succeeds on reuse');
    is($dbh->selectrow_array('SELECT count(*) FROM blossom_owners'), 1, 'single owner remains');
};

subtest 'a missing count_changes result cannot authorize a transaction' => sub {
    my $storage = storage();
    my $dbh = $storage->dbh;
    my $called = 0;
    local $dbh->{Callbacks} = {
        selectrow_array => sub {
            undef $_ if $_[1] =~ /PRAGMA count_changes/i;
            return;
        },
    };
    like(dies { $storage->metadata_store->with_transaction(sub { ++$called }) },
        qr/count_changes/, 'refuse an unknown pragma state');
    is($called, 0, 'callback skipped');
};

subtest 'settings changed inside a managed callback are checked before writes' => sub {
    my $storage = storage();
    my $dbh = $storage->dbh;
    my $metadata = $storage->metadata_store;
    like(dies {
        $metadata->with_transaction(sub {
            $dbh->{HandleSetErr} = sub { 1 };
            $metadata->delete_owner('a' x 64, $PUBKEY);
        });
    }, qr/HandleSetErr/, 'metadata change refuses a new error handler');
    $dbh->{HandleSetErr} = undef;
    like(dies {
        $metadata->with_transaction(sub {
            $dbh->do('PRAGMA count_changes = ON');
            $storage->blob_store->delete_blob('a' x 64);
        });
    }, qr/count_changes/, 'blob change refuses changed row counts');
    $dbh->do('PRAGMA count_changes = OFF');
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

subtest 'standalone metadata enforces ownership references' => sub {
    my $dbh = DBI->connect('dbi:SQLite:dbname=:memory:', '', '', { RaiseError => 1, PrintError => 0 });
    $dbh->do('PRAGMA foreign_keys = OFF');
    my $metadata = Net::Blossom::Server::Backend::SQLite::MetadataStore->new(dbh => $dbh);
    $metadata->deploy_schema;
    my $error = dies {
        $metadata->with_transaction(sub {
            $metadata->upsert_owner(pubkey => $PUBKEY, sha256 => 'd' x 64,
                type => 'text/plain', uploaded => 1725107000);
        });
    };
    like($error, qr/foreign key/i, 'rejects ownership of a missing blob');
    is($metadata->owner_count('d' x 64), 0, 'no orphaned owner');
};

subtest 'an automatic rollback cannot report success' => sub {
    my $storage = storage();
    my $metadata = $storage->metadata_store;
    my $dbh = $storage->dbh;
    $dbh->do('CREATE TEMP TABLE unique_ids (id INTEGER PRIMARY KEY)');
    my $error = dies {
        $metadata->with_transaction(sub {
            $dbh->do('INSERT INTO unique_ids VALUES (1)');
            eval { $dbh->do('INSERT OR ROLLBACK INTO unique_ids VALUES (1)') };
            return 'success';
        });
    };
    like($error, qr/SQLite transaction ended/, 'reports automatic rollback after a caught error');
    ok($dbh->{AutoCommit} && $dbh->sqlite_get_autocommit, 'the connection is idle');
    is(scalar $metadata->with_transaction(sub { return 42 }), 42, 'an empty transaction succeeds');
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
        'blob lock outside with_transaction is rejected',
    );
    my $result = $storage->get_blob($sha256);
    isa_ok($result, 'Net::Blossom::Server::BlobResult',
        'rejected metadata deletion preserves the blob');
    is(defined $result ? $result->body : undef, $body,
        'rejected metadata deletion preserves bytes');
};

subtest 'upload preserves a missing-schema error' => sub {
    my $dir = tempdir(CLEANUP => 1);
    my $storage = Net::Blossom::Server::Backend::SQLite->new(
        database => "$dir/missing-schema.sqlite",
        base_url => 'https://cdn.example.test/files',
    );
    my $server = Net::Blossom::Server->new(storage => $storage);

    like(dies { $server->receive_blob('body', pubkey => $PUBKEY) },
        qr/blossom_blobs|no such table/i,
        'database failure is preserved');
};

subtest 'a failed commit cannot leak into a later upload' => sub {
    my $storage = storage();
    my $server = Net::Blossom::Server->new(storage => $storage);
    my $dbh = $storage->dbh;
    $dbh->do('PRAGMA journal_mode = DELETE');
    $dbh->sqlite_busy_timeout(10);

    # A shared reader lock permits the writes but blocks COMMIT.
    my $reader = $dbh->clone;
    $reader->do('BEGIN DEFERRED');
    $reader->selectrow_array('SELECT count(*) FROM blossom_blobs');
    my $error = dies { $server->receive_blob('first', pubkey => $PUBKEY) };
    $reader->do('ROLLBACK');

    like($error, qr/commit failed.*locked/i, 'the original commit error reaches the caller');
    ok($dbh->{AutoCommit}, 'DBI is back in autocommit mode');
    ok($dbh->sqlite_get_autocommit, 'SQLite has ended the transaction');

    my $upload = $server->receive_blob('second', pubkey => $PUBKEY);
    ok($upload->created, 'the same handle accepts a new upload');
    my $second = sha256_hex('second');
    is_deeply($reader->selectcol_arrayref('SELECT storage_key FROM blossom_blob_data'),
        [$second], 'only the second payload was committed');
    is_deeply($reader->selectcol_arrayref('SELECT sha256 FROM blossom_blobs'),
        [$second], 'only the second descriptor was committed');
    is_deeply($reader->selectall_arrayref('SELECT pubkey, sha256 FROM blossom_owners'),
        [[$PUBKEY, $second]], 'only the second ownership record was committed');
};

subtest 'a deferred constraint failure leaves the metadata handle reusable' => sub {
    my $storage = storage();
    my $dbh = $storage->dbh;
    my $metadata = $storage->metadata_store;
    my $calls = 0;
    my $error = dies {
        $metadata->with_transaction(sub {
            $calls++;
            $dbh->do('PRAGMA defer_foreign_keys = ON');
            $metadata->upsert_owner(pubkey => $PUBKEY, sha256 => 'b' x 64,
                type => 'text/plain', uploaded => 1725107000);
        });
    };
    like($error, qr/commit failed.*foreign key/i, 'deferred constraint fails at commit');
    is($calls, 1, 'the callback is never replayed');
    ok($dbh->sqlite_get_autocommit, 'no transaction remains open');
    is($metadata->owner_count('b' x 64), 0, 'the failed owner change was rolled back');
    my @result = eval { $metadata->with_transaction(sub { return (1, 2) }) };
    is_deeply(\@result, [1, 2],
        'a later transaction returns its list result');
};

subtest 'an unsuccessful rollback cannot be committed by a later transaction' => sub {
    my $storage = storage();
    my $dbh = $storage->dbh;
    my $metadata = $storage->metadata_store;
    my $denied = 0;
    $dbh->sqlite_set_authorizer(sub {
        if ($_[0] == SQLITE_TRANSACTION && $_[1] eq 'ROLLBACK') {
            $denied++;
            return SQLITE_DENY;
        }
        return SQLITE_OK;
    });
    my $error = dies {
        $metadata->with_transaction(sub {
            $dbh->do('PRAGMA defer_foreign_keys = ON');
            $metadata->upsert_owner(pubkey => $PUBKEY, sha256 => 'c' x 64,
                type => 'text/plain', uploaded => 1725107000);
        });
    };
    $dbh->sqlite_set_authorizer(undef);
    is($denied, 1, 'SQLite denied the rollback attempt');
    like($error, qr/commit failed.*foreign key/i, 'rollback failure preserves the commit error');
    my $called = 0;
    like(dies { $metadata->with_transaction(sub { $called++ }) },
        qr/active SQLite transaction/, 'the handle must be recovered before reuse');
    is($called, 0, 'a new callback cannot join the failed transaction');
    for my $component ($storage, $metadata, $storage->blob_store) {
        my $class = ref($component);
        my %args = $component == $storage ? (base_url => 'https://cdn.example.test') : ();
        like(dies { $class->new(dbh => $dbh, %args) }, qr/active SQLite transaction/,
            "$class rejects a pending transaction");
        like(dies { $component->deploy_schema }, qr/active SQLite transaction/,
            "$class refuses deployment on a pending transaction");
    }
    $dbh->do('ROLLBACK') unless $dbh->sqlite_get_autocommit;
};

subtest 'upload rejects a handle changed to manual transaction mode' => sub {
    my $storage = storage();
    my $server = Net::Blossom::Server->new(storage => $storage);
    $storage->dbh->{AutoCommit} = 0;

    like(dies { $server->receive_blob('body', pubkey => $PUBKEY) },
        qr/dbh must have AutoCommit enabled/,
        'manual transaction mode is rejected before upload');

    $storage->dbh->rollback;
    $storage->dbh->{AutoCommit} = 1;
};

subtest 'post-commit temp cleanup failure does not fail committed upload' => sub {
    my $storage = storage();
    my $body = "cleanup failure after commit\n";
    my $sha256 = sha256_hex($body);
    my $cleanup_calls = 0;

    {
        no warnings 'redefine';
        local *Net::Blossom::Server::Backend::SQLite::_Upload::_cleanup = sub {
            $cleanup_calls++;
            die "cleanup failed\n";
        };

        my $result = Net::Blossom::Server->new(storage => $storage)
            ->receive_blob($body, pubkey => $PUBKEY);
        isa_ok($result, 'Net::Blossom::Server::UploadResult', 'upload result');
    }

    ok($cleanup_calls, 'cleanup was attempted');
    isa_ok($storage->get_blob($sha256), 'Net::Blossom::Server::BlobResult', 'committed blob remains visible');
};

done_testing;

{
    package Local::RangeDBH;

    sub sqlite_get_autocommit { 1 }

    use Class::Tiny qw(body), {
        Active      => 1,
        AutoCommit  => 1,
        RaiseError  => 1,
        PrintError  => 0,
        Driver      => sub { {Name => 'SQLite'} },
        select_calls => sub { [] },
    };

    sub BUILD {
        my ($self) = @_;
        $self->Active;
        $self->AutoCommit;
        $self->RaiseError;
        $self->PrintError;
        $self->Driver;
        $self->select_calls;
        return;
    }

    sub selectrow_array {
        my ($self, @args) = @_;
        return 0 if $args[0] eq 'PRAGMA count_changes';
        push @{$self->{select_calls}}, \@args;
        return $self->body;
    }

    sub do {
        return 1;
    }
}
