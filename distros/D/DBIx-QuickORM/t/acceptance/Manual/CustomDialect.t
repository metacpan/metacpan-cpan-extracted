# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/CustomDialect.pm. Whenever an example there
# changes, change its copy here to match: t/acceptance/Examples.t fails while any example has no copy in an example
# test.
use Test2::V0;

use lib 't/lib';

use DBI;
use DBIx::QuickORM;
use DBIx::QuickORM::Test::SQLite;

# CHANGING A SHIPPED DIALECT
{

    package My::Dialect::Lite;
    use parent 'DBIx::QuickORM::Dialect::SQLite';
    use DBIx::QuickORM::Registry::Dialect;

    sub name         { 'Lite' }
    sub db_type_keys { ('lite', 'sqlite', 'any') }
    sub bind_limit   { 100 }                         # smaller multi-row statements

    sub db_type_map {
        my $self = shift;
        my $map  = $self->SUPER::db_type_map;
        $map->{common_map}->{json} = 'text';
        return $map;
    }

    DBIx::QuickORM::Registry::Dialect->register();

    1;

    package main;

    my $orm = DBIx::QuickORM->new(
        connect => sub { DBI->connect('dbi:SQLite:dbname=:memory:', '', '', {RaiseError => 1}) },
        dialect => 'My::Dialect::Lite',
    );

    my $dialect = $orm->connection->dialect;
    my $limit   = $dialect->bind_limit;                 # 100
    my $types   = $dialect->type_info->{common_map};    # json => 'text', and SQLite's other column types

    is([$limit, @{$types}{qw/json decimal/}], [100, 'text', 'text'], "The dialect's limit and column type apply");
}

# A DIALECT FOR ANOTHER DATABASE
{

    package My::Dialect::Tiny;
    use parent 'DBIx::QuickORM::Dialect';
    use DBIx::QuickORM::Registry::Dialect;

    # Names to look for in per-database settings, such as {tiny => 'text', any => 'varchar(50)'}
    sub db_type_keys { ('tiny', 'any') }

    # SQLite stores a time as the text it is given. DateTime::Format::Pg keeps the time zone offset and fractions of a
    # second. DateTime::Format::SQLite converts times to UTC, drops the fractions, and cannot read an offset such as
    # -08:00.
    sub datetime_format { ('DateTime::Format::Pg', 'DateTime::Format::Pg') }
    sub namespace       { 'main' }
    sub init_session    { }

    sub read_server_version {
        my ($class, $dbh) = @_;
        my ($version) = $dbh->selectrow_array('SELECT sqlite_version()');
        return $class->version_number($version);
    }

    sub tables_sql {
        return "SELECT name, CASE type WHEN 'view' THEN 'view' END FROM sqlite_master WHERE type IN ('table', 'view')";
    }

    sub fields_sql {
        return <<"    SQL";
        SELECT m.name, f.name, f.type, NULL, f.pk, NULL
          FROM sqlite_master m
          JOIN pragma_table_info(m.name) f
    SQL
    }

    sub pk_sql {
        return <<"    SQL";
        SELECT m.name, f.name
          FROM sqlite_master m
          JOIN pragma_table_info(m.name) f
         WHERE f.pk > 0
      ORDER BY m.name, f.pk
    SQL
    }

# This database has no unique or foreign keys to report
    sub unique_sql { 'SELECT NULL, NULL, NULL WHERE 1 = 0' }
    sub fk_sql     { 'SELECT NULL, NULL, NULL, NULL, NULL WHERE 1 = 0' }

    DBIx::QuickORM::Registry::Dialect->register(drivers => ['Tiny']);

    1;

    package main;

    my $dbh = DBI->connect('dbi:SQLite:dbname=:memory:', '', '', {RaiseError => 1});
    $dbh->do('CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT)');

    my $orm = DBIx::QuickORM->new(dbh => $dbh, dialect => 'My::Dialect::Tiny');
    my $ann = $orm->insert(users => {name => 'Ann'});
    $ann->update({name => 'Ann B'});

    my $id   = $ann->field('id');      # 1
    my $name = $ann->field('name');    # 'Ann B'

    is([$id, $name], [1, 'Ann B'], "A dialect on the base class inserts and updates a row");
}

# COLUMN TYPES
{

    package My::Dialect::Bank;
    use parent 'DBIx::QuickORM::Dialect';

    sub db_type_map {
        my $self = shift;

        my %types = (
            integer  => {category => 'integer', affinity => 'numeric', bits => 64},
            dec      => {category => 'decimal', affinity => 'numeric', args => ['precision', 'scale'], max_size => 38},
            currency => {category => 'decimal', affinity => 'numeric'},
            varchar  => {category => 'string',  affinity => 'string', args => ['size'], max_size => 4000},
            guid     => {category => 'uuid',    affinity => 'string'},
            uuid     => {alias_of => 'guid'},
        );
        $types{json} = {category => 'json', affinity => 'string', no_key => 1} if ($self->server_version // 0) >= 5_000_000;

        my %common = (
            uuid         => 'guid',
            decimal      => 'dec(38,10)',
            text         => 'varchar(4000)',
            money_amount => 'currency',
        );
        return {db_types => \%types, common_map => \%common};
    }

    1;

    package My::Type::Amount;
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';

    sub inflate { my ($class, $raw)   = @_; $raw }
    sub deflate { my ($class, $value) = @_; $value }

    sub db_type_map {
        return {
            common_names => ['money_amount', 'decimal'],
            dialects     => {any_mysql => 'decimal(18,2)'},
            claims       => ['currency'],                     # under autotype, take these fields
        };
    }

    1;

    package main;

    use DBIx::QuickORM::Process::TypeMapper;

    my %column = (name => 'total', type => 'My::Type::Amount');
    my %written;
    for my $dialect (My::Dialect::Bank->new, map { DBIx::QuickORM::Dialect->for_name($_) } 'postgresql', 'mysql', 'sqlite') {
        my $mapper = DBIx::QuickORM::Process::TypeMapper->new(dialect => $dialect);
        $written{$dialect->name} = $mapper->db_type_for(\%column);
    }
    # Bank 'currency', PostgreSQL 'numeric', MySQL 'decimal(18,2)', SQLite 'text'

    is(\%written, {Bank => 'currency', PostgreSQL => 'numeric', MySQL => 'decimal(18,2)', SQLite => 'text'}, "Each database gives Amount its best column type");

    require DBIx::QuickORM::Type::UUID;
    my $mapper = DBIx::QuickORM::Process::TypeMapper->new(dialect => My::Dialect::Bank->new, types => ['My::Type::Amount', 'DBIx::QuickORM::Type::UUID']);
    is($mapper->orm_type_for(total => $mapper->dialect->field_facts('currency')), 'My::Type::Amount',           "Amount takes a currency field");
    is($mapper->orm_type_for(total => $mapper->dialect->field_facts('dec(9,2)')), undef,                        "but not a decimal");
    is($mapper->orm_type_for(id    => $mapper->dialect->field_facts('uuid')),     'DBIx::QuickORM::Type::UUID', "and UUID takes a uuid");
}

# STARTING FROM THE GENERIC DIALECT
{

    package My::Dialect::DB2;
    use parent 'DBIx::QuickORM::Dialect::Generic';

    sub savepoint_sql { "SAVEPOINT $_[1] ON ROLLBACK RETAIN CURSORS" }

    1;

    package main;

    my $db2 = My::Dialect::DB2->new(
        schema     => 'APP',
        limit      => 'fetch',
        savepoints => 1,
    );

    my $savepoint = $db2->savepoint_sql('one');    # 'SAVEPOINT one ON ROLLBACK RETAIN CURSORS'

    is($savepoint, 'SAVEPOINT one ON ROLLBACK RETAIN CURSORS', "The subclass writes its own savepoint");
}

done_testing;
