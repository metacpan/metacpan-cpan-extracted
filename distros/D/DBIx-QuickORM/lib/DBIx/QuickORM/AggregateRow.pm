package DBIx::QuickORM::AggregateRow;
use strict;
use warnings;

our $VERSION = '0.000042';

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

DBIx::QuickORM::AggregateRow - A computed row whose fields keep their types and foreign keys.

=head1 DESCRIPTION

An aggregate row is one row returned by a handle with C<group_by()> or computed
fields. C<field()> inflates its fields through their types, and C<follow_fk()>
follows their foreign keys. C<TO_JSON()> converts the typed fields too
(L<DBIx::QuickORM::Role::Row>). The row belongs to no table, so it cannot be
written.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    use DBIx::QuickORM::Value qw/sql/;

    my $stat = $orm->handle('posts')
        ->group_by('user_id')
        ->fields({
            user_id => 'user_id',
            posts   => [count => '*'],
            top     => [max => 'views'],
        })
        ->one;

    my $count  = $stat->field('posts');
    my $author = $stat->follow_fk('users')->only;    # user_id keeps its foreign key

    my $signups = $orm->handle('users')
        ->fields({
            total  => sql('COUNT(*)'),
            newest => [max => 'created'],
        })
        ->only;

    my $year = $signups->field('newest')->datetime_ref->year;    # MAX keeps the field's type

For more details see L<DBIx::QuickORM::Manual::Aggregates>.

=head1 ATTRIBUTES AND METHODS

=over 4

=item $orm = $row->orm

Returns the L<DBIx::QuickORM> object that built the row.

=item $source = $row->source

Returns the source the row was fetched from, an object that does L<DBIx::QuickORM::Role::Source>.

=item \%columns = $row->columns

Returns a hashref of field names to the metadata for each field. Each field's metadata is a hashref with these keys:

=over 4

=item * C<name>: the field's name.

=item * C<expr>: the expression the handle selects for the field. It is a field name, an C<sql()> marker, or C<[FUNC, field]>.

=item * C<table>: the name of the handle's table.

=item * C<fk>: the field's foreign keys. This is a hashref of table names to arrayrefs of C<< {$field => $other_field} >> links.

=item * C<db_type>, C<type>, C<size>, C<affinity>, C<time>, C<orm_type>, C<format>, C<generate>, C<passthrough>, C<db_fills>, C<db_fills_after_insert>, C<db_refuses_value>, and C<auto_increment>: the field's database type, ORM type, and hints, described in the NOTES of C<dump()> in L<DBIx::QuickORM::Map>.

=back

B<NOTES:>

=over 4

=item 1.

The C<name> and C<expr> keys are always present. Every other key is present only when known.

=item 2.

The C<table> key is absent when the handle reads from a join or from an SQL query instead of a single table.

=back

=item \%data = $row->row_data

Returns the row's data as a hashref of field names to values as the database returned them.

=back

=cut

sub init {
    my $self = shift;
    croak "An 'orm' is required"         unless $self->{+ORM};
    croak "'columns' must be a hashref"  unless ref($self->{+COLUMNS}) eq 'HASH';
    croak "'row_data' must be a hashref" unless ref($self->{+ROW_DATA}) eq 'HASH';
}

=pod

=over 4

=item $table = $row->table

=item $table_obj = $row->qorm_table

Both always return undef, because the row belongs to no table.

    my $table = $stat->table;         # undef
    my $obj   = $stat->qorm_table;    # undef

=item $row->set_row_data(\%data)

Always croaks, because an aggregate row's data is never replaced.

    my $ok = eval { $stat->set_row_data({}); 1 };    # false

=back

=cut

sub table        { undef }
sub qorm_table   { undef }
sub set_row_data { croak "An aggregate row's data cannot be replaced" }

=pod

=over 4

=item $value = $row->inflated_field($name)

=item @values = $row->inflated_fields(@names)

=item @values = $row->inflated_fields(\@names)

Returns field values, inflated through each field's type.

B<Arguments:>

=over 4

=item 1.

$name - Required: A field name, as given to C<fields()> on the handle.

=back

    my $newest = $signups->inflated_field('newest');    # through the DateTime type
    my ($total, $latest) = $signups->inflated_fields('total', 'newest');

B<NOTES:>

=over 4

=item 1.

Croaks if the name is not a field of the row.

=back

=back

=cut

sub inflated_field {
    croak "inflated_field() takes one field name. Use inflated_fields() to read several fields" if @_ > 2;
    return ($_[0]->inflated_fields($_[1]))[0];
}

=pod

=over 4

=item $value = $row->field($name)

=item @values = $row->fields(@names)

Returns field values, inflated through each field's type. A subclass may
override C<field()> and C<fields()> to return another form. C<inflated_field()>
and C<inflated_fields()> still return the inflated values.

    my $count = $stat->field('posts');
    my ($posts, $top) = $stat->fields('posts', 'top');

=back

=cut

my %DIRECT;

# Reads the field directly, since inflated_field() costs three times as much. A subclass that replaces a method the
# direct read skips goes through inflated_field(), and so does a name that is no field, which croaks there.
sub field {
    my $self = shift;
    my $name = shift;
    croak "field() takes one field name. Use fields() to read several fields" if @_;

    return $self->inflated_field($name) unless $DIRECT{ref $self} // $self->_direct_columns;

    my $column = $self->{+COLUMNS}->{$name} // return $self->inflated_field($name);
    return $self->{+ROW_DATA}->{$name} unless $column->{orm_type};
    return $self->_inflated_value($name, $column);
}

sub inflated_fields {
    my $self  = shift;
    my @names = ref($_[0]) eq 'ARRAY' ? @{$_[0]} : @_;
    return map { $self->_inflated_value($_, $self->_column($_)) } @names;
}

=pod

=over 4

=item $raw = $row->raw_field($name)

=item @raw = $row->raw_fields(@names)

=item @raw = $row->raw_fields(\@names)

Returns field values as the database returned them, never inflated.

B<Arguments:>

=over 4

=item 1.

$name - Required: A field name, as given to C<fields()> on the handle.

=back

    my ($count, $when) = $signups->raw_fields('total', 'newest');    # $when is the timestamp text

B<NOTES:>

=over 4

=item 1.

Croaks if the name is not a field of the row.

=back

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

=item $h = $row->follow_fk($other_table, link => {$field => $other_field})

=item $h = $row->follow_fk($other_table, via => {$field => $other_field})

Returns a handle on the rows of C<$other_table> referenced by a field's foreign key.

B<Arguments:>

=over 4

=item 1.

$other_table - Required: The table to follow to.

=back

=over 4

=item * link => {$field => $other_field} - Optional: The field whose foreign key to follow. Required when more than one field has a foreign key to C<$other_table>.

=item * via => {$field => $other_field} - Optional: Follow a field that has no foreign key, such as one made by C<sql()>.

=back

    use DBIx::QuickORM::Value qw/sql/;

    my $span = $orm->handle('posts')
        ->group_by('title')
        ->order_by('title')
        ->fields({
            title  => 'title',
            first  => [min => 'user_id'],     # MIN and MAX keep user_id's foreign key
            last   => [max => 'user_id'],
            oldest => sql('MIN(user_id)'),    # raw SQL has no foreign key
        })
        ->one;

    my $last   = $span->follow_fk('users', link => {last => 'id'})->only;    # first and last both reach users
    my $oldest = $span->follow_fk('users', via => {oldest => 'id'})->only;   # oldest has no key

B<NOTES:>

=over 4

=item 1.

Without C<link> or C<via>, exactly one field must have a foreign key to C<$other_table>.

=item 2.

If the field is NULL, the handle finds no rows.

=item 3.

Croaks if no foreign key matches, or if given both C<link> and C<via>.

=back

=back

=cut

sub follow_fk {
    my $self = shift;
    my ($other, @args) = @_;

    croak "Odd number of options to follow_fk()" if @args % 2;
    my %params  = @args;
    my @unknown = sort grep { $_ ne 'link' && $_ ne 'via' } keys %params;
    croak "Unknown argument(s) to follow_fk(): " . join(', ' => @unknown) . ". It takes: link, via" if @unknown;
    croak "follow_fk() needs the table to follow to" unless defined($other) && length($other);
    croak "Give 'link' or 'via', not both" if defined($params{link}) && defined($params{via});
    croak "The table '$other' is not in the database map" . $self->{+ORM}->_absent_note($other) unless $self->{+ORM}->db_map->table_ref($other);

    my $columns = $self->{+COLUMNS};
    if (defined(my $via = $params{via})) {
        croak "'via' must be one {field => target_field}" unless ref($via) eq 'HASH' && keys(%$via) == 1;
        my ($column, $field) = %$via;
        croak "'via' names '$column', which is not a field of the aggregate row"            unless $columns->{$column};
        croak "'via' names '" . ($field // 'undef') . "', which is not a field of '$other'" unless defined($field) && $self->{+ORM}->db_map->field($other, $field);
        return $self->{+ORM}->_fk_handle($other, {$field => $self->{+ROW_DATA}->{$column}}, 1);
    }

    my @links = map {
        my $column = $_;
        map { [$column, values %$_] } @{(($columns->{$column}->{fk} // {})->{$other}) // []};
    } sort keys %$columns;

    my $choices = sub {
        $self->{+ORM}->_link_choices(map { +{@$_} } @links);
    };
    my $link = $params{link};
    if (defined $link) {
        croak "'link' must be one {field => target_field}" unless ref($link) eq 'HASH' && keys(%$link) == 1;
        my ($column, $field) = %$link;
        my @match = grep { $_->[0] eq $column && $_->[1] eq $field } @links;
        croak "The link ($column => $field) matches no foreign key from a field to '$other'" . (@links ? ". Use " . $choices->() : '') unless @match;
        @links = @match;
    }

    croak "No field of the aggregate row has a foreign key to '$other'. Name the linked fields with via => {a field of the row => a field of '$other'}" unless @links;
    croak "More than one field of the aggregate row has a foreign key to '$other'. Choose one with 'link': " . $choices->() if @links > 1;

    my ($column, $field) = @{$links[0]};
    return $self->{+ORM}->_fk_handle($other, {$field => $self->{+ROW_DATA}->{$column}}, 1);
}

sub _direct_columns {
    my $class = ref($_[0]) || $_[0];
    return $DIRECT{$class} //= (grep { $class->can($_) != __PACKAGE__->can($_) } qw/inflated_field inflated_fields _column row_data _inflated_value/) ? 0 : 1;
}

sub _field_records { $_[0]->{+COLUMNS} }

sub _column {
    my $self = shift;
    my ($name) = @_;
    return $self->{+COLUMNS}->{$name} // $self->_no_field($name);
}

sub _no_field {
    my $self = shift;
    my ($name) = @_;
    croak "The aggregate row has no field '" . ($name // 'undef') . "'. Its fields: " . join(', ' => sort keys %{$self->{+COLUMNS}});
}

1;

__END__

=head1 NOTES

=over 4

=item 1.

A grouped or computed handle returns hashrefs instead of aggregate rows if the
table's row class is undef, or if C<data_only()> or C<bare()> is set on the
handle. Set C<row_class()> on the handle to get another class.

=back

=head1 ROW METHODS NOT SUPPORTED

An aggregate row is computed, not stored, so these methods croak:

=over 4

=item * C<update()>, C<cas_update()>, and C<delete()>

=item * C<refresh()>, C<load()>, and C<load_all()>

=item * C<insert()>, C<upsert()>, C<find_or_insert()>, and C<modify()>

=item * C<insert_fk()> and C<insert_many_fk()>

=item * C<is_canon()> and C<canon_status()>

=item * C<set_row_data()>

=back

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
