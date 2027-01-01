# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/BulkInsert.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test qw/do_for_all_dbs db_sets/;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });
    my $dbh = $orm->connection->dbh;

    # The ORM is in the default read_back mode, where a call that needs RETURNING warns unless it says so.
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings => @_ };

    # INSERTING MANY ROWS
    # in void context the rows go in, and nothing is read back
    $orm->insert_many(users => [{name => 'Ann'}, {name => 'Bob'}]);

    # the same, on a table handle
    $orm->handle('users')->insert_many([{name => 'Cy'}, {name => 'Di'}]);

    # how many rows went in
    my $count = $orm->insert_many(
        users => [{name => 'Eve'}, {name => 'Fay'}],
        count => 1,
    );    # 2

    is($count,                                                         2,                         "count gives how many rows went in");
    is($dbh->selectcol_arrayref("SELECT name FROM users ORDER BY id"), [qw/Ann Bob Cy Di Eve Fay/], "the rows are in, in void context and through a table handle too");

    # an arrayref of row objects
    my $users = $orm->insert_many(
        users     => [{name => 'Gus'}, {name => 'Hal'}],
        read_back => 'full',
    );
    my $id = $users->[0]->field('id');

    # hashrefs instead of row objects
    my $data = $orm->insert_many(
        users     => [{name => 'Ida'}],
        data      => 1,
        read_back => 'full',
    );

    is([map { $_->field('name') } @$users], ['Gus', 'Hal'], "insert_many returns an arrayref of the new rows");
    ok($id,                   "with the keys the database generated");
    ok($users->[0]->is_canon, "canonical");
    is([sort keys %{$users->[0]->row_data}], [qw/created email id name prefs uuid/], "with every field of the table, defaults included");
    is(ref($data->[0]),                      'HASH',                                 "data gives hashrefs");
    is($data->[0]->{name},                   'Ida',                                  "of the new rows");

    # ALL OR NOTHING, in its own scope since the example declares $count again
    {
        my $before     = $orm->handle('users')->count;
        my $statements = 0;
        local $dbh->{Callbacks} = {prepare => sub { $statements++ if $_[1] =~ m/^INSERT/; return }};

        # more binds than one statement holds, so this takes two statements
        my @many = map { {name => "User $_", email => "user$_\@example.com"} } 1 .. 40_000;

        $many[-1]->{email} = 'user1@example.com';    # a duplicate, in the last row

        # this fails, and no row goes in, not even from the first statement
        my $ok = eval { $orm->insert_many(users => \@many); 1 };

        my $count = $orm->handle('users')->count;    # the same as before the call

        ok(!$ok, "the duplicate makes insert_many fail");
        is($@->kind,    'unique_violation', "with the database's error");
        is($statements, 2,                  "two statements");
        is($count,      $before,            "and no row went in");

        delete $dbh->{Callbacks};
    }

    # INSERTING WITHOUT A SAVEPOINT, in its own scope since the example declares $ok again
    {
        my $savepoints = 0;
        local $dbh->{Callbacks} = {do => sub { $savepoints++ if $_[1] =~ m/^SAVEPOINT/; return }};

        my $ok = eval {
            $orm->txn(sub {
                $orm->insert_many(
                    users     => [{name => 'Jo'}, {name => 'Kim'}],
                    savepoint => 0,
                );
                $orm->insert_many(
                    users     => [{name => 'Lu'}, {name => 'Mo'}],
                    savepoint => 0,
                );
                1;    # otherwise the second insert_many() returns its rows
            });
        };

        ok($ok, "the transaction commits");
        is($savepoints,                                                                                              0,                  "with no savepoint");
        is($dbh->selectcol_arrayref("SELECT name FROM users WHERE name IN ('Jo', 'Kim', 'Lu', 'Mo') ORDER BY name"), [qw/Jo Kim Lu Mo/], "and the rows are in");

        delete $dbh->{Callbacks};
    }

    is(\@warnings, [], "no example warns");
};

# GETTING ROWS BACK ON A DATABASE WITHOUT RETURNING, on the MySQL family, with DocSchema's users table as generated for MySQL,
# except CURRENT_TIMESTAMP(6): MySQL 8.0 and later refuse a datetime(6) default without the precision.
my %family = map { $_->{name} => $_->{family} } grep { $_->{family} eq 'MySQL' || $_->{family} eq 'MariaDB' } db_sets();
local $ENV{QORM_TEST_SETS} = join ',' => sort keys %family;

# Run it only where such a set is available: an empty QORM_TEST_SETS means every set.
%family and do_for_all_dbs {
    my ($db, $set) = @_;
    $db->connect->do(<<'    SQL');
    CREATE TABLE `users` (
        `id`         integer         AUTO_INCREMENT,

        `uuid`       binary(16)                                               UNIQUE,
        `name`       text                                         NOT NULL,
        `email`      varchar(255)                                             UNIQUE,
        `prefs`      json,
        `created`    datetime(6)     DEFAULT CURRENT_TIMESTAMP(6) NOT NULL,

        PRIMARY KEY (`id`)
    )
    SQL
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });

    # every row carries its whole primary key
    my $rows = $orm->insert_many(
        users => [
            {id => 1, name => 'A'},
            {id => 2, name => 'B'},
        ],
    );

    my $name = $rows->[0]->field('name');    # already fetched, so no query is sent

    is($name,                            'A',    "$set->{name}: the field reads back");
    is([map { $_->field('id') } @$rows], [1, 2], "$set->{name}: insert_many gives both rows with their keys");
};

done_testing;
