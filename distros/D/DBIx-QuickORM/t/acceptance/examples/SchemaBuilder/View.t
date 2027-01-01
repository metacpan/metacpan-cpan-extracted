# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/SchemaBuilder/View.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has no
# copy in an example test.
use Test2::V0 '!check';    # the DSL's schema keywords have a check keyword

use DBIx::QuickORM::SchemaBuilder::View;

## no critic
{

    package My::App;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        table users => schema {
            column id    => sub { db_type 'integer'; primary_key };
            column name  => sub { db_type 'text' };
            column email => sub { db_type 'text' };
        };

        # SYNOPSIS
        view example_users => sub {
            elective;    # no view on the other databases
            schema {
                view_sql
                    postgresql => q{SELECT id, name FROM users WHERE email ILIKE '%@example.com'},
                    any_mysql  => q{SELECT id, name FROM users WHERE email LIKE '%@example.com'},
                    any        => undef,
                    depends    => ['users'];
            };
        };
    };
}
## use critic

# SYNOPSIS
{
    my @pg = My::App->build_sql(dialect => 'postgresql');
    like($pg[-1], qr/^CREATE VIEW "example_users" AS SELECT id, name FROM users WHERE email ILIKE/, "PostgreSQL gets the view");

    my @mysql = My::App->build_sql(dialect => 'mysql');
    like($mysql[-1], qr/WHERE email LIKE/, "MySQL gets its own query");

    my @sqlite = My::App->build_sql(dialect => 'sqlite');
    ok(!(grep { m/example_users/ } @sqlite), "SQLite gets no view");
}

# add_sql
my $view = DBIx::QuickORM::SchemaBuilder::View->new(name => 'shouted');
$view->add_sql(
    any => sub {
        my $orm = shift;    # an offline ORM, which only builds SQL
        $orm->handle('users')->fields({id => 'id', shout => \'upper(name)'});
    },
    depends => ['users'],
    columns => {shout => 'text'},    # a computed column's type
);

# spec
{
    my $spec = $view->spec;
    # {
    #     entries => [{
    #         sql     => {any => sub {...}},
    #         depends => ['users'],
    #         columns => {shout => 'text'},
    #     }],
    # }

    is($spec,                                    {entries => [{sql => {any => T()}, depends => ['users'], columns => {shout => 'text'}}]}, "an entry per add_sql call");
    is(ref($spec->{entries}->[0]->{sql}->{any}), 'CODE',                                                                                   "the query as given");
}

done_testing;
