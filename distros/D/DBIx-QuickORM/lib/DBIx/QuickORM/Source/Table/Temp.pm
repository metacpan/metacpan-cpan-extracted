package DBIx::QuickORM::Source::Table::Temp;
use strict;
use warnings;

our $VERSION = '0.000042';

use Carp qw/croak confess/;
use Scalar::Util qw/weaken/;

use parent 'DBIx::QuickORM::Source::Table';
use Object::HashBase qw{
    <orm
    <kind
    +connection
    +from_handle
    +record
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Source::Table::Temp - A temporary table or view created by the ORM.

=head1 DESCRIPTION

C<temp_table()>, C<temp_view()>, and C<temp()> on the ORM return an object of
this class. Each object is one temporary table or view, used as a source. To read
and write it, call C<< $t->handle >> or pass it to C<< $orm->handle >>.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $t = $orm->temp_table(sub {
        my $t = shift;
        $t->add_column('id', {
            db_type     => 'integer',
            primary_key => 1,
        });
    });

    $t->handle->insert({id => 1});
    my @rows = $orm->handle($t)->all;

    $t->drop;

B<NOTES:>

=over 4

=item 1.

A temporary table or view belongs to the connection that created it.

=item 2.

The temporary table or view ends when it is dropped, when the transaction that created it rolls back, or when that connection ends. A fork or reconnect replaces the connection.

=item 3.

Once the temporary table or view has ended, C<handle()>, C<drop()>, and every use as a source croak with the reason.

=item 4.

Letting go of this object does not drop the table or view. C<< $orm->temp($name) >> returns a new object for it.

=item 5.

This object never acts on a later table or view that reuses its name.

=back

For more details see L<DBIx::QuickORM::Manual::TempTables>.

=head1 ATTRIBUTES AND METHODS

=over 4

=item $orm = $t->orm

Returns the L<DBIx::QuickORM> instance that created the temporary table or view.

=item $kind = $t->kind

Returns the kind of the temporary source as a string, C<table> or C<view>.

=back

=cut

sub init {
    my $self = shift;
    $self->{+RECORD} = $self->{+DB_MAP}->table_ref($self->{+TABLE});
    $self->{+CONNECTION} //= $self->{+ORM}->connection;
    weaken($self->{+CONNECTION});
}

=pod

=over 4

=item $name = $t->name

Returns the name of the temporary table or view as a string.

=item $h = $t->handle

Returns a L<DBIx::QuickORM::Handle> on the table or view.

    my $count = $t->handle->count;

=item $t->drop

Drops the table or view.

    $t->drop;

If you drop it inside a transaction, it comes back when the transaction rolls back:

    my $txn = $orm->txn;
    $t->drop;
    $txn->rollback;
    my $back = $t->is_live;    # true

B<NOTES:>

=over 4

=item 1.

If the same transaction created it, it does not come back. The rollback removes it instead.

=back

=item $bool = $t->is_live

Returns true while the table or view exists for the ORM's current connection.

    my $name = $t->name;
    $t->drop;

    my $new = $orm->temp_table(
        sub { $_[0]->add_column('id', {db_type => 'integer'}) },
        name => $name,
    );

    my $old_live = $t->is_live;      # false: $t was dropped
    my $new_live = $new->is_live;    # true

=back

=cut

sub name       { $_[0]->{+TABLE} }
sub _temporary { $_[0]->{+TABLE} }

sub handle {
    my $self = shift;
    croak "handle() takes no arguments. Put a condition in where(), such as \$temp->handle->where({id => 1})" if @_;
    $self->_check;
    return $self->{+ORM}->handle($self);
}

sub drop {
    my $self = shift;
    $self->_check->drop_temp($self->{+TABLE});
    return;
}

sub is_live {
    my $self = shift;
    my $conn = $self->{+CONNECTION} or return 0;
    return 0 unless $self->{+ORM}->connection == $conn;
    my $now = $self->{+DB_MAP}->table_ref($self->{+TABLE});
    return $now && $now == $self->{+RECORD} ? 1 : 0;
}

=pod

=over 4

=item \@fields = $t->pk

Returns the primary key fields, or undef if the table or view has no primary key.

    my $pk = $t->pk;    # ['id']

=item $fields = $t->select_fields($given)

Returns the fields to select from the table or view, given the C<fields> of a handle.

B<Arguments:>

=over 4

=item 1.

$given - Optional: An arrayref of field names, or a hashref of computed fields. The primary key is added to an arrayref. A hashref is returned as it is. Without C<$given>, the result is the C<default_fields> of the table. If the table has no C<default_fields>, the result is every field, sorted by name.

=back

    my $fields = $t->select_fields(['id']);    # ['id']

=item ($sql, \@binds) = $t->from_sql($dialect)

Returns the quoted name of the table or view, with no binds, for use in a C<FROM> clause.

B<Arguments:>

=over 4

=item 1.

$dialect - Required: A L<DBIx::QuickORM::Dialect>.

=back

    my ($from, $binds) = $t->from_sql($orm->connection->dialect);

B<NOTES:>

=over 4

=item 1.

C<table()>, C<field_records()>, C<pk()>, C<select_fields()>, and C<from_sql()> croak once the temporary table or view has ended. That way a handle made before then never reads or writes another table.

=back

=back

=cut

sub table         { my $self = shift; $self->_check; $self->SUPER::table(@_) }
sub field_records { my $self = shift; $self->_check; $self->SUPER::field_records(@_) }
sub pk            { my $self = shift; $self->_check; $self->SUPER::pk(@_) }
sub select_fields { my $self = shift; $self->_check; $self->SUPER::select_fields(@_) }
sub from_sql      { my $self = shift; $self->_check; $self->SUPER::from_sql(@_) }

sub _check {
    my $self = shift;
    my ($name, $kind) = @{$self}{+TABLE, +KIND};
    my $conn = $self->{+CONNECTION};
    confess "The temporary $kind '$name' is gone, because the ORM replaced the connection that it belonged to (after a fork or a reconnect)" unless $conn && $self->{+ORM}->connection == $conn;

    my $now = $self->{+DB_MAP}->table_ref($name);
    return $conn if $now && $now == $self->{+RECORD};

    my $reason = $now                  ? "it was replaced by another temporary table or view of the same name"                                : $conn->temp_gone($name) // 'dropped';
    my $again  = $self->{+FROM_HANDLE} ? ". For a new one, call temp_$kind(rebuild => 1) on its handle, or temp_$kind() there with arguments" : '';
    confess "The temporary $kind '$name' no longer exists: $reason$again";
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
