package DBIx::QuickORM::Map::Table;
use strict;
use warnings;

our $VERSION = '0.000037';

use Carp qw/croak/;
use Scalar::Util qw/reftype/;

# A closure, so dumping a row or a map shows the table without its whole record.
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

A table's record in a L<DBIx::QuickORM::Map>, held in a blessed closure. Rows
keep it, so a row of a dropped or reused temporary table still knows its own
fields.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $users = $orm->db_map->table('users');

    my $name   = $users->name;     # 'users'
    my $pk     = $users->pk;       # ['id']
    my $record = $users->();       # the record hashref, as table_data() returns it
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

Simple getters for the record's C<name>, C<fields>, C<pk>, C<unique>, and C<fk>.

=item $bool = $table->is_temp

=item $bool = $table->is_view

Simple getters for the record's C<temp> and C<view> marks.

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
