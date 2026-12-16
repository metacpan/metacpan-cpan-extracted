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
    for my $method (qw/select count update delete combine_where/) {
        no strict 'refs';
        my $super = "DBIx::QuickORM::SQLBuilder::SQLAbstract::$method";
        *{$method} = sub { my $self = shift; push @CALLS => [$method, @_]; $self->$super(@_) };
    }
}

# The request the handle sent, then the one the example shows, are the same.
sub same_request {
    my ($method, $name)  = @_;
    my ($sent,   $shown) = grep { $_->[0] eq $method } @My::Recorder::CALLS;
    my $args = $method eq 'combine_where' ? 1 : $method eq 'update' ? 4 : 3;
    is([@{$sent}[0 .. $args - 1]],   [@{$shown}[0 .. $args - 1]],    "$name: the same arguments");
    is({@{$sent}[$args .. $#$sent]}, {@{$shown}[$args .. $#$shown]}, "$name: the same request");
}

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my %credentials = (dsn => $db->connect_string, user => $db->username, pass => $db->password);
    $db->connect->do("INSERT INTO users (name) VALUES ('Bob')");

    # SYNOPSIS
    {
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

        # /* my-app */ SELECT ... FROM "users" WHERE ( "name" = ? )
        my @bobs = $orm->handle('users')->where({name => 'Bob'})->all;

        is(scalar(@bobs), 1, "the handle found the row through it");
        like($statements[-1], qr{^/\* my-app \*/ SELECT .* FROM "users" WHERE \( "name" = \? \)$}, "the SELECT went through the builder");
    }

    my $orm = DBIx::QuickORM->new(credentials => \%credentials, sql_builder => 'My::Recorder');

    # select
    {
        local @My::Recorder::CALLS;

        my $h = $orm->handle('users')->fields(['name'])->where({name => 'Bob'})->order_by('name')->limit(10);

        my @bobs = $h->all;

        # The handle makes this call to the SQL builder:
        my ($sql, $binds) = $orm->sql_builder->select(
            $h->source,
            $orm->connection->dialect,
            fields         => ['name', 'id'],         # the handle adds the primary key
            where          => {name => 'Bob'},
            where_builders => $orm->where_builders,
            arrays_as      => $orm->arrays_as,
            order_by       => 'name',
            limit          => 10,
        );

        same_request(select => 'select');
    }

    # count
    {
        local @My::Recorder::CALLS;

        my $n = $orm->handle('users')->where({name => 'Bob'})->count;

        # The handle makes this call to the SQL builder:
        my ($sql, $binds) = $orm->sql_builder->count(
            $orm->handle('users')->source,
            $orm->connection->dialect,
            where          => {name => 'Bob'},
            where_builders => $orm->where_builders,
            arrays_as      => $orm->arrays_as,
        );

        same_request(count => 'count');
    }

    # update
    {
        $orm->insert(posts => {id => 7, user_id => $orm->handle('users')->first->field('id'), title => 'Seven'});
        local @My::Recorder::CALLS;

        use DBIx::QuickORM::Value qw/sql/;

        my $h = $orm->handle('posts')->where({id => 7});
        $h->update({views => sql('views + ?', 1)});

        # The handle makes this call to the SQL builder:
        my ($sql, $binds) = $orm->sql_builder->update(
            $h->source,
            $orm->connection->dialect,
            {views => sql('views + ?', 1)},
            where          => {id => 7},
            where_builders => $orm->where_builders,
            arrays_as      => $orm->arrays_as,
        );

        same_request(update => 'update');
    }

    # delete
    {
        local @My::Recorder::CALLS;

        $orm->handle('posts')->where({views => 0})->delete;

        # The handle makes this call to the SQL builder:
        my ($sql, $binds) = $orm->sql_builder->delete(
            $orm->handle('posts')->source,
            $orm->connection->dialect,
            where          => {views => 0},
            where_builders => $orm->where_builders,
            arrays_as      => $orm->arrays_as,
        );

        same_request(delete => 'delete');
    }

    # combine_where
    {
        local @My::Recorder::CALLS;

        my $either = $orm->handle('users')->where({name => 'Bob'})->or({name => 'Ann'});

        # The handle makes this call to the SQL builder:
        my $where = $orm->sql_builder->combine_where(
            op    => 'or',
            left  => {name => 'Bob'},
            right => {name => 'Ann'},
        );
        # the default builder: {-or => [{name => 'Bob'}, {name => 'Ann'}]}

        same_request(combine_where => 'combine_where');
        is($where, {-or => [{name => 'Bob'}, {name => 'Ann'}]}, "the default builder's result");
    }
};

done_testing;
