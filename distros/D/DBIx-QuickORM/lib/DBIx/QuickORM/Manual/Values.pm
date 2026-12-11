package DBIx::QuickORM::Manual::Values;
use strict;
use warnings;

our $VERSION = '0.000037';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Values - How values move between Perl and the database: deflation, inflation, and the raw, inflated, binary, and sql markers.

=head1 DESCRIPTION

This manual explains how values are deflated on the way to the database
and inflated on the way back, and how the markers of
L<DBIx::QuickORM::Value> change that for one value.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 DEFLATION

=for highlighter language=perl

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

Inserts and updates deflate values through the field's type (L<DBIx::QuickORM::Manual::Types>).

=item 2.

If a typed field gets a reference, the ORM always deflates it.

=item 3.

If a typed field gets a plain value, the ORM deflates it only when the type says the value is inflated. For example, the UUID type recognizes a UUID string.

=item 4.

The ORM treats a plain value on a JSON field as JSON text already. To store a Perl string as a JSON string, encode it yourself.

=item 5.

Values given to C<where()> are sent as given, unless the field's type deflates query values. UUID, DateTime, and Boolean do, so a UUID string, a DateTime, or C<'true'> works there as it does in an insert. See L</INFLATED>.

=back

=head1 INFLATION

    my $prefs = $ann->field('prefs');                         # {theme => 'dark'}
    my $day   = $ann->field('created')->datetime_ref->day;    # 2

B<NOTES:>

=over 4

=item 1.

C<field()> returns the value inflated by the field's type, as C<inflated_field()> does. A row class may change that.

=item 2.

C<raw_field()> returns the value as the database returned it.

=item 3.

For an untyped field, both return the same value.

=item 4.

L<DBIx::QuickORM::Role::Row> has the row methods.

=back

=head1 SQL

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

Without C<RETURNING> (MySQL, and MariaDB updates), the ORM fetches a field set by C<sql()> when you first read it (L<DBIx::QuickORM::Manual::Dialects/RETURNING>).

=item 5.

Without C<RETURNING>, an update croaks if it sets the primary key with C<sql()>, since the ORM cannot know the new key.

=item 6.

On MySQL, if an insert computes a single-field primary key with C<sql()>, the insert runs and then croaks. An C<AUTO_INCREMENT> key works.

=back

=head1 RAW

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

=head1 INFLATED

    my $fay = $orm->insert(
        users => {
            name    => 'Fay',
            created => '2024-01-02 03:04:05',
            prefs   => inflated({theme => 'dark'}),    # deflate this one anyway
        },
        raw => 1,
    );

    my $cutoff = DateTime->new(year => 2024, month => 6, day => 1);
    my @before = $orm->handle('users')->where({created => {'<' => inflated($cutoff)}})->order_by('id')->all;    # deflated whatever the type does in queries

B<NOTES:>

=over 4

=item 1.

C<inflated()> deflates a value even under C<< raw => 1 >>, and in a C<where()> on a field whose type does not deflate query values.

=item 2.

DateTime, UUID, and Boolean deflate query values themselves, so C<$cutoff> alone works the same here.

=item 3.

If a value has no field, as in a query over raw SQL, the ORM has no type to deflate it with, so deflate it yourself, or give an object with C<qorm_deflate()>.

=back

=head1 BINARY

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    my $bytes = pack('C*', 0, 255, 10, 13);
    my $file  = $orm->insert(files => {name => 'blob', data => $bytes});    # a binary field binds as binary on its own

    my $same  = $orm->handle('files')->where({data => $bytes})->only;                         # so does a where on the table
    my $found = $orm->handle(\'SELECT * FROM files')->where({data => binary($bytes)})->only;    # raw SQL knows no fields, so mark the bytes

=head1 OBJECTS THAT DEFLATE THEMSELVES

An object with a C<qorm_deflate()> method gives its own database form,
wherever the ORM sends it: inserts, updates, C<where()> values, and C<sql()>
binds.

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

The ORM calls C<< $obj->qorm_deflate(field => \%field, connection => $conn) >>. C<field> is the field's record, or undef for an C<sql()> bind, which has no field.

=item 2.

C<qorm_deflate()> wins over the field's type. If the type has C<validate_raw()>, the ORM croaks when the result does not fit the field, such as a text UUID for a C<binary(16)> field.

=item 3.

A C<raw()> marker sends the object itself, without calling C<qorm_deflate()>.

=back

=head1 WHICH MARKER TO USE

=over 4

=item * A hashref for JSON or a DateTime for a timestamp - no marker, the type deflates it.

=item * A value the database computes - C<sql()>.

=item * A reference on an untyped field, or a value its type must not touch - C<raw()>.

=item * Inflated data under C<< raw => 1 >>, or in a C<where()> on a field whose type does not deflate query values - C<inflated()>.

=item * Bytes in a query over raw SQL - C<binary()>.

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
