# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/RowClasses.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    my ($dsn, $user, $pass) = ($db->connect_string, $db->username, $db->password);
    $db->connect->do($SCHEMA);

    # A ROW CLASS FOR ONE TABLE
    package My::User;
    use parent 'DBIx::QuickORM::Row';

    sub posts { $_[0]->follow_fk('posts') }                 # a handle on this user's posts
    sub theme { ($_[0]->field('prefs') // {})->{theme} }    # from the inflated JSON

    # rows have no setters, so write through update()
    sub change_email { $_[0]->update({email => $_[1]}) }

    package main;

    my $orm = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        row_classes => {users => 'My::User'},
    );

    my $ann   = $orm->insert(users => {name => 'Ann', prefs => {theme => 'dark'}});
    my $theme = $ann->theme;                                                          # 'dark'

    my $post  = $orm->insert(posts => {user_id => $ann->field('id'), title => 'Hi'}); # a DBIx::QuickORM::Row
    my $count = $ann->posts->count;                                                   # 1
    $ann->change_email('ann@example.com');

    isa_ok($ann,  ['My::User'],            "users rows are the table's class");
    isa_ok($post, ['DBIx::QuickORM::Row'], "posts rows are the default class");
    ok(!$post->isa('My::User'), "and not the users class");
    is($theme,               'dark',            "a method over the inflated field");
    is($count,               1,                 "a method returning a handle");
    is($ann->field('email'), 'ann@example.com', "a method writing through update");

    # A ROW CLASS FOR EVERY TABLE
    package My::Row;
    use parent 'DBIx::QuickORM::Row';

    sub id { $_[0]->field('id') }    # every table here has an id field

    package main;

    my $app = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        row_class   => 'My::Row',                                     # the default for every table
        row_classes => {users => 'My::User'},                         # except users
    );

    my $hi = $app->handle('posts')->where({title => 'Hi'})->only;
    my $id = $hi->id;

    isa_ok($hi, ['My::Row'], "the ORM's row class covers a table without one of its own");
    is($id, $post->field('id'), "and its method works");
    ok(!$app->find(users => $ann->field('id'))->can('id'), "users rows are My::User, which has no id method");

    # A ROW BLOCK
    {
        eval <<'PERL' or die $@;
    package My::App::Row;
    use DBIx::QuickORM::DSL ':row';

    row {
        parent;    # DBIx::QuickORM::Row
    };

    sub label { my $self = shift; $self->table . ' #' . $self->field('id') }

    1;
PERL

        my $labeled = DBIx::QuickORM->new(
            credentials => {
                dsn  => $dsn,
                user => $user,
                pass => $pass,
            },
            row_class   => 'My::App::Row',
        );

        my $label = $labeled->handle('posts')->where({title => 'Hi'})->only->label;    # 'posts #1'

        isa_ok('My::App::Row', ['DBIx::QuickORM::Row'], "parent with no class extends DBIx::QuickORM::Row");
        is($label, 'posts #' . $post->field('id'), "the ORM's rows have the class's methods");
    }

    # A CLASS PER TABLE, BY NAME
    package My::Rows::Users;
    use parent 'DBIx::QuickORM::Row';

    sub name { $_[0]->field('name') }

    package main;

    my $named = DBIx::QuickORM->new(
        credentials   => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        row_namespace => 'My::Rows',
    );

    my $ned  = $named->insert(users => {name => 'Ned'});                                    # a My::Rows::Users
    my $who  = $ned->name;
    my $note = $named->insert(posts => {user_id => $ned->field('id'), title => 'Note'});    # no My::Rows::Posts: a DBIx::QuickORM::Row

    isa_ok($ned, ['My::Rows::Users'], "row_namespace gives users its class by name");
    is($who,       'Ned',                 "and its method works");
    is(ref($note), 'DBIx::QuickORM::Row', "a table without a class there keeps the default");
    $named->delete_row(posts => $note);
    $named->delete_row(users => $ned);

    package My::Rows::Person;
    use parent 'DBIx::QuickORM::Row';

    package main;

    my $people = DBIx::QuickORM->new(
        credentials    => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        row_namespace  => 'My::Rows',
        row_class_name => sub { $_[0] eq 'users' ? 'Person' : undef },
    );

    my $pat = $people->insert(users => {name => 'Pat'});    # a My::Rows::Person

    isa_ok($pat,                                                                    ['My::Rows::Person'],    "row_class_name names the class part");
    isa_ok($people->insert(posts => {user_id => $pat->field('id'), title => 'Hi'}), ['DBIx::QuickORM::Row'], "undef keeps the default");
    $people->handle('posts')->where({user_id => $pat->field('id')})->delete;
    $people->delete_row(users => $pat);

    # GENERATED CLASSES AND ACCESSORS
    {
        my $gen = DBIx::QuickORM->new(
            credentials => {
                dsn  => $dsn,
                user => $user,
                pass => $pass,
            },
            generate_row_classes => {namespace => 'My::Gen', accessors => 1},
        );

        my $amy   = $gen->insert(users => {name    => 'Amy'});                     # a My::Gen::Users
        my $post  = $gen->insert(posts => {user_id => $amy->id, title => 'Hi'});
        my $title = $post->title;                                                  # 'Hi'
        my $raw   = $post->title(raw => 1);                                        # raw_field('title')
        my $ok    = $post->title(set => 'Hello');                                  # update(), 1 when written
        my $hit   = $post->title(cas => 'Howdy');                                  # cas_update(), 0 if the title changed
        my $by    = $post->user;                                                   # the users row for Amy
        my @posts = $amy->posts_via_user->all;                                     # her posts, through a handle

        is(ref($amy),      'My::Gen::Users', "generate_row_classes");
        is($title,         'Hi',             "a field accessor");
        is($raw,           'Hi',             "raw");
        is($ok,            1,                "set");
        is($hit,           1,                "cas");
        is($by->name,      'Amy',            "a foreign key accessor");
        is(scalar(@posts), 1,                "a reverse accessor");

        package My::Post;
        use DBIx::QuickORM::DSL ':row';

        row {
            parent;
            accessors;                                                           # one for every field and foreign key
            field_accessors {title => 'headline'};                               # headline() in place of title()
            fk_accessors    {author => ['users', link => {user_id => 'id'}]};    # author() in place of user()
        };

        sub qorm_single_table { 'posts' }    # the table that this class is for

        package main;

        my $mine = DBIx::QuickORM->new(
            credentials => {
                dsn  => $dsn,
                user => $user,
                pass => $pass,
            },
            row_classes => {posts => 'My::Post'},
        );

        my $hi       = $mine->insert(posts => {user_id => $amy->id, title => 'Hi'});
        my $headline = $hi->headline;                                                  # 'Hi'
        my $author   = $hi->author;                                                    # the users row

        is($headline, 'Hi', "field_accessors renames");
        ok(!My::Post->can('title') && !My::Post->can('user'), "renamed and listed names replace the generated ones");
        is($author->field('name'), 'Amy', "fk_accessors");
        $gen->handle('posts')->where({user_id => $amy->id})->delete;
        $gen->delete_row(users => $amy);
    }

    # HASHREFS
    my @data = $app->handle('users')->data_only->all;       # copies of the row data
    my $name = $data[0]->{name};
    my $json = $data[0]->{prefs};                           # not inflated: JSON text

    my $plain = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        row_class   => undef,                                         # hashrefs for every table
    );

    my $bob  = $plain->insert(users => {name => 'Bob'});                 # {id => ..., name => 'Bob', email => undef, ...}
    my $same = $plain->find(users => $bob->{id});
    my $new  = $plain->update_row(users => $bob, {name => 'Robert'});    # new row data, $bob is unchanged
    my $gone = $plain->delete_row(users => $new);                        # 1

    is(ref($data[0]), 'HASH', "data_only gives hashrefs");
    is($name,         'Ann',  "holding the row data");
    like($json, qr/^\{"theme":\s*"dark"\}$/, "not inflated");
    is(ref($bob),    'HASH', "row_class undef on the ORM gives hashrefs");
    is($bob->{name}, 'Bob',  "with the values");
    ok(exists($bob->{email}) && !defined($bob->{email}), "NULL is undef");
    is($same,                                                     {%$bob},  "find gives the same row data");
    is($new->{name},                                              'Robert', "update_row returns the new row data");
    is($bob->{name},                                              'Bob',    "and leaves the given hashref alone");
    is($gone,                                                     1,        "delete_row deletes by the row data's key");
    is($plain->handle('users')->where({name => 'Robert'})->count, 0,        "and the row is gone");

    # ROWS NOT IN THE DATABASE
    my $draft = $orm->vivify(users => {name => 'Draft'});    # nothing written yet
    $draft->modify({email => 'draft@example.com'});
    my $stored = $draft->is_in_db;                           # false

    $draft->insert;                                          # now it is
    $draft->update({name => 'Final'});

    $draft->delete;
    my $deleted = $draft->was_deleted;                       # true
    $draft->insert;                                          # back in, with the same key

    ok(!$stored,         "a vivified row is not in the database");
    ok($deleted,         "a deleted row was_deleted");
    ok($draft->is_in_db, "inserted again");
    is($orm->find(users => $draft->field('id'), cache => 0)->field('email'), 'draft@example.com', "with what modify set");
    $draft->delete;

    # JSON
    {
        my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });    # the default row class

        use JSON::PP;

        my $ann  = $orm->insert(users => {name => 'Ann'});
        my $data = $ann->TO_JSON;                                                          # {id => 1, name => 'Ann', created => '2024-02-03T04:05:06Z', ...}
        my $text = JSON::PP->new->convert_blessed->encode([$orm->handle('users')->all]);

        like($data, {name => 'Ann', created => qr/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?Z\z/}, "TO_JSON() returns the fields, with a time as ISO 8601");
        like($text, qr/^\[\{.*"name":"Ann"/,                                                      "a JSON encoder calls it");
    }

    package My::User;
    use parent 'DBIx::QuickORM::Row';

    # created as epoch seconds, and prefs left out
    sub TO_JSON {
        my $self = shift;
        my $json = $self->SUPER::TO_JSON();
        delete $json->{prefs};
        $json->{created} = $self->field('created')->datetime_ref->epoch if defined $json->{created};
        return $json;
    }

    package main;

    {
        my $json = $orm->insert(users => {name => 'Eve', prefs => {theme => 'dark'}})->TO_JSON;
        like($json->{created}, qr/^\d+\z/, "an override returns its own form");
        ok(!exists($json->{prefs}), "leaving out what it wants");
    }

    # THE ROLE
    package My::RawRow;
    use Object::HashBase qw{<orm <table row_data <qorm_table};
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Row';

    # raw by default, but inflated_field() still inflates
    sub field  { my $self = shift; $self->raw_field(@_) }
    sub fields { my $self = shift; $self->raw_fields(@_) }

    package main;

    my $raw = $app->handle('users')->where({id => $ann->field('id')})->row_class('My::RawRow')->only;    # one query's rows

    my $text  = $raw->field('prefs');                                                                    # JSON text
    my $prefs = $raw->inflated_field('prefs');                                                           # {theme => 'dark'}

    isa_ok($raw, ['My::RawRow'], "a handle row_class builds the class");
    like($text, qr/^\{"theme":\s*"dark"\}$/, "field gives the raw form");
    is($prefs, {theme => 'dark'}, "inflated_field still inflates");

    package My::Bare;
    use Object::HashBase qw{<orm <table row_data};

    package main;

    my $bare = $app->handle('users')->row_class('My::Bare')->one;
    my $data = $bare->row_data;                                                                          # the class has no field(), update(), or other row methods unless you add them

    isa_ok($bare, ['My::Bare'], "a class with only the attributes works");
    is($data->{name}, 'Ann', "holding the row data");
    ok(!$bare->can('field'), "with nothing the class did not add");
    ref_is($bare->orm, $app, "orm");
    is($bare->table, 'users', "table");
};

done_testing;
