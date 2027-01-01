package DBIx::QuickORM::Manual::Values;
use strict;
use warnings;

our $VERSION = '0.000042';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Values - How values move between Perl and the database: deflation, inflation, and the raw, inflated, binary, and sql markers.

=head1 DESCRIPTION

The ORM deflates a Perl value to the form that the database stores, and
inflates a stored value back to a Perl value. This page lists what C<field()>
returns for each built-in type. It also shows the markers of
L<DBIx::QuickORM::Value>, which change the conversion of one value.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 WHICH MARKER TO USE

=over 4

=item * No marker - A hashref for a JSON field, or a L<DateTime> for a timestamp, in an insert or update. The type deflates it.

=item * C<sql()> - A value that the database computes, such as C<sql('CURRENT_TIMESTAMP')> (L</"THE sql() MARKER">).

=item * C<raw()> - A value that its type must not change, or a reference for a field without a type, such as a PostgreSQL array (L</"THE raw() MARKER AND THE raw OPTION">).

=item * C<inflated()> - A Perl value under C<< raw => 1 >>, or in C<where()> if the type of the field does not deflate query values (L</"THE inflated() MARKER">).

=item * C<binary()> - Bytes in a query over raw SQL (L</"THE binary() MARKER">).

=back

=head1 THE BUILT-IN TYPES

=for highlighter language=perl

    my $row = $orm->find(users => $id);

    my $uuid  = $row->field('uuid');                       # '0190a6e8-1d2c-7c3b-9f00-123456789abc'
    my $theme = $row->field('prefs')->{theme};             # 'dark'
    my $year  = $row->field('created')->datetime->year;    # 2024

=over 4

=item * UUID - C<field()> returns the UUID as a string of 36 characters, even if the column holds 16 bytes (L<DBIx::QuickORM::Type::UUID>).

=item * JSON - C<field()> returns Perl data, such as a hashref (L<DBIx::QuickORM::Type::JSON>).

=item * DateTime - C<field()> returns a lazy DateTime. Call C<datetime()> on it for a L<DateTime> that you may change, or C<datetime_ref()> for one that you only read (L<DBIx::QuickORM::Type::DateTime::Lazy>).

=item * Boolean - C<field()> returns C<JSON::PP::true> or C<JSON::PP::false>, which work as true and false in Perl (L<DBIx::QuickORM::Type::Boolean>).

=back

B<NOTES:>

=over 4

=item 1.

A lazy DateTime has none of L<DateTime>'s own methods, so C<< $row->field('created')->year >> croaks. C<datetime()> returns a copy. C<datetime_ref()> returns the object that the row keeps, so never change it. If you do, later reads of the field return the changed value.

=item 2.

C<field()> decodes JSON again on each call. If you change the returned data, the row does not change. To save a change, pass the data to C<update()>.

=item 3.

For the column type that each database uses, see L<DBIx::QuickORM::Manual::Dialects/"Common names">. To set or remove the type of a field, see L<DBIx::QuickORM::Manual::ScanOverrides/TYPES>.

=back

=head1 DEFLATION

    use DateTime;

    my $ann = $orm->insert(users => {
        name    => 'Ann',
        prefs   => {theme => 'dark'},                                  # deflated to JSON text
        created => DateTime->new(year => 2024, month => 1, day => 2),    # deflated to the database's text
    });

    my $json = $ann->raw_field('prefs');      # JSON text, as the database holds it
    my $text = $ann->raw_field('created');    # '2024-01-02 00:00:00+00'

    my $bob = $orm->insert(users => {name => 'Bob', prefs => '{"theme":"light"}'});    # JSON text already: sent as given

B<NOTES:>

=over 4

=item 1.

When you insert or update a row, the ORM deflates each value with the field's type (L<DBIx::QuickORM::Manual::Types>).

=item 2.

If a typed field gets a reference, the ORM always deflates it.

=item 3.

If a typed field gets a plain value, the ORM deflates it only when C<is_inflated()> on the type returns true for the value. For example, the UUID type recognizes a UUID string.

=item 4.

The ORM treats a plain value on a JSON field as JSON text already. To store a Perl string as a JSON string, encode it yourself.

=item 5.

On Oracle, Firebird, Exasol, and SQL Server before 2025, C<prefs> is a plain text column, so it gets no type, and a hashref for it croaks. Pass C<< types => {users => {prefs => 'JSON'}} >> to C<new()> (L<DBIx::QuickORM::Manual::Dialects/JSON>).

=item 6.

Values given to C<where()> are sent as given, unless the field's type deflates query values. UUID, DateTime, and Boolean do, so you can pass a UUID string, a DateTime, or C<'true'> to C<where()>. See L</"THE inflated() MARKER">.

=back

=head1 INFLATION

    my $prefs = $ann->field('prefs');                         # {theme => 'dark'}
    my $day   = $ann->field('created')->datetime_ref->day;    # 2

B<NOTES:>

=over 4

=item 1.

C<field()> and C<inflated_field()> both return the value inflated by the field's type. A row class may change what C<field()> returns.

=item 2.

C<raw_field()> returns the value as the database returned it.

=item 3.

For a field without a type, C<field()> and C<raw_field()> return the same value.

=item 4.

L<DBIx::QuickORM::Role::Row> has the row methods.

=back

=head1 THE sql() MARKER

    use DBIx::QuickORM::Value qw/raw inflated binary sql/;

    my $cy   = $orm->insert(users => {name => 'Cy', created => sql('now() - ?::interval', '1 day')});
    my $when = $cy->field('created');    # what the database computed, read back by RETURNING

    $cy->update({name => sql('upper(name)')});

    my $post   = $orm->insert(posts => {user_id => $cy->field('id'), title => 'Hi'});
    my $bumped = $orm->handle('posts')->where({user_id => $cy->field('id')})->update({views => sql('views + 1')});    # 1

    my @recent = $orm->handle('users')->where({created => {'>=' => sql('now() - ?::interval', '1 hour')}})->all;

B<NOTES:>

=over 4

=item 1.

Nothing in the SQL is quoted. Pass values through C<?> placeholders.

=item 2.

Binds are sent as given, without a declared type, so the database decides what type each one is. Only objects with C<qorm_deflate()> are deflated (L</"OBJECTS THAT DEFLATE THEMSELVES">).

=item 3.

The ORM rejects C<sql()> in primary key lookups and compare-and-swap comparisons.

=item 4.

The ORM reads the row back after the write by default, so the computed value is already in the row. With C<< read_back => 'off' >>, the ORM fetches the field when you first read it (L<DBIx::QuickORM::Manual::ReadBack>).

=item 5.

If an insert or update sets the primary key with C<sql()>, only a database with C<RETURNING> can read the key back. On any other database the ORM croaks before it writes, unless C<read_back> is C<'off'>. For what each mode does, see L<DBIx::QuickORM::Manual::ReadBack/WRITES THAT NEED RETURNING>.

=back

=head1 THE raw() MARKER AND THE raw OPTION

    my $eve = $orm->insert(
        users => {
            name    => 'Eve',
            prefs   => '{}',
            created => '2024-01-02 03:04:05',
        },
        raw => 1,    # every value is in database form
    );

    $eve->update({created => raw('2024-02-03 04:05:06')});    # one value

B<NOTES:>

=over 4

=item 1.

C<raw()> sends a value as it is, whatever its type would do.

=item 2.

If a field without a type gets a reference, the ORM croaks unless the value is marked with C<raw()>. A PostgreSQL array takes C<raw(['perl', 'sql'])>.

=item 3.

C<< raw => 1 >> is an option of C<insert()>, C<insert_many()> (L<DBIx::QuickORM::Manual::BulkInsert>), and the other CRUD operations.

=item 4.

C<update()> on a row takes no C<raw> option. Mark each value with C<raw()> instead.

=back

=head1 THE inflated() MARKER

    my $fay = $orm->insert(
        users => {
            name    => 'Fay',
            created => '2024-01-02 03:04:05',
            prefs   => inflated({theme => 'dark'}),    # deflate this one anyway
        },
        raw => 1,
    );

    my $cutoff = DateTime->new(year => 2024, month => 6, day => 1);
    my @before = $orm->handle('users')->where({created => {'<' => inflated($cutoff)}})->order_by('id')->all;    # deflated, even if the type does not deflate query values

B<NOTES:>

=over 4

=item 1.

C<inflated()> deflates a value even under C<< raw => 1 >>, and in a C<where()> on a field whose type does not deflate query values.

=item 2.

DateTime, UUID, and Boolean deflate query values themselves, so C<$cutoff> alone works the same here.

=item 3.

A value in a query over raw SQL has no field, so the ORM does not know its type. Deflate the value yourself, or pass an object with a C<qorm_deflate()> method.

=item 4.

If you give C<where()> an C<inflated()> hashref for a JSON field, the database compares the whole stored value. MySQL finds no row that way. The query croaks on Oracle, Firebird, and SQL Server 2025, and for a PostgreSQL C<json> column.

To find rows by a value inside the JSON, write the SQL. The PostgreSQL form is C<< where(sql("prefs->>'theme' = ?", 'dark')) >>.

=back

=head1 THE binary() MARKER

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    my $bytes = pack('C*', 0, 255, 10, 13);
    my $file  = $orm->insert(files => {name => 'blob', data => $bytes});    # the ORM sends the value of a binary field as binary

    my $same = $orm->handle('files')->where({data => $bytes})->only;    # the same in where() on a table

    # a query over raw SQL has no fields, so mark the bytes
    my $found = $orm->handle(\'SELECT * FROM files')->where({data => binary($bytes)})->only;

=head1 OBJECTS THAT DEFLATE THEMSELVES

If an object has a C<qorm_deflate()> method, the ORM calls it to get the
value to send. This applies in inserts, updates, C<where()> values, and
C<sql()> binds.

    package My::UserId;
    sub new          { my ($class, $id) = @_; bless {id => $id}, $class }
    sub qorm_deflate { my ($self, %params) = @_; $self->{id} }

    package main;

    my $id = My::UserId->new($ann->field('id'));

    my $post  = $orm->insert(posts => {user_id => $id, title => 'Mine'});
    my @mine  = $orm->handle('posts')->where({user_id => $id})->all;
    my $count = $orm->handle('posts')->where(sql('user_id = ?', $id))->count;

B<NOTES:>

=over 4

=item 1.

The ORM calls C<< $obj->qorm_deflate(field => \%field, connection => $conn) >>. The C<field> argument is a hashref describing the field. It is undef for an C<sql()> bind, which has no field.

=item 2.

C<qorm_deflate()> takes priority over the field's type. If the type has C<validate_raw()>, the ORM croaks when the result does not fit the field, such as a text UUID for a C<binary(16)> field.

=item 3.

A C<raw()> marker sends the object itself, without calling C<qorm_deflate()>.

=back

=cut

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
