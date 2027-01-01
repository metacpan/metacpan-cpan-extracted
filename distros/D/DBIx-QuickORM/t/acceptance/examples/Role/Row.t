# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Role/Row.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has
# no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Value qw/sql/;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my %credentials = (dsn => $db->connect_string, user => $db->username, pass => $db->password);
    my $orm         = DBIx::QuickORM->new(credentials => \%credentials, read_back => 'full');

    # SYNOPSIS
    {
        my $ann = $orm->insert(
            users => {
                name  => 'Ann',
                prefs => {theme => 'dark'},
            },
        );

        my $name  = $ann->field('name');
        my $theme = $ann->field('prefs')->{theme};    # inflated from JSON to Perl data
        my $json  = $ann->raw_field('prefs');         # the JSON text

        $ann->update({email => 'ann@example.com'});

        my $post  = $ann->insert_fk('posts', {title => 'Hello'});
        my @posts = $ann->follow_fk('posts')->all;

        $post->delete;

        is($name,  'Ann',  "field");
        is($theme, 'dark', "an inflated field");
        like($json, qr/^\{"theme":\s*"dark"\}$/, "raw_field gives the JSON text");
        is($ann->field('email'),         'ann@example.com', "update");
        is($post->field('user_id'),      $ann->field('id'), "insert_fk links the post");
        is(scalar(@posts),               1,                 "follow_fk finds it");
        is($orm->handle('posts')->count, 0,                 "delete");
    }

    # TO_JSON
    {
        use JSON::PP;

        my $ann = $orm->insert(
            users => {
                name  => 'Ann',
                prefs => {theme => 'dark'},
            },
        );
        my $data = $ann->TO_JSON;                                   # {id => 1, name => 'Ann', prefs => {theme => 'dark'}, created => '2024-02-03T04:05:06Z', ...}
        my $text = JSON::PP->new->convert_blessed->encode($ann);    # calls TO_JSON()

        like($data, {name => 'Ann', prefs => {theme => 'dark'}, created => qr/Z\z/}, "TO_JSON()");
        like($text, qr/"theme":"dark"/,                                              "through an encoder");
    }

    # SYNOPSIS: a row class of your own
    {

        package My::Row;
        use Object::HashBase qw{<orm <table row_data <qorm_table};
        use Role::Tiny::With qw/with/;
        with 'DBIx::QuickORM::Role::Row';

        # field() returns raw values. inflated_field() still inflates.
        sub field  { my $self = shift; $self->raw_field(@_) }
        sub fields { my $self = shift; $self->raw_fields(@_) }

        package main;

        my $orm = DBIx::QuickORM->new(
            credentials => \%credentials,
            row_class   => 'My::Row',
        );

        my $bob = $orm->insert(
            users => {
                name  => 'Bob',
                prefs => {theme => 'dark'},
            },
        );
        my $text  = $bob->field('prefs');             # the JSON text
        my $prefs = $bob->inflated_field('prefs');    # {theme => 'dark'}

        isa_ok($bob, ['My::Row'], "rows use the class");
        like($text, qr/^\{"theme":\s*"dark"\}$/, "field gives the raw form");
        is($prefs, {theme => 'dark'}, "inflated_field the inflated one");

        # fast_bless
        my $fast = My::Row->fast_bless;               # 0
        is($fast, 0, "the role's fast_bless is false");
    }

    # qorm_single_table
    {

        package My::Row::Posts;
        use parent 'DBIx::QuickORM::Row';

        sub qorm_single_table { 'posts' }

        package main;

        is(My::Row::Posts->qorm_single_table, 'posts', "a class names its table");
        is(My::Row->qorm_single_table,        undef,   "the role returns undef");
    }

    my $user = $orm->insert(users => {name => 'Ann', email => 'ann2@example.com', prefs => {theme => 'dark'}});
    my $id   = $user->field('id');

    # qorm_table_record
    {
        my $post = $user->insert_fk('posts', {title => 'Meta'});

        my $pk     = $post->qorm_table_record->{pk};        # ['id']
        my $fields = $post->qorm_table_record->{fields};    # name to field record

        is($pk, ['id'], "the table's key");
        ok($fields->{title}, "and its field records");
        $post->delete;
    }

    # field / fields
    {
        my $name  = $user->field('name');
        my $prefs = $user->field('prefs');                         # {theme => 'dark'}
        my $year  = $user->field('created')->datetime_ref->year;

        my ($nick, $email) = $user->fields('name', 'email');
        my @both = $user->fields(['name', 'email']);

        is($name,  'Ann',             "field");
        is($prefs, {theme => 'dark'}, "field inflates");
        like($year, qr/^\d{4}$/, "a timestamp inflates to a DateTime");
        is([$nick, $email], ['Ann', 'ann2@example.com'], "fields with a list");
        is(\@both,          ['Ann', 'ann2@example.com'], "fields with an arrayref");
    }

    # inflated_field / inflated_fields
    {
        my $prefs = $user->inflated_field('prefs');    # {theme => 'dark'}
        $prefs->{theme} = 'light';                     # changes only your copy, the row still holds dark

        my ($name, $settings) = $user->inflated_fields('name', 'prefs');

        is($user->field('prefs'), {theme => 'dark'},          "changing a value read does not change the row");
        is([$name, $settings],    ['Ann', {theme => 'dark'}], "inflated_fields");
    }

    # raw_field / raw_fields
    {
        my $json = $user->raw_field('prefs');                    # the JSON text
        my ($id, $when) = $user->raw_fields('id', 'created');    # $when is the timestamp text

        like($json, qr/^\{"theme":\s*"dark"\}$/, "raw_field");
        ok(!ref($when), "raw_fields gives the timestamp text");
        like($when, qr/^\d{4}-\d\d-\d\d/, "as the database sent it");
    }

    # pk
    {
        my $pk = $user->pk;                                      # {id => 1}
        is($pk, {id => $id}, "pk");
    }

    # update
    {
        $user->update({name => 'Ann Smith'});

        my $ok = $user->update({name => 'Ann Jones'}, cas => ['email']);
        $ok = $user->update({email => 'ann@example.org'}, auto_cas => 1);

        ok($ok, "the compare-and-swap writes went through");
        is([$user->fields('name', 'email')], ['Ann Jones', 'ann@example.org'], "every update was written");
    }

    # cas_update
    {
        my $ann = $orm->find(users => $id);

        $orm->txn(sub {
            $ann->cas_update({name => 'Ann B'}) or die "Ann changed since we read her\n";
        });

        my $saved = $ann->cas_update({email => 'ann.b@example.com'}, cas => ['name']);

        ok($saved, "the email write went through");
        my $now = $orm->handle('users')->no_cache->where({id => $id})->only;
        is([$now->field('name'), $now->field('email')], ['Ann B', 'ann.b@example.com'], "both writes reached the database");
    }

    # delete
    {
        my $post    = $user->insert_fk('posts', {title => 'Gone'});
        my $post_id = $user->insert_fk('posts', {title => 'Copied'})->field('id');

        my $count = $post->delete;         # 1
        my $gone  = $post->was_deleted;    # 1

        my $copy = $orm->handle('posts')->no_cache->where({id => $post_id})->only;
        $copy->delete(enforce_canon => 0);

        is([$count, $gone],              [1, 1], "delete returns the count and marks the row");
        is($orm->handle('posts')->count, 0,      "enforce_canon => 0 deletes a row that is not canonical");
    }

    # refresh / is_canon
    {
        $orm->clear_cache;

        $user->refresh unless $user->is_canon;

        ok($user->is_canon, "a refreshed row is canonical");

        $user->refresh;
        ok($user->is_canon, "refresh");
    }

    # update with read_back
    {
        $user->update({name => 'Ann Ray'}, read_back => 'off');

        is([sort keys %{$user->row_data}], [qw/id name/], "update() with 'off' leaves the row holding the key and the value written");
    }

    # update with sql() and load
    {
        use DBIx::QuickORM::Value qw/sql/;

        $user->update(
            {
                name    => 'Ann Lee',
                created => sql('CURRENT_TIMESTAMP'),
            },
            read_back => 'off',
        )->load;

        ok(defined $user->row_data->{created}, "load() after an update under 'off' fetches a value written with sql()");
    }

    # load
    {
        my $user = $orm->handle('users')->no_cache->fields([qw/id/])->where({id => $id})->only;

        $user->load;             # every missing field that is not omitted
        $user->load('prefs');    # a field that the row lacks, omitted or not

        ok(exists $user->row_data->{email}, "load() fetches the default fields");
        ok(exists $user->row_data->{prefs}, "and a listed one");
    }

    # load_all
    {
        my $user = $orm->handle('users')->no_cache->fields([qw/id/])->where({id => $id})->only;

        $user->load_all;         # every missing field, prefs too

        ok(exists $user->row_data->{prefs}, "load_all() fetches omitted fields too");
    }

    # canon_status
    {
        my $orm  = DBIx::QuickORM->new(credentials => \%credentials, debug => 1);
        my $user = $orm->find(users => $id);
        my $copy = $orm->handle('users')->fields(['name'])->where({id => $id})->only;    # replaces the cached copy

        my $why = $user->canon_status;                                                   # {cause => 'replaced', by => [$pkg, $file, $line, $sub]}

        is($why->{cause},   'replaced',                     "canon_status says why a row is not canonical");
        is($why->{by}->[3], 'DBIx::QuickORM::Handle::only', "and names the call");
    }

    # is_in_db / was_deleted
    {
        my $post = $user->insert_fk('posts', {title => 'Read', views => 3});
        my $zero = $user->insert_fk('posts', {title => 'Unread'});

        my $draft = $orm->vivify(users => {name => 'Draft'});
        my $in_db = $draft->is_in_db;                                                    # 0

        my $gone = $post->was_deleted;                                                   # 0
        $post->delete;
        $gone = $post->was_deleted;                                                      # 1

        $orm->handle('posts')->where({views => 0})->delete(mark_deleted => 1);

        is($in_db,             0, "a vivified row is not in the database");
        is($gone,              1, "a deleted row was deleted");
        is($zero->was_deleted, 1, "mark_deleted marks the rows a bulk delete removes");
    }

    # insert
    {
        my $draft = $orm->vivify(users => {name => 'Draft'});
        $draft->insert;

        my $new_id = $draft->field('id');    # filled in by the database

        ok($new_id, "the database filled in the id");
        is($draft->is_in_db, 1, "the row is in the database");
    }

    # upsert
    {
        my $ann = $orm->vivify(users => {email => 'ann@example.com', name => 'Ann'});
        $ann->upsert(by => ['email']);

        my $id = $ann->field('id');          # the stored row's id

        ok($id, "the stored row's id");
        is($ann->is_in_db, 1, "the row is in the database");
    }

    # find_or_insert
    {
        my $bo = $orm->vivify(users => {email => 'bo@example.com', name => 'Bo'});
        $bo->find_or_insert(by => ['email']);

        is($bo->is_in_db, 1, "inserted, since no row had the email");
    }

    # modify
    {
        my $draft = $orm->vivify(users => {name => 'Draft'});
        $draft->modify({email => 'draft@example.com'});    # nothing written yet
        $draft->insert;

        is($orm->find(users => $draft->field('id'))->field('email'), 'draft@example.com', "the modified field is inserted");
    }

    # follow_fk
    {
        my $post = $user->insert_fk('posts', {title => 'Hi'});
        $user->insert_fk('posts', {title => 'Hit', views => 500});

        my $author = $post->follow_fk('users')->only;      # the user posts.user_id points at
        my @posts  = $author->follow_fk('posts')->all;     # the posts pointing at this user

        my @busy = $author->follow_fk('posts')->and({views => {'>' => 100}})->all;

        is($author->field('id'),               $id,     "follow_fk to the row a key points at");
        is(scalar(@posts),                     2,       "and back");
        is([map { $_->field('title') } @busy], ['Hit'], "narrowed with and");
    }

    # insert_fk / insert_many_fk
    {
        my $post = $user->insert_fk('posts', {title => 'One'});    # user_id is filled in

        my $count  = $user->insert_many_fk('posts', count => 1, {title => 'A'}, {title => 'B'});    # 2
        my $linked = $user->insert_fk('posts', link => {id => 'user_id'}, {title => 'Linked'});

        is($post->field('user_id'),                                                    $id, "insert_fk fills the link field");
        is($count,                                                                     2,   "how many rows insert_many_fk wrote");
        is($linked->field('user_id'),                                                  $id, "with a link");
        is($orm->handle('posts')->where({user_id => $id, title => ['A', 'B']})->count, 2,   "insert_many_fk fills the link field in every row");
    }
};

do_for_pg {
    my ($db) = @_;
    $db->connect->do($EXTENDED_SCHEMA);
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect }, read_back => 'full');

    my $alice   = $orm->insert(users    => {name    => 'Alice'});
    my $user    = $orm->insert(users    => {name    => 'Kid',   referred_by => $alice->field('id')});
    my $kid2    = $orm->insert(users    => {name    => 'Kid 2', referred_by => $user->field('id')});
    my $post    = $orm->insert(posts    => {user_id => $alice->field('id'), title   => 'Hi'});
    my $comment = $orm->insert(comments => {post_id => $post->field('id'),  user_id => $user->field('id'), body => 'Nice'});

    # follow_fk: link
    {
        my $referrer = $user->follow_fk('users', link => {referred_by => 'id'})->only;            # who referred this user
        my @referred = $user->follow_fk('users', link => {id          => 'referred_by'})->all;    # whom this user referred

        is($referrer->field('name'),              'Alice',   "link follows the key one way");
        is([map { $_->field('name') } @referred], ['Kid 2'], "and the other");
    }

    # follow_fk: via
    {
        my $commenter = $comment->follow_fk('users', via => {user_id => 'id'})->only;

        is($commenter->field('name'), 'Kid', "via follows a link the database does not declare");
    }
};

done_testing;
