package DBIx::QuickORM::SchemaBuilder::View;
use strict;
use warnings;

our $VERSION = '0.000033';

use Carp qw/croak/;

use Object::HashBase qw{
    <name
    +entries
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::SchemaBuilder::View - A view's description for schema building.

=head1 DESCRIPTION

Holds what a table class's C<view_sql> calls give (see
L<DBIx::QuickORM::DSL/":schema">): the view's query per dialect, the tables
and views it reads, and the column types of what it selects that cannot be
traced to a table.

=head1 SYNOPSIS

A view class's C<view_sql> passes its arguments to C<add_sql>:

    package My::App::ExampleUsers;
    use DBIx::QuickORM::DSL qw/:view :schema/;

    view { name 'example_users'; elective };    # may be missing: none on SQLite

    schema {
        view_sql(
            postgresql => q{SELECT id, name FROM users WHERE email ILIKE '%@example.com'},
            any_mysql  => q{SELECT id, name FROM users WHERE email LIKE '%@example.com'},
            any        => undef,
            depends    => ['users'],
        );
    };

An undef query builds no view on that dialect, so the view class needs
C<elective>, or C<new> croaks there for the missing view.

=head1 ATTRIBUTES

=over 4

=item $name = $view->name

The view's name. Required.

=back

=cut

sub init {
    my $self = shift;
    my $name = $self->{+NAME};
    croak "A view needs a 'name'" unless defined($name) && length($name);
    $self->{+ENTRIES} = [];
}

=head1 PUBLIC METHODS

=over 4

=item $view->add_sql(dialect => $query, ..., depends => \@names, columns => \%types)

Adds the view's query for some dialects. Here a query comes from a handle,
through C<view_sql> in a view class:

    package My::App::Shouted;
    use DBIx::QuickORM::DSL qw/:view :schema/;

    view { name 'shouted' };

    schema {
        view_sql(
            any => sub {
                my $orm = shift;    # offline: builds SQL, has no database connection
                return $orm->handle('users')
                    ->where({name => {'!=' => 'admin'}})
                    ->fields({
                        id    => 'id',
                        shout => \'upper(name)',
                    });
            },
            depends => ['users'],
            columns => {shout => 'text'},    # a computed column's type
        );
    };

On PostgreSQL that builds:

=for highlighter language=sql

    CREATE VIEW "shouted" AS SELECT "id" AS "id", upper(name) AS "shout" FROM "users" WHERE ( "name" != 'admin' );

=for highlighter language=perl

Queries are given per dialect, keyed as L<DBIx::QuickORM::Dialect>'s C<dialect_keys>
(C<any_mysql> for MySQL and MariaDB, C<any> for every database), the exact
dialect first, then C<any_mysql>, then C<any>. A query is a string or a
reference to one, undef for no view on that dialect, or a code reference: it
gets an offline ORM of the ORM's class (one built for SQL only, with no
database connection) and returns a handle, whose C<SELECT>, binds written
in, is the query.

That ORM's map holds the tables built from C<schema> blocks and the views
built from handles before this one. Tables and views given as SQL are not in
it, even when C<depends> names them, so a handle cannot read them.

C<depends> names the tables and views these queries read, created first.
C<columns> gives the column type of each column a handle selects that is not
one table field (a computed column, an alias of an expression), as
C<< {name => $db_type} >>. Both apply to this call's dialects only, so
several calls can give each dialect its own. A dialect key in two calls
croaks. Returns the builder.

=item \%spec = $view->spec

The description as plain data: C<< {entries => [{sql => \%by_dialect,
depends => \@names, columns => \%types}, ...]} >>, one per C<add_sql> call.

=back

=cut

sub add_sql {
    my $self = shift;
    my $name = $self->{+NAME};
    require DBIx::QuickORM::Dialect;
    my ($sql, $opts) = DBIx::QuickORM::Dialect->dialect_pairs("view_sql for '$name'", [@_], options => ['depends', 'columns'], code => 1);
    croak "The view '$name' takes 'depends' as an arrayref of names"             if exists($opts->{depends}) && ref($opts->{depends}) ne 'ARRAY';
    croak "The view '$name' takes 'columns' as a hashref of name => column type" if exists($opts->{columns}) && (ref($opts->{columns}) ne 'HASH' || grep { !defined($_) || ref($_) } values %{$opts->{columns}});
    for my $key (sort keys %$sql) {
        croak "The view '$name' gives '$key' in two view_sql calls" if grep { exists $_->{sql}->{$key} } @{$self->{+ENTRIES}};
    }
    push @{$self->{+ENTRIES}} => {sql => $sql, depends => [@{$opts->{depends} // []}], columns => {%{$opts->{columns} // {}}}};
    return $self;
}

sub spec {
    my $self = shift;
    return {entries => [map { +{sql => {%{$_->{sql}}}, depends => [@{$_->{depends}}], columns => {%{$_->{columns}}}} } @{$self->{+ENTRIES}}]};
}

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
