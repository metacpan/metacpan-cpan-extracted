# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Row.pm. Whenever an example there
# changes, change its copy here to match: t/acceptance/Examples.t fails while any example has no copy
# in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my %credentials = (dsn => $db->connect_string, user => $db->username, pass => $db->password);

    # SYNOPSIS
    {
        my $orm = DBIx::QuickORM->new(credentials => \%credentials);

        my $bob = $orm->insert(users => {name => 'Bob'});

        my $name = $bob->field('name');
        $bob->update({email => 'bob@example.com'});

        my @posts = $bob->follow_fk('posts')->all;

        is($name,                'Bob',             "insert returns a row");
        is($bob->field('email'), 'bob@example.com', "update changes it");
        is(\@posts,              [],                "follow_fk");

        # qorm_table
        my $users = $bob->qorm_table;    # DBIx::QuickORM::Map::Table(users)

        is("$users", 'DBIx::QuickORM::Map::Table(users)', "the row's table object");
    }

    # SYNOPSIS: a subclass
    {

        package My::User;
        use parent 'DBIx::QuickORM::Row';

        sub display_name {
            my $self  = shift;
            my $email = $self->field('email');
            return $self->field('name') . (defined($email) ? " <$email>" : '');
        }

        package main;

        my $orm = DBIx::QuickORM->new(
            credentials => \%credentials,
            row_classes => {users => 'My::User'},
        );

        my $who = $orm->insert(users => {name => 'Carol'})->display_name;    # 'Carol'

        is($who, 'Carol', "the row class's method works");

        # fast_bless
        my $fast = My::User->fast_bless;                                     # 1, because display_name does not change how rows are built

        is($fast, 1, "a subclass without init is blessed directly");
    }
};

done_testing;
