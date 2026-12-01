package DBIx::QuickORM::SchemaBuilder::Table::Temp;
use strict;
use warnings;

our $VERSION = '0.000033';

use Carp qw/croak/;

use parent 'DBIx::QuickORM::SchemaBuilder::Table';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::SchemaBuilder::Table::Temp - Describe a temporary table, then build it.

=head1 DESCRIPTION

What C<< $orm->temp_table >> returns or passes to its block. It describes the
table as L<DBIx::QuickORM::SchemaBuilder::Table> does, and C<build> creates it
as a temporary table on the ORM's current connection.

=head1 SYNOPSIS

    my $builder = $orm->temp_table(name => 'staged');
    $builder->add_column('id', {
        db_type     => 'integer',
        primary_key => 1,
    });
    my $temp = $builder->build;

=head1 ATTRIBUTES

As L<DBIx::QuickORM::SchemaBuilder::Table>, with C<orm> required.

=cut

sub init {
    my $self = shift;
    croak "A temporary table builder needs the 'orm'" unless $self->orm;
    $self->SUPER::init();
}

=head1 PUBLIC METHODS

=over 4

=item $builder->add_column($name, \%options)

=item $builder->add_foreign_key($columns, \%options)

As inherited, but a temporary table's foreign keys are links in the map
only.

    my $scores = $orm->temp_table(sub {
        my $t = shift;
        $t->add_column('user_id', {
            db_type    => 'integer',
            references => ['users', 'id'],    # for joins and follow_fk
        });
        $t->add_column('score', {db_type => 'integer'});
    });

    # users.id must be in the ORM's map, but the database does not check the
    # key: no user 999 is needed
    $scores->handle->insert({
        user_id => 999,
        score   => 1,
    });

No database key acts on them, so C<on_delete> and C<on_update> croak.

An enum column is C<text> with a C<CHECK> on PostgreSQL and DuckDB, since a
type created for it would outlive the table.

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

Creates the table and returns its L<DBIx::QuickORM::Source::Table::Temp>.
Croaks when called twice, when there are no columns, or when the primary key
is given both ways or names a column not added.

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
