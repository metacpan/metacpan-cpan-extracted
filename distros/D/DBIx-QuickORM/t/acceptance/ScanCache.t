# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBI;
use DBIx::QuickORM;
use DBIx::QuickORM::Test;

# Counts the scans this process runs.
my $SCANS = 0;
{
    no warnings 'redefine';
    my $scan = \&DBIx::QuickORM::Dialect::scan;
    *DBIx::QuickORM::Dialect::scan = sub { $SCANS++; $scan->(@_) };
}

sub scans_during {
    my ($code) = @_;
    my $before = $SCANS;
    $code->();
    return $SCANS - $before;
}

do_for_all_dbs {
    my ($db, $set) = @_;
    my $family = $set->{family};

    $db->connect->do("CREATE TABLE sc_docs (id INTEGER NOT NULL PRIMARY KEY, body JSON)");

    my $connect = sub { $db->connect };
    my ($first, $second);

    subtest once_per_process => sub {
        is(scans_during(sub { $first  = DBIx::QuickORM->new(connect => $connect, types    => {sc_docs => {body => 'JSON'}}, omit => {sc_docs => ['body']}) }), 1, "The first ORM for a database scans it");
        is(scans_during(sub { $second = DBIx::QuickORM->new(connect => $connect, autotype => undef) }), 0, "a second one does not");

        is($first->db_map->field(sc_docs => 'body')->{orm_type},    'DBIx::QuickORM::Type::JSON', "Each ORM applies its own arguments to its copy");
        is($second->db_map->field(sc_docs => 'body')->{orm_type},   undef,                        "so the second, naming no type and with autotype off, has none");
        is($first->db_map->table_ref('sc_docs')->{default_fields},  ['id'],                       "including its default fields");
        is($second->db_map->table_ref('sc_docs')->{default_fields}, undef,                        "which the second ORM's copy does not have");
        ok($first->db_map != $second->db_map, "and the maps are separate objects");
    };

    subtest rescan => sub {
        $db->connect->do("CREATE TABLE sc_later (id INTEGER NOT NULL PRIMARY KEY)");

        my $stale = DBIx::QuickORM->new(connect => $connect);
        ok(!$stale->db_map->table_ref('sc_later'), "A table made after the first scan is not seen");

        my $fresh;
        is(scans_during(sub { $fresh = DBIx::QuickORM->new(connect => $connect, rescan => 1) }), 1, "rescan scans again");
        ok($fresh->db_map->table_ref('sc_later'), "and sees the new table");

        my $after;
        is(scans_during(sub { $after = DBIx::QuickORM->new(connect => $connect) }), 0, "It refreshed the cache, so the next ORM does not scan");
        ok($after->db_map->table_ref('sc_later'), "and sees the new table too");
    };

    subtest db_map => sub {
        is(scans_during(sub { DBIx::QuickORM->new(connect => $connect, db_map => $first->db_map, rescan => 1) }), 0, "A given db_map is never scanned, even with rescan");
    };

    subtest fork => sub {
        skip_all "$family cannot open a second connection in a child" unless $first->connection->dialect->supports_second_connection($first->connection->dbh);

        my $pid = fork // die "Could not fork: $!";
        unless ($pid) {
            my $n = scans_during(sub { DBIx::QuickORM->new(connect => $connect) });
            exit($n == 0 ? 0 : 1);
        }
        waitpid($pid, 0);
        is($?, 0, "A forked child uses the cache it inherited");
    };

    subtest namespace => sub {
        skip_all "only PostgreSQL has a search path to change" unless $family eq 'PostgreSQL';

        $db->connect->do("CREATE SCHEMA sc_other");
        $db->connect->do("CREATE TABLE sc_other.sc_elsewhere (id INTEGER NOT NULL PRIMARY KEY)");

        my $other;
        my $elsewhere = sub { my $dbh = $db->connect; $dbh->do("SET search_path TO sc_other"); $dbh };
        is(scans_during(sub { $other = DBIx::QuickORM->new(connect => $elsewhere) }), 1, "Another schema of the same database is scanned on its own");
        ok($other->db_map->table_ref('sc_elsewhere') && !$other->db_map->table_ref('sc_docs'), "and gets its own map");

        # The same current schema with a longer search path names a type found on the path without its schema.
        $db->connect->do("CREATE TYPE sc_other.sc_status AS ENUM ('on', 'off')");
        $db->connect->do("CREATE TABLE sc_typed (id INTEGER NOT NULL PRIMARY KEY, status sc_other.sc_status)");
        my $long   = sub { my $dbh = $db->connect; $dbh->do("SET search_path TO public, sc_other"); $dbh };
        my $named  = DBIx::QuickORM->new(connect => $connect, rescan => 1)->db_map->field(sc_typed => 'status')->{db_type};
        my $listed = DBIx::QuickORM->new(connect => $long)->db_map->field(sc_typed => 'status')->{db_type};
        isnt($listed, $named, "A search path that changes how a type is named gets its own scan ($named, $listed)");

        # A DSN without a database, pointed elsewhere by PGDATABASE.
        $db->connect->do("CREATE DATABASE sc_two");
        my $two = DBI->connect($db->connect_string('sc_two'), $db->username, $db->password, {RaiseError => 1, AutoCommit => 1});
        $two->do("CREATE TABLE sc_only_two (id INTEGER NOT NULL PRIMARY KEY)");
        $two->disconnect;
        (my $bare = $db->connect_string('postgres')) =~ s/dbname=[^;]*;?//;
        my $via_env = sub {
            my ($name) = @_;
            local $ENV{PGDATABASE} = $name;
            return DBIx::QuickORM->new(connect => sub { DBI->connect($bare, $db->username, $db->password, {RaiseError => 1, AutoCommit => 1}) })->db_map;
        };
        ok($via_env->('quickdb') && $via_env->('sc_two')->table('sc_only_two'), "The same DSN reaching another database through PGDATABASE gets its own scan");

        # Another server on the same port, in another socket directory, with a database of the same name.
        return unless $set->{name} eq 'postgresql';    # one version is enough, starting a server is slow
        require DBIx::QuickDB;
        my $second = DBIx::QuickDB->build_db(sc_second => {driver => 'PostgreSQL', fast_destroy => 1});
        $second->connect->do("CREATE TABLE sc_on_second (id INTEGER NOT NULL PRIMARY KEY)");
        is($second->connect->{pg_port}, $db->connect->{pg_port}, "The second server listens on the same port");
        # Both reached by one DSN with no host, the server picked by a PGHOST set only while connecting.
        my $hostless = sub {
            my ($server) = @_;
            my ($dir)    = $server->connect_string =~ m/host=([^;]+)/;
            return sub { local $ENV{PGHOST} = $dir; DBI->connect('dbi:Pg:dbname=quickdb', $server->username, $server->password, {RaiseError => 1, AutoCommit => 1}) };
        };
        DBIx::QuickORM->new(connect => $hostless->($db));
        my $map = DBIx::QuickORM->new(connect => $hostless->($second))->db_map;
        ok($map->table_ref('sc_on_second') && !$map->table_ref('sc_docs'), "and gets its own scan, though the DSN and port are the same");
    };
};

subtest in_memory => sub {
    for my $driver (qw/SQLite DuckDB/) {
        next unless eval "require DBD::$driver; 1";
        for my $n (1, 2) {
            my $dbh = DBI->connect("dbi:$driver:dbname=:memory:", '', '', {RaiseError => 1, AutoCommit => 1});
            $dbh->do("CREATE TABLE mem_$n (id INTEGER NOT NULL PRIMARY KEY)");

            my $orm;
            is(scans_during(sub { $orm = DBIx::QuickORM->new(dbh => $dbh) }), 1,          "$driver: in-memory database $n is scanned");
            is([sort keys %{$orm->db_map->tables}],                           ["mem_$n"], "$driver: and sees only its own table");
        }
    }
};

done_testing;
