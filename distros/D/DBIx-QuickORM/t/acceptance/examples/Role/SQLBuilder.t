# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Role/SQLBuilder.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

# Records each request a handle sends, then builds it as the default builder does.
package My::Recorder {
    use parent 'DBIx::QuickORM::SQLBuilder::SQLAbstract';
    our @CALLS;
    for my $method (qw/select update combine_where/) {
        no strict 'refs';
        my $super = "DBIx::QuickORM::SQLBuilder::SQLAbstract::$method";
        *{$method} = sub { my $self = shift; push @CALLS => [$method, @_]; $self->$super(@_) };
    }
}

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my %credentials = (dsn => $db->connect_string, user => $db->username, pass => $db->password);

    # SYNOPSIS
    {
        $db->connect->do("INSERT INTO users (name) VALUES ('Bob')");
        my @statements;
        my $guard = on_execute { push @statements => $_[0] };

        package My::SQLBuilder;
        use Role::Tiny::With qw/with/;
        with 'DBIx::QuickORM::Role::SQLBuilder';

        use DBIx::QuickORM::SQLBuilder::SQLAbstract;

        # the ORM calls new() without arguments on a class it is given
        sub new { bless {inner => DBIx::QuickORM::SQLBuilder::SQLAbstract->new}, shift }

        sub select {
            my ($self, $source, $dialect, %request) = @_;
            my ($sql, $binds) = $self->{inner}->select($source, $dialect, %request);
            return ("/* my-app */ $sql", $binds);
        }

        sub count         { my $self = shift; $self->{inner}->count(@_) }
        sub update        { my $self = shift; $self->{inner}->update(@_) }
        sub delete        { my $self = shift; $self->{inner}->delete(@_) }
        sub combine_where { my $self = shift; $self->{inner}->combine_where(@_) }

        package main;

        my $orm = DBIx::QuickORM->new(
            credentials => \%credentials,
            sql_builder => 'My::SQLBuilder',    # a class name or an object
        );

        # runs: /* my-app */ SELECT ... FROM "users" WHERE ( "name" = ? )
        my @bobs = $orm->handle('users')
            ->where({name => 'Bob'})
            ->all;

        isa_ok($orm->sql_builder, ['My::SQLBuilder'], "the ORM built the builder from its class");
        is(scalar(@bobs), 1, "the handle found the row through it");
        like($statements[-1], qr{^/\* my-app \*/ SELECT .* FROM "users" WHERE \( "name" = \? \)$}, "the SELECT went through the builder");
        $db->connect->do('DELETE FROM users');
    }

    my $orm = DBIx::QuickORM->new(credentials => \%credentials, sql_builder => 'My::Recorder');
    $orm->insert(users => {name => 'Bob'});

    # select
    {
        local @My::Recorder::CALLS;

        my $h = $orm->handle('users')
            ->fields(['name'])
            ->where({name => 'Bob'})
            ->order_by('name')
            ->limit(10);

        my @bobs = $h->all;

        # asks the SQL builder for
        my ($sql, $binds) = $orm->sql_builder->select(
            $h->source,
            $orm->connection->dialect,
            fields         => ['name', 'id'],    # the handle adds the primary key
            where          => {name => 'Bob'},
            where_builders => $orm->where_builders,
            order_by       => 'name',
            limit          => 10,
        );

        is(scalar(@My::Recorder::CALLS), 2, "the handle asked once, the example once");
        my ($sent, $shown) = @My::Recorder::CALLS;
        is([@{$sent}[0 .. 2]], [@{$shown}[0 .. 2]], "same method, source, and dialect");
        is({@{$sent}[3 .. $#$sent]}, {@{$shown}[3 .. $#$shown]}, "the request the handle sent is the one shown");
        is($sql, 'SELECT "name", "id" FROM "users" WHERE ( "name" = ? ) ORDER BY "name" LIMIT 10', "the SQL");
        is(scalar(@bobs), 1, "the handle found Bob");
    }

    # update
    {
        my $uid = $orm->handle('users')->first->field('id');
        $orm->insert(posts => {id => 7, user_id => $uid, title => 'Seven', views => 3});
        local @My::Recorder::CALLS;

        use DBIx::QuickORM::Value qw/sql/;

        my $h = $orm->handle('posts')->where({id => 7});
        $h->update({views => sql('views + ?', 1)});

        # asks the SQL builder for
        my ($sql, $binds) = $orm->sql_builder->update(
            $h->source,
            $orm->connection->dialect,
            {views => sql('views + ?', 1)},    # sql and binary markers as given
            where          => {id => 7},
            where_builders => $orm->where_builders,
        );

        is($orm->handle('posts')->where({id => 7})->data_only->first->{views}, 4, "post 7 was updated by the marker's SQL");

        my @updates = grep { $_->[0] eq 'update' } @My::Recorder::CALLS;
        is(scalar(@updates), 2, "the handle asked once, the example once");
        my ($sent, $shown) = @updates;
        is($sent, $shown, "the request the handle sent is the one shown");
        is($sent->[3]->{views}->kind, 'sql', "the marker reached the builder as given");
        is($sql, 'UPDATE "posts" SET "views" = views + ? WHERE ( "id" = ? )', "the SQL");
    }

    # combine_where
    {
        local @My::Recorder::CALLS;

        my $either = $orm->handle('users')
            ->where({name => 'Bob'})
            ->or({name => 'Ann'});

        # asks the SQL builder for
        my $where = $orm->sql_builder->combine_where(
            op    => 'or',
            left  => {name => 'Bob'},
            right => {name => 'Ann'},
        );
        # the default builder: {-or => [{name => 'Bob'}, {name => 'Ann'}]}
        # which becomes $either->where

        my ($sent, $shown) = @My::Recorder::CALLS;
        is({@{$sent}[1 .. $#$sent]}, {@{$shown}[1 .. $#$shown]}, "the request the handle sent is the one shown");
        is($where,          {-or => [{name => 'Bob'}, {name => 'Ann'}]}, "the default builder's result");
        is($either->where,  $where,                                      "the new handle's where");
        is($either->count,  1,                                           "it runs");
    }
};

done_testing;
