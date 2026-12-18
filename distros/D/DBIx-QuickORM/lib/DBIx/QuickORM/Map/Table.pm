package DBIx::QuickORM::Map::Table;
use strict;
use warnings;

our $VERSION = '0.000039';

use Carp qw/croak/;
use Scalar::Util qw/reftype/;

# The object is a closure, so dumping a row or a map shows the table without its whole record.
use overload(
    '""'     => sub { ref($_[0]) . '(' . $_[0]->()->{name} . ')' },
    bool     => sub { 1 },
    fallback => 1,
);

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Map::Table - One table of the database map.

=head1 DESCRIPTION

This object holds the record of one table in a L<DBIx::QuickORM::Map>. Each
row object keeps a reference to it, so a row from a dropped or reused temporary
table can still list its own fields.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $users = $orm->db_map->table('users');

    my $name   = $users->name;     # 'users'
    my $pk     = $users->pk;       # ['id']
    my $record = $users->();       # the record hashref, also returned by table_data()
    my $label  = "$users";         # 'DBIx::QuickORM::Map::Table(users)'

    my $have = ref($users) ? 1 : 0;    # a fast check: ref(), not a truth test

B<NOTES:>

=over 4

=item 1.

C<Data::Dumper> shows only a code reference, without the table's name.

=item 2.

Read the record, never change it after the ORM is built.

=item 3.

A truth test such as C<if ($users)> calls the object's C<bool> overload, a
Perl sub call, so it is much slower than C<if (ref($users))>. Code that checks
a table object on every row or field read should use C<ref()>.

=back

=head1 ATTRIBUTES AND METHODS

=over 4

=item $table = DBIx::QuickORM::Map::Table->new(\%record)

Wraps a table record. The record must hold its C<name>.

    my $table = DBIx::QuickORM::Map::Table->new({
        name   => 'notes',
        fields => {},
        pk     => undef,
        unique => [],
        fk     => {},
    });

=item \%record = $table->table_data

Returns the record. It holds C<name>, C<fields> (name to field record), C<pk>,
C<unique>, and C<fk>, plus C<temp> or C<view> for temporary tables and views.
Calling C<< $table->() >> returns the same hashref.

    my $fields = $orm->db_map->table('users')->table_data->{fields};

=item $name = $table->name

=item \%fields = $table->fields

=item \@pk = $table->pk

=item \@unique = $table->unique

=item \%fk = $table->fk

Each returns the entry of that name from the record:

=over 4

=item * C<name()> - The table name.

=item * C<fields()> - A hashref of field names to field records.

=item * C<pk()> - An arrayref of primary key fields, or undef if the table has no primary key.

=item * C<unique()> - An arrayref of unique keys.

=item * C<fk()> - A hashref of foreign keys by table name.

=back

=item $bool = $table->is_temp

=item $bool = $table->is_view

C<is_temp()> returns 1 for a temporary table or view, and 0 otherwise.
C<is_view()> returns 1 for a view, and 0 otherwise.

=back

=cut

sub new {
    my $class = shift;
    my ($record) = @_;
    croak "A map table needs a record hashref with its name" unless ref($record) && reftype($record) eq 'HASH' && defined $record->{name};
    return bless sub { $record }, $class;
}

sub table_data { $_[0]->() }
sub name       { $_[0]->()->{name} }
sub fields     { $_[0]->()->{fields} }
sub pk         { $_[0]->()->{pk} }
sub unique     { $_[0]->()->{unique} }
sub fk         { $_[0]->()->{fk} }
sub is_temp    { $_[0]->()->{temp} ? 1 : 0 }
sub is_view    { $_[0]->()->{view} ? 1 : 0 }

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
