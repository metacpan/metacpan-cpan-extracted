# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Registry/Dialect.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

# register, at file scope so the package is defined once.
{

    package My::Dialect::Acme;
    use parent 'DBIx::QuickORM::Dialect';
    use DBIx::QuickORM::Registry::Dialect;

    DBIx::QuickORM::Registry::Dialect->register(drivers => ['Acme']);
}

isa_ok(DBIx::QuickORM::Dialect->for_name('acme'), ['My::Dialect::Acme'], "for_name() finds the registered dialect by its name");

# SYNOPSIS
{
    use DBIx::QuickORM::Registry::Dialect;

    my $class = DBIx::QuickORM::Registry::Dialect->class_for_name('postgresql');
    # 'DBIx::QuickORM::Dialect::PostgreSQL'

    my $sqlite = DBIx::QuickORM::Registry::Dialect->class_for_driver('SQLite');
    # 'DBIx::QuickORM::Dialect::SQLite'

    is($class,  'DBIx::QuickORM::Dialect::PostgreSQL', "the class for a name");
    is($sqlite, 'DBIx::QuickORM::Dialect::SQLite',     "the class for a driver");
}

# load_core_dialects
{
    DBIx::QuickORM::Registry::Dialect->load_core_dialects;

    ok(DBIx::QuickORM::Dialect::Oracle->can('new'), "the core dialects are loaded");
}

# class_for_name
{
    my $class = DBIx::QuickORM::Registry::Dialect->class_for_name('MariaDB');
    # 'DBIx::QuickORM::Dialect::MariaDB'

    is($class, 'DBIx::QuickORM::Dialect::MariaDB', "a name in any case");
}

# class_for_driver
{
    my $class = DBIx::QuickORM::Registry::Dialect->class_for_driver('Pg');
    # 'DBIx::QuickORM::Dialect::PostgreSQL'

    is($class, 'DBIx::QuickORM::Dialect::PostgreSQL', "a driver");
}

# class_for_odbc
{
    my $class = DBIx::QuickORM::Registry::Dialect->class_for_odbc('Microsoft SQL Server');
    # 'DBIx::QuickORM::Dialect::SQLServer'

    is($class, 'DBIx::QuickORM::Dialect::SQLServer', "an ODBC name");
}

# dialect_keys
{
    my @keys = DBIx::QuickORM::Registry::Dialect->dialect_keys;
    # ('any', 'any_mysql', 'duckdb', 'exasol', 'firebird', 'mariadb', 'mysql', 'oracle', 'postgresql',
    #  'sqlite', 'sqlserver')

    is(\@keys, bag { item $_ for 'any', 'any_mysql', 'duckdb', 'exasol', 'firebird', 'mariadb', 'mysql', 'oracle', 'postgresql', 'sqlite', 'sqlserver'; etc }, "the dialect keys");
}

# dialect_pairs
{
    my ($sql, $options) = DBIx::QuickORM::Registry::Dialect->dialect_pairs(
        'schema_sql',
        [
            postgresql => 'CREATE EXTENSION citext',
            any        => undef,
            depends    => ['users'],
        ],
        options => ['depends'],
    );

    my $pg      = $sql->{postgresql};     # 'CREATE EXTENSION citext'
    my $depends = $options->{depends};    # ['users']

    is($sql,     {postgresql => 'CREATE EXTENSION citext', any => undef}, "the dialect pairs");
    is($pg,      'CREATE EXTENSION citext',                               "an entry");
    is($depends, ['users'],                                               "an option, apart");
}

done_testing;
