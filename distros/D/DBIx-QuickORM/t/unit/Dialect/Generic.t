# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Dialect::Generic;
use DBIx::QuickORM::Test::StubConn;

my $D = 'DBIx::QuickORM::Dialect::Generic';

# A statement handle that returns the given rows.
sub sth {
    my (@rows) = @_;
    return mock {} => (add => [fetchall_arrayref => sub { \@rows }]);
}

# A database handle whose driver answers only the catalog methods given.
sub dbh {
    my (%info) = @_;
    my $any = sub {
        my ($method) = @_;
        return sub { my $self = shift; $info{$method} ? $info{$method}->(@_) : undef };
    };
    return mock {Driver => {Name => 'Fake'}, Name => 'db', Username => 'me'} => (
        add => [map { $_ => $any->($_) } qw/table_info column_info primary_key_info foreign_key_info statistics_info last_insert_id get_info state/],
    );
}

subtest options => sub {
    my $none = $D->new;
    is([map { $none->$_ } qw/supports_limit supports_savepoints supports_returning_insert supports_returning_update supports_returning_delete/], [0, 0, 0, 0, 0], "Everything is off by default");
    is([map { $none->$_ } qw/supports_temp_views supports_isolation supports_async/],                                                            [0, 0, 0],       "These cannot be turned on");
    is($none->insert_rows_limit,                                                                                                                 1,               "One row per INSERT");

    like(dies { $D->new(limit => 'top') },                   qr/^'limit' must be 'limit', 'fetch', or a sub, not 'top'/,                                                          "A wrong limit croaks");
    like(dies { $D->new(returning => ['insert', 'merge']) }, qr/^'returning' got unknown kind\(s\) of write: merge\. The kinds are: insert, update, delete/,                      "A wrong kind croaks");
    like(dies { $D->new(returning => \1) },                  qr/^'returning' must be 1, 0, an arrayref, or a hashref, not 'SCALAR/,                                               "A wrong reference croaks");
    like(dies { $none->limit_sql(1) },                       qr/^The Generic dialect does not know how to limit rows\. Pass limit => 'limit' or limit => 'fetch' to \Q$D\E->new/, "limit_sql() croaks without the option");
    like(dies { $none->datetime_format },                    qr/^The Generic dialect does not know how the database writes dates\. Pass datetime => /,                            "datetime_format() croaks without the option");
    is([$D->new(datetime => 'My::Dates')->datetime_format], ['My::Dates', 'My::Dates'], "One class reads and writes");
};

subtest limit_sql => sub {
    my $limit = $D->new(limit => 'limit');
    is($limit->limit_sql(10,    20, 1), 'LIMIT 10 OFFSET 20',                 "limit");
    is($limit->limit_sql(undef, 5,  1), 'LIMIT 9223372036854775807 OFFSET 5', "limit with an offset alone");
    my $fetch = $D->new(limit => 'fetch');
    is($fetch->limit_sql(10,    20,    1), 'OFFSET 20 ROWS FETCH NEXT 10 ROWS ONLY', "fetch");
    is($fetch->limit_sql(10,    undef, 1), 'FETCH NEXT 10 ROWS ONLY',                "fetch with no offset");
    is($fetch->limit_sql(undef, 5,     1), 'OFFSET 5 ROWS',                          "fetch with an offset alone");
    is(
        $D->new(
            limit => sub {
                join ',' => map { $_ // 'undef' } @_;
            }
        )->limit_sql(3, undef, 0),
        '3,undef,0',
        "A sub gets the arguments of limit_sql()"
    );
};

subtest returning => sub {
    my @write = ('INSERT INTO "t" ("a")', ' VALUES (?)', ['id', 'a']);

    for my $bad ('insert', 2) {
        like(dies { $D->new(returning => $bad) }, qr/^'returning' must be 1, 0, an arrayref, or a hashref, not '$bad'/, "returning => '$bad' croaks");
    }
    is($D->new(returning => $_)->supports_returning_insert, 0, "Off") for 0, '', undef;

    my $all = $D->new(returning => 1);
    ok($all->$_, $_) for qw/supports_returning_insert supports_returning_update supports_returning_delete/;
    is($all->returning_write_sql('insert', @write), 'INSERT INTO "t" ("a") VALUES (?) RETURNING "id", "a"', "RETURNING goes at the end");

    my $some = $D->new(returning => ['insert', 'delete']);
    is([map { $some->$_ } qw/supports_returning_insert supports_returning_update supports_returning_delete/], [1, 0, 1], "Only the kinds listed");

    my $sub = $D->new(returning => {insert => sub { "SELECT $_[1] FROM FINAL TABLE ($_[0])" }, update => 0});
    is($sub->supports_returning_update,             0,                                                                      "A false value leaves the kind off");
    is($sub->returning_write_sql('insert', @write), 'SELECT "id", "a" FROM FINAL TABLE (INSERT INTO "t" ("a") VALUES (?))', "A sub writes the statement");
    is($D->new(%$sub)->returning,                   $sub->returning,                                                        "A dialect built from another keeps the option");
};

subtest from_the_driver => sub {
    my %says  = (18 => '11.05.0900', 29 => '`');
    my $given = $D->new(savepoints => 1);
    my $d     = DBIx::QuickORM::Dialect->for_dbh(my $dbh = dbh(get_info => sub { $says{$_[0]} }), $given);
    is($d->server_version,          11_005_900, "The version");
    is($d->quote_identifier('a`b'), '`a``b`',   "The quote character");
    is($d->supports_savepoints,     1,          "The options carry over");

    $says{29} = ' ';
    is(DBIx::QuickORM::Dialect->for_dbh($dbh, $D)->quote_char, '"', "A blank quote character is not used");
};

subtest text_to_db => sub {
    my $text = "caf\xe9";
    $D->new->text_to_db($text);
    ok(!utf8::is_utf8($text), "Text is sent as it is");
};

subtest write_count => sub {
    my $d   = $D->new;
    my $sth = sub {
        my ($rows, $sql) = @_;
        mock {Statement => $sql, Database => {Driver => {Name => 'Fake'}}} => (add => [rows => sub { $rows }]);
    };
    is($d->write_count($sth->(3,  'UPDATE t SET a = 1')),           3, "The driver's count");
    is($d->write_count($sth->(-1, 'INSERT INTO t (a) VALUES (?)')), 1, "An insert that did not fail wrote its row");
    like(dies { $d->write_count($sth->(-1, 'DELETE FROM t')) }, qr/^The statement ran, but the driver DBD::Fake did not report how many rows it wrote/, "No count croaks");
};

subtest last_insert_id => sub {
    my $d   = $D->new;
    my $dbh = dbh(last_insert_id => sub { 7 });
    is($d->last_insert_id($dbh, 't', 'id', undef, {fields => {id => {affinity => 'numeric'}}}), 7,     "The id of a number key");
    is($d->last_insert_id($dbh, 't', 'id', undef, {fields => {id => {affinity => 'string'}}}),  undef, "A text key is never the driver's row number");
};

subtest root_transactions => sub {
    my $conn = DBIx::QuickORM::Test::StubConn->new;
    my $d    = $D->new;
    $d->begin_root($conn);
    $d->commit_root($conn);
    is($conn->log, ['guard BEGIN (AutoCommit 1)', 'guard COMMIT (AutoCommit 0)', 'commit() (AutoCommit 0)'], "The driver opens and commits the transaction");
};

subtest namespace => sub {
    my $tables = sub {
        my (@in) = @_;
        return dbh(
            table_info => sub {
                sth(map { {TABLE_SCHEM => $_, TABLE_NAME => 't', TABLE_TYPE => 'TABLE'} } @in);
            }
        );
    };
    is($D->new->namespace($tables->('app', 'SYSCAT', 'information_schema')), 'app', "The only schema that is not the database's own");
    is($D->new->namespace($tables->(undef)),                                 '',    "A driver with no schemas");
    is($D->new->namespace($tables->()),                                      '',    "An empty database");
    is($D->new(schema => 'b')->namespace($tables->('a', 'b')),               'b',   "The schema option");
    like(dies { $D->new->namespace($tables->('b', 'a')) }, qr/^DBD::Fake lists tables in several schemas: a, b\. Pass schema => \$name to \Q$D\E->new\(\), and make it the session's current schema/, "Several schemas croak");
    my $db2 = dbh(table_info => sub { sth(defined $_[1] ? {TABLE_SCHEM => 'ME', TABLE_NAME => 't', TABLE_TYPE => 'TABLE'} : ()) });
    is($D->new->namespace($db2), '', "A schema that the driver lists only when asked is not picked");
    my $scanned;
    like(
        warnings { $scanned = $D->new->scan($db2) },
        [qr/^DBD::Fake lists no tables in the default schema, but it lists some in: ME\. If your tables are there, pass schema => \$name to \Q$D\E->new\(\), and make it the session's current schema/],
        "but scan() suggests it in a warning"
    );
    is($scanned, {}, "and finds no tables");
    {

        package My::Generic::Schema;
        our @ISA = ($D);
        sub namespace { 'mine' }
    }
    ok(no_warnings { My::Generic::Schema->new->scan($db2) }, "No warning when a subclass picks the schema");
    my $refuses = dbh(table_info => sub { die "no such schema\n" if defined $_[1]; sth() });
    is($D->new->scan($refuses), {}, "A driver may refuse the lookup of other schemas");
    ok(no_warnings { $D->new->scan($tables->()) },            "No warning when the database is empty");
    ok(no_warnings { $D->new(schema => 'mine')->scan($db2) }, "or when the schema option is set");
    like(dies { $D->new->namespace(dbh()) }, qr/^DBD::Fake does not support table_info\(\), so the Generic dialect cannot scan the database/, "A driver with no table_info() croaks");
};

subtest scan_cache_key => sub {
    my $d = $D->new;
    like($d->scan_cache_key(dbh(), 'ns'), qr/^\Q$D\E\0/, "The class is in the key");
    is($d->scan_cache_key({%{dbh()}, Name => $_}, 'ns'), undef, "No key for '$_'") for '', ':memory:', 'dbname=:memory:';
};

subtest scan => sub {
    my %columns = (
        a_b => [
            {COLUMN_NAME => 'id', TYPE_NAME => 'SHORT',   DATA_TYPE => 5},
            {COLUMN_NAME => 'x',  TYPE_NAME => 'STRANGE', DATA_TYPE => -3},
            {COLUMN_NAME => 'y',  TYPE_NAME => 'MOMENT',  DATA_TYPE => 95},
            {COLUMN_NAME => 'z',  TYPE_NAME => 'DATE',    DATA_TYPE => 93},
            {COLUMN_NAME => 'c',  TYPE_NAME => 'VARCHAR', DATA_TYPE => 12, COLUMN_SIZE => 20, COLUMN_DEF     => "'z'"},
            {COLUMN_NAME => 'd',  TYPE_NAME => 'DECIMAL', DATA_TYPE => 3,  COLUMN_SIZE => 8,  DECIMAL_DIGITS => 2, COLUMN_DEF => 'NULL'},
        ],
        kid => [map { {COLUMN_NAME => $_, TYPE_NAME => 'INTEGER', DATA_TYPE => 4} } qw/id p q r/],
        v   => [{COLUMN_NAME => 'id', TYPE_NAME => 'INTEGER', DATA_TYPE => 4, COLUMN_DEF => '1'}],
    );
    my %full = (
        table_info => sub {
            sth(
                {TABLE_NAME => 'a_b',  TABLE_TYPE => 'TABLE',                 TABLE_SCHEM => 's'},
                {TABLE_NAME => 'kid',  TABLE_TYPE => 'BASE TABLE',            TABLE_SCHEM => 's'},
                {TABLE_NAME => 'v',    TABLE_TYPE => 'MATERIALIZED VIEW',     TABLE_SCHEM => 's'},
                {TABLE_NAME => 'ix',   TABLE_TYPE => 'INDEX',                 TABLE_SCHEM => 's'},
                {TABLE_NAME => 'tmp',  TABLE_TYPE => 'LOCAL TEMPORARY TABLE', TABLE_SCHEM => 's'},
                {TABLE_NAME => 'sys',  TABLE_TYPE => 'SYSTEM TABLE',          TABLE_SCHEM => 's'},
                {TABLE_NAME => 'away', TABLE_TYPE => 'TABLE',                 TABLE_SCHEM => 'other'},
            );
        },
        # The driver reads the _ in a_b as a pattern, and names its keys in lower case.
        column_info => sub {
            my $name = $_[2];
            my @rows;
            for my $c (@{$columns{$name}}) {
                my %row = map { (lc($_) => $c->{$_}) } keys %$c;
                push @rows => {%row, table_name => $name};
            }
            push @rows => {COLUMN_NAME => 'no', TYPE_NAME => 'INTEGER', TABLE_NAME => 'axb'}, {COLUMN_NAME => 'no', TYPE_NAME => 'INTEGER', TABLE_NAME => 'a_b', TABLE_SCHEM => 'x'} if $name eq 'a_b';
            return sth(@rows);
        },
        primary_key_info => sub { $_[2] eq 'kid' ? sth({COLUMN_NAME => 'p', KEY_SEQ => 2}, {COLUMN_NAME => 'id', KEY_SEQ => 1}) : sth({COLUMN_NAME => 'id', KEY_SEQ => 1}) },
        statistics_info  => sub {
            return sth() if $_[2] ne 'a_b';
            return sth(
                {TYPE       => 'table'},
                {INDEX_NAME => 'pk',   COLUMN_NAME => 'id', NON_UNIQUE => 0},
                {INDEX_NAME => 'u',    COLUMN_NAME => 'd',  NON_UNIQUE => 0},
                {INDEX_NAME => 'u',    COLUMN_NAME => 'c',  NON_UNIQUE => 0},
                {INDEX_NAME => 'many', COLUMN_NAME => 'x',  NON_UNIQUE => 1},
                {INDEX_NAME => 'part', COLUMN_NAME => 'y',  NON_UNIQUE => 0, FILTER_CONDITION => 'y > 1'},
            );
        },
        foreign_key_info => sub {
            return sth() if $_[5] ne 'kid';
            return sth(
                {FK_TABLE_NAME  => 'kid', FK_TABLE_SCHEM => 's', FK_COLUMN_NAME => 'p', UK_TABLE_NAME => 'a_b',  UK_COLUMN_NAME => 'c',  ORDINAL_POSITION => 1},
                {FK_TABLE_NAME  => 'kid', FK_TABLE_SCHEM => 's', FK_COLUMN_NAME => 'q', UK_TABLE_NAME => 'a_b',  UK_COLUMN_NAME => 'd',  ORDINAL_POSITION => 2},
                {FK_TABLE_NAME  => 'kid', FK_TABLE_SCHEM => 's', FK_COLUMN_NAME => 'r', UK_TABLE_NAME => 'a_b',  UK_COLUMN_NAME => 'id', ORDINAL_POSITION => 1},
                {FK_TABLE_NAME  => 'kid', FK_TABLE_SCHEM => 's', FK_COLUMN_NAME => 'q', UK_TABLE_NAME => 'away', UK_COLUMN_NAME => 'id', ORDINAL_POSITION => 1, UK_TABLE_SCHEM => 'other'},
                {FK_COLUMN_NAME => undef, PKTABLE_NAME   => undef},
            );
        },
    );

    my $scan = $D->new(schema => 's')->scan(dbh(%full));
    is([sort keys %$scan], ['a_b', 'kid', 'v'], "Only the tables and views of the schema");
    my $f = $scan->{a_b}->{fields};
    is([sort keys %$f],                         [qw/c d id x y z/],                                                                                                          "Only the table's own columns");
    is($f->{c},                                 {name => 'c', table => 'a_b', db_type => 'VARCHAR(20)', type => 'varchar', size => 20, affinity => 'string', db_fills => 1}, "A sized column with a default");
    is($f->{d}->{db_type},                      'DECIMAL(8,2)',                                                                                                              "A decimal has its scale");
    is($f->{d}->{db_fills},                     undef,                                                                                                                       "A default of NULL fills nothing");
    is([map { $f->{$_}->{affinity} } qw/id x/], ['numeric', 'binary'],                                                                                                       "An unknown type gets its affinity from DBI's type code");
    is($f->{y}->{time},                         'timestamptz',                                                                                                               "and its time kind");
    is($f->{z}->{time},                         'timestamp',                                                                                                                 "A DATE that the driver reports as a timestamp keeps its time of day");
    is($scan->{kid}->{pk},                      ['id', 'p'],                                                                                                                 "The key is in key order");
    is($scan->{a_b}->{unique},                  [['c', 'd']],                                                                                                                "The primary key, partial indexes, and non-unique indexes are left out");
    is($scan->{kid}->{fk},                      {a_b => [{p => 'c', q => 'd'}, {r => 'id'}]},                                                                                "Unnamed foreign keys are told apart");
    is($scan->{v},                              hash { field view => 1; field materialized => 1; field pk => undef; etc() },                                                 "A materialized view");
    is($scan->{v}->{fields}->{id}->{db_fills},  undef,                                                                                                                       "A view's field has no default");

    # DBD::DB2 lists foreign keys only when it is asked for the table they reference.
    my %db2 = (
        %full,
        foreign_key_info => sub { ($_[2] // '') eq 'a_b' ? sth({FKTABLE_NAME => 'kid', FKTABLE_SCHEM => 's', FKCOLUMN_NAME => 'r', FK_NAME => 'f', PKTABLE_NAME => 'a_b', PKTABLE_SCHEM => 's', PKCOLUMN_NAME => 'id', KEY_SEQ => 1}) : sth() },
    );
    is($D->new(schema => 's')->scan(dbh(%db2))->{kid}->{fk}, {a_b => [{r => 'id'}]}, "Foreign keys are found when the driver lists them only for the table they reference");

    delete @full{qw/primary_key_info statistics_info foreign_key_info/};
    my $bare = $D->new(schema => 's')->scan(dbh(%full));
    is($bare->{kid}, hash { field pk => undef; field unique => []; field fk => {}; etc() }, "A driver without the key methods gives no keys");
    my $why  = 'IM001';
    my $odbc = dbh(%full, state => sub { $why }, foreign_key_info => sub { die "Driver does not support this function" });
    is($D->new(schema => 's')->scan($odbc)->{kid}->{fk}, {}, "An ODBC driver that dies because it lacks the method gives no keys");
    $why = '08S01';
    like(dies { $D->new(schema => 's')->scan($odbc) }, qr/^Driver does not support this function/, "Another error comes through");
    delete $full{column_info};
    like(dies { $D->new(schema => 's')->scan(dbh(%full)) }, qr/^DBD::Fake does not support column_info\(\)/, "and one without column_info() croaks");
};

subtest no_schema_building => sub {
    my $d = $D->new;
    like(dies { $d->$_('t', {}) }, qr/^The Generic dialect cannot create tables or views, since their SQL differs between databases/, "$_() croaks") for qw/create_table_sql create_table_as_sql create_view_sql scan_temp/;
};

subtest never_chosen => sub {
    like(dies { DBIx::QuickORM::Dialect->for_dbh({Driver => {Name => 'Zorkdrv'}}) }, qr/^Unsupported database driver 'DBD::Zorkdrv'.*try DBIx::QuickORM::Dialect::Generic/, "An unknown driver croaks, and the message names Generic");
};

done_testing;
