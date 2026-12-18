package DBIx::QuickORM::SchemaBuilder::Table::Temp;
use strict;
use warnings;

our $VERSION = '0.000039';

use Carp qw/croak/;

use parent 'DBIx::QuickORM::SchemaBuilder::Table';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::SchemaBuilder::Table::Temp - Describe a temporary table, then build it.

=head1 DESCRIPTION

C<< $orm->temp_table >> returns this builder, or passes it to its callback.
Describe the table with the methods of L<DBIx::QuickORM::SchemaBuilder::Table>.
C<build()> then creates it as a temporary table on the ORM's current connection.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

    my $builder = $orm->temp_table(name => 'staged');
    $builder->add_column(id => {db_type => 'integer', primary_key => 1});
    my $temp = $builder->build;

    $temp->handle->insert({id => 1});

B<NOTES:>

=over 4

=item 1.

Every method of L<DBIx::QuickORM::SchemaBuilder::Table> works here. The C<orm> attribute is required.

=back

For more details see L<DBIx::QuickORM::Manual::TempTables>.

=cut

sub init {
    my $self = shift;
    croak "A temporary table builder needs the 'orm'" unless $self->orm;
    $self->SUPER::init();
}

=pod

=head1 ATTRIBUTES AND METHODS

=over 4

=item $builder->add_column($name, \%options)

=item $builder->add_foreign_key($columns, \%options)

These work as inherited, but a foreign key is only a link in the ORM's map,
for joins and C<follow_fk()>. The database does not enforce it.

    my $scores = $orm->temp_table(sub {
        my $t = shift;
        $t->add_column(user_id => {db_type => 'integer', references => ['users', 'id']});
        $t->add_column(score   => {db_type => 'integer'});
    });

    $scores->handle->insert({user_id => 999, score => 1});    # no user 999 is needed

B<NOTES:>

=over 4

=item 1.

Croaks if given C<on_delete> or C<on_update>.

=item 2.

An enum column is C<text> with a C<CHECK> on PostgreSQL and DuckDB, since a type created for it would outlive the table.

=back

=back

=cut

sub add_column {
    my $self = shift;
    my ($name, $how) = @_;
    $self->_no_actions("column '$name': 'references'", $self->_check_references($name, $how->{references})) if ref($how) eq 'HASH' && exists $how->{references};
    return $self->SUPER::add_column(@_);
}

sub add_foreign_key {
    my $self = shift;
    my (undef, $opts) = @_;
    $self->_no_actions('add_foreign_key()', $opts) if ref($opts) eq 'HASH';
    return $self->SUPER::add_foreign_key(@_);
}

sub _no_actions {
    my $self = shift;
    my ($what, $opts) = @_;
    my @actions = grep { exists $opts->{$_} } qw/on_delete on_update/;
    croak "$what: a temporary table's foreign keys are links in the map only, so they take no '" . join("' or '" => @actions) . "'" if @actions;
}

=pod

=over 4

=item $temp = $builder->build

Creates the table. Returns its L<DBIx::QuickORM::Source::Table::Temp>.

    my $temp = $builder->build;

B<NOTES:>

=over 4

=item 1.

Croaks if called twice, if no columns were added, or if C<spec()> would croak.

=back

=back

=cut

sub build {
    my $self = shift;
    return $self->_finish(sub { $self->orm->_build_temp_table($self) });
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
