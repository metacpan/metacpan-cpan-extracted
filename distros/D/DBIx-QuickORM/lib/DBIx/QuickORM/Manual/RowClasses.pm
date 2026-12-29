package DBIx::QuickORM::Manual::RowClasses;
use strict;
use warnings;

our $VERSION = '0.000041';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::RowClasses - Row classes for one table, every table, or one query, and plain hashrefs.

=head1 DESCRIPTION

This manual shows how to give rows methods of your own, or get plain
hashrefs instead of row objects. L<DBIx::QuickORM::Row> is the default row class.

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

C<row_classes> takes priority over C<row_namespace>. With
C<generate_row_classes>, a class that C<row_classes> gives to several tables
gives way to the C<row_namespace> class.

=item 4.

The ORM croaks if the class it finds is not a row class (does not do L<DBIx::QuickORM::Role::Row>).

=item 5.

If a name part holds C<::> or starts with a digit, the ORM warns and keeps the default row class.

=back

=head1 GENERATED CLASSES AND ACCESSORS

C<generate_row_classes> gives each table a class of its own
(L<DBIx::QuickORM/"GENERATED ROW CLASSES">). With C<< accessors => 1 >> in
C<generate_row_classes>, those classes get a method for each field and foreign
key:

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

A class of your own gets accessors when it is for one table and asks for
them. Its C<qorm_single_table()> returns the table's name, and a table class
that runs a C<row> block defines it for you. The C<accessors> keyword gives
it an accessor for every field and single-field foreign key.
C<field_accessors> and C<fk_accessors> give it an accessor for each field or
foreign key they list. Used with C<accessors>, a field or foreign key they list
gets the listed accessor in place of the one C<accessors> would give it
(L<DBIx::QuickORM::DSL>):

    package My::Post;
    use DBIx::QuickORM::DSL ':row';

    row {
        parent;
        accessors;
        field_accessors {title => 'headline'};
        fk_accessors {author => ['users', link => {user_id => 'id'}]};
    };

    sub qorm_single_table { 'posts' }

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
    my $headline = $hi->headline;    # 'Hi'. A renamed field has no title()
    my $author   = $hi->author;      # the users row. A listed link has no user()

B<NOTES:>

=over 4

=item 1.

The ORM croaks if a class asks for accessors and its C<qorm_single_table()>
returns undef, or names a table other than the one that uses the class.
L<DBIx::QuickORM::Row> returns undef, so it never gets accessors.

=item 2.

A name the class can already call is skipped, so an accessor never replaces a
method. A field named C<update> gets no accessor, and neither does one named
C<DESTROY>, C<AUTOLOAD>, or C<CLONE>.

=item 3.

C<set> and C<cas> take the value in Perl form. C<< set => undef >> writes NULL.

=item 4.

A field accessor croaks if given C<cas> for a field that was not fetched with
the row, C<set> with C<cas>, C<raw> with either of them, an unknown option, or
a lone value such as C<< $post->title('New') >>.

=item 5.

Each single-field foreign key gets an accessor named after its field, without
a trailing C<_id> or C<_uuid>. If the field has neither suffix, the accessor
name adds C<_row>, so C<owner> gets C<owner_row>.

=item 6.

Each foreign key also gets an accessor on the table it points at, named after
the table that holds the key: C<posts.user_id> gives C<users> rows
C<posts_via_user>.

=item 7.

When two foreign keys would give the same name, neither gets an accessor.
Compound foreign keys get no accessor.

=item 8.

If a foreign key points at the other table's primary key or a unique key, its
accessor returns the row. It returns undef if no row matches, and returns
undef without a query if a field of the key is NULL. For any other foreign
key, the accessor returns the handle that C<follow_fk()> returns. Foreign key
accessors take no arguments.

=item 9.

Each ORM adds the accessors a class lacks when it is built, so a later ORM
adds accessors for new fields and never replaces one.

=item 10.

Within one ORM, a subclass gets its accessors before its parent class does, so
a name the parent would pass down does not block the subclass's own accessor.
An accessor the parent got from an earlier ORM does block it.

=item 11.

For the entry forms and their errors, see C<field_accessors> in
L<DBIx::QuickORM::DSL>.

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

When the ORM's or a table's row class is undef, which is the case for C<$plain>, you get the cached hashrefs themselves, not copies. Treat them as read-only. See L<DBIx::QuickORM::Manual::RowData> for missing keys and undef values.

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

Rows are built with C<< $class->new(row_data => \%data, orm => $orm, table => $table, qorm_table => $table_obj) >>. C<$table> and C<$table_obj> are undef for a query's rows. C<$table_obj> is the table's L<DBIx::QuickORM::Map::Table>, which L<DBIx::QuickORM::Role::Row> reads fields through.

=item 2.

If C<fast_bless()> returns true for a class (L<DBIx::QuickORM::Row> and its plain subclasses), the ORM blesses its rows directly instead of calling C<new()>.

=item 3.

When given a row, C<update_row()> and C<refresh_row()> pass it the new data through C<set_row_data()>.

=back

=head1 WHICH ROW CLASS IS USED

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

With C<generate_row_classes>, a table may get a generated class in place of the class from steps 3 to 5. That happens when the class is the ORM's C<row_class> or is shared with another table. The table first takes its C<row_namespace> class, if there is one.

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
