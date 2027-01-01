# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DateTime;
use DBIx::QuickORM;
use DBIx::QuickORM::Connection;
use DBIx::QuickORM::Test;
use DBIx::QuickORM::Value qw/sql binary/;

# insert_many sends batches of plain values through _run_plain and anything holding a marker, or a column with bind
# attributes, through _batches and execute(). These tests check which path a call takes, and that both store and return
# exactly what row-at-a-time insert() does.

my %AUTO_PK = (
    PostgreSQL => 'SERIAL PRIMARY KEY',
    MySQL      => 'INTEGER AUTO_INCREMENT PRIMARY KEY',
    MariaDB    => 'INTEGER AUTO_INCREMENT PRIMARY KEY',
    SQLite     => 'INTEGER PRIMARY KEY AUTOINCREMENT',
    DuckDB     => "INTEGER PRIMARY KEY DEFAULT nextval(SEQ)",
);
my %BINARY = (PostgreSQL => 'BYTEA', MySQL => 'VARBINARY(16)', MariaDB => 'VARBINARY(16)', SQLite => 'BLOB', DuckDB => 'BLOB');
# MySQL-family TIMESTAMP is an instant, and with explicit_defaults_for_timestamp off (MariaDB before 10.10) the first one
# turns NULL into the current time.
my %TIMESTAMP = (MySQL => 'DATETIME', MariaDB => 'DATETIME');

sub build_schema {
    my ($dbh, $family) = @_;
    for my $table (qw/many one/) {
        my $pk = $AUTO_PK{$family};
        if ($family eq 'DuckDB') {
            $dbh->do("CREATE SEQUENCE ${table}_seq");
            $pk =~ s/SEQ/'${table}_seq'/;
        }
        $dbh->do("CREATE TABLE $table (id $pk, name VARCHAR(40) NOT NULL, qty INTEGER, made " . ($TIMESTAMP{$family} // 'TIMESTAMP') . ", doc TEXT, blob_val $BINARY{$family})");
    }
    $dbh->do("CREATE TABLE uu (key_uuid VARCHAR(36) NOT NULL PRIMARY KEY, name VARCHAR(20))");
    $dbh->do("CREATE TABLE named (key_uuid VARCHAR(36) NOT NULL PRIMARY KEY, name VARCHAR(20) NOT NULL UNIQUE)");
    $dbh->do("CREATE TABLE plain3 (a INTEGER NOT NULL PRIMARY KEY, b VARCHAR(20), c INTEGER)");
    $dbh->do("CREATE TABLE cpk (z_key VARCHAR(36) NOT NULL, a_key VARCHAR(36) NOT NULL, name VARCHAR(20), PRIMARY KEY (z_key, a_key))");
    $dbh->do("CREATE TABLE fmt (id INTEGER NOT NULL PRIMARY KEY, doc VARCHAR(40))");
    $dbh->do("CREATE TABLE nopk (msg VARCHAR(20))");
    $dbh->do("CREATE TABLE arr (id INTEGER NOT NULL PRIMARY KEY, tags TEXT[])") if $family eq 'PostgreSQL';
}

# A key type whose values count up, so the order keys are made in shows.
{

    package My::Test::SeqKey;
    use parent -norequire, 'DBIx::QuickORM::Type::UUID';
    my $n = 0;
    sub generate_key_value { sprintf '00000000-0000-4000-8000-%012d', ++$n }
}

# A key type whose deflate always croaks, to show which value deflates first.
{

    package My::Test::BadKey;
    use parent -norequire, 'My::Test::SeqKey';
    sub is_inflated { 1 }
    sub deflate     { die "bad key deflate\n" }
}

# A key type whose generator reads with while (<$fh>), which assigns $_.
{

    package My::Test::ReadKey;
    use parent -norequire, 'DBIx::QuickORM::Type::UUID';
    my $k = 0;

    sub generate_key_value {
        my $text = sprintf "00000000-0000-4000-8000-%012d\n", ++$k;
        open(my $fh, '<', \$text) or die "Could not open the key: $!";
        my $got;
        while (<$fh>) { chomp; $got = $_ }
        return $got;
    }
}

# A type that assigns to $_ without local, as while (<$fh>) does.
{

    package My::Test::TopicType;
    use parent -norequire, 'DBIx::QuickORM::Type::JSON';
    sub is_inflated { $_ = $_[1];     return 1 }
    sub deflate     { $_ = "<$_[1]>"; return $_ }
}

# A key type that assigns to $_ in the same way.
{

    package My::Test::TopicKey;
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';
    sub inflate             { $_[1] }
    sub deflate             { $_[1] }
    sub canonical_key_value { $_ = lc $_[1]; return $_ }
}
require DBIx::QuickORM::Type::JSON;
require DBIx::QuickORM::Type::UUID;

# Counts the statements each path sends (the whole subtest, so it also sees begin/commit through execute() where it applies).
sub counting {
    my ($code) = @_;
    my %n      = (plain => 0, run => 0);
    my $plain  = mock 'DBIx::QuickORM::Connection' => (around => [_run_plain => sub { my $orig = shift; $n{plain}++;                      $orig->(@_) }]);
    my $run    = mock 'DBIx::QuickORM::Connection' => (around => [execute    => sub { my $orig = shift; $n{run}++ if $_[2] =~ m/^INSERT/; $orig->(@_) }]);
    $code->();
    return \%n;
}

do_for_all_dbs {
    my ($db, $set) = @_;
    my $family = $set->{family};

    # These tests pack statements by the bind limit alone. The servers' 1 MB packet would split them by size too.
    $db->connect->do('SET GLOBAL max_allowed_packet = 67108864') if $family eq 'MySQL' || $family eq 'MariaDB';

    my $dbh = $db->connect;
    build_schema($dbh, $family);

    my $orm     = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, types => {many => {doc => 'JSON'}, one => {doc => 'JSON'}});
    my $ret     = $orm->connection->dialect->supports_returning_insert;
    my $stored  = sub { $dbh->selectall_arrayref("SELECT name, qty, made, doc FROM $_[0] ORDER BY name") };
    my $made_dt = DateTime->new(year => 2026, month => 3, day => 4, hour => 5, minute => 6, second => 7);
    my $wipe    = sub { $dbh->do("DELETE FROM $_") for qw/many one uu plain3 cpk fmt nopk/; $orm->clear_cache };

    # The counts for this many plain statements. On DuckDB they go through execute(), as text has bind attributes there.
    my $plain = sub { my ($count) = @_; $family eq 'DuckDB' ? {plain => 0, run => $count} : {plain => $count, run => 0} };

    subtest plain_path => sub {
        $wipe->();
        my @rows = (
            {name => 'a',       qty => 1,     made => '2026-01-02 03:04:05', doc => {k => [1, 2]}},
            {name => 'b',       qty => undef, made => $made_dt,              doc => undef},
            {name => "caf\xe9", qty => 3,     made => undef,                 doc => {u => "\x{263a}"}},
        );
        my $n = counting(sub {
            $orm->insert_many(
                many => [
                    map {
                        { %$_ }
                    } @rows
                ]
            );
        });
        is($n, $plain->(1), "Plain values, typed ones included, go out through _run_plain in one statement");
        $orm->insert(one => {%$_}) for @rows;
        is($stored->('many'), $stored->('one'), "and store what insert() stores, row by row");
    };

    subtest one_execute => sub {
        return pass("DuckDB's text fields have bind attributes") if $family eq 'DuckDB';
        $wipe->();
        my (@events, @executed);
        local $dbh->{Callbacks} = {
            ChildCallbacks => {
                bind_param => sub { push @events => 'bind';    return },
                execute    => sub { push @events => 'execute'; push @executed => [@_[1 .. $#_]]; return },
            },
        };
        $orm->insert_many(plain3 => [{a => 1, b => 'x', c => 2}, {a => 3, b => 'y', c => 4}]);
        is($events[0], 'execute',                "A plain batch binds nothing one value at a time before it executes (a driver may bind inside execute)");
        is(\@executed, [[1, 'x', 2, 3, 'y', 4]], "and executes once with its values in column order");
    };

    subtest raw_array => sub {
        return pass("Only PostgreSQL binds an array") unless $family eq 'PostgreSQL';
        my $n = counting(sub { $orm->insert_many(arr => [{id => 1, tags => ['a', 'b']}, {id => 2, tags => ['c']}], raw => 1) });
        is($n,                                                               $plain->(1),                   "A raw array is an ordinary bind, so its rows stay on the plain path");
        is($dbh->selectall_arrayref("SELECT id, tags FROM arr ORDER BY id"), [[1, ['a', 'b']], [2, ['c']]], "and the arrays arrive");
    };

    subtest marker_fallback => sub {
        $wipe->();
        my @rows = ({name => 'm1', qty => 1, doc => {a => 1}}, {name => 'm2', qty => sql('2 + 3'), doc => {b => 2}});
        my $n    = counting(sub {
            $orm->insert_many(
                many => [
                    map {
                        { %$_ }
                    } @rows
                ]
            );
        });
        is($n,                                                                   {plain => 0, run => 1}, "A batch holding a sql() marker makes one statement, on the per-value path");
        is($dbh->selectall_arrayref("SELECT name, qty FROM many ORDER BY name"), [['m1', 1], ['m2', 5]], "with the marker inlined");
    };

    subtest binary_marker => sub {
        $wipe->();
        my $n = counting(sub { $orm->insert_many(plain3 => [{a => 1, b => binary('xy'), c => 1}, {a => 2, b => 'z', c => 2}]) });
        is($n,                                                   {plain => 0, run => 1}, "A binary() marker keeps its statement on the per-value path, which binds it as binary");
        is($dbh->selectrow_array("SELECT COUNT(*) FROM plain3"), 2,                      "and both rows arrive");
    };

    subtest binary_fallback => sub {
        $wipe->();
        my $bytes = join '' => map { chr } 0, 255, 1, 254;
        my $n     = counting(sub { $orm->insert_many(many => [{name => 'b1', blob_val => $bytes}, {name => 'b2', blob_val => undef}]) });
        is($n, {plain => 0, run => 1}, "A column with bind attributes (a binary field) takes the per-value path");
        my ($got) = $dbh->selectrow_array("SELECT blob_val FROM many WHERE name = 'b1'");
        is($got, $bytes, "and its bytes arrive intact");
    };

    subtest rows_returned => sub {
        $wipe->();
        my @rows = map { {a => $_, b => "v$_", c => $_ * 2} } 1 .. 3;
        my $got  = $orm->insert_many(
            plain3 => [
                map {
                    { %$_ }
                } @rows
            ]
        );
        is([map { $_->{a} } @$got], [1, 2, 3], "Rows come back in order, keyed (given keys on databases without RETURNING)");
        if ($ret) {
            is(
                $got, [
                    map {
                        { %$_ }
                    } @rows
                ],
                "with every written field read back where the database returns rows"
            );
        }
        is($orm->refresh_row(plain3 => {a => 2}, db => 0), $got->[1], "and are now the cached copies");
    };

    subtest batches => sub {
        $wipe->();
        my $limit = $orm->connection->dialect->bind_limit;
        my $per   = int($limit / 3);
        my $total = $per * 2 + 5;
        my $n     = counting(sub {
            is($orm->insert_many(plain3 => [map { {a => $_, b => "v$_", c => $_} } 1 .. $total], count => 1), $total, "count over several batches");
        });
        is($n,                                                   $plain->(3), "Plain rows are packed $per to a batch, as many as the bind limit allows");
        is($dbh->selectrow_array("SELECT COUNT(*) FROM plain3"), $total,      "and every row went in");
        my $got = $orm->insert_many(plain3 => [map { {a => $total + $_, b => "w$_", c => 0} } 1 .. $per + 1]);
        is(scalar(@$got), $per + 1, "Rows come back across batches too");

        $wipe->();
        my @rows = map { {a => $_, b => "v$_", c => $_} } 1 .. $per + 2;
        $rows[-1]->{c} = sql('40 + 2');
        $n = counting(sub { $orm->insert_many(plain3 => \@rows, count => 1) });
        is($n,                                                                      $family eq 'DuckDB' ? {plain => 0, run => 2} : {plain => 1, run => 1}, "Rows are batched by their actual binds, and only the statement holding the marker takes the per-value path");
        is([$dbh->selectrow_array("SELECT c FROM plain3 WHERE a = " . ($per + 2))], [42],                                                                  "with the marker inlined");
        is($dbh->selectrow_array("SELECT COUNT(*) FROM plain3"),                    $per + 2,                                                              "and every row went in");

        # A marker without binds leaves room for one more plain row, so the packing must count binds, not rows.
        $wipe->();
        my @msgs = ({msg => sql("'m'")}, map { {msg => "p$_"} } 1 .. $limit);
        $n = counting(sub { $orm->insert_many(nopk => \@msgs, count => 1) });
        is($n->{plain} + $n->{run},                            1,          "A bind-free marker row and a full bind limit of plain rows still make one statement");
        is($dbh->selectrow_array("SELECT COUNT(*) FROM nopk"), $limit + 1, "holding every row");
    };

    subtest raw => sub {
        $wipe->();
        my $n = counting(sub { $orm->insert_many(many => [{name => 'r1', doc => '{"raw":true}'}, {name => 'r2', doc => '[1]'}], raw => 1) });
        is($n,                                                             $plain->(1),                 "raw values are plain");
        is($dbh->selectall_arrayref("SELECT doc FROM many ORDER BY name"), [['{"raw":true}'], ['[1]']], "and are sent as given");

        my $uuid = '0190A6E8-1D2C-7C3B-9F00-123456789ABC';
        $orm->insert_many(uu => [{key_uuid => $uuid}], raw => 1);
        is($dbh->selectcol_arrayref("SELECT key_uuid FROM uu"), [$uuid], "even one that its type calls inflated and would write in another form");
    };

    # On the plain path, bytes would arrive as UTF-8 text, and a marker as the address of its object.
    subtest upsert_many_paths => sub {
        $wipe->();
        my $bytes = join '' => map { chr } 0, 255, 1, 254;
        my $blobs = sub { $dbh->selectcol_arrayref("SELECT blob_val FROM many ORDER BY name") };
        $orm->upsert_many(many => [map { {id => $_, name => "n$_", blob_val => $bytes} } 1, 2], void => 1);
        is($blobs->(), [$bytes, $bytes], "Bytes in a binary field arrive intact");
        $orm->upsert_many(many => [map { {id => $_, name => "n$_"} } 1, 2], update => {blob_val => scalar reverse $bytes}, void => 1);
        is($blobs->(), [(scalar reverse $bytes) x 2], "and so do bytes in the update option");

        $orm->insert(plain3 => {a => 1, b => binary('xy')});
        my ($xy) = $dbh->selectrow_array("SELECT b FROM plain3");
        my $text = sub { $dbh->selectcol_arrayref("SELECT b FROM plain3 ORDER BY a") };
        $wipe->();
        $orm->upsert_many(plain3 => [{a => 1, b => binary('xy')}, {a => 2, b => 'z'}], void => 1);
        is($text->(), [$xy, 'z'], "A binary() marker stores what insert() stores");
        $orm->upsert_many(plain3 => [{a => 1}, {a => 2}], update => {b => binary('xy')}, void => 1);
        is($text->(), [$xy, $xy], "and so does one in the update option");
    };

    subtest generated_keys => sub {
        $wipe->();
        my $got = $orm->insert_many(uu => [{name => 'a'}, {name => 'b'}]);
        my @ids = map { $_->[0] } @{$dbh->selectall_arrayref("SELECT key_uuid FROM uu ORDER BY name")};
        is(scalar(grep { m/^[0-9a-f-]{36}\z/ } @ids), 2, "Each row gets its own generated key");
        isnt($ids[0], $ids[1], "a different one per row");
        is([map { $_->{key_uuid} } @$got], \@ids, "and the rows returned carry them");
    };

    subtest old_path_parity => sub {
        $wipe->();
        my $seq = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, types => {cpk => {z_key => '+My::Test::SeqKey', a_key => '+My::Test::SeqKey'}});
        $seq->insert_many(cpk => [{name => 'r1'}, {name => 'r2'}]);
        my $got = $dbh->selectall_arrayref("SELECT z_key, a_key FROM cpk ORDER BY name");
        my @num = map { [map { 0 + substr($_, -12) } @$_] } @$got;
        ok($num[0][0] < $num[0][1] && $num[0][1] < $num[1][0], "Each row's keys are made in primary key order before the next row's");
        $dbh->do("DELETE FROM cpk");

        my $fmt = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, types => {fmt => {doc => 'JSON'}}, type_options => {JSON => {format => sub { $_[0] =~ m/"(n|k)":/ }}});
        $fmt->insert_many(fmt => [{id => 1, doc => {n => 42}}, {id => 2, doc => {k => 7}}]);
        is($dbh->selectall_arrayref("SELECT doc FROM fmt ORDER BY id"), [['n'], ['k']], "A field's format runs in list context, as insert_many always called it");
        $dbh->do("DELETE FROM fmt");

        my $bad = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, types => {cpk => {z_key => '+My::Test::BadKey', a_key => '+My::Test::BadKey'}});
        like(dies { $bad->insert_many(cpk => [{name => [1]}]) }, qr/no type to deflate a reference/, "A row's given fields deflate before its generated keys");

        my $none   = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, types => {fmt => {doc => 'JSON'}}, type_options => {JSON => {format => sub { $_[0] =~ m/"(nomatch)":/ }}});
        my $warned = warnings {
            ok(dies { $none->insert_many(fmt => [{id => 1, doc => {n => 1}}]) }, "A format hint that returns nothing fails the insert, as it always did")
        };
        $dbh->do("DELETE FROM fmt");

        my $read = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, types => {uu => {key_uuid => '+My::Test::ReadKey'}});
        $read->insert(uu => {name => 'one'});
        $read->insert_many(uu => [{name => 'many1'}, {name => 'many2'}]);
        is($dbh->selectrow_array("SELECT COUNT(*) FROM uu"), 3, "A key generator that assigns \$_ leaves insert and insert_many alone");
        my @items = ('keep');
        for (@items) { $read->insert_many(uu => [{name => 'loop1'}]); is($_, 'keep', "and the caller's \$_ survives") }
        for ('read-only') {
            ok(lives { $read->insert_many(uu => [{name => 'loop2'}]) }, "even a read-only one");
        }
        $dbh->do("DELETE FROM uu");

        # SQLite reads an unbound placeholder as NULL, and execute() relies on that. This checks that insert_many() also
        # writes NULL for an sql() placeholder with no bind value.
        if ($family eq 'SQLite') {
            $orm->insert_many(plain3 => [{a => 1, b => 'x', c => sql('coalesce(?, 42)')}]);
            is([$dbh->selectrow_array("SELECT c FROM plain3 WHERE a = 1")], [42], "A sql() placeholder with no bind is bound as NULL, as execute() always did");
            $dbh->do("DELETE FROM plain3");
            $orm->insert_many(plain3 => [{a => 2, b => 'y', c => sql('?')}]);
            is([$dbh->selectrow_array("SELECT c FROM plain3 WHERE a = 2")], [undef], "so is a bare sql('?'), which looks like a plain placeholder");
            $dbh->do("DELETE FROM plain3");
        }

        unless ($ret) {
            like(dies { my $got = $orm->insert_many(nopk => [{msg => [1]}], read_back => 'off') }, qr/no type to deflate a reference/, "Without RETURNING, a value that cannot deflate croaks under 'off'");
        }
    };

    subtest deflate_assigns_topic => sub {
        my %write = (
            insert      => sub { $_[0]->insert(fmt => {id => 1, doc => 'new'}) },
            insert_many => sub { $_[0]->insert_many(fmt => [{id => 1, doc => 'new'}]) },
            upsert      => sub { $_[0]->upsert(fmt => {id => 1, doc => 'new'}) },
            upsert_many => sub { $_[0]->upsert_many(fmt => [{id => 1, doc => 'new'}]) },
            update_row  => sub { $_[0]->update_row(fmt => {id => 1}, {doc => 'new'}, enforce_canon => 0) },
            update      => sub { $_[0]->handle('fmt')->where({id => 1})->update({doc => 'new'}) },
        );
        for my $method (sort keys %write) {
            my $topic = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, types => {fmt => {doc => '+My::Test::TopicType'}});
            $wipe->();
            $dbh->do("INSERT INTO fmt (id, doc) VALUES (1, 'old')") if $method =~ m/^up/;
            ok(lives { my $got = $write{$method}->($topic) }, "$method() works with a type that assigns to \$_") or diag $@;
            is($dbh->selectrow_array("SELECT doc FROM fmt WHERE id = 1"), '<new>', "and stores the value");
            ok(lives { $topic->handle('fmt')->all }, "and the table can still be read") or diag $@;
        }
    };

    subtest key_type_assigns_topic => sub {
        my @keys = map { "k$_" } 1 .. 3;
        my @rows = map { {key_uuid => $_, name => "n$_"} } @keys;
        my %call = (
            find_many   => sub { $_[0]->handle('uu')->find_many(\@keys) },
            insert_many => sub { $_[0]->insert_many(uu => \@rows) },
            upsert_many => sub { $_[0]->upsert_many(uu => \@rows) },
        );
        for my $method (sort keys %call) {
            my $topic = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, types => {uu => {key_uuid => '+My::Test::TopicKey'}});
            $wipe->();
            $dbh->do("INSERT INTO uu (key_uuid, name) VALUES ('$_', 'n$_')") for $method eq 'find_many' ? @keys : ();
            my $got;
            ok(lives { $got = $call{$method}->($topic) }, "$method() works with a key type that assigns to \$_") or diag $@;
            is([map { $_->{name} } @{$got // []}], [map { "n$_" } @keys], "and returns the rows");
            ok(lives { $topic->clear_cache; $topic->find(uu => 'k2') }, "and a row can still be found") or diag $@;
        }

        # The caller may have a list of keys in $_.
        my $topic = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, types => {uu => {key_uuid => '+My::Test::TopicKey'}});
        $wipe->();
        my @names = qw/K1 K2 K3/;
        ok(lives { $topic->insert(uu => {key_uuid => 'k1', name => $_}) for 'constant' }, "insert() works in a loop over a constant") or diag $@;
        for (@names) {
            $topic->find(uu => $_);
            $topic->clear_cache;
            $topic->handle('uu')->all;
        }
        is(\@names, [qw/K1 K2 K3/], "find() and all() in a loop do not change its list");
    };

    # upsert_many() writes its rows one at a time when the database cannot upsert them in one statement.
    subtest key_generator_assigns_topic => sub {
        my $topic = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, types => {named => {key_uuid => '+My::Test::ReadKey'}});
        my $mock  = mock ref($topic->connection->dialect) => (override => [supports_upsert => sub { 0 }]);
        my @rows  = map { {name => "n$_"} } 1 .. 3;
        my $got;
        ok(lives { $got = $topic->upsert_many(named => \@rows, by => ['name']) }, "upsert_many() works one row at a time with a key generator that assigns to \$_") or diag $@;
        is([map { $_->{name} } @{$got // []}], ['n1', 'n2', 'n3'], "and returns the rows");
    };

    subtest void => sub {
        $wipe->();
        $orm->insert_many(plain3 => [{a => 1, b => 'x', c => 1}, {a => 2, b => 'y', c => 2}]);
        is($dbh->selectrow_array("SELECT COUNT(*) FROM plain3"), 2,     "In void context the rows go in");
        is($orm->refresh_row(plain3 => {a => 1}, db => 0),       undef, "and nothing is cached");
    };
};

done_testing;
