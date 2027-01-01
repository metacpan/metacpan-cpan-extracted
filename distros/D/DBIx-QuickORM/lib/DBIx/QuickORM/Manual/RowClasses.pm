package DBIx::QuickORM::Manual::RowClasses;
use strict;
use warnings;

our $VERSION = '0.000042';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::RowClasses - Row classes for one table, every table, or one query, and plain hashrefs.

=head1 DESCRIPTION

This page shows how to add methods and accessors to rows, and how to get plain
hashrefs instead of row objects. It also covers rows that are not in the
database yet, and rows as JSON. The default row class is
L<DBIx::QuickORM::Row>.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 A ROW CLASS FOR ONE TABLE

=for highlighter language=perl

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
    my $theme = $ann->theme;    # 'dark'

    my $post  = $orm->insert(posts => {user_id => $ann->field('id'), title => 'Hi'});    # a DBIx::QuickORM::Row
    my $count = $ann->posts->count;                                                     # 1
    $ann->change_email('ann@example.com');

B<NOTES:>

=over 4

=item 1.

Every C<users> row is a C<My::User>, whether it comes from C<insert()>, C<find()>, a handle, C<follow_fk()>, or C<< ->row('users') >> on a join row.

=item 2.

The class is loaded for you.

=back

=head1 A ROW CLASS FOR EVERY TABLE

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
        row_class   => 'My::Row',                # the default for every table
        row_classes => {users => 'My::User'},    # except users
    );

    my $hi = $app->handle('posts')->where({title => 'Hi'})->only;
    my $id = $hi->id;

B<NOTES:>

=over 4

=item 1.

C<My::User> does not extend C<My::Row> here, so users rows have no C<id()> method. Use C<use parent 'My::Row'> to get both.

=back

=head1 A ROW BLOCK

F<lib/My/App/Row.pm>:

    package My::App::Row;
    use DBIx::QuickORM::DSL ':row';

    row {
        parent;    # DBIx::QuickORM::Row
    };

    sub label { my $self = shift; $self->table . ' #' . $self->field('id') }

    1;

Using it:

    my $labeled = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        row_class   => 'My::App::Row',
    );

    my $label = $labeled->handle('posts')->where({title => 'Hi'})->only->label;    # 'posts #1'

B<NOTES:>

=over 4

=item 1.

C<parent> loads the class and adds it to C<@ISA>. C<with_role> applies a role instead (L</THE ROLE>).

=item 2.

To use a row class for every table of an ORM class, set C<row_class> in the C<orm> block (L<DBIx::QuickORM::Manual::OrmClasses>).

=back

=head1 A CLASS PER TABLE, BY NAME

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

    my $ned  = $named->insert(users => {name => 'Ned'});                                 # a My::Rows::Users
    my $who  = $ned->name;
    my $note = $named->insert(posts => {user_id => $ned->field('id'), title => 'Note'});    # no My::Rows::Posts: a DBIx::QuickORM::Row

To choose the class name yourself, pass a sub as C<row_class_name>. The sub
is called with the table name, and returns the part of the class name that
follows the namespace. If the sub returns undef, the table keeps the default
row class.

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

B<NOTES:>

=over 4

=item 1.

The table name is camel-cased. For the C<user_posts> table, the ORM looks for C<My::Rows::UserPosts>.

=item 2.

If no module exists for a table's class, the table keeps the default row class.

=item 3.

C<row_classes> takes priority over C<row_namespace>. The exception is a class
that several tables share while C<generate_row_classes> is on
(L</"WHICH ROW CLASS IS USED?">).

=item 4.

The ORM croaks if the class it finds is not a row class (does not compose L<DBIx::QuickORM::Role::Row>).

=item 5.

If a name part holds C<::> or starts with a digit, the ORM warns and keeps the default row class.

=back

=head1 GENERATED CLASSES AND ACCESSORS

C<generate_row_classes> creates a row class for each table
(L<DBIx::QuickORM/"GENERATED ROW CLASSES">). With C<< accessors => 1 >>, each
class has a method for each field and foreign key of its table:

    my $gen = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        generate_row_classes => {namespace => 'My::Gen', accessors => 1},
    );

    my $amy   = $gen->insert(users => {name => 'Amy'});                       # a My::Gen::Users
    my $post  = $gen->insert(posts => {user_id => $amy->id, title => 'Hi'});
    my $title = $post->title;                                                 # 'Hi'
    my $raw   = $post->title(raw => 1);                                       # raw_field('title')
    my $ok    = $post->title(set => 'Hello');                                 # update(), 1 when written
    my $hit   = $post->title(cas => 'Howdy');                                 # cas_update(), 0 if the title changed
    my $by    = $post->user;                                                  # the users row for Amy
    my @posts = $amy->posts_via_user->all;                                    # her posts, through a handle

B<NOTES:>

=over 4

=item 1.

C<set> and C<cas> take the value in Perl form. C<< set => undef >> writes NULL.

=item 2.

Pass only one of C<raw>, C<set>, and C<cas>. A value without an option, such as C<< $post->title('New') >>, croaks.

=item 3.

C<cas> croaks if the field was not fetched with the row.

=back

=head2 Accessor names

=over 4

=item * A field - The name of the field, such as C<title()>.

=item * A foreign key, on the table that has the field - The name of the field without C<_id> or C<_uuid>. For C<posts.user_id>, a post has C<user()>. If the field has neither ending, the name adds C<_row>, so C<owner> becomes C<owner_row()>.

=item * A foreign key, on the table that it points at - The name of the other table, C<_via_>, and the name of the field without C<_id> or C<_uuid>. For C<posts.user_id>, a user has C<posts_via_user()>.

=back

There is no accessor in these cases:

=over 4

=item * The class already has a method with that name, its own or from a parent class. An accessor never replaces a method, so a field named C<update> has no accessor.

=item * The name is C<DESTROY>, C<AUTOLOAD>, or C<CLONE>.

=item * The name is not a valid name for a Perl method, such as C<2fa> or C<first name>.

=item * A field has the name of the foreign key's accessor. In a table with the fields C<user> and C<user_id>, C<user()> reads the field.

=item * Two foreign keys would have the same name. Neither of them has an accessor.

=item * The foreign key has more than one field. On your own row class, you can list it in C<fk_accessors>.

=back

=head2 Return values of foreign key accessors

=over 4

=item * If at most one row can match, the accessor returns the row. C<< $post->user >> returns the user. It returns undef if there is no such row, and sends no query if C<user_id> is NULL.

=item * If several rows can match, the accessor returns a handle. C<< $amy->posts_via_user >> returns a handle, because many posts can have the same user. If C<posts.user_id> had a unique key, it would return the row.

=back

Foreign key accessors take no arguments. On PostgreSQL, the accessor of a
foreign key to a partitioned table leads to the whole table, not to one
partition.

=head2 Accessors on your own row class

A row class of your own can have accessors if only one table uses it. Choose
them in its C<row> block:

    package My::Post;
    use DBIx::QuickORM::DSL ':row';

    row {
        parent;
        accessors;                                                        # one for every field and foreign key
        field_accessors {title => 'headline'};                            # headline() in place of title()
        fk_accessors {author => ['users', link => {user_id => 'id'}]};    # author() in place of user()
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
    my $headline = $hi->headline;    # 'Hi'
    my $author   = $hi->author;      # the users row

=over 4

=item * C<accessors> - Adds an accessor for every field, and for every foreign key with one field.

=item * C<field_accessors>, C<fk_accessors> - Add an accessor for each field or foreign key that you list, under its default name or a name that you choose. A name that you choose replaces the default name, even if the class also has C<accessors>.

=back

B<NOTES:>

=over 4

=item 1.

Define C<qorm_single_table()> to return the name of the table that the class is for. A class that also has a C<table> block does not need it. The ORM croaks if a class with accessors returns undef or the name of another table.

=item 2.

The default row class, L<DBIx::QuickORM::Row>, is for no single table, so it never has accessors.

=item 3.

When a later ORM in the same process uses the class, it adds accessors for new fields and foreign keys. It does not replace existing ones.

=item 4.

For every form of a list entry, and its errors, see C<field_accessors> in L<DBIx::QuickORM::DSL>.

=back

=head1 HASHREFS

    my @data = $app->handle('users')->data_only->all;    # copies of the row data
    my $name = $data[0]->{name};
    my $json = $data[0]->{prefs};                        # not inflated: JSON text

    my $plain = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        row_class   => undef,    # hashrefs for every table
    );

    my $bob  = $plain->insert(users => {name => 'Bob'});    # {id => ..., name => 'Bob', email => undef, ...}
    my $same = $plain->find(users => $bob->{id});
    my $new  = $plain->update_row(users => $bob, {name => 'Robert'});    # new row data, $bob is unchanged
    my $gone = $plain->delete_row(users => $new);                        # 1

B<NOTES:>

=over 4

=item 1.

C<$plain> has no row class, so it returns the row cache's own hashrefs, not copies. Never change them. The same is true for one table whose row class is undef. See L<DBIx::QuickORM::Manual::RowData> for missing keys and undef values.

=item 2.

Nothing inflates a hashref or fetches missing fields for it.

=item 3.

After calling C<update_row()>, use the hashref it returns. The hashref you passed is stale (L<DBIx::QuickORM::Manual::Caching>).

=item 4.

The ORM's CRUD operations take a hashref wherever they take a row.

=item 5.

On a handle, C<data_only()> makes rows come back as plain hashrefs. Table rows still go through the row cache, and you get shallow copies of the cached hashes, which you may change.

=item 6.

C<bare()> makes rows come back as plain hashrefs and also leaves them out of the row cache. It reads a table with a primary key faster than C<data_only()> does.

=item 7.

To get hashrefs for one table, pass C<< row_classes => {posts => undef} >>.

=back

=head1 ROWS NOT IN THE DATABASE

    my $draft = $orm->vivify(users => {name => 'Draft'});    # nothing written yet
    $draft->modify({email => 'draft@example.com'});
    my $stored = $draft->is_in_db;                           # false

    $draft->insert;                                          # now it is
    $draft->update({name => 'Final'});

    $draft->delete;
    my $deleted = $draft->was_deleted;                       # true
    $draft->insert;                                          # back in, with the same key

B<NOTES:>

=over 4

=item 1.

C<update()>, C<cas_update()>, C<delete()>, and C<refresh()> croak if the row is not in the database. C<insert()> and C<modify()> croak if it is.

=item 2.

C<is_in_db()> reflects the ORM's last read or write of the row. It does not query the database.

=item 3.

C<was_deleted()> returns true after C<delete()> on the row, after C<delete_row()>, or after C<refresh()> or C<find()> shows that the row no longer exists.

=item 4.

After a bulk C<delete()> on a handle, row objects you already fetched still report C<was_deleted()> as false, unless you pass C<< mark_deleted => 1 >>.

=item 5.

A rollback undoes the deletes and inserts made inside it (L<DBIx::QuickORM::Manual::Transactions/"CANONICAL ROWS ACROSS TRANSACTIONS">).

=back

=head1 JSON

    use JSON::PP;

    my $ann  = $orm->insert(users => {name => 'Ann'});
    my $data = $ann->TO_JSON;    # {id => 1, name => 'Ann', created => '2024-02-03T04:05:06Z', ...}
    my $text = JSON::PP->new->convert_blessed->encode([$orm->handle('users')->all]);

C<TO_JSON()> returns a hashref of the fields the row has loaded and their
values. Values are the raw values from the database, except for typed fields.
For a typed field, the raw value is converted by C<TO_JSON()> on the field's
type. Each type's documentation shows the form it returns, and
L<DBIx::QuickORM::Role::Type> shows how to change that form. To change the
whole hashref, override C<TO_JSON()> in a row class:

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

=head1 THE ROLE

    package My::RawRow;
    use Object::HashBase qw{<orm <table row_data <qorm_table};
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Row';

    # raw by default, but inflated_field() still inflates
    sub field  { my $self = shift; $self->raw_field(@_) }
    sub fields { my $self = shift; $self->raw_fields(@_) }

    package main;

    my $raw = $app->handle('users')->where({id => $ann->field('id')})->row_class('My::RawRow')->only;    # one query's rows

    my $text  = $raw->field('prefs');             # JSON text
    my $prefs = $raw->inflated_field('prefs');    # {theme => 'dark'}

Consume L<DBIx::QuickORM::Role::Row> when your class cannot extend
L<DBIx::QuickORM::Row>. The role provides every row method.

The ORM itself needs only C<new()>, C<orm()>, C<table()>, C<row_data()>, and
C<set_row_data()>:

    package My::Bare;
    use Object::HashBase qw{<orm <table row_data};

    package main;

    my $bare = $app->handle('users')->row_class('My::Bare')->one;
    my $data = $bare->row_data;    # the class has no field(), update(), or other row methods unless you add them

B<NOTES:>

=over 4

=item 1.

Rows are built with C<< $class->new(row_data => \%data, orm => $orm, table => $table, qorm_table => $table_obj) >>. C<$table> and C<$table_obj> are undef for a query's rows. C<$table_obj> is the table's L<DBIx::QuickORM::Map::Table>, which L<DBIx::QuickORM::Role::Row> reads fields through. If your class checks on every read whether it has that object, use C<ref()>, which is much faster than a truth test.

=item 2.

For the default row class, and for a subclass of it that does not define C<new()> or C<init()>, the ORM creates row objects without calling C<new()>, which is faster. For every other class, it calls C<new()> for each row. C<fast_bless()> on the class controls this (L<DBIx::QuickORM::Row>).

=item 3.

When given a row, C<update_row()> and C<refresh_row()> pass it the new data through C<set_row_data()>.

=back

=head1 WHICH ROW CLASS IS USED?

A row class can be set in several places. The first place in this list that sets a row class is used. If that place sets undef, rows are hashrefs.

=over 4

=item 1.

The C<row_class> option of a CRUD operation (L<DBIx::QuickORM/"CRUD operations">).

=item 2.

C<row_class()> or C<data_only()> on the handle.

=item 3.

The table's class from C<row_classes>, or from a table class (L<DBIx::QuickORM::Manual::OrmClasses>).

=item 4.

The table's class under C<row_namespace>, when it exists.

=item 5.

The C<row_class> option of the ORM. L<DBIx::QuickORM::Row> is the default.

=back

B<NOTES:>

=over 4

=item 1.

Join rows are L<DBIx::QuickORM::JoinRow> objects. If you call C<row_class(undef)> on a join handle, you get flat hashrefs keyed C<component.field>. C<row_class()> croaks on a join handle if given any class.

=item 2.

A join's component rows (C<< ->row('users') >>) use their tables' classes.

=item 3.

Rows with aggregates are L<DBIx::QuickORM::AggregateRow> objects. They are hashrefs instead in two cases: the table's row class is undef, or the rows come from a join and the ORM's row class is undef. C<row_class()> on the handle takes priority in both cases.

=item 4.

With C<generate_row_classes>, the ORM does not use a class directly if several tables share it, or if it is the C<row_class> of the ORM. The table uses its C<row_namespace> class if there is one. If not, it uses a generated subclass of your class, so your methods still work.

=back

=cut

1;

__END__

=head1 SOURCE

The source code repository for DBIx-QuickORM can be found at
L<https://github.com/exodist/DBIx-QuickORM>.

=head1 MAINTAINERS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 AUTHORS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 COPYRIGHT

Copyright Chad Granum E<lt>exodist7@gmail.comE<gt>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
