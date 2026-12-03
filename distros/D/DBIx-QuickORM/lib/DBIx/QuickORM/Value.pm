package DBIx::QuickORM::Value;
use strict;
use warnings;

our $VERSION = '0.000034';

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
            created => sql('now()'),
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

A marker overrides the C<raw> flag of the call and what C<is_inflated()> on the field's type returns.

=item 2.

Markers work in inserted values, changes, compare-and-swap values, primary key values, bulk changes, and C<where> values.

=back

For more details see L<DBIx::QuickORM::Manual::Values>.

=head1 ATTRIBUTES AND METHODS

=over 4

=item $kind = $marker->kind

Returns the kind of marker as a string, which says how the ORM sends the value.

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

$value - Required: The value as the database takes it.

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

C<raw()> also lets you send a reference to a field with no type, such as a PostgreSQL array.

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

The ORM quotes nothing in the SQL.

=item 2.

The field's new value comes back through C<RETURNING>.

=item 3.

When there is no C<RETURNING> (an insert with C<< as_given => 1 >>, or an update on MySQL or MariaDB), the first read of the field from the row runs one more query.

=item 4.

Croaks if used in compare-and-swap values or primary key lookups.

=item 5.

Croaks if used to set a primary key in an update without C<RETURNING>.

=item 6.

Without C<RETURNING>, an insert falls back to the last insert id for a single-field key.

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
