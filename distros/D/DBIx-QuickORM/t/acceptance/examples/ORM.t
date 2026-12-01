# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/ORM.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has
# no copy in an example test.
use Test2::V0 '!check';    # the DSL's :schema has a check keyword

use lib 't/lib';

use File::Path qw/make_path/;
use File::Temp qw/tempdir/;

# The schema building modules, written where Perl finds them, since an ORM class finds its table classes on disk.
my $LIB;

BEGIN {
    $LIB = tempdir(CLEANUP => 1);
    my %modules = (
        'My/Shop.pm' => <<'PERL',
package My::Shop;
use DBIx::QuickORM::DSL qw/:orm enum/;

enum status => [qw/open shipped/];

orm { };

1;
PERL
        'My/Shop/Orders.pm' => <<'PERL',
package My::Shop::Orders;
use DBIx::QuickORM::DSL qw/:table :schema/;

table { name 'orders' };

schema {
    column 'id'     => sub { db_type 'integer'; primary_key; identity };
    column 'status' => sub { enum 'status'; not_null; default 'open' };
    column 'total'  => {
        db_type => 'numeric(10,2)',
        check   => \'total >= 0',
    };
};

1;
PERL
        'My/Shop/Customers.pm' => <<'PERL',
package My::Shop::Customers;
use DBIx::QuickORM::DSL qw/:table :schema/;

table { name 'customers' };

schema {
    column 'id'   => sub { db_type 'integer'; primary_key; identity };
    column 'name' => sub { db_type 'text'; not_null };
};

1;
PERL
    );

    for my $file (sort keys %modules) {
        make_path("$LIB/" . ($file =~ s{/[^/]+$}{}r));
        open(my $fh, '>', "$LIB/$file") or die "Could not write $file: $!";
        print $fh $modules{$file};
        close($fh);
    }
}

use lib $LIB;

use DBIx::QuickORM::Test::Examples;

use My::Shop;

subtest build_sql => sub {
    # One string: CREATE TYPE "status" ..., then the two CREATE TABLEs
    my $sql = My::Shop->build_sql(
        dialect => 'postgresql',
        pretty  => 1,
    );

    # One statement each, for MariaDB 10.6
    my @sql = My::Shop->build_sql(
        dialect => 'mariadb',
        version => '10.6',
    );

    # Only the orders table, and the enum it uses: no customers
    my $orders = My::Shop->build_sql(
        dialect => 'postgresql',
        tables  => ['orders'],
    );

    like($sql, qr/^CREATE TYPE "status" AS ENUM \('open', 'shipped'\);\n\nCREATE TABLE "customers" \(\n    "id".*\n\nCREATE TABLE "orders" \(\n    "id"/s, "pretty: the enum, a blank line, then each table, a column per line");
    is(scalar(@sql), 2, "MariaDB writes the enum into the column: a statement per table");
    like($sql[1], qr/^CREATE TABLE `orders` \(/, "in list context, each statement");
    like($orders, qr/^CREATE TYPE "status".*;\nCREATE TABLE "orders" \("id"/s, "tables limits it, and keeps the enum the table uses");
    unlike($orders, qr/customers/, "and leaves the other tables out");

    {
        my $sql  = My::Shop->enum_sql(dialect => 'postgresql');    # CREATE TYPE "status" AS ENUM ('open', 'shipped');
        my @none = My::Shop->enum_sql(dialect => 'sqlite');        # (): the column is text with CHECK ("status" IN (...))

        is($sql,   qq{CREATE TYPE "status" AS ENUM ('open', 'shipped');\n}, "enum_sql: the named enums");
        is(\@none, [],                                                     "none on SQLite");
        like(scalar(My::Shop->build_sql(dialect => 'sqlite')), qr/"status" text .*CHECK \("status" IN \('open', 'shipped'\)\)/, "where the column is text with a CHECK");
    }

    {
        my $orm = My::Shop->offline(dialect => 'postgresql');

        my $pk = $orm->db_map->pk('orders');    # ['id']

        # A query croaks: an offline ORM has no database.
        my $ok = eval { $orm->handle('orders')->count; 1 };    # false

        is($pk, ['id'], "offline: the map the definitions describe");
        ok(!$ok, "a query croaks");
        like($@, qr/An offline ORM has no database/, "saying why");
    }

    {
        my $map   = My::Shop->db_map_from_schema(dialect => 'postgresql');
        my $field = $map->field(orders => 'total');    # {type => 'numeric', ...}

        isa_ok($map, ['DBIx::QuickORM::Map'], "db_map_from_schema: a map");
        is($field->{type}, 'numeric', "with the fields as defined");
    }
};

# In a subtest, so do_for_pg's skip without PostgreSQL skips only this part.
subtest postgresql => sub {
do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my $dbh = $db->connect;

    package My::ORM;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        retain_cache 1;
    };

    package main;

    my $orm = My::ORM->new(
        dbh   => $dbh,
        types => {users => {prefs => undef}},
    );

    isa_ok($orm, ['DBIx::QuickORM::ORM', 'DBIx::QuickORM'], "an ORM class builds the ORM");
    is($orm->retain_cache,                                1,     "with its orm block's settings");
    is($orm->db_map->field(users => 'prefs')->{orm_type}, undef, "and the arguments to new");

    # Precedence
    {

        package My::Blog;
        use DBIx::QuickORM::DSL ':orm';

        orm {
            retain_cache 0;
            override(retain_cache => 1);                      # beats the keyword
            override(types => {users => {prefs => undef}});
        };

        package main;

        my $orm = My::Blog->new(
            dbh   => $dbh,
            types => {users => {created => undef}},    # merges with prefs per field
        );

        # retain_cache is 1. types merge per field: override's users.prefs entry
        # and new's users.created entry both apply, so neither field has a type.

        is($orm->retain_cache,                                  1,     "override beats the keyword");
        is($orm->db_map->field(users => 'prefs')->{orm_type},   undef, "override's types stay");
        is($orm->db_map->field(users => 'created')->{orm_type}, undef, "and new's merge with them");
    }

    # Schema building needs a database with none of the schema, and identity columns PostgreSQL 10.
    return unless $dbh->{pg_server_version} >= 100000;
    my %credentials = (dsn => $db->connect_string, user => $db->username, pass => $db->password);

    {
        # A new, empty database: creates the status enum type, then the tables,
        # then scans as usual.
        my $orm = My::Shop->new(
            credentials => \%credentials,
            deploy      => 1,
        );

        my $order = $orm->insert(orders => {total => 5});    # status 'open', the default

        is($order->field('status'), 'open', "deploy built the schema, then new scanned it");
    }

    $dbh->do($_) for 'DROP TABLE orders', 'DROP TABLE customers', 'DROP TYPE status';

    {
        My::Shop->build_schema(credentials => \%credentials);

        my $orm = My::Shop->new(credentials => \%credentials);    # the usual scan finds orders

        is($orm->handle('orders')->count, 0, "build_schema built it, without an ORM");
    }
};
};

done_testing;
