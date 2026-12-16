# Test origin: AI
use Test2::V0;

use DBI;
use DBIx::QuickORM;
use DBIx::QuickORM::ORM;
use DBIx::QuickORM::Connection;
use DBIx::QuickORM::Value qw/sql/;

# read_back without a database: its validation, the per-key merge of ORM classes, the table entries put into
# the map, and which entry the Connection picks.

sub orm { bless {@_}, 'DBIx::QuickORM' }

subtest validation => sub {
    ok(lives { orm(read_back => [$_])->_check_args },                                                    "['$_'] is a valid list") for qw/returning batch as_given load key_only/;
    ok(lives { orm(read_back => [qw/returning batch load/])->_check_args },                              "and so is a longer list");
    ok(lives { orm(read_back => {'-default' => ['key_only'], posts => [qw/batch load/]})->_check_args }, "and a hashref of lists");

    my $shape = qr/'read_back' must be a non-empty arrayref of 'returning', 'batch', 'load_txn', 'load', 'as_given' and 'key_only', or a hashref of -default and table names to those\. Nothing may follow 'load_txn', 'load', 'as_given' or 'key_only'/;
    like(dies { orm(read_back => ['nope'])->_check_args },                      $shape, "An unknown entry croaks");
    like(dies { orm(read_back => [])->_check_args },                            $shape, "and so does an empty list");
    like(dies { orm(read_back => [qw/as_given load/])->_check_args },           $shape, "and an entry after a final one");
    like(dies { orm(read_back => [qw/load returning key_only/])->_check_args }, $shape, "whichever final entry it is");
    like(dies { orm(read_back => 'load')->_check_args },                        $shape, "and a value that is not an arrayref");
    like(dies { orm(read_back => undef)->_check_args },                         $shape, "and undef");
    like(dies { orm(read_back => {posts => ['nope']})->_check_args },           $shape, "and a hashref holding a bad list");

    my %posts = (pk => ['id']);
    my $map   = mock {} => (add => [table_ref => sub { $_[1] eq 'posts' ? \%posts : undef }]);
    orm(read_back_tables => {posts => ['key_only']})->_apply_read_back($map);
    is(\%posts, {pk => ['id'], read_back => ['key_only']}, "A table entry goes into the table's record in the map");
    like(
        dies { orm(read_back_tables => {nope => ['key_only']})->_apply_read_back($map) },
        qr/'read_back' names the table 'nope', which is not in the database map/,
        "A table the map lacks croaks",
    );
};

subtest merge => sub {
    my %merged = DBIx::QuickORM::ORM->_merge({read_back => ['load']}, {read_back => {posts => ['key_only']}}, {read_back => {users => ['batch']}});
    is($merged{read_back}, {'-default' => ['load'], posts => ['key_only'], users => ['batch']}, "Each level adds its keys");

    %merged = DBIx::QuickORM::ORM->_merge({read_back => {'-default' => ['load'], posts => ['key_only']}}, {read_back => ['batch']});
    is($merged{read_back}, {'-default' => ['batch'], posts => ['key_only']}, "A later plain list replaces only -default");

    %merged = DBIx::QuickORM::ORM->_merge({read_back => {posts => ['key_only']}}, {read_back => {posts => ['load']}});
    is($merged{read_back}, {posts => ['load']}, "A later table entry replaces an earlier one");
};

subtest connection => sub {
    my $returning = 0;
    my $dialect   = mock  {} => (add => [supports_returning_insert => sub { $returning }, supports_returning_update => sub { 0 }]);
    my $conn      = bless {dialect => $dialect, read_back => [qw/returning batch as_given/]}, 'DBIx::QuickORM::Connection';
    my $t         = {name => 't', pk => ['id']};
    my $pick      = sub { my $sql_key = shift; $conn->_read_back(insert => $t, {@_}, $sql_key ? {id => sql('1')} : {}) };

    is($pick->(0), 'as_given', "Without RETURNING or the batch, the default list falls to as_given");
    $returning = 1;
    is($pick->(0),                                  'returning', "With RETURNING for the write, 'returning' applies");
    is($conn->_read_back(update_row => $t, {}, {}), 'as_given',  "but only for the kind of write the dialect has it for");

    $conn->{batch} = 1;
    is($pick->(0, read_back => [qw/batch key_only/]),           'batch',    "'batch' applies where the connection has it");
    is($pick->(1, read_back => [qw/batch key_only/]),           'key_only', "and is skipped when the write cannot use it");
    is($pick->(0, read_back => [qw/batch returning key_only/]), 'batch',    "The first entry that applies wins");

    $conn->{read_back} = ['load'];
    is($pick->(0), 'load', "The connection's list applies to a table without its own");
    $t->{read_back} = ['key_only'];
    is($pick->(0), 'key_only', "and the table's wins over it");
    is($pick->(0, read_back => ['as_given']), 'as_given', "and the call's wins over both");
    is($pick->(1, read_back => ['batch']),    'as_given', "When no entry applies, as_given is the last resort");

    is([$pick->(0, read_back => ['nope'])], [undef, match qr/^'read_back' must be a non-empty arrayref/], "A bad list on the call is refused");
};

subtest cannot_apply => sub {
    my $dialect = mock  {} => (add => [supports_returning_insert => sub { 0 }, supports_returning_update => sub { 0 }]);
    my $conn    = bless {dialect => $dialect, read_back => ['load']}, 'DBIx::QuickORM::Connection';
    my $keyless = {name => 'logs'};
    my $keyed   = {name => 't', pk => ['id']};
    my $moved   = {id   => sql('id + 1')};

    is($conn->_read_back(insert     => $keyless, {}, {}),     'as_given', "A configured 'load' falls back to as_given on a table with no primary key");
    is($conn->_read_back(update_row => $keyed,   {}, $moved), 'as_given', "and on an update that sets the key with sql() without UPDATE RETURNING");
    $conn->{read_back} = ['key_only'];
    is($conn->_read_back(insert => $keyless, {}, {}), 'as_given', "and so does a configured 'key_only' on a table with no primary key");

    is(
        [$conn->_read_back(insert => $keyless, {read_back => [$_]}, {})],
        [undef, "The read_back entry '$_' cannot apply to this write to 'logs': the table has no primary key. Nothing was written"],
        "The call's own '$_' is refused on a table with no primary key",
    ) for qw/load key_only/;
    is(
        [$conn->_read_back(update_row => $keyed, {read_back => ['load']}, $moved)],
        [undef, "The read_back entry 'load' cannot apply to this update of 't': it sets the primary key with sql(), and the database cannot return the new key. Nothing was written"],
        "and so is its 'load' on an update that sets the key with sql() without UPDATE RETURNING",
    );
    is($conn->_read_back(update_row => $keyed, {read_back => ['key_only']}, $moved), 'key_only', "That update can still use 'key_only', and loses the key");
};

subtest connection_attribute => sub {
    my $conn = bless {}, 'DBIx::QuickORM::Connection';
    ok(lives { $conn->_init_settings }, "Without read_back, the settings check passes");
    is($conn->read_back, [qw/returning batch load_txn/], "and it defaults to returning, batch, load_txn");

    $conn = bless {read_back => 'load'}, 'DBIx::QuickORM::Connection';
    like(dies { $conn->_init_settings }, qr/^'read_back' must be a non-empty arrayref/, "A bad value croaks at construction");
};

subtest private_entry_param => sub {
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1, PrintError => 0});
    $dbh->do('CREATE TABLE t (id INTEGER PRIMARY KEY, name TEXT)');
    my $orm = DBIx::QuickORM->new(dbh => $dbh);
    my $row = $orm->insert(t => {name => 'a'});

    # The Connection takes _read_back_entry from the ORM, but the ORM's own callers cannot pass it.
    my $unknown = sub { qr/^\QUnknown argument(s) to $_[0](): _read_back_entry\E at \Q${\__FILE__}\E line $_[1]\.$/ };
    like(dies { my $x = $orm->insert(t => {name => 'b'}, _read_back_entry => 'load') },           $unknown->(insert     => __LINE__), "insert() refuses it at the caller");
    like(dies { my $x = $orm->update_row(t => $row, {name => 'c'}, _read_back_entry => 'load') }, $unknown->(update_row => __LINE__), "and so does update_row()");
    like(dies { $row->update({name => 'd'}, _read_back_entry => 'load') }, $unknown->(update => __LINE__), "and a row's update()");
};

done_testing;
