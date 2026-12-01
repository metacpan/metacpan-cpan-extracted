package DBIx::QuickORM::AggregateRow;
use strict;
use warnings;

our $VERSION = '0.000033';

use Carp qw/croak/;

use Object::HashBase qw{
    <orm
    <source
    <columns
    <row_data
};

use Role::Tiny::With qw/with/;
with 'DBIx::QuickORM::Role::Row';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::AggregateRow - A computed row that knows its columns' types and foreign keys.

=head1 DESCRIPTION

The row a grouped or computed handle hands out when the ORM uses row
objects (see L<DBIx::QuickORM::Handle/Computed columns>). Each column carries
what its spec gave it: a type to inflate through, and foreign keys to follow.

A handle builds its aggregate rows with a plain bless, skipping C<new>'s
argument checks, while C<new> and C<init> are this class's own and no HashBase
init hook is registered. Otherwise it calls C<new>.

It has no primary key, so it is never canonical: C<update>, C<delete>,
C<refresh>, and C<is_canon> croak. Field reads work as in
L<DBIx::QuickORM::Role::Row>, without any fetch: the row holds every column
it will ever have.

=head1 SYNOPSIS

    use DBIx::QuickORM::Value qw/sql/;

    my $stat = $orm->handle('posts')
        ->group_by('user_id')
        ->fields({
            user_id => 'user_id',
            posts   => [count => '*'],
            top     => [max => 'views'],
        })
        ->first;

    my $count  = $stat->field('posts');
    my $author = $stat->follow_fk('users')->only;    # user_id keeps its foreign key

    my $signups = $orm->handle('users')
        ->fields({
            total  => sql('COUNT(*)'),
            newest => [max => 'created'],
        })
        ->only;

    my $year = $signups->field('newest')->datetime_ref->year;    # MAX keeps the field's type: a DateTime

=head1 ATTRIBUTES

=over 4

=item $orm = $row->orm

=item $source = $row->source

The L<DBIx::QuickORM> and the handle's source.

=item \%columns = $row->columns

Each column name mapped to its field record: C<orm_type>, C<db_type>,
C<type>, C<size>, C<affinity>, and C<fk> (C<< {$table => [{$column =>
$field}]} >>), each when known.

=item \%data = $row->row_data

The fetched values, keyed by column name.

=back

=cut

sub init {
    my $self = shift;
    croak "An 'orm' is required"         unless $self->{+ORM};
    croak "'columns' must be a hashref"  unless ref($self->{+COLUMNS}) eq 'HASH';
    croak "'row_data' must be a hashref" unless ref($self->{+ROW_DATA}) eq 'HASH';
}

=head1 PUBLIC METHODS

=over 4

=item $table = $row->table

Undef: the row belongs to no table.

=item $row->set_row_data(\%data)

Croaks: an aggregate row's data is never replaced, so C<update_row> and
C<refresh_row> refuse one before anything is sent.

=back

=cut

sub table        { undef }
sub set_row_data { croak "An aggregate row's data cannot be replaced" }

=pod

=over 4

=item $value = $row->inflated_field($name)

=item @values = $row->inflated_fields(\@names)

=item @values = $row->inflated_fields(@names)

Values inflated through each column's type, as L<DBIx::QuickORM::Role::Row>
hands them out.

    # $signups from the SYNOPSIS
    my $newest = $signups->inflated_field('newest');                      # through the DateTime type
    my ($total, $latest) = $signups->inflated_fields('total', 'newest');
    my @same = $signups->inflated_fields(['total', 'newest']);

C<fields> comes from there. Croaks for a name that is not a
column.

=back

=cut

sub inflated_field { ($_[0]->inflated_fields($_[1]))[0] }

=pod

=over 4

=item $value = $row->field($name)

As C<inflated_field>, read straight from the column record and the row data
while the class keeps this class's read methods (see C<_direct_columns>). A
subclass that overrides one goes through C<inflated_field>, as does an
arrayref of names.

=back

=cut

my (%DIRECT, %ORIG);

sub field {
    my $self = shift;
    return $self->inflated_field(@_) if ref($_[0]) || !($DIRECT{ref $self} // $self->_direct_columns);

    my ($name) = @_;
    local $_ = $name;    # as the map in inflated_fields set it, so nothing this calls can change the caller's $_
    my $column = $self->{+COLUMNS}->{$name} // croak "The aggregate row has no column '" . ($name // 'undef') . "'";
    return $self->{+ROW_DATA}->{$name} unless $column->{orm_type};
    return ($self->_inflated_value($name, $column))[0];
}

sub inflated_fields {
    my $self  = shift;
    my @names = ref($_[0]) eq 'ARRAY' ? @{$_[0]} : @_;
    return map { $self->_inflated_value($_, $self->_column($_)) } @names;
}

=pod

=over 4

=item @raw = $row->raw_fields(\@names)

=item @raw = $row->raw_fields(@names)

Values as fetched. C<raw_field> comes from L<DBIx::QuickORM::Role::Row>.

    my ($count, $when) = $signups->raw_fields('total', 'newest');    # $when is the timestamp text
    my @raw = $signups->raw_fields(['total', 'newest']);

Croaks for a name that is not a column.

=back

=cut

sub raw_fields {
    my $self  = shift;
    my @names = ref($_[0]) eq 'ARRAY' ? @{$_[0]} : @_;
    $self->_column($_) for @names;
    return @{$self->{+ROW_DATA}}{@names};
}

=pod

=over 4

=item $h = $row->follow_fk($other_table)

=item $h = $row->follow_fk($other_table, link => {$column => $target_field})

=item $h = $row->follow_fk($other_table, via => {$column => $target_field})

A handle on the rows of C<$other_table> that a column's foreign key reaches.

    use DBIx::QuickORM::Value qw/sql/;

    my $span = $orm->handle('posts')
        ->group_by('title')
        ->order_by('title')
        ->fields({
            title  => 'title',
            first  => [min => 'user_id'],     # MIN and MAX keep user_id's facts, its key included
            last   => [max => 'user_id'],
            oldest => sql('MIN(user_id)'),    # the ORM cannot read SQL, so this has no key
        })
        ->first;

    my $last   = $span->follow_fk('users', link => {last => 'id'})->only;    # first and last both reach users: name one
    my $oldest = $span->follow_fk('users', via => {oldest => 'id'})->only;   # oldest has no key: say where it points

Both take C<< {this row's column => the other table's field} >>. Without
either, the columns' foreign keys must give exactly one such pair into
C<$other_table>. C<link> picks one of those pairs, by its column and target
field. C<via> follows a pair no key gives, such as from a column made by
C<sql()>. The column and the target field must exist.

The handle is C<single> when the target is the other table's primary key or
a unique key, and C<multi> otherwise. A NULL value matches no rows.

Croaks when no foreign key (or more than one, without C<link>) points at
C<$other_table>, when C<link> matches none, and when given both C<link> and
C<via>.

=back

=cut

sub follow_fk {
    my $self = shift;
    my ($other, %params) = @_;

    my @unknown = sort grep { $_ ne 'link' && $_ ne 'via' } keys %params;
    croak "Unknown argument(s) to follow_fk(): " . join(', ' => @unknown) if @unknown;
    croak "follow_fk() needs the table to follow to" unless defined($other) && length($other);
    croak "Give 'link' or 'via', not both" if defined($params{link}) && defined($params{via});

    my $columns = $self->{+COLUMNS};
    if (defined(my $via = $params{via})) {
        croak "'via' must be one {column => target_field}" unless ref($via) eq 'HASH' && keys(%$via) == 1;
        my ($column, $field) = %$via;
        croak "'via' names '$column', which is not a column of the aggregate row"           unless $columns->{$column};
        croak "The table '$other' is not in the database map"                               unless $self->{+ORM}->db_map->table($other);
        croak "'via' names '" . ($field // 'undef') . "', which is not a field of '$other'" unless defined($field) && $self->{+ORM}->db_map->field($other, $field);
        return $self->{+ORM}->_fk_handle($other, {$field => $self->{+ROW_DATA}->{$column}});
    }

    my @links = map {
        my $column = $_;
        map { [$column, values %$_] } @{(($columns->{$column}->{fk} // {})->{$other}) // []};
    } sort keys %$columns;

    my $link = $params{link};
    if (defined $link) {
        croak "'link' must be one {column => target_field}" unless ref($link) eq 'HASH' && keys(%$link) == 1;
        my ($column, $field) = %$link;
        @links = grep { $_->[0] eq $column && $_->[1] eq $field } @links;
        croak "The link ($column => $field) matches no foreign key from a column to '$other'" unless @links;
    }

    croak "No column of the aggregate row has a foreign key to '$other'" unless @links;
    croak "More than one column of the aggregate row has a foreign key to '$other'; choose one with 'link'" if @links > 1;

    my ($column, $field) = @{$links[0]};
    return $self->{+ORM}->_fk_handle($other, {$field => $self->{+ROW_DATA}->{$column}});
}

=head1 PRIVATE METHODS

=over 4

=item $bool = $class->_direct_columns

True when C<field> may read columns directly: the class keeps this class's
C<inflated_field>, C<inflated_fields>, C<_column>, and C<row_data>, and the
role's C<_inflated_value>, as they were when the module loaded. Worked out
once per class, so a method replaced after that class's first read is not
seen, as with L<DBIx::QuickORM::Row/fast_bless>.

=item \%column = $row->_column($name)

The column's field record. Croaks when there is no such column.

=back

=cut

sub _direct_columns {
    my $class = ref($_[0]) || $_[0];
    return $DIRECT{$class} //= (grep { ($class->can($_) // 0) != $ORIG{$_} } qw/inflated_field inflated_fields _column row_data _inflated_value/) ? 0 : 1;
}

=pod

=over 4

=item $bool = $class->_bless_ok

True when a handle may bless its aggregate rows directly: C<new> and
C<init> are still this class's own and no HashBase pre- or post-init hook is
registered. A handle asks when its query starts, so a hook registered while
one of its iterators is open applies to the next query.

=back

=cut

sub _bless_ok {
    my $class = shift;
    return 0 if ($class->can('new') // 0) != $ORIG{new} || ($class->can('init') // 0) != $ORIG{init};
    my @hooks = ($class->_pre_init, $class->_post_init);
    return @hooks ? 0 : 1;
}

sub _column {
    my $self = shift;
    my ($name) = @_;
    return $self->{+COLUMNS}->{$name} // croak "The aggregate row has no column '" . ($name // 'undef') . "'";
}

# The read and construction methods as loaded, for _direct_columns and _bless_ok.
%ORIG = (
    (map { $_ => __PACKAGE__->can($_) } qw/inflated_field inflated_fields _column row_data new init/),
    _inflated_value => DBIx::QuickORM::Role::Row->can('_inflated_value'),
);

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
