package DBIx::QuickORM::Manual::OrmClasses;
use strict;
use warnings;

our $VERSION = '0.000042';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::OrmClasses - An ORM defined in Perl packages, by example.

=head1 DESCRIPTION

An ORM class is a package that holds the options you would otherwise pass to
C<new()>, so that your programs pass only the connection. Use one when several
programs work with the same database, or to create the tables from Perl.

The options are in an C<orm> block. The settings of a table are in that block
too, or in a table class of its own.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 AN ORM CLASS

F<lib/My/App.pm>:

=for highlighter language=perl

    package My::App;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        row_class 'My::App::Row';    # the row class for every table that does not set a row class

        table posts => sub {
            default_fields qw/title status/;    # and the primary key
        };
    };

    1;

Using it:

    use My::App;

    my $orm = My::App->new(credentials => \%credentials);

B<NOTES:>

=over 4

=item 1.

The ORM gets its fields from the database scan. A C<schema> block describes the tables for schema building. On a database that already exists, the ORM uses only the C<type> of each column in that block.

=item 2.

The C<orm> block has keywords for some settings of an ORM, such as C<row_class> and C<read_back>, and C<table> and C<view> for the settings of one table. For any other argument of C<new()>, except the connection, use C<override>. L<DBIx::QuickORM::DSL/"ORM KEYWORDS"> lists the keywords.

=item 3.

A C<table> or C<view> sub takes these keywords: C<omit>, C<default_fields>, C<type>, C<fk>, C<pk>, C<row_class>, C<elective>, C<read_back>, and C<schema> for schema building.

=item 4.

If a table is not named anywhere, the ORM uses it as scanned.

=item 5.

L<DBIx::QuickORM::Manual::ScanOverrides> shows the keywords for types, keys, row classes, and omitted fields, next to their C<new()> arguments.

=item 6.

C<My::App::Row> is a row class written with a C<row> block, shown in L<DBIx::QuickORM::Manual::RowClasses/"A ROW BLOCK">.

=back

=head1 A TABLE IN ITS OWN CLASS

F<lib/My/App/Users.pm>, a table class that is also its table's row class:

    package My::App::Users;
    use DBIx::QuickORM::DSL qw/:table :row/;

    table users => sub {
        omit 'prefs';             # selected only when read
        type created => undef;    # plain text, not a DateTime
    };

    row {
        parent 'My::App::Row';
    };

    no DBIx::QuickORM::DSL;    # removes the keywords, so methods may reuse their names

    sub display_name {
        my $self = shift;
        return $self->field('name') . ' <' . $self->field('email') . '>';
    }

    1;

Using both:

    my $ann  = $orm->insert(users => {name => 'Ann', email => 'ann@example.com'});
    my $who  = $ann->display_name;    # 'Ann <ann@example.com>', from My::App::Users

    my $post  = $orm->insert(posts => {user_id => $ann->field('id'), title => 'Hi'});
    my $label = $post->label;         # 'posts #1', from My::App::Row

Move a table into its own class when its rows need methods, since the class
can be its own row class. Also move it when its settings or its schema are
long enough to crowd the C<orm> block.

Perl compiles subs before the blocks run, so a sub named like a keyword
(C<type>, C<check>, C<default>) replaces it and the block croaks. Put C<no
DBIx::QuickORM::DSL> before the sub, as above, or rename the keyword:

    # frees 'type' for a method of that name
    use DBIx::QuickORM::DSL qw/:table :row/, type => {-as => 'col_type'};

B<NOTES:>

=over 4

=item 1.

C<new()> loads every module directly under F<My/App/>. Those with a C<table> or C<view> become the ORM's table classes. The rest are only loaded.

=item 2.

A package with both a C<table> and a C<row> block is that table's row class. Importing C<:row> does not make a row class. The package must also run a C<row> block.

=item 3.

The ORM croaks if one table is defined in two places (the C<orm> block and a class, or two classes).

=item 4.

A package cannot import both C<:table> and C<:view>. A package that imports C<:orm> cannot import C<:table>, C<:view>, or C<:row>. The import croaks in both cases.

=back

=head1 PRECEDENCE

    my $other = My::App->new(
        credentials => \%credentials,
        omit        => {users => ['prefs', 'email']},    # for this ORM only, in place of the omit in My::App::Users
    );

If a setting is in several places, the ORM uses the first of these:

=over 4

=item 1.

The arguments of C<new()>.

=item 2.

The settings of the table, in the C<orm> block or in a table class.

=item 3.

C<override> in the C<orm> block.

=item 4.

The other keywords in the C<orm> block.

=back

B<NOTES:>

=over 4

=item 1.

C<omit>, C<default_fields>, C<pks>, C<row_classes>, and C<read_back> merge per table. A higher entry for a table replaces the whole lower entry for that table.

=item 2.

C<omit> and C<default_fields> count as one setting, so a higher entry for either replaces both.

=item 3.

C<types> merges per field, C<fks> per target table, and C<column_types> per common name.

=item 4.

A plain C<read_back> mode sets only the default mode, and C<row_class> sets only the default row class. The modes and row classes set for single tables stay in place.

=item 5.

C<time_zone> and its alias C<tz> count as one setting.

=back

=head1 NAMING THE TABLE CLASSES

    package My::Listed;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        tables ['My::App::Users'];    # only these, and nothing under My::Listed:: is searched
    };

    1;

B<NOTES:>

=over 4

=item 1.

C<tables> also takes a namespace to search instead of the ORM class's own: C<tables 'My::App'>.

=item 2.

Tables given in the C<orm> block are used either way.

=back

=head1 SCHEMA BUILDING

A table's sub may also hold its schema, so one module can create the whole
database. L<DBIx::QuickORM::Manual::DocSchema> shows such a module. For the
keywords, see L<DBIx::QuickORM::Manual::SchemaBuilding>.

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
