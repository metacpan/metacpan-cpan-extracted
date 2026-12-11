package DBIx::QuickORM::Manual::RowClasses;
use strict;
use warnings;

our $VERSION = '0.000037';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::RowClasses - Row classes for one table, every table, or one query, and plain hashrefs.

=head1 DESCRIPTION

This manual shows how to give rows methods of your own, or get plain
hashrefs instead of row objects. L<DBIx::QuickORM::Row> is the default row class.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 ONE TABLE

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

=head1 EVERY TABLE

    package My::Row;
    use parent 'DBIx::QuickORM::Row';

    sub id { $_[0]->field('id') }    # every table here has one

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

An ORM class names it with C<row_class> in its C<orm> block (L<DBIx::QuickORM::Manual::OrmClasses>).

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

The C<row_class_name> option picks the name part instead. If it returns
undef, the table keeps the default row class.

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

The table name is camel-cased: C<user_posts> looks for C<My::Rows::UserPosts>.

=item 2.

If no module exists for a table's class, the table keeps the default row class.

=item 3.

C<row_classes> takes priority over C<row_namespace>.

=item 4.

The ORM croaks if the class it finds is not a row class (does not do L<DBIx::QuickORM::Role::Row>).

=item 5.

If a name part holds C<::> or starts with a digit, the ORM warns and keeps the default row class.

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

When the row class is undef, as for C<$plain>, the hashrefs are the row cache's own. Treat them as read-only. See L<DBIx::QuickORM::Manual::RowData> for missing keys and undef values.

=item 2.

Nothing inflates a hashref or fetches missing fields for it.

=item 3.

After calling C<update_row()>, keep what it returns. The hashref you passed is stale (L<DBIx::QuickORM::Manual::Caching>).

=item 4.

The ORM's CRUD operations take a hashref wherever they take a row.

=item 5.

C<data_only()> is the same as C<row_class(undef)>. Table rows still go through the row cache, and you get shallow copies of the cached hashes, which you may change.

=item 6.

C<bare()> is C<data_only()> plus C<no_cache()>. It reads a table with a primary key faster than C<data_only()> does.

=item 7.

C<< row_classes => {posts => undef} >> gives one table hashrefs.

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

C<is_in_db()> reports what this ORM last saw. It does not check the database.

=item 3.

The row is marked deleted by C<delete()> on the row, by C<delete_row()>, or when C<refresh()> or C<find()> finds nothing.

=item 4.

A bulk C<delete()> on a handle marks nothing unless given C<< mark_deleted => 1 >>.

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
For a typed field, the value is what C<TO_JSON()> on the field's type returns
for the raw value. See each type for what C<TO_JSON()> on that type returns,
and L<DBIx::QuickORM::Role::Type> to change it. Override C<TO_JSON()> in a row
class for a form of your own:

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
L<DBIx::QuickORM::Row>. The role provides everything a row does.

The ORM itself needs only C<new()>, C<orm()>, C<table()>, C<row_data()>, and
C<set_row_data()>:

    package My::Bare;
    use Object::HashBase qw{<orm <table row_data};

    package main;

    my $bare = $app->handle('users')->row_class('My::Bare')->one;
    my $data = $bare->row_data;    # field(), update(), and the rest are yours to add

B<NOTES:>

=over 4

=item 1.

Rows are built with C<< $class->new(row_data => \%data, orm => $orm, table => $table, qorm_table => $table_obj) >>. C<$table> and C<$table_obj> are undef for a query's rows. C<$table_obj> is the table's L<DBIx::QuickORM::Map::Table>, which L<DBIx::QuickORM::Role::Row> reads fields through.

=item 2.

If C<fast_bless()> returns true for a class (L<DBIx::QuickORM::Row> and its plain subclasses), the ORM blesses its rows directly instead of calling C<new()>.

=item 3.

When given a row, C<update_row()> and C<refresh_row()> pass it the new data through C<set_row_data()>.

=back

=head1 WHICH CLASS

When several levels name a class, the most specific one is used. If that level gives undef, rows are hashrefs.

=over 4

=item 1. The C<row_class> option of a CRUD operation (L<DBIx::QuickORM/"CRUD operations">).

=item 2. C<row_class()> or C<data_only()> on the handle.

=item 3. The table's class from C<row_classes>, or from a table class (L<DBIx::QuickORM::Manual::OrmClasses>).

=item 4. The table's class under C<row_namespace>, when it exists.

=item 5. The C<row_class> option of the ORM, which defaults to L<DBIx::QuickORM::Row>.

=back

B<NOTES:>

=over 4

=item 1.

Join rows are L<DBIx::QuickORM::JoinRow> objects. Calling C<row_class(undef)> on a join handle gives flat hashrefs keyed C<component.field>. Passing any other class croaks.

=item 2.

A join's component rows (C<< ->row('users') >>) use their tables' classes.

=item 3.

Rows with aggregates are L<DBIx::QuickORM::AggregateRow> objects. They are hashrefs instead when the table's class is undef, or over a join, when the ORM's class is undef. C<row_class()> on the handle replaces either.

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
