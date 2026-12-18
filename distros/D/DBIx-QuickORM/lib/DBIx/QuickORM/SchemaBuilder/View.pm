package DBIx::QuickORM::SchemaBuilder::View;
use strict;
use warnings;

our $VERSION = '0.000039';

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

The builder for a view's schema. It stores the arguments passed to
C<view_sql> (see L<DBIx::QuickORM::DSL>): the view's query for each
dialect, the tables and views read by the query, and the types of its computed
columns.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

C<view_sql> passes its arguments to C<add_sql()>:

    view example_users => sub {
        elective;    # no view on SQLite and DuckDB
        schema {
            view_sql
                postgresql => q{SELECT id, name FROM users WHERE email ILIKE '%@example.com'},
                any_mysql  => q{SELECT id, name FROM users WHERE email LIKE '%@example.com'},
                any        => undef,
                depends    => ['users'];
        };
    };

For more details see L<DBIx::QuickORM::Manual::SchemaBuilding>.

=head1 ATTRIBUTES AND METHODS

=over 4

=item $name = $view->name

Returns the name of the view as a string.

B<NOTES:>

=over 4

=item 1.

The name is required.

=back

=back

=cut

sub init {
    my $self = shift;
    my $name = $self->{+NAME};
    croak "A view needs a 'name'" unless defined($name) && length($name);
    $self->{+ENTRIES} = [];
}

=pod

=over 4

=item $view->add_sql(dialect => $query, ..., depends => \@names, columns => \%types)

Adds the view's query for some dialects. Returns the view.

B<Arguments:>

=over 4

=item * dialect => $query - Required: SQL, a code reference that returns a handle, or undef to build no view for that dialect.

=item * depends => \@names - Optional: The tables and views the query reads. They are created first.

=item * columns => \%types - Optional: The column type of each computed column selected by a handle.

=back

    my $view = DBIx::QuickORM::SchemaBuilder::View->new(name => 'shouted');
    $view->add_sql(
        any => sub {
            my $orm = shift;    # an offline ORM, which only builds SQL
            $orm->handle('users')->fields({id => 'id', shout => \'upper(name)'});
        },
        depends => ['users'],
        columns => {shout => 'text'},    # a computed column's type
    );

B<NOTES:>

=over 4

=item 1.

The queries are keyed C<postgresql>, C<mysql>, C<mariadb>, C<sqlite>, C<duckdb>, C<any_mysql>, or C<any>. The entry for the exact dialect is used first, then C<any_mysql>, then C<any>.

=item 2.

If a dialect's query is undef, no view is built there, so the view must be C<elective>.

=item 3.

A code reference is called with an offline ORM of the same class. Its handles can use the tables built from C<schema> blocks, and the views built from handles before this view.

=item 4.

C<depends> and C<columns> apply only to the dialects given in the same call. Croaks if two calls give the same dialect.

=back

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

=pod

=over 4

=item $spec = $view->spec

Returns a hashref that holds one entry per C<add_sql()> call, under
C<entries>.

    my $spec = $view->spec;
    # {
    #     entries => [{
    #         sql     => {any => sub {...}},
    #         depends => ['users'],
    #         columns => {shout => 'text'},
    #     }],
    # }

=back

=cut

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
