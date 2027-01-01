package DBIx::QuickORM::Value;
use strict;
use warnings;

our $VERSION = '0.000042';

use Carp qw/croak/;

use Importer 'Importer' => qw/import/;
our @EXPORT_OK = qw/raw inflated binary sql/;

use Object::HashBase qw{
    <kind
    <value
    <binds
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Value - Mark how one value is sent to the database.

=head1 DESCRIPTION

Exports markers that wrap a single value to say how the ORM sends it: as
given, deflated through its type, bound as binary, or as literal SQL.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    use DBIx::QuickORM::Value qw/raw inflated binary sql/;

    my $ann = $orm->insert(
        users => {
            name    => 'Ann',
            created => sql('CURRENT_TIMESTAMP'),
            prefs   => raw('{"theme":"dark"}'),
        },
    );

    # raw => 1: every value is in database form, except prefs
    $orm->insert(
        users => {
            name    => 'Bo',
            created => '2024-01-02 03:04:05',
            prefs   => inflated({theme => 'light'}),
        },
        raw => 1,
    );

B<NOTES:>

=over 4

=item 1.

A marker decides whether its value is deflated. The C<raw> option of the call does not change that, and neither does C<is_inflated()> on the field's type.

=item 2.

Markers work in inserted values, changes, compare-and-swap values, primary key values, bulk changes, and C<where()> values. C<sql()> is an exception. It croaks in compare-and-swap values and in primary key lookups. On a handle, C<sql()> can also be a whole condition in C<where()> and C<having()>, an order in C<order_by()>, or a computed field in C<fields()>.

=back

For more details see L<DBIx::QuickORM::Manual::Values>.

=head1 ATTRIBUTES AND METHODS

=over 4

=item $kind = $marker->kind

Returns the kind of marker as a string. The ORM sends the value according to its kind.

B<NOTES:>

=over 4

=item 1.

The kind is one of C<raw>, C<inflated>, C<binary>, or C<sql>.

=back

=item $value = $marker->value

Returns the wrapped value, exactly as given to the marker.

B<NOTES:>

=over 4

=item 1.

For an C<sql> marker, the value is the SQL.

=back

=item \@binds = $marker->binds

Returns an arrayref of the bind values given to C<sql()>, or undef for any other marker.

=back

=head1 EXPORTS

Each function is exported on request.

=over 4

=item $marker = raw($value)

Marks a value as already in database form, so it is never deflated.

B<Arguments:>

=over 4

=item 1.

$value - Required: The value in database form.

=back

    my $raw = $orm->insert(
        users => {
            name  => 'Cy',
            prefs => raw('{"theme":"dark"}'),
        },
    );

B<NOTES:>

=over 4

=item 1.

On a field with no type, you can use C<raw()> to send a reference that the driver accepts, such as an arrayref for a PostgreSQL array. Do not send an arrayref or a hashref to a text field this way. SQLite, DuckDB, MySQL, Percona and MariaDB store the text C<ARRAY(0x55d6a65a1318)> or C<HASH(0x55d6a65a1318)>, without an error.

=item 2.

Croaks unless given exactly one value.

=back

=item $marker = inflated($value)

Marks a value to deflate through the field's type, even under C<< raw => 1 >>.

B<Arguments:>

=over 4

=item 1.

$value - Required: The inflated value.

=back

    use DateTime;

    # raw => 1 sends the name as given, and inflated() still deflates the DateTime
    my $cal = $orm->insert(
        users => {
            name    => 'Cal',
            created => inflated(DateTime->new(year => 2024, month => 1, day => 2)),
        },
        raw => 1,
    );

B<NOTES:>

=over 4

=item 1.

The type still decides how to deflate. On a JSON field, for example, a plain value is JSON text and is sent as is.

=item 2.

In a C<where()>, use it on a field whose type does not deflate query values. UUID, DateTime, and Boolean deflate query values without it.

=item 3.

Croaks unless given exactly one value.

=back

=item $marker = binary($value)

Marks a value as raw and bound as binary, whatever the field.

B<Arguments:>

=over 4

=item 1.

$value - Required: The bytes.

=back

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    # a query knows no field types (files.data is a binary field)
    my @same = $orm->handle(\'SELECT * FROM files')->where({data => binary($bytes)})->all;

B<NOTES:>

=over 4

=item 1.

Croaks unless given exactly one value.

=back

=back

=cut

sub raw      { __PACKAGE__->_mark(raw      => @_) }
sub inflated { __PACKAGE__->_mark(inflated => @_) }
sub binary   { __PACKAGE__->_mark(binary   => @_) }

=pod

=over 4

=item $marker = sql($sql, @binds)

Returns a marker that puts literal SQL in place of the value, used as written.

B<Arguments:>

=over 4

=item 1.

$sql - Required: The SQL, a non-blank string.

=item 2.

@binds - Optional: Values for the placeholders in the SQL, sent without types.

=back

    $post->update({views => sql('views + ?', 10)});
    my $views = $post->field('views');    # 10 more than before

    my @today = $orm->handle('users')->where({created => {'>=' => sql('CURRENT_DATE')}})->all;

B<NOTES:>

=over 4

=item 1.

The ORM quotes nothing in the SQL. Pass values as binds, never interpolated into the text. Text interpolated into the SQL can add more statements on PostgreSQL and SQL Server, and on MySQL and MariaDB if your connection turns multi-statements on. Bound values cannot. See L<DBIx::QuickORM::Manual::Dialects/SQL WITH SEVERAL STATEMENTS>.

=item 2.

The row object usually gets the value computed by the database when the row is read back after the write. Under the C<read_back> mode C<'off'> the row is not read back, so the ORM sends one more query the first time you read the field (L<DBIx::QuickORM::Manual::ReadBack>).

=item 3.

Croaks if used in compare-and-swap values or primary key lookups.

=item 4.

If you use C<sql()> to set a primary key in an update, and the database does not support C<UPDATE ... RETURNING>, the update croaks before it writes. Under the C<read_back> mode C<'off'> it is written, and the row loses its key.

=item 5.

If you set a primary key field with C<sql()> in an insert that returns its row, only a database with C<RETURNING> can read the key. See L<DBIx::QuickORM::Manual::ReadBack/WRITES THAT NEED RETURNING>.

=back

=back

=cut

sub sql {
    my ($sql, @binds) = @_;
    croak "sql() needs the SQL as a string" unless defined($sql) && !ref($sql) && $sql =~ m/\S/;
    return __PACKAGE__->new(kind => 'sql', value => $sql, binds => \@binds);
}

sub _mark {
    my $class = shift;
    my ($kind, @args) = @_;
    croak "$kind() takes exactly one value" unless @args == 1;
    return $class->new(kind => $kind, value => $args[0]);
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
