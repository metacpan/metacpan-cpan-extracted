# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Role/Row.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has
# no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    $db->connect->do("ALTER TABLE posts ADD COLUMN editor_id INTEGER");    # for the via example: no key declared
    my %credentials = (dsn => $db->connect_string, user => $db->username, pass => $db->password);

    package My::Row;
    use Object::HashBase qw{<orm <table row_data};
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Row';

    # Raw values by default, but inflated_field and inflated_fields still inflate.
    sub field  { my $self = shift; $self->raw_field(@_) }
    sub fields { my $self = shift; $self->raw_fields(@_) }

    package main;

    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        row_class   => 'My::Row',
    );

    my $ann = $orm->insert(
        users => {
            name  => 'Ann',
            prefs => {theme => 'dark'},
        },
    );

    my $raw = $ann->field('prefs');             # the JSON text
    my $all = $ann->inflated_field('prefs');    # {theme => 'dark'}

    isa_ok($ann, ['My::Row'], "rows use the class");
    is($raw,                            '{"theme":"dark"}',          "field gives the raw form");
    is($all,                            {theme => 'dark'},           "inflated_field the inflated one");
    is([$ann->fields('name', 'prefs')], ['Ann', '{"theme":"dark"}'], "fields gives the raw form too");

    {
        my $alice = $ann;

        my $post  = $alice->insert_fk('posts', {title => 'One'});
        my $posts = $alice->insert_many_fk('posts', link => {id => 'user_id'}, {title => 'A'}, {title => 'B'});

        is($post->field('user_id'),              $alice->field('id'), "insert_fk links the new row");
        is([map { $_->field('title') } @$posts], ['A', 'B'],          "insert_many_fk with a link");
    }

    {
        my $traced = DBIx::QuickORM->new(connect => sub { $db->connect }, debug => 1);                      # records which call makes a row stale
        my $row    = $traced->find(users => $ann->field('id'));
        my $narrow = $traced->handle('users')->fields(['name'])->where({id => $row->field('id')})->only;    # replaces the cached copy

        my $why = $row->canon_status;                                                                       # {cause => 'replaced', by => [$pkg, $file, $line, $sub]}

        is($why->{cause}, 'replaced', "canon_status says why a row is not canonical");
        like($why->{by}->[3], qr/^DBIx::QuickORM::Handle::only\z/, "and names the call");
    }
    # The method entries, on the default row class.
    {
        my $orm = DBIx::QuickORM->new(credentials => \%credentials);
        my $id  = $orm->insert(users => {name => 'Ann', email => 'ann@example.com', prefs => {theme => 'dark'}})->field('id');
        my $row = $orm->find(users => $id);

        # field / fields
        my $name          = $row->field('name');
        my ($nick, $mail) = $row->fields('name', 'email');
        my @both          = $row->fields(['name', 'email']);

        is([$name, $nick, $mail], ['Ann', 'Ann', 'ann@example.com'], "field and fields with a list");
        is(\@both,                ['Ann', 'ann@example.com'],        "fields with an arrayref");

        # inflated_field / inflated_fields
        {
            my $prefs = $row->inflated_field('prefs');    # {theme => 'dark'}
            $prefs->{theme} = 'light';                    # yours alone: the row still holds dark

            my ($name, $settings) = $row->inflated_fields('name', 'prefs');

            is($prefs,                {theme => 'light'}, "inflated_field gives Perl data");
            is($row->field('prefs'),  {theme => 'dark'},  "changing it does not change the row");
            is([$name, $settings],    ['Ann', {theme => 'dark'}], "inflated_fields");
        }

        # raw_field / raw_fields
        {
            my $json        = $row->raw_field('prefs');    # '{"theme":"dark"}'
            my ($id, $text) = $row->raw_fields(['id', 'prefs']);

            is($json, '{"theme":"dark"}', "raw_field gives the JSON text");
            is([$id, $text], [$row->field('id'), '{"theme":"dark"}'], "raw_fields");
        }

        # update
        {
            $row->update({name => 'Ann Smith'});

            # Only while email still holds what this row read. Undef otherwise.
            my $ok = $row->update({name => 'Ann Jones'}, cas => ['email']);

            # Only while each changed field the row holds still has the value it read.
            $ok = $row->update({email => 'ann@example.org'}, auto_cas => 1);

            ok($ok, "auto_cas wrote the change");
            is([$row->fields('name', 'email')], ['Ann Jones', 'ann@example.org'], "every update was written");
        }

        # cas_update
        {
            my $ann = $orm->find(users => $id);

            $orm->txn(sub {
                # Read before the transaction, so update() would croak here.
                $ann->cas_update({name => 'Ann B'}) or die "Ann changed since we read her\n";
            });

            # JSON cannot be compared, so compare the name: the prefs write goes through
            # only while the name is still what this row read. A change to prefs alone
            # since then is not caught, and is overwritten.
            my $saved = $ann->cas_update({prefs => {theme => 'light'}}, cas => ['name']);
            warn "Ann was renamed, prefs not saved\n" unless $saved;

            is($orm->handle('users')->no_cache->where({id => $id})->only->field('name'),  'Ann B',             "cas_update wrote inside the transaction");
            is($orm->handle('users')->no_cache->where({id => $id})->only->field('prefs'), {theme => 'light'}, "cas_update with cas");

            ok($saved, "the prefs write went through");
        }

        # insert / modify
        {
            my $draft = $orm->vivify(users => {name => 'Draft'});
            $draft->modify({email => 'draft@example.com'});    # nothing written yet
            my $in_db = $draft->is_in_db;                      # 0

            $draft->insert;
            $in_db = $draft->is_in_db;                         # 1
            my $id = $draft->field('id');                      # filled in by the database

            is($in_db, 1, "inserted");
            ok($id, "the database filled the id");
            is($orm->find(users => $id)->field('email'), 'draft@example.com', "with the modified field");

            my $other = $orm->vivify(users => {name => 'Other'});
            $other->modify({email => 'other@example.com'});
            is($other->is_in_db,                                        0, "a vivified row is not in the database");
            is($orm->handle('users')->where({name => 'Other'})->count, 0, "modify writes nothing");
        }

        # follow_fk
        {
            my $alice = $orm->insert(users => {name => 'Alice'});
            my $kid   = $orm->insert(users => {name => 'Kid', referred_by => $alice->field('id')});
            my $post  = $orm->insert(posts => {user_id => $kid->field('id'), title => 'Hi', editor_id => $alice->field('id')});

            my $author = $post->follow_fk('users')->only;    # the user this post's user_id points at

            # The same key from the other side: posts whose user_id is this user's id.
            my @posts = $author->follow_fk('posts')->all;

            # users.referred_by points at users too, so give the direction.
            # link is {this row's field => the other row's field}.
            my $referrer = $author->follow_fk('users', link => {referred_by => 'id'})->only;    # the user who referred this one
            my @referred = $author->follow_fk('users', link => {id => 'referred_by'})->all;    # the users this one referred

            # posts.editor_id holds a user's id, but no key declares it. link only follows
            # keys in the ORM's map, so it croaks here. via takes the same mapping and
            # needs no key.
            my $editor = $post->follow_fk('users', via => {editor_id => 'id'})->only;

            is($author->field('name'),                 'Kid',   "follow_fk to the row a key points at");
            is([map { $_->field('title') } @posts],    ['Hi'],  "and back");
            is($referrer->field('name'),               'Alice', "link picks the direction");
            is(\@referred,                             [],      "the other way");
            is($editor->field('name'),                 'Alice', "via follows a field no key declares");
        }

        # delete
        {
            my $row = $orm->insert(users => {name => 'Gone'});
            my $other_id = $orm->insert(users => {name => 'Copied'})->field('id');

            my $count = $row->delete;         # 1
            my $gone  = $row->was_deleted;    # 1
            my $in_db = $row->is_in_db;       # 0

            # Another user, read around the cache: not canonical, so a plain delete croaks.
            my $copy = $orm->handle('users')
                ->no_cache
                ->where({id => $other_id})
                ->only;
            $count = $copy->delete(enforce_canon => 0);    # deleted by its key

            is([$gone, $in_db], [1, 0], "delete marks the row deleted");
            is($count, 1, "enforce_canon => 0 deletes a row that is not canonical");
            is($orm->handle('users')->where({id => $other_id})->count, 0, "it is gone");

            my $row2 = $orm->insert(users => {name => 'Gone'});
            is($row2->delete, 1, "delete returns the count");
        }

        # is_in_db / was_deleted
        {
            my $dee_id = $orm->insert(users => {name => 'Dee'})->field('id');

            my $dee = $orm->find(users => $dee_id);
            $orm->handle('users')->where({id => $dee_id})->delete(mark_deleted => 1);
            my $gone = $dee->was_deleted;    # 1, but 0 without mark_deleted

            is($gone, 1, "mark_deleted marks rows held");
        }
    }
};

done_testing;
