package DBIx::QuickORM::Source::Table::Temp;
use strict;
use warnings;

our $VERSION = '0.000033';

use Carp qw/croak/;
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

DBIx::QuickORM::Source::Table::Temp - A temporary table or view the ORM created, as a source.

=head1 DESCRIPTION

What C<temp_table>, C<temp_view>, and C<temp> return: a
L<DBIx::QuickORM::Source::Table> over one temporary table or view, so a
handle reads from it directly (C<< $orm->handle($temp) >>). The connection
owns the table or view itself, so letting this object go drops nothing.
C<< $orm->temp($name) >> gives a new one, and C<< $orm->temp_tables >> lists
the names.

A temporary table or view belongs to the connection that created it. It ends
when dropped, when the transaction that created it rolls back, or when that
connection ends (a fork or reconnect replaces it). After that, C<handle>,
C<drop>, and every use as a source croak saying why, and C<is_live> is false.
The object knows the exact table it was made for, so it never acts on a later
one that reuses the name.

=head1 SYNOPSIS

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

=head1 ATTRIBUTES

As L<DBIx::QuickORM::Source::Table>, plus:

=over 4

=item $orm = $temp->orm

The ORM. Required.

=item $kind = $temp->kind

C<table> or C<view>. Required.

=back

=cut

sub init {
    my $self = shift;
    croak "'orm' is required"                unless $self->{+ORM};
    croak "'kind' must be 'table' or 'view'" unless ($self->{+KIND} // '') =~ m/^(?:table|view)\z/;
    $self->SUPER::init();

    my $record = $self->{+DB_MAP}->table($self->{+TABLE});
    croak "The table '$self->{+TABLE}' is not a temporary table or view" unless $record->{temp};
    $self->{+RECORD} = $record;

    $self->{+CONNECTION} //= $self->{+ORM}->connection;
    weaken($self->{+CONNECTION});
}

=head1 PUBLIC METHODS

=over 4

=item $name = $temp->name

Its name in the map, the same as C<table>.

=item $h = $temp->handle

A L<DBIx::QuickORM::Handle> over it, the same as C<< $orm->handle($temp) >>.

=item $temp->drop

Drops it.

    my $txn = $orm->txn;
    $t->drop;
    $txn->rollback;
    my $back = $t->is_live;    # true: the rollback undid the drop

Dropped inside a transaction, a rollback of that transaction brings it back,
unless the same transaction created it (see
L<DBIx::QuickORM::Manual::TempTables>).

=item $bool = $temp->is_live

True while it exists for the ORM's current connection.

    my $name = $t->name;
    $t->drop;

    my $new = $orm->temp_table(
        sub { $_[0]->add_column('id', {db_type => 'integer'}) },
        name => $name,
    );

    my $old_live = $t->is_live;      # false: $t was dropped
    my $new_live = $new->is_live;    # true

False once it is gone, even when another temporary table or view now has its
name.

=back

=cut

sub name { $_[0]->{+TABLE} }

sub handle {
    my $self = shift;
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
    my $now = $self->{+DB_MAP}->table($self->{+TABLE});
    return $now && $now == $self->{+RECORD} ? 1 : 0;
}

=pod

=over 4

=item \@fields = $temp->pk

=item $fields = $temp->select_fields($given)

=item ($sql, \@binds) = $temp->from_sql($dialect)

As L<DBIx::QuickORM::Source::Table>, after checking that it still exists, so a
handle made before it ended never reads another table.

=back

=cut

sub pk            { my $self = shift; $self->_check; $self->SUPER::pk(@_) }
sub select_fields { my $self = shift; $self->_check; $self->SUPER::select_fields(@_) }
sub from_sql      { my $self = shift; $self->_check; $self->SUPER::from_sql(@_) }

=head1 PRIVATE METHODS

=over 4

=item $conn = $temp->_check

The Connection that created it. Croaks when the ORM has another connection
now, when the table or view ended, or when its name now belongs to another
one. One that a handle's C<temp_table> or C<temp_view> made says how to get a
new one there.

=back

=cut

sub _check {
    my $self = shift;
    my ($name, $kind) = @{$self}{+TABLE, +KIND};
    my $conn = $self->{+CONNECTION};
    croak "The temporary $kind '$name' belonged to a connection the ORM has since replaced (after a fork or reconnect), which took it along" unless $conn && $self->{+ORM}->connection == $conn;

    my $now = $self->{+DB_MAP}->table($name);
    return $conn if $now && $now == $self->{+RECORD};

    my $reason = $now                  ? "it was replaced by another temporary table or view of the same name"                                : $conn->temp_gone($name) // 'dropped';
    my $again  = $self->{+FROM_HANDLE} ? ". For a new one, call temp_$kind(rebuild => 1) on its handle, or temp_$kind() there with arguments" : '';
    croak "The temporary $kind '$name' no longer exists: $reason$again";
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
