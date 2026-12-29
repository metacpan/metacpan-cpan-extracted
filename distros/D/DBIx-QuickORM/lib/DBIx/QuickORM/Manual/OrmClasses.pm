package DBIx::QuickORM::Manual::OrmClasses;
use strict;
use warnings;

our $VERSION = '0.000041';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::OrmClasses - An ORM defined in Perl packages, by example.

=head1 DESCRIPTION

An ORM class holds the arguments you would otherwise pass to C<new()>, in an
C<orm> block. You adjust tables inside that block, or in table classes of
their own.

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

The ORM gets its fields from the database scan. A C<schema> block declares columns only to create a new database.

=item 2.

The C<orm> block takes these keywords: C<row_class>, C<autotype>, C<append_autotype>, C<auto_omit>, C<retain_cache>, C<read_back>, C<tables>, and C<override(%args)> for any other C<new()> argument except the connection arguments.

=item 3.

A C<table> or C<view> sub takes these keywords: C<omit>, C<default_fields>, C<type>, C<fk>, C<pk>, C<row_class>, C<elective>, C<read_back>, and C<schema> for schema building.

=item 4.

If a table is not named anywhere, the ORM uses it as scanned.

=item 5.

L<DBIx::QuickORM::Manual::ScanOverrides> shows every keyword next to its C<new()> argument.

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
        omit        => {users => ['prefs', 'email']},    # replaces My::App::Users' omit, for this ORM only
    );

Settings apply from lowest to highest precedence: the keywords in the C<orm>
block, C<override> in the C<orm> block, the tables (inline or in classes),
and the arguments to C<new()>.

B<NOTES:>

=over 4

=item 1.

C<omit>, C<default_fields>, C<pks>, C<row_classes>, and C<read_back> merge per table. A higher entry for a table replaces the whole lower entry for that table.

=item 2.

C<omit> and C<default_fields> count as one setting, so a higher entry for either replaces both.

=item 3.

C<types> merges per field, C<fks> per target table, and C<column_types> per common name.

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
database. L<DBIx::QuickORM::Manual::DocSchema> is such a module, and
L<DBIx::QuickORM::Manual::SchemaBuilding> covers the keywords.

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
