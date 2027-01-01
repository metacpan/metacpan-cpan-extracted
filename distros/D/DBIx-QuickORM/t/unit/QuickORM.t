# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::SQLite;

use Config qw/%Config/;
use DBI;
use DateTime;
use File::Temp qw/tempdir/;
use POSIX();
use Scalar::Util qw/weaken/;
use DBIx::QuickORM;
use DBIx::QuickORM::Value qw/inflated raw/;

sub dbh { DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1, @_}) }

subtest forms_and_defaults => sub {
    my $orm = DBIx::QuickORM->new(dbh => dbh());
    isa_ok($orm->connection, ['DBIx::QuickORM::Connection'], "A Connection is made at construction");
    is($orm->row_class,             'DBIx::QuickORM::Row', "row_class default");
    is($orm->retain_cache,          0,                     "retain_cache default");
    is($orm->enforce_canon,         1,                     "enforce_canon default");
    is($orm->time_zone,             'UTC',                 "time_zone default");
    is($orm->isolation,             undef,                 "isolation default");
    is($orm->connection->time_zone, 'UTC',                 "The Connection holds the settings");
    ok(!exists $orm->{$_}, "and the ORM does not keep '$_'") for qw/time_zone retain_cache enforce_canon isolation db_map/;

    $orm = DBIx::QuickORM->new({connect => sub { dbh() }, row_class => undef, time_zone => 'Europe/Paris', retain_cache => 1, enforce_canon => 0, isolation => 'SERVER'});
    ok(exists $orm->{row_class} && !defined $orm->row_class, "row_class => undef is kept (hashrefs)");
    is([$orm->retain_cache, $orm->enforce_canon, $orm->time_zone, $orm->isolation], [1, 0, 'Europe/Paris', 'server'], "One hashref of arguments works");

    is(DBIx::QuickORM->new(dbh => dbh(), tz => 'Europe/Paris')->time_zone, 'Europe/Paris', "tz is an alias for time_zone");
    is($orm->datetime_parsers,                                             [],             "datetime_parsers default");
    my @parsers = ('DateTime::Format::Pg', sub { undef });
    is(DBIx::QuickORM->new(dbh => dbh(), datetime_parsers => \@parsers)->connection->datetime_parsers, \@parsers, "datetime_parsers takes loaded classes and code references, held by the Connection");

    # A parser class that is not loaded yet, served from memory.
    unshift @INC => sub {
        return unless $_[1] eq 'My/Late/Parser.pm';
        my $src = "package My::Late::Parser; sub parse_datetime { undef } 1;";
        open(my $fh, '<', \$src) or die "Cannot read a string: $!";
        return $fh;
    };
    ok(!My::Late::Parser->can('parse_datetime'), "The parser class is not loaded yet");
    DBIx::QuickORM->new(dbh => dbh(), datetime_parsers => ['My::Late::Parser']);
    ok(My::Late::Parser->can('parse_datetime'), "datetime_parsers loads a class it names");
    like(dies { DBIx::QuickORM->new(dbh => dbh(), tz => 'UTC', time_zone => 'UTC') }, qr/^Give 'time_zone' or its alias 'tz', not both/, "giving both croaks");
    like(dies { DBIx::QuickORM->new(dbh => dbh(), tz => '') }, qr/^'time_zone' must be a time zone name/, "and tz follows the same rules");

    $orm = DBIx::QuickORM->new(credentials => {dsn => 'dbi:SQLite::memory:', attrs => {RaiseError => 0}});
    ok($orm->connection->dbh->{RaiseError}, "credentials force RaiseError on");
    ok($orm->connection->dbh->{AutoCommit}, "and AutoCommit on");
    like(dies { DBIx::QuickORM->new(credentials => {dsn => 'dbi:SQLite::memory:', attrs => {AutoCommit => 0}}) }, qr/^Do not turn AutoCommit off in 'credentials' attrs\. The ORM manages transactions/, "credentials with AutoCommit off croak");

    like(dies { DBIx::QuickORM->new(dbh => dbh(AutoCommit => 0)) }, qr/^The database handle must have AutoCommit on and no transaction open\. The ORM manages transactions/, "A dbh with AutoCommit off croaks");

    my $file     = __FILE__;
    my $new_line = __LINE__ + 1;
    like(dies { DBIx::QuickORM->new(dbh => dbh(RaiseError => 0)) }, qr/^The database handle must have RaiseError on at \S*DBIx\/QuickORM\.pm line \d+\.\n    \(from DBIx::QuickORM->new\(\) at \Q$file\E line $new_line\)\n\z/, "An error inside new() keeps its location and adds the caller's line");
    $new_line = __LINE__ + 1;
    like(dies { DBIx::QuickORM->new(dbh => dbh(), bogus => 1) }, qr/^Unknown argument\(s\) to new\(\): bogus at \Q$file\E line $new_line\.\n\z/, "An error already at the caller's line is not added to");

    like(dies { DBIx::QuickORM->new(dbh => dbh(RaiseError => 0), caller => ['main', 'Sub.pm', 7]) }, qr/\n    \(from DBIx::QuickORM->new\(\) at Sub\.pm line 7\)\n\z/, "caller => [frame] names the frame to report");
    ok(!exists DBIx::QuickORM->new(dbh => dbh(), caller => [caller])->{caller}, "caller is not kept on the object");

    my $obj = bless {}, 'My::Error';
    is(
        dies {
            DBIx::QuickORM->new(connect => sub { die $obj })
        },
        exact_ref($obj),
        "An exception object from new() is rethrown unchanged"
    );
    my $line = __LINE__ + 1;
    like(dies { $orm->handle('nope') }, qr/^The table 'nope' is not in the database map at \Q$file\E line $line\./, "An unknown table croaks at the caller's line");

    my %stored = (types => {}, fks => {});
    $orm = DBIx::QuickORM->new(dbh => dbh(), %stored);
    is($orm->$_, $stored{$_}, "$_ is stored as given") for sort keys %stored;

    $orm = DBIx::QuickORM->new(dbh => dbh(), autotype => undef);
    ok(exists $orm->{autotype} && !defined $orm->autotype, "autotype => undef is kept (autotyping off)");
};

package My::Dialect::Tweaked {
    use parent 'DBIx::QuickORM::Dialect::SQLite';
    sub bind_limit { 10 }
}

package My::Dialect::Bare {
    use parent 'DBIx::QuickORM::Dialect';
}

subtest custom_dialect => sub {
    my $orm = DBIx::QuickORM->new(dbh => dbh(), dialect => 'My::Dialect::Tweaked');
    isa_ok($orm->connection->dialect, ['My::Dialect::Tweaked'], "new() takes a dialect class in place of the driver's");
    is($orm->connection->dialect->bind_limit, 10, "and uses it");

    my $obj = DBIx::QuickORM->new(dbh => dbh(), dialect => My::Dialect::Tweaked->new);
    isa_ok($obj->connection->dialect, ['My::Dialect::Tweaked'], "or a dialect object");

    like(dies { DBIx::QuickORM->new(dbh => dbh(), dialect => 'No::Such::Dialect') }, qr/'dialect' names the class 'No::Such::Dialect', which could not be loaded/,               "A class that cannot be loaded croaks");
    like(dies { DBIx::QuickORM->new(dbh => dbh(), dialect => 'DBIx::QuickORM') },    qr/'dialect' names DBIx::QuickORM, which is not a DBIx::QuickORM::Dialect/,                 "and so does one that is no dialect");
    like(dies { My::Dialect::Bare->tables_sql },                                     qr/^My::Dialect::Bare must provide tables_sql\(\), which every dialect needs/,              "A dialect lacking a required method croaks naming it");
    like(dies { My::Dialect::Bare->async_ready },                                    qr/must provide async_ready\(\), which every dialect needs when it supports async queries/, "the async ones only when it supports them");
    my $file = tempdir(CLEANUP => 1) . '/custom.db';
    my $two  = DBIx::QuickORM->new(connect => sub { DBI->connect("dbi:SQLite:dbname=$file", '', '', {RaiseError => 1}) }, dialect => 'My::Dialect::Tweaked');
    isa_ok($two->_connect_like($two->connection)->dialect, ['My::Dialect::Tweaked'], "A second connection, as aside and forked queries open, gets it too");
    unless ($Config{d_pseudofork}) {
        my $pid = fork // die "Could not fork: $!";
        POSIX::_exit($two->connection->dialect->isa('My::Dialect::Tweaked') ? 0 : 1) unless $pid;
        waitpid($pid, 0);
        is($?, 0, "and so does a forked child's own connection");
    }

};

subtest lookup_table => sub {
    my $dbh = dbh();
    $dbh->do("CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT)");
    my $orm    = DBIx::QuickORM->new(dbh => $dbh, retain_cache => 1);
    my $lookup = $orm->connection->lookup;
    ok($lookup->retain, "retain_cache reaches the Connection's lookup table");

    my $bob = $lookup->ingest(users => {id => 1, name => 'bob'});
    my $al  = $lookup->ingest(users => {id => 2, name => 'al'});
    ok($orm->is_canon(users  => $bob),    "is_canon is true for the held hash");
    ok(!$orm->is_canon(users => {%$bob}), "and false for a copy");
    like(dies { $orm->is_canon(users => {name => 'x'}) }, qr/^The primary key field 'id' of the table 'users' is missing or undefined/, "and croaks without a primary key");
    my $new = $orm->vivify(users => {name => 'x'}, row_class => undef);
    ok(!$orm->is_canon(users => $new), "but answers false for vivified row data without one, as canon_status does");

    $orm->clear_cache(users => 1);
    ok(!$orm->is_canon(users => $bob), "clear_cache(\$table => \$pk) clears one row");
    ok($orm->is_canon(users  => $al),  "and only that row");
    $lookup->ingest(users => $bob);
    $orm->clear_cache(users => {id => 1, name => 'ignored'});
    ok(!$orm->is_canon(users => $bob), "clear_cache takes a hashref of the key fields, other fields allowed");
    $lookup->ingest(users => $bob);
    $orm->clear_cache(users => [1]);
    ok(!$orm->is_canon(users => $bob), "and an arrayref of the key values");
    like(dies { $orm->clear_cache(users => [1, 2]) }, qr/^The table 'users' has 1 primary key field\(s\) \(id\), but the arrayref holds 2/, "an arrayref of the wrong length croaks");

    like(dies { $orm->clear_cache(users => \1) },                              qr/^Primary key must be a value, an arrayref, a hashref, or a row, but got SCALAR/, "an unblessed reference croaks");
    like(dies { $orm->clear_cache(users => bless({id => 1}, 'Some::Thing')) }, qr/^The field 'id' of 'users' has no type to deflate a reference with/,             "any other object is a value, deflated like find's");
    $lookup->ingest(users => $bob);
    $orm->clear_cache(users => inflated(1));
    ok(!$orm->is_canon(users => $bob), "a value marker is deflated, then clears its row");
    my $ed = $orm->insert(users => {id => 5, name => 'ed'});
    ok($orm->is_canon(users => $ed), "A new row is canon");
    $orm->clear_cache(users => $ed);
    ok(!$orm->is_canon(users => $ed), "clear_cache takes a row object");
    ok($orm->is_canon(users  => $al), "and clears only that row");
    $orm->clear_cache('users');
    ok(!$orm->is_canon(users => $al), "clear_cache(\$table) clears a table");
    my ($file, $line) = (__FILE__, __LINE__ + 1);
    like(dies { $orm->clear_cache('user') }, qr/^The table 'user' is not in the database map at \Q$file\E line $line\.$/, "and croaks at the caller's line for a table that is not in the map");
    $lookup->ingest(users => $al);
    $orm->clear_cache;
    ok(!$orm->is_canon(users => $al), "clear_cache clears everything");

    $bob = $lookup->ingest(users => {id => 1, name => 'bob'});
    $al  = $lookup->ingest(users => {id => 2, name => 'al'});
    $orm->txn(sub { $orm->clear_cache(users => 1) });
    ok(!$orm->is_canon(users => $bob), "clear_cache inside a root transaction stays cleared after commit");
    is($lookup->lookup(users => {id => 1}), undef, "and the row is not cached");
    ok($orm->is_canon(users => $al), "Other rows from before the transaction are still canon");

    $orm->txn(sub { $orm->clear_cache });
    ok(!$orm->is_canon(users => $al), "clear_cache of everything inside a root transaction stays cleared after commit");

    $orm->txn(sub {
        my $inner = $lookup->ingest(users => {id => 3, name => 'cy'});
        eval {
            $orm->txn(sub { $orm->clear_cache(users => 3); die "rollback\n" });
            1;
        };
        ok($orm->is_canon(users => $inner), "A savepoint rollback restores what clear_cache cleared in it");
    });
};

subtest settable_settings => sub {
    my $dbh = dbh();
    $dbh->do("CREATE TABLE events (id INTEGER PRIMARY KEY, at DATETIME)");
    my $orm = DBIx::QuickORM->new(dbh => $dbh);

    my $file = __FILE__;
    my $copy = sub { +{%{$orm->find(events => 1)->row_data}} };
    $orm->insert(events => {id => 1, at => 'soon'});
    like(dies { $orm->update_row(events => $copy->(), {at => 'later'}) }, qr/is no longer canonical/, "Non-canonical data croaks by default");

    $orm->set_enforce_canon(0);
    is($orm->enforce_canon, 0, "set_enforce_canon(0) turns it off");
    ok(lives { $orm->update_row(events => $copy->(), {at => 'later'}) }, "and update_row takes non-canonical data");
    ok(lives { $orm->delete_row(events => $copy->()) },                  "and so does delete_row");
    $orm->insert(events => {id => 1, at => 'soon'});

    $orm->set_enforce_canon(1);
    like(dies { $orm->update_row(events => $copy->(), {at => 'later'}) }, qr/is no longer canonical/, "set_enforce_canon(1) turns it back on for update_row");
    like(dies { $orm->delete_row(events => $copy->()) },                  qr/is no longer canonical/, "and delete_row");

    my $first  = sub { DateTime->new(year => 2001) };
    my $second = sub { DateTime->new(year => 2002) };
    $orm->set_datetime_parsers([$first, $second]);
    my $before = $orm->find(events => 1)->field('at');
    my @list   = ($second, $first);
    $orm->set_datetime_parsers(\@list);
    push @list => 'x';
    is(@{$orm->datetime_parsers}, 2, "set_datetime_parsers stores a copy");
    $orm->clear_cache;
    is($orm->find(events => 1)->field('at')->datetime_ref->year, 2002, "A reordered list takes effect for values read after the call");
    is($before->datetime_ref->year,                              2001, "and a field read before it keeps the parsers it was read with");

    my $line = __LINE__ + 1;
    like(dies { $orm->set_datetime_parsers(['No::Such::Parser']) },    qr/^'datetime_parsers' names the class 'No::Such::Parser', which could not be loaded.*\(from set_datetime_parsers\(\) at \Q$file\E line $line\)/s, "A class that cannot be loaded croaks, naming the caller's line");
    like(dies { $orm->set_datetime_parsers(['DBIx::QuickORM::Row']) }, qr/^'datetime_parsers' names the class 'DBIx::QuickORM::Row', which has no parse_datetime\(\) method/,                                             "A class without parse_datetime croaks");
    like(dies { $orm->set_datetime_parsers({}) },                      qr/^'datetime_parsers' must be an arrayref of parsers/,                                                                                            "A non-arrayref croaks");
    is(@{$orm->datetime_parsers}, 2, "and a rejected list leaves the parsers as they were");

    ok(!My::Settable::Parser->can('parse_datetime'), "The parser class is not loaded yet");
    unshift @INC => sub {
        return unless $_[1] eq 'My/Settable/Parser.pm';
        my $src = "package My::Settable::Parser; sub parse_datetime { undef } 1;";
        open(my $fh, '<', \$src) or die "Cannot read a string: $!";
        return $fh;
    };
    $orm->connection->set_datetime_parsers(['My::Settable::Parser']);
    ok(My::Settable::Parser->can('parse_datetime'), "The Connection's set_datetime_parsers loads a class it names");

    ok(!$orm->can("set_$_"), "There is no set_$_") for qw/db_map retain_cache isolation time_zone/;
};

subtest find => sub {
    my $dbh = dbh();
    $dbh->do("CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT)");
    $dbh->do("CREATE TABLE pairs (a INTEGER, b INTEGER, name TEXT, PRIMARY KEY (a, b))");
    my $orm = DBIx::QuickORM->new(dbh => $dbh);
    my $bob = $orm->insert(users => {id => 1, name => 'bob'});
    $orm->insert(pairs => {a => 1, b => 2, name => 'p'});

    my $found = $orm->find(users => 1);
    isa_ok($found, ['DBIx::QuickORM::Row'], "find returns a row");
    ref_is($found->row_data, $bob->row_data, "the one the ORM holds");
    is($orm->find(users => {id => 1}, data => 1),         {id => 1, name => 'bob'}, "data => 1 returns the row data, and a hashref key works");
    is($orm->find(pairs => [1, 2])->field('name'),        'p',                      "an arrayref key in key order");
    is($orm->find(users => 2),                            undef,                    "undef when there is no such row");
    is($orm->find(users => 1, cache => 0)->field('name'), 'bob',                    "refresh_row's options pass through");
    like(dies { $orm->find(pairs => 1) },                     qr/^The table 'pairs' has a compound primary key/,                                                                                                     "a bad key croaks as the handle's find does");
    like(dies { $orm->find(users => 1, cahce => 0) },         qr/^Unknown argument\(s\) to find\(\): cahce\. It takes: cache, canonical, data, db, fields, raw, row_class at \Q${\__FILE__}\E line ${\__LINE__}\.$/, "An unknown option croaks, naming find()");
    like(dies { $orm->handle('users')->find(1, cahce => 0) }, qr/^Unknown argument\(s\) to find\(\): cahce/,                                                                                                         "on a handle too");
    like(dies { $orm->find(users => 1, 'cache') },            qr/^Odd number of options to find\(\)/,                                                                                                                "and so does an option without a value");

    my $copy = DBIx::QuickORM::Row->new(orm => $orm, table => 'users', row_data => {id => 1, name => 'old'});
    my $by   = $orm->find(users => $copy);
    ref_is_not($by, $copy, "A row object as the key finds a new row");
    is($copy->row_data,                                   {id => 1, name => 'old'}, "and the given row is left alone");
    is($orm->handle('users')->find($copy)->field('name'), 'bob',                    "the handle's find too");

    my $mock = mock 'DBIx::QuickORM::Map' => (around => [normalize_pk => sub { my $orig = shift; $main::NORMALIZED++; $orig->(@_) }]);
    local $main::NORMALIZED = 0;
    $orm->find(@$_) for [users => 1], [users => [1]], [users => {id => 1}], [pairs => [1, 2]], [pairs => {a => 1, b => 2}];
    is($main::NORMALIZED, 0, "Plain values need no normalizing, in any form of the key");
    $orm->find(pairs => [1, raw(2)]);
    $orm->handle('pairs')->find({a => 1, b => raw(2)});
    is($main::NORMALIZED,                        2,                        "A key with a marker is normalized once per find");
    is($orm->refresh_row(users => 1, data => 1), {id => 1, name => 'bob'}, "refresh_row takes a key in any form too");
};

{

    package My::Test::RCUser;
    use parent 'DBIx::QuickORM::Row';

    package My::Test::RCBare;
    use Object::HashBase qw{<orm <table row_data};
}

subtest table_row_class_everywhere => sub {
    my $dbh = dbh();
    $dbh->do("CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT)");
    $dbh->do("CREATE TABLE posts (id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users (id), title TEXT)");
    my $orm = DBIx::QuickORM->new(dbh => $dbh, row_classes => {users => 'My::Test::RCUser'});

    my $ann  = $orm->insert(users => {id => 1, name    => 'ann'});
    my $post = $orm->insert(posts => {id => 1, user_id => 1, title => 'hi'});

    isa_ok($ann, ['My::Test::RCUser'], "insert builds the table's row class");
    is(ref($post), 'DBIx::QuickORM::Row', "a table without one gets the default");
    isa_ok($orm->find(users => 1, cache => 0),                       ['My::Test::RCUser'], "find");
    isa_ok($orm->handle('users')->where({name => 'ann'})->only,      ['My::Test::RCUser'], "a handle");
    isa_ok($post->follow_fk('users')->only,                          ['My::Test::RCUser'], "follow_fk");
    isa_ok($orm->handle('posts')->join('users')->only->row('users'), ['My::Test::RCUser'], "a join's component row");
};

subtest bare_row_class => sub {
    my $dbh = dbh();
    $dbh->do("CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT)");
    $dbh->do("INSERT INTO users (id, name) VALUES (1, 'ann')");
    my $orm = DBIx::QuickORM->new(dbh => $dbh);

    my $bare = $orm->handle('users')->row_class('My::Test::RCBare')->first;
    isa_ok($bare, ['My::Test::RCBare'], "A class with only orm, table, row_data, and set_row_data builds rows");
    ref_is($bare->orm, $orm, "given the ORM");
    is($bare->table,    'users',                  "the table");
    is($bare->row_data, {id => 1, name => 'ann'}, "and the row data");

    ref_is($orm->update_row(users => $bare, {name => 'annie'}), $bare, "update_row returns the given row");
    is($bare->row_data->{name}, 'annie', "after handing it the new data through set_row_data");
};

subtest fresh_lookup_after_fork => sub {
    skip_all "fork is emulated with threads on Windows" if $Config{d_pseudofork};
    my $file = tempdir(CLEANUP => 1) . '/db.sqlite';
    DBI->connect("dbi:SQLite:dbname=$file", '', '', {RaiseError => 1})->do("CREATE TABLE users (id INTEGER PRIMARY KEY)");
    my $orm    = DBIx::QuickORM->new(connect => sub { DBI->connect("dbi:SQLite:dbname=$file", '', '', {RaiseError => 1}) }, time_zone => 'Europe/Paris', retain_cache => 1, enforce_canon => 0, isolation => 'server', datetime_parsers => [sub { undef }]);
    my $conn   = $orm->connection;
    my $lookup = $conn->lookup;
    my $map    = $orm->db_map;
    my $pid    = fork // die "Could not fork: $!";

    unless ($pid) {
        my $new = $orm->connection;
        my $ok  = $new != $conn && $new->lookup != $lookup && $new->db_map != $map && $map->table_ref('users') && $new->db_map->table_ref('users') == $map->table_ref('users');
        $ok &&= $new->time_zone eq 'Europe/Paris' && $new->retain_cache && !$new->enforce_canon && $new->isolation eq 'server' && @{$new->datetime_parsers} == 1;
        POSIX::_exit($ok ? 0 : 1);
    }
    waitpid($pid, 0);
    is($?, 0, "A forked child's new Connection has a fresh lookup table, its own copy of the map, and the old settings");
};

subtest lookup => sub {
    {

        package My::Uncached::Lookup;
        our @ISA = ('DBIx::QuickORM::LookupTable::Identity');
        sub caches { 0 }

        package My::Not::Lookup;
        sub new { bless {}, shift }
    }

    my $orm = DBIx::QuickORM->new(dbh => dbh());
    is($orm->lookup_class, 'DBIx::QuickORM::LookupTable::Identity', "Identity by default");
    isa_ok($orm->connection->lookup, ['DBIx::QuickORM::LookupTable::Identity'], "and the Connection builds one");

    is(DBIx::QuickORM->new(dbh => dbh(), lookup => 'Identity')->lookup_class,              'DBIx::QuickORM::LookupTable::Identity', "A bare name gets the prefix");
    is(DBIx::QuickORM->new(dbh => dbh(), lookup => '+My::Uncached::Lookup')->lookup_class, 'My::Uncached::Lookup',                  "A leading + marks a full class name");

    like(dies { DBIx::QuickORM->new(dbh => dbh(), lookup => 'No Such') },          qr/'lookup' must be a lookup table class name/,                                                  "A malformed name croaks");
    like(dies { DBIx::QuickORM->new(dbh => dbh(), lookup => 'NoSuchKind') },       qr/The lookup table class 'DBIx::QuickORM::LookupTable::NoSuchKind' could not be loaded/,        "A class that cannot be loaded croaks");
    like(dies { DBIx::QuickORM->new(dbh => dbh(), lookup => '+My::Not::Lookup') }, qr/The lookup table class 'My::Not::Lookup' does not compose DBIx::QuickORM::Role::LookupTable/, "A class without the role croaks");
    like(dies { DBIx::QuickORM->new(dbh => dbh(), lookup => '+My::Uncached::Lookup', retain_cache => 1) }, qr/'retain_cache' needs a lookup table that caches, and My::Uncached::Lookup does not/, "retain_cache croaks with a lookup table that does not cache");

    skip_all "fork is emulated with threads on Windows" if $Config{d_pseudofork};
    my $file = tempdir(CLEANUP => 1) . '/db.sqlite';
    DBI->connect("dbi:SQLite:dbname=$file", '', '', {RaiseError => 1})->do("CREATE TABLE users (id INTEGER PRIMARY KEY)");
    my $forked = DBIx::QuickORM->new(connect => sub { DBI->connect("dbi:SQLite:dbname=$file", '', '', {RaiseError => 1}) }, lookup => '+My::Uncached::Lookup');
    my $conn   = $forked->connection;
    my $pid    = fork // die "Could not fork: $!";
    unless ($pid) {
        my $ok = $forked->connection != $conn && $forked->connection->lookup->isa('My::Uncached::Lookup');
        POSIX::_exit($ok ? 0 : 1);
    }
    waitpid($pid, 0);
    is($?, 0, "A forked child's new Connection builds the same lookup table class");
};

subtest debug => sub {
    is(DBIx::QuickORM->new(dbh => dbh())->debug, undef, "No Debug object without debug");
    ok(!$INC{'DBIx/QuickORM/Debug.pm'}, "and none is loaded");

    my $orm   = DBIx::QuickORM->new(dbh => dbh(), debug => 1);
    my $debug = $orm->debug;
    isa_ok($debug, ['DBIx::QuickORM::Debug'], "debug => 1 builds one");
    ref_is($orm->connection->debug,         $debug, "passed to the Connection");
    ref_is($orm->connection->lookup->debug, $debug, "and its lookup table");

    skip_all "fork is emulated with threads on Windows" if $Config{d_pseudofork};
    my $file = tempdir(CLEANUP => 1) . '/db.sqlite';
    DBI->connect("dbi:SQLite:dbname=$file", '', '', {RaiseError => 1})->do("CREATE TABLE users (id INTEGER PRIMARY KEY)");
    $orm = DBIx::QuickORM->new(connect => sub { DBI->connect("dbi:SQLite:dbname=$file", '', '', {RaiseError => 1}) }, debug => 1);
    my $row = $orm->insert(users => {id => 1});
    my $pid = fork // die "Could not fork: $!";
    unless ($pid) {
        my $frame;
        {
            local $orm->debug->{caller} = $frame = ['main', __FILE__, __LINE__, 'test'];
            $orm->connection;
        }
        my $ok = $orm->connection->debug == $orm->debug;
        $ok &&= ($row->canon_status->{last_clear} // 0) == $frame;
        POSIX::_exit($ok ? 0 : 1);
    }
    waitpid($pid, 0);
    is($?, 0, "A forked child's new Connection keeps the Debug object, which records the reconnect as clearing everything");
};

subtest debug_caller => sub {
    my $dbh = dbh();
    $dbh->do('CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT)');
    my $orm = DBIx::QuickORM->new(dbh => $dbh, debug => 1);
    my $by  = sub { $orm->canon_status(items => $_[0])->{by} };

    my $row = $orm->insert(items => {name => 'a'});
    $orm->handle('items')->delete_row($row);
    is($by->($row), ['main', __FILE__, __LINE__ - 1, 'DBIx::QuickORM::Handle::delete_row'], "A handle's delete_row() is recorded as itself");

    $row = $orm->insert(items => {name => 'b'});
    $orm->delete_row(items => $row);
    is($by->($row), ['main', __FILE__, __LINE__ - 1, 'DBIx::QuickORM::delete_row'], "and so is the ORM's");

    $row = $orm->insert(items => {name => 'c'});
    $orm->connection->delete_row(items => $row->row_data);
    is($by->($row), ['main', __FILE__, __LINE__ - 1, 'DBIx::QuickORM::Connection::delete_row'], "and the connection's");

    $row = $orm->insert(items => {name => 'd'});
    $orm->debug->with_caller(my $set = ['X', 'f', 1, 'm'], sub { $orm->handle('items')->delete_row($row) });
    is($by->($row), $set, "A frame given to with_caller() is recorded instead");
};

subtest in_memory_fork => sub {
    skip_all "fork is emulated with threads on Windows" if $Config{d_pseudofork};
    my $orm = DBIx::QuickORM->new(connect => sub { dbh() });
    my $pid = fork // die "Could not fork: $!";
    unless ($pid) {
        my $err = (dies { $orm->connection }) // '';
        POSIX::_exit($err =~ m/^This ORM's database cannot be opened by a second connection/ ? 0 : 1);
    }
    waitpid($pid, 0);
    is($?, 0, "A forked child cannot reconnect to an in-memory database, and croaks instead of opening an empty one");
};

subtest field_read_after_fork => sub {
    skip_all "fork is emulated with threads on Windows" if $Config{d_pseudofork};
    my $dbh = dbh();
    $dbh->do("CREATE TABLE users (id INTEGER PRIMARY KEY)");
    my $orm = DBIx::QuickORM->new(connect => sub { $dbh });
    my $row = $orm->insert(users => {id => 1});
    $row->field('id');
    my $pid = fork // die "Could not fork: $!";
    unless ($pid) {
        my $id = eval { $row->field('id') } // -1;
        POSIX::_exit($id == 1 ? 0 : 1);
    }
    waitpid($pid, 0);
    is($?, 0, "A forked child reads a row's fields from the row's own table record, needing no connection");
};

subtest no_cycle => sub {
    my $dbh = dbh();
    $dbh->do("CREATE TABLE users (id INTEGER PRIMARY KEY)");
    my $orm = DBIx::QuickORM->new(dbh => $dbh, row_class => undef);
    $orm->insert(users => {id => 1});
    weaken(my $weak = $orm);
    weaken(my $conn = $orm->connection);
    undef $orm;
    is($weak, undef, "The ORM is freed once its holder lets go");
    is($conn, undef, "and so is its Connection, lookup table built and all");
};

subtest dbh_form_connector => sub {
    my $dbh = dbh();
    my $orm = DBIx::QuickORM->new(dbh => $dbh);
    ref_is($orm->connection->dbh, $dbh, "The given handle is used");
    like(dies { $orm->connector->() }, qr/^This ORM was given a 'dbh', so it cannot open another database connection\. Build the ORM with 'connect' or 'credentials' instead/, "The dbh connector returns the handle once");
};

subtest connection_forms => sub {
    like(dies { DBIx::QuickORM->new() }, qr/^new\(\) needs 'pool', or exactly one of 'dbh', 'connect', or 'credentials' at /, "A connection form is required");
    like(
        dies {
            DBIx::QuickORM->new(dbh => dbh(), connect => sub { dbh() })
        },
        qr/^new\(\) needs exactly one of .*, got: dbh, connect/,
        "Mixing forms croaks"
    );
    like(dies { DBIx::QuickORM->new(dbh         => undef) },                         qr/^'dbh' must be a DBI database handle/,                                                   "dbh must be a handle");
    like(dies { DBIx::QuickORM->new(connect     => 'nope') },                        qr/^'connect' must be a code reference/,                                                    "connect must be code");
    like(dies { DBIx::QuickORM->new(credentials => 'dbi:SQLite::memory:') },         qr/^'credentials' must be a hashref with a 'dsn'/,                                          "credentials must be a hashref");
    like(dies { DBIx::QuickORM->new(credentials => {user => 'x'}) },                 qr/^'credentials' must be a hashref with a 'dsn'/,                                          "credentials needs a dsn");
    like(dies { DBIx::QuickORM->new(credentials => {dsn => 'x', password => 'y'}) }, qr/^Unknown key\(s\) in 'credentials': password\. The keys are: attrs, dsn, pass, user at/, "Unknown credential keys croak");
    like(dies { DBIx::QuickORM->new(credentials => {dsn => 'x', attrs => []}) },     qr/^'attrs' in 'credentials' must be a hashref/,                                            "attrs must be a hashref");
    like(
        dies {
            DBIx::QuickORM->new(connect => sub { 'not a handle' })
        },
        qr/^The connection did not produce a DBI database handle/,
        "A connect sub must return a handle"
    );
};

subtest sql_builder => sub {
    my $default = DBIx::QuickORM->new(dbh => dbh())->sql_builder;
    isa_ok($default, ['DBIx::QuickORM::SQLBuilder::SQLAbstract'], "The default builder is constructed");
    isa_ok(DBIx::QuickORM->new(dbh => dbh(), sql_builder => 'DBIx::QuickORM::SQLBuilder::SQLAbstract')->sql_builder, ['DBIx::QuickORM::SQLBuilder::SQLAbstract'], "A class name is constructed");
    ref_is(DBIx::QuickORM->new(dbh => dbh(), sql_builder => $default)->sql_builder, $default, "An object is used as given");
};

subtest where_builders => sub {
    my @default = map { "DBIx::QuickORM::WhereBuilder::$_" } qw/RawSQL Simple SQLAbstract/;
    is(DBIx::QuickORM->new(dbh => dbh())->where_builders, \@default, "RawSQL, Simple, then SQLAbstract by default");

    my $one = DBIx::QuickORM->new(dbh => dbh(), where_builders => ['DBIx::QuickORM::WhereBuilder::SQLAbstract']);
    is($one->where_builders, ['DBIx::QuickORM::WhereBuilder::SQLAbstract'], "A list of classes replaces it");

    my $obj = bless {}, 'My::WhereObj';
    {
        no strict 'refs';
        *{'My::WhereObj::can_build_where'} = sub { 1 };
        *{'My::WhereObj::build_where'}     = sub { ('1 = 1', []) };
        *{'My::WhereObj::DOES'}            = sub { $_[1] eq 'DBIx::QuickORM::Role::WhereBuilder' || $_[0]->SUPER::DOES($_[1]) };
    }
    ref_is(DBIx::QuickORM->new(dbh => dbh(), where_builders => [$obj])->where_builders->[0], $obj, "An object is used as given");

    like(dies { DBIx::QuickORM->new(dbh => dbh(), where_builders => 'x') },                     qr/^'where_builders' must be a non-empty arrayref of where builders/,                                         "A list is required");
    like(dies { DBIx::QuickORM->new(dbh => dbh(), where_builders => []) },                      qr/^'where_builders' must be a non-empty arrayref of where builders/,                                         "with at least one builder");
    like(dies { DBIx::QuickORM->new(dbh => dbh(), where_builders => [[]]) },                    qr/^'where_builders' must be a non-empty arrayref of where builders/,                                         "each a class or object");
    like(dies { DBIx::QuickORM->new(dbh => dbh(), where_builders => ['No::Such::Where']) },     qr/^'where_builders' names the class 'No::Such::Where', which could not be loaded/,                           "A class that cannot be loaded croaks");
    like(dies { DBIx::QuickORM->new(dbh => dbh(), where_builders => ['DBIx::QuickORM::Row']) }, qr/^'where_builders' names 'DBIx::QuickORM::Row', which does not compose DBIx::QuickORM::Role::WhereBuilder/, "A class without the role croaks");
};

subtest argument_checks => sub {
    like(dies { DBIx::QuickORM->new(dbh => dbh(), bogus => 1, other => 2) }, qr/^Unknown argument\(s\) to new\(\): bogus, other/, "Unknown arguments croak");
    is(
        warnings {
            like(dies { DBIx::QuickORM->new(dbh()) }, qr/^new\(\) takes name => value pairs or one hashref, such as new\(dbh => \$dbh\) at \Q${\__FILE__}\E line ${\__LINE__}\.$/, "An odd list of arguments croaks");
        },
        [],
        "and Perl does not warn about a line of the library",
    );
    like(
        dies {
            DBIx::QuickORM->new(dbh => dbh(), connector => sub { })
        },
        qr/^Unknown argument\(s\) to new\(\): connector/,
        "Internal slots are not arguments"
    );

    my @bad = (
        [row_class        => {},                      qr/'row_class' must be a class name or undef/],
        [row_class        => '',                      qr/'row_class' must be a class name or undef/],
        [retain_cache     => [],                      qr/'retain_cache' must be a boolean/],
        [enforce_canon    => {},                      qr/'enforce_canon' must be a boolean/],
        [time_zone        => '',                      qr/'time_zone' must be a time zone name/],
        [sql_builder      => [],                      qr/'sql_builder' must be a class name or object/],
        [sql_builder      => 'No::Such::Builder',     qr/'sql_builder' names the class 'No::Such::Builder', which could not be loaded/],
        [sql_builder      => 'DBIx::QuickORM::Row',   qr/'sql_builder' must compose DBIx::QuickORM::Role::SQLBuilder/],
        [datetime_parsers => sub { },                 qr/'datetime_parsers' must be an arrayref of parsers/],
        [datetime_parsers => ['No::Such::Parser'],    qr/'datetime_parsers' names the class 'No::Such::Parser', which could not be loaded/],
        [datetime_parsers => ['DBIx::QuickORM::Row'], qr/'datetime_parsers' names the class 'DBIx::QuickORM::Row', which has no parse_datetime\(\) method/],
        [datetime_parsers => ['not a class'],         qr/'datetime_parsers' must be an arrayref of parsers/],
        [datetime_parsers => [{}],                    qr/'datetime_parsers' must be an arrayref of parsers/],
    );
    for my $case (@bad) {
        my ($arg, $val, $re) = @$case;
        like(dies { DBIx::QuickORM->new(dbh => dbh(), $arg => $val) }, $re, "Bad '$arg' croaks");
    }
};

subtest handle_takes_one_argument => sub {
    my $dbh = dbh();
    $dbh->do("CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT)");
    $dbh->do("INSERT INTO users (id, name) VALUES (1, 'ann'), (2, 'bob')");
    my $orm = DBIx::QuickORM->new(dbh => $dbh);

    my $line;
    like(
        dies { $line = __LINE__; $orm->handle('users', {id => 1})->delete },
        qr/^handle\(\) takes one argument: a table name, .* Put a condition in where\(\), such as handle\('users'\)->where\(\{id => 1\}\) at \Q${\__FILE__}\E line $line\./,
        "A condition after the table name croaks at the caller's line",
    );
    is($dbh->selectcol_arrayref('SELECT id FROM users ORDER BY id'), [1, 2], "and no row is deleted");
};

subtest temp_table_hashref => sub {
    my $dbh = dbh();
    $dbh->do("CREATE TABLE t1 (id INTEGER PRIMARY KEY)");
    my $orm = DBIx::QuickORM->new(dbh => $dbh);

    my $t = $orm->temp_table({b => {db_type => 'integer', primary_key => 1}, a => {db_type => 'text', not_null => 1}});
    $t->handle->insert({a => 'x', b => 1});
    is($t->handle->only->field('a'),                                                                          'x',        "A hashref of columns builds a temporary table");
    is([map { $_->[1] } @{$orm->connection->dbh->selectall_arrayref("PRAGMA table_info(" . $t->name . ")")}], ['a', 'b'], "with its columns in name order");
    is($orm->connection->db_map->pk($t->name),                                                                ['b'],      "and the key a column declares");

    my $pair = $orm->temp_table({x => {db_type => 'integer'}, y => {db_type => 'integer'}}, pk => ['y', 'x']);
    is($orm->connection->db_map->pk($pair->name), ['y', 'x'], "'pk' gives a compound key, in its own order");
    my $sql = $orm->temp_table({k => \'INTEGER PRIMARY KEY', v => {db_type => 'text'}});
    is($orm->connection->db_map->pk($sql->name), ['k'], "A column may be SQL");

    my $line = __LINE__ + 1;
    like(dies { $orm->temp_table({a => {db_type => 'integer', bogus => 1}}) }, qr/^column 'a' got unknown option\(s\): bogus\. It takes: [\w, ]+ at \S+ line \d+\.\n    \(from temp_table\(\) at \Q${\__FILE__}\E line $line\)\n\z/, "A column's errors keep their place and add the caller's line");
    like(dies { $orm->temp_table({a => {}}) },                                 qr/^The column 'a' of the temporary table '\w+' has no type for SQLite.*\n    \(from temp_table\(\) at /,                                             "and so do errors while it is built");
    like(dies { $orm->temp_table({a => {type => 'integer'}}) },                qr/^'type' takes a class .* The column 'a' of the temporary table '\w+' has the type 'integer', which could not be loaded/,                           "The error for a type of the database in 'type' names the column and the table");
    like(dies { $orm->temp_table('x', pk => ['a']) }, qr/^temp_table\(\) takes its definition first or last/, "An option's arrayref is no definition");
    my $last = $orm->temp_table(pk => ['x', 'y'], {x => {db_type => 'integer'}, y => {db_type => 'integer'}});
    is($orm->connection->db_map->pk($last->name), ['x', 'y'], "The definition may come last");
    like(dies { $orm->temp_table(['SELECT id FROM t1']) },                 qr/^temp_table\(\) takes a SELECT as \\\[\$sql, \@binds\], not a plain arrayref/, "A plain arrayref says to wrap it");
    like(dies { $orm->temp_table({x => {db_type => 'integer'}}, 'name') }, qr/^temp_table\(\) takes its definition first or last/,                           "A definition in an even list croaks");
    like(dies { $orm->temp_table(pk => {}) },                              qr/^temp_table\(\): 'pk' must be an arrayref of field names/,                     "A bad option value gets its own error");
    isa_ok($orm->temp_table(undef, name => 'built'), ['DBIx::QuickORM::SchemaBuilder::Table::Temp'], "An undef definition gives the builder");
    my $view = $orm->temp_view(pk => ['id'], $orm->handle('t1'));
    is($view->kind, 'view', "for a view too");

    like(dies { $orm->temp_table('x', pk => ['a']) }, qr/ A definition is a block, \\%columns, a handle, \\\[\$select, \@binds\], or \\\$create_sql at /, "The error says what a definition of a table is");
    like(dies { $orm->temp_view('x', pk => ['a']) },  qr/ A definition is a handle, \\\$select, or \\\[\$select, \@binds\] at /,                          "and what one of a view is");

    like(dies { $orm->temp_table({a => {db_type => 'integer'}}, pk => ['nope']) }, qr/uses the column 'nope' in a key or an index, but has no column of that name.*\n    \(from temp_table\(\) at /s, "'pk' must name a column");
    like(dies { $orm->handle('t1')->temp_table({a => 1}) },                        qr/^temp_table\(\) on a handle takes only name => value options/,                                                  "A handle's temp_table takes no columns");

    like(dies { $orm->temp_table({}) },            qr/^temp_table\(\\%columns\) needs at least one column at /,                                                 "No columns croak");
    like(dies { $orm->temp_table({a => 'text'}) }, qr/^temp_table\(\\%columns\): the column 'a' needs a hashref of its options, \\\$sql, or an sql\(\) marker/, "A column without an options hashref croaks");
    like(
        dies { $orm->temp_table({a => {db_type => 'integer', primary_key => 1}}, pk => ['a']) },
        qr/^temp_table\(\\%columns\) takes the key from 'pk' or from 'primary_key' on columns, not both/,
        "A key given twice croaks"
    );
};

subtest driver_rejection => sub {
    my $dbh = DBI->connect('dbi:NullP:', '', '', {RaiseError => 1});
    like(
        dies { DBIx::QuickORM->new(dbh => $dbh) },
        qr/^Unsupported database driver 'DBD::NullP'\. Supported drivers are: DBD::/,
        "A driver missing from the table croaks, naming the supported ones",
    );
};

subtest loading => sub {
    my $orm = DBIx::QuickORM->new(dbh => dbh());

    is($orm->require_type('JSON'),                               'DBIx::QuickORM::Type::JSON',        "require_type gives a built-in type's class");
    is($orm->require_type('+DBIx::QuickORM::Test::Type::Upper'), 'DBIx::QuickORM::Test::Type::Upper', "and loads one named with +");
    ok(DBIx::QuickORM::Test::Type::Upper->can('deflate'), "loaded");
    like(dies { $orm->require_type('Nope') },          qr/^The type 'Nope' could not be loaded/,                      "A type that cannot load croaks");
    like(dies { $orm->require_type('Nope', 'types') }, qr/^'types' names the type 'Nope', which could not be loaded/, "naming the context when given");

    my $plus = "The type name 'My::Nope' stands for DBIx::QuickORM::Type::My::Nope. Write '+My::Nope' for the class My::Nope itself. ";
    my $type = "'type' takes a class that converts values, and 'db_type' takes a type of the database. ";
    like(dies { $orm->require_type('My::Nope',    'types') },                        qr/^\Q$plus\E'types' names the type 'My::Nope', which could not be loaded: Can't locate/,                       "A full class name without the plus gets a hint in front of Perl's text");
    like(dies { $orm->require_type('integer',     "column 'id'") },                  qr/^\Q$type\EThe column 'id' has the type 'integer', which could not be loaded: Can't locate/,                  "as does a type of the database in a column");
    like(dies { $orm->require_type('+My::Nope',   'types') },                        qr/^'types' names the type '\+My::Nope', which could not be loaded: Can't locate/,                              "but not a name with the plus");
    like(dies { $orm->require_type('varchar(20)', "column 'id' of the table 't'") }, qr/^\Q$type\EThe column 'id' of the table 't' has the type 'varchar\(20\)', which is not a valid type name at/, "A type of the database that cannot be a class name gets the hint too");
    like(dies { $orm->require_type('a-b',         "field 'id' of the table 't'") },  qr/^The field 'id' of the table 't' has the type 'a-b', which is not a valid type name at/,                     "The context may be a field");
    like(dies { $orm->require_type('a-b') }, qr/^The type 'a-b' is not a valid type name at/, "or missing");

    my $broken = "package DBIx::QuickORM::Type::Test::Broken; require No::Such::Module; 1;";
    local @INC = (sub { $_[1] eq 'DBIx/QuickORM/Type/Test/Broken.pm' ? \$broken : () }, @INC);
    like(dies { $orm->require_type('Test::Broken', 'types') }, qr/^'types' names the type 'Test::Broken', which could not be loaded: Can't locate No\/Such\/Module/, "nor a class that exists but fails to load");

    ok(lives { $orm->load_row_class('DBIx::QuickORM::Test::RowNS::Users') }, "load_row_class loads a row class");
    ok(DBIx::QuickORM::Test::RowNS::Users->can('new'),                       "loaded");
    like(dies { $orm->load_row_class('Not a class') },                              qr/^The row class 'Not a class' is not a valid package name/,                      "A bad name croaks");
    like(dies { $orm->load_row_class('DBIx::QuickORM::Test::RowNSBroken::Users') }, qr/^The row class 'DBIx::QuickORM::Test::RowNSBroken::Users' could not be loaded/, "A class that fails to load croaks");

    is(DBIx::QuickORM::Util::load_class('The JSON type', 'DBIx::QuickORM::Type::JSON'), 1, "load_class returns true for a class it loads");
    like(dies { DBIx::QuickORM::Util::load_class('My plugin', 'No::Such::Plugin') }, qr/^My plugin could not be loaded: /, "and croaks for a missing module, naming what it loads");
    is(DBIx::QuickORM::Util::load_class('My plugin', 'No::Such::Plugin', 1), 0, "unless missing_ok, which returns false");
    like(
        dies { DBIx::QuickORM::Util::load_class('A row class', 'DBIx::QuickORM::Test::RowNSNested::Users', 1) },
        qr{^A row class could not be loaded: Can't locate DBIx/QuickORM/Test/NoSuchDependency\.pm},
        "An error inside the module, here a module it uses that is missing, croaks even with missing_ok",
    );
};

done_testing;
