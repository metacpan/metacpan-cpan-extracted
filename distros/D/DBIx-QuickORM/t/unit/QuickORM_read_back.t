# Test origin: AI
use Test2::V0;

use DBI;
use DBIx::QuickORM;
use DBIx::QuickORM::ORM;

# Checks of the read_back argument that need no particular database: its merge in ORM classes, the modes kept in the
# map, and the private parameter. t/acceptance/ReadBack.t checks what each mode does.

sub dbh {
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1, PrintError => 0});
    $dbh->do('CREATE TABLE posts (id INTEGER PRIMARY KEY, name TEXT)');
    $dbh->do('CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT)');
    return $dbh;
}

subtest merge => sub {
    my %merged = DBIx::QuickORM::ORM->_merge({read_back => 'txn'}, {read_back => {posts => 'off'}}, {read_back => {users => 'full'}});
    is($merged{read_back}, {'-default' => 'txn', posts => 'off', users => 'full'}, "Each level adds its keys");

    %merged = DBIx::QuickORM::ORM->_merge({read_back => {'-default' => 'txn', posts => 'off'}}, {read_back => 'full'});
    is($merged{read_back}, {'-default' => 'full', posts => 'off'}, "A later plain mode replaces only -default");

    %merged = DBIx::QuickORM::ORM->_merge({read_back => {posts => 'off'}}, {read_back => {posts => 'txn'}});
    is($merged{read_back}, {posts => 'txn'}, "A later table entry replaces an earlier one");
};

subtest map => sub {
    my $orm = DBIx::QuickORM->new(dbh => dbh(), read_back => {posts => 0, users => 'txn'});
    is($orm->read_back,                                                    'compat',       "Without -default, the ORM's mode is 'compat'");
    is([map { $orm->db_map->table_ref($_)->{read_back} } qw/posts users/], ['off', 'txn'], "The tables' modes are in the map, a false value as 'off'");

    like(
        dies { DBIx::QuickORM->new(dbh => dbh(), read_back => {nope => 'txn'}) },
        qr/^'read_back' names the table 'nope', which is not in the database map/,
        "A table the map lacks croaks",
    );

    my $map = DBIx::QuickORM->new(dbh => dbh())->db_map;
    $map->table_ref('posts')->{read_back} = 'nope';
    like(dies { DBIx::QuickORM->new(dbh => dbh(), db_map => $map) }, qr/^'read_back' takes a mode by name/, "and so does a bad mode in a map given to new()");
};

subtest errors => sub {
    my $orm = DBIx::QuickORM->new(dbh => dbh());
    my $got = sub {
        my ($value) = @_;
        return dies { my $row = $orm->insert(posts => {name => 'x'}, read_back => $value) };
    };
    like($got->('load'),   qr/It got 'load' at /,                               "An error names the value");
    like($got->(1),        qr/It got '1', and the option is not a boolean at /, "says that a number is not a boolean");
    like($got->(['full']), qr/It got a reference at /,                          "and names no reference");
};

subtest private_param => sub {
    my $orm = DBIx::QuickORM->new(dbh => dbh());
    my $row = $orm->insert(posts => {name => 'a'});

    # The Connection takes _read_back_how from the ORM, but the ORM's own callers cannot pass it.
    my $unknown = sub { qr/^\QUnknown argument(s) to $_[0](): _read_back_how\E\. It takes: [\w, ]+ at \Q${\__FILE__}\E line $_[1]\.$/ };
    like(dies { my $x = $orm->insert(posts => {name => 'b'}, _read_back_how => 'load_txn') },           $unknown->(insert     => __LINE__), "insert() refuses it at the caller");
    like(dies { my $x = $orm->update_row(posts => $row, {name => 'c'}, _read_back_how => 'load_txn') }, $unknown->(update_row => __LINE__), "and so does update_row()");
    like(dies { $row->update({name => 'd'}, _read_back_how => 'load_txn') }, $unknown->(update => __LINE__), "and a row's update()");
};

subtest multi_statements => sub {
    for my $off (0, undef, '') {
        my $name = defined($off) ? "'$off'" : 'undef';
        my $orm;
        is(warnings { $orm = DBIx::QuickORM->new(dbh => dbh(), multi_statements => $off) }, [], "multi_statements => $name is taken with no warning");
        is($orm->multi_statements,                                                          0,  "and multi_statements() returns 0");
    }
    like(
        dies { DBIx::QuickORM->new(dbh => dbh(), multi_statements => $_) },
        qr/^'multi_statements' cannot be turned on: .* at \Q${\__FILE__}\E line \d+\.$/,
        "multi_statements => '$_' croaks",
    ) for 1, 'auto';

    # Compile an ORM class with the keyword, as v0.000039 allowed.
    my $load = sub {
        my ($package, $value) = @_;
        eval "package $package; use DBIx::QuickORM::DSL ':orm'; orm { tables []; multi_statements $value }; 1" or die $@;
    };
    is(warnings { $load->('QRB::MultiOff', 0) },           [], "The orm block's keyword takes 0 with no warning");
    is(QRB::MultiOff->new(dbh => dbh())->multi_statements, 0,  "and the ORM class connects");
    like(dies { $load->('QRB::MultiOn', $_) }, qr/^'multi_statements' cannot be turned on: /, "The keyword croaks on $_") for 1, "'auto'";
};

subtest bulk_results => sub {
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1, PrintError => 0});
    $dbh->do('CREATE TABLE one (id INTEGER PRIMARY KEY, val TEXT)');
    $dbh->do('CREATE TABLE two (a INTEGER, b INTEGER, val TEXT, PRIMARY KEY (a, b))');
    my $orm = DBIx::QuickORM->new(dbh => $dbh, row_class => undef);
    my @off = (read_back => 'off');

    my $first  = $orm->insert_many(one => [{id => 1, val => 'a'}], @off);
    my $second = $orm->insert_many(one => [{id => 2, val => 'b'}], @off);
    is([$first, $second], [[{id => 1, val => 'a'}], [{id => 2, val => 'b'}]], "Each insert_many() returns its own rows");

    # SQLite refuses a condition of more than 1000 groups.
    my $rows = $orm->insert_many(two => [map { {a => 1, b => $_, val => 'x'} } 1 .. 1100], read_back => 'txn');
    is([map { $_->{b} } @$rows], [1 .. 1100], "insert_many() reads many compound keys back");
    $rows = $orm->upsert_many(two => [map { {a => 1, b => $_, val => 'y'} } 1 .. 1100], update => []);
    is([scalar(@$rows), $rows->[-1]], [1100, {a => 1, b => 1100, val => 'x'}], "and so does upsert_many()");

    no warnings qw/redefine once/;
    local *DBIx::QuickORM::Dialect::SQLite::supports_returning_insert = sub { 0 };
    $orm  = DBIx::QuickORM->new(dbh => $dbh);
    $rows = $orm->insert_many(one => [{id => 5, val => 'a'}, {id => undef, val => 'b'}], @off);
    ok(lives { $rows->[0]->update({val => 'c'}) }, "A row whose key is given keeps it, without RETURNING") or diag $@;
    like(dies { $rows->[1]->update({val => 'c'}) }, qr/key/, "and only the row with no key given has lost it");
};

done_testing;
