package DBIx::QuickORM::Role::Type;
use strict;
use warnings;

our $VERSION = '0.000042';

use Carp qw/croak/;
use Storable();

use Role::Tiny;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Role::Type - The interface for field types.

=head1 DESCRIPTION

A field type consumes this role. A type converts between the raw value stored
in the database and the inflated value used by Perl code. A type is a class
used through class methods, never an object.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    package My::Type::Email;
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';

    # takes fields named email
    sub db_type_map { {patterns => [qr/^email\z/]} }

    sub inflate { my ($class, $raw,   $field, $conn) = @_; $raw }
    sub deflate { my ($class, $value, $field, $conn) = @_; lc $value }

    # needed on a primary key field
    sub canonical_key_value { my ($class, $value, $field, $conn) = @_; lc $value }

    sub is_inflated                     { 1 }    # deflate every plain value sent
    sub inflated_is_immutable_for_cache { 1 }    # plain strings: nothing to copy

    package main;

    my $orm = DBIx::QuickORM->new(
        credentials     => \%credentials,
        append_autotype => ['+My::Type::Email'],
    );

    my $ann = $orm->insert(
        users => {
            name  => 'Ann',
            email => 'Ann@Example.COM',
        },
    );

    my $email = $ann->field('email');    # ann@example.com

B<NOTES:>

=over 4

=item 1.

C<inflate()> and C<deflate()> are never called with NULL.

=item 2.

For C<autotype> to choose a type, C<db_type_map()> must return C<claims> or C<patterns>. If a type is named only in C<types>, it needs neither.

=item 3.

A type class that does not consume this role must provide C<inflated_is_immutable_for_cache()> and C<TO_JSON()>. It must also provide C<clone_inflated()> unless C<inflated_is_immutable_for_cache()> or C<inflate_on_each_read()> returns true. Such a class can be given to a field, but C<autotype> and columns with no C<db_type> need the role.

=back

For more details see L<DBIx::QuickORM::Manual::Types>.

=head1 ATTRIBUTES AND METHODS

Every type must define C<inflate()> and C<deflate()> (L</REQUIRED METHODS>).
L<DBIx::QuickORM::Manual::Types/"THE METHODS"> is a short list of all methods.

=over 4

=item $key = $type->canonical_key_value($value, \%field, $conn)

Returns the string that identifies a key value in the row cache. This method
is optional, and the role does not provide it. A type must have it to be used
on a primary key field.

B<Arguments:>

=over 4

=item 1.

$value - Required: Database text, an inflated value, or what C<deflate()> returned, after the field's C<format> hint.

=item 2.

\%field - Required: The field's record (L<DBIx::QuickORM::Map/FIELD RECORDS>).

=item 3.

$conn - Required: The L<DBIx::QuickORM::Connection>.

=back

    sub canonical_key_value { my ($class, $value, $field, $conn) = @_; lc $value }

B<NOTES:>

=over 4

=item 1.

C<canonical_key_value()> must return the same string for every form of one value: the database text, the inflated value, and the deflated value.

=item 2.

C<canonical_key_value()> runs for every row read from a table whose key uses this type, so keep it fast.

=item 3.

C<new()> on the ORM croaks if the type of a key field lacks this method.

=back

=item $bool = $type->validate_raw($raw, field => \%field, connection => $conn)

Returns true if C<$raw> is in the field's database form. This method is
optional, and the role does not provide it. The ORM calls it when an object
deflates itself with C<qorm_deflate()> for a field of this type, and croaks
when it returns false.

B<Arguments:>

=over 4

=item 1.

$raw - Required: The value about to be sent, never undef.

=back

=over 4

=item * field => \%field - Required: The field's record (L<DBIx::QuickORM::Map/FIELD RECORDS>).

=item * connection => $conn - Required: The L<DBIx::QuickORM::Connection>.

=back

    # 32 hex digits in lower case
    sub validate_raw {
        my ($class, $raw, %params) = @_;
        return $raw =~ m/^[0-9a-f]{32}\z/ ? 1 : 0;
    }

B<NOTES:>

=over 4

=item 1.

C<qorm_deflate()> on an object is used instead of C<deflate()> on the type. C<validate_raw()> is then the only check the type makes on the value sent.

=item 2.

The UUID, JSON, DateTime, and Boolean types each define C<validate_raw()>.

=back

=item $value = $type->generate_key_value(\%field, $conn)

Returns a new inflated value for a primary key field left out of an insert.
This method is optional, and the role does not provide it.

B<Arguments:>

=over 4

=item 1.

\%field - Required: The field's record (L<DBIx::QuickORM::Map/FIELD RECORDS>).

=item 2.

$conn - Required: The L<DBIx::QuickORM::Connection>.

=back

    package My::Type::RequestId;    # 32 hex digits, stored in lower case
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';

    sub inflate             { my ($class, $raw,   $field, $conn) = @_; $raw }
    sub deflate             { my ($class, $value, $field, $conn) = @_; lc $value }
    sub canonical_key_value { my ($class, $value, $field, $conn) = @_; lc $value }

    sub is_inflated { 1 }    # deflate every plain value sent, given or generated

    # an id, not a secret: rand is predictable
    sub generate_key_value {
        my ($class, $field, $conn) = @_;
        return join '' => map { sprintf('%02X', int rand 256) } 1 .. 16;
    }

    package main;

    my $requests = $orm->temp_table(sub {
        my $t = shift;
        $t->add_column('id', {
            db_type     => 'char(32)',
            primary_key => 1,
            type        => '+My::Type::RequestId',
        });
        $t->add_column('note', {db_type => 'text'});
    });

    my $row = $requests->handle->insert({note => 'ci'});
    my $id  = $row->field('id');    # 32 new hex digits, in lower case

B<NOTES:>

=over 4

=item 1.

The ORM deflates the generated value before it is written.

=item 2.

The C<generate> hint on the field controls when the ORM calls C<generate_key_value()>. See L<DBIx::QuickORM::Manual::Keys/"GENERATED KEYS">.

=item 3.

With C<prefer_db> (the default), the ORM calls it if the database does not fill the field, or if the ORM cannot read the new value back. It cannot read the value back on MySQL and Oracle, for example.

=item 4.

With C<prefer_orm>, the ORM always calls it. If the field refuses values (C<GENERATED ALWAYS AS IDENTITY>), C<new()> on the ORM croaks.

=item 5.

With C<none>, the ORM never calls it.

=back

=back

=cut

requires qw/inflate deflate/;

=pod

=over 4

=item $bool = $type->is_inflated($value)

Returns true if a plain (non-reference) value must be deflated before it is
sent. If it returns false or undef, the value is sent as given. The default is
undef.

B<Arguments:>

=over 4

=item 1.

$value - Required: A plain value about to be sent.

=back

    # dates written 2024-02-03 are inflated, stored ones (20240203) are not
    sub is_inflated {
        my ($class, $value) = @_;
        return $value =~ m/^\d{4}-\d\d-\d\d\z/ ? 1 : 0;
    }

B<NOTES:>

=over 4

=item 1.

The ORM always deflates a reference.

=item 2.

The ORM always deflates a value marked with C<inflated()> (L<DBIx::QuickORM::Value>), whatever C<is_inflated()> returns.

=back

=back

=cut

sub is_inflated { undef }

=pod

=over 4

=item $bool = $type->deflate_in_queries

Returns true when the ORM should deflate values given to C<where()> for a
field of this type before it sends them. The default returns false, so those
values are sent as given.

    # the UUID type returns 1, so a UUID string in a where() matches a binary(16) column too
    sub deflate_in_queries { 1 }

With the built-in types, query values need no marker:

    use DateTime;

    my $uuid   = '0190a6e8-1d2c-7c3b-9f00-123456789abc';
    my $cutoff = DateTime->new(year => 2024, month => 6, day => 1);

    my $ann    = $orm->handle('users')->where({uuid => $uuid})->first;
    my @before = $orm->handle('users')->where({created => {'<' => $cutoff}})->all;

B<NOTES:>

=over 4

=item 1.

When C<deflate_in_queries()> returns true, the ORM deflates a reference, and deflates a plain value only when C<is_inflated()> returns true for it.

=item 2.

UUID, DateTime, and Boolean return true. JSON returns false, since JSON values do not belong in a C<where()>.

=item 3.

When C<deflate_in_queries()> returns false, a value is deflated only if it is wrapped in C<inflated()> (L<DBIx::QuickORM::Value>).

=item 4.

If a value has no field, such as a bind in raw SQL or in C<sql()>, it is sent as given, since no type can deflate it. Objects with C<qorm_deflate()> deflate themselves there too.

=item 5.

When C<deflate_in_queries()> returns true, C<is_inflated()> must return false for every value that C<deflate()> returns. Otherwise C<update()> on a handle deflates its values twice.

=back

=back

=cut

sub deflate_in_queries { 0 }

=pod

=over 4

=item \%map = $type->db_type_map

Returns a hashref with the entries below. They control which fields get this
type under C<autotype>. If a column has this type and no C<db_type>, they also
control the column type that schema building and temporary tables write for
it. The default is an empty hashref.

    package My::Type::IP;

    sub db_type_map {
        return {
            common_names => ['ip_address'],
            dialects     => {postgresql => 'inet'},
            db_types     => ['varchar.45'],
            claims       => [{postgresql => 'inet'}],
            patterns     => [qr/_ip\z/],
        };
    }

On PostgreSQL this type is stored as C<inet>, and takes every C<inet> field. On
other databases it is stored as C<varchar(45)>, and takes text fields named
C<..._ip> of that size or of no fixed size.

Every entry is optional:

=over 4

=item * common_names - An arrayref of names to look for in the dialect's C<common_map>, best first. See L<DBIx::QuickORM::Manual::Dialects/"COLUMN TYPES">.

=item * dialects - A hashref of dialect keys to the column type to use there (L<DBIx::QuickORM::Manual::Dialects/DIALECT KEYS>). It is used before C<common_names>.

=item * db_types - An arrayref of column types that are likely to work, best first. They are used when neither C<dialects> nor C<common_names> has a column type for the database. A number after a dot is a size, as in C<varchar.36>.

=item * claims - An arrayref of the column types whose fields this type takes, whatever the field's name. C<tinyint.1> means C<tinyint(1)>. To claim a column type on some databases only, use a hashref of dialect keys as an item. Each value is a column type, or an arrayref of column types.

=item * patterns - An arrayref of regular expressions for field names. A field that matches one is taken if its column holds the same sort of data as one of C<db_types>. A type that lists only C<text> does not take a C<json>, C<enum>, or date field by its name, so list such column types too if the type can use them. With L<DBIx::QuickORM::Dialect::Generic>, which lists no column types, the type takes such fields too. If an entry is a common name, the dialect's column type for it also counts, such as C<text> for C<decimal> on SQLite. The dialect's own column type for one of C<common_names> is taken too. With no C<db_types>, the name is enough.

=back

B<NOTES:>

=over 4

=item 1.

L<DBIx::QuickORM::Process::TypeMapper> has the exact order in which the entries are used.

=item 2.

If a database uses a column type for other data too, do not put it in C<claims>. MySQL stores a UUID as C<binary(16)>, but a C<binary(16)> field may hold anything.

=item 3.

If no loaded dialect has a dialect key, that key is ignored. A type can therefore support a dialect that is not installed.

=item 4.

The ORM reads the map through C<type_info()>, which includes the entries that other modules added (L<DBIx::QuickORM::Role::TypeInfo>).

=back

=back

=cut

sub db_type_map { return {} }

sub _type_info_shape   { {common_names => 'ARRAY', claims => 'ARRAY', db_types => 'ARRAY', patterns => 'ARRAY', dialects => 'HASH'} }
sub _type_info_classes { $_[0] }

with 'DBIx::QuickORM::Role::TypeInfo';

=pod

=over 4

=item $bool = $type->inflated_is_immutable_for_cache

Returns true when an inflated value cannot be changed and is worth caching.
Every reader of a row then shares one cached value. The default returns false.

    sub inflated_is_immutable_for_cache { 1 }    # plain strings: nothing to copy

When a row reads a field that is not NULL, it uses the first of these that
applies:

=over 4

=item 1.

If C<inflate_is_identity()> returned true for the field, the row returns the raw value.

=item 2.

If C<inflated_is_immutable_for_cache()> returns true, every read returns the same cached value.

=item 3.

If C<inflate_on_each_read()> returns true, every read inflates the value again.

=item 4.

Otherwise, every read returns a copy made by C<clone_inflated()>.

=back

A row calls C<inflated_is_immutable_for_cache()> and C<inflate_on_each_read()>
once for each type class and keeps the answers, so an answer cannot change
while the program runs.

=back

=cut

sub inflated_is_immutable_for_cache { 0 }

=pod

=over 4

=item $bool = $type->inflate_on_each_read

Returns true when inflating again is cheaper than caching or copying an
inflated value. A row then inflates on every read and caches nothing. The
default returns false.

    # the JSON type returns 1, since decoding beats deep-copying the decoded data
    sub inflate_on_each_read { 1 }

B<NOTES:>

=over 4

=item 1.

The ORM calls C<inflate_on_each_read()> only when C<inflated_is_immutable_for_cache()> returns false, and once for each type class.

=item 2.

To choose, time inflating, caching, and copying on realistic values.

=back

=back

=cut

sub inflate_on_each_read { 0 }

=pod

=over 4

=item $bool = $type->inflate_is_identity(\%field)

Returns true when C<inflate()> returns its input unchanged for the field. The
default returns false.

B<Arguments:>

=over 4

=item 1.

\%field - Required: The field's record (L<DBIx::QuickORM::Map/FIELD RECORDS>).

=back

    # the UUID type's rule: inflate changes binary values only
    sub inflate_is_identity {
        my ($class, $field) = @_;
        return ($field->{affinity} // '') ne 'binary';
    }

B<NOTES:>

=over 4

=item 1.

The ORM calls C<inflate_is_identity()> once per field, in C<new()> on the ORM. When it returns true, reading the field returns the raw value without calling C<inflate()> or caching anything.

=item 2.

A subclass that overrides C<inflate()> must override C<inflate_is_identity()> too.

=back

=back

=cut

sub inflate_is_identity { 0 }

=pod

=over 4

=item $json = $type->TO_JSON(\%field, $conn, $raw)

Returns the value in a form that suits JSON. The default returns the value
unchanged. C<TO_JSON()> on a row (L<DBIx::QuickORM::Role::Row>) calls this
method for each typed field that is not NULL.

The value is always the last argument. If you call the method on the value
itself, without arguments, it converts that object.

B<Arguments:>

=over 4

=item 1.

\%field - Optional: The field's record (L<DBIx::QuickORM::Map/FIELD RECORDS>). Rows always pass it.

=item 2.

$conn - Optional: The L<DBIx::QuickORM::Connection>. Rows always pass it.

=item 3.

$raw - Required, unless you call the method on the value itself: The value to convert. A row passes the value in its database form, as read or as it will be written, and never undef.

=back

    package My::Type::Cents;    # whole cents in the database, a Math::BigFloat in Perl
    use Math::BigFloat;
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';

    sub inflate { my ($class, $raw,   $field, $conn) = @_; Math::BigFloat->new($raw) / 100 }
    sub deflate { my ($class, $value, $field, $conn) = @_; $value->copy->bmul(100)->bstr }

    sub clone_inflated { my ($class, $value) = @_; $value->copy }

    # JSON gets the dollars as a string, which keeps every digit
    sub TO_JSON { my $class = shift; $class->inflate($_[-1])->bstr }

B<NOTES:>

=over 4

=item 1.

Because the value is the last argument, C<< $value->TO_JSON >> also works when a type blesses its inflated values into itself.

=item 2.

Return something a JSON encoder accepts: a plain value, a JSON boolean, an array or hash of those, or an object with its own C<TO_JSON()>.

=item 3.

To change the JSON form of a type, subclass it and override C<TO_JSON()>.

=back

=back

=cut

sub TO_JSON { $_[-1] }

=pod

=over 4

=item $copy = $type->clone_inflated($value)

Returns a copy of an inflated value that shares nothing changeable with the
original.

B<Arguments:>

=over 4

=item 1.

$value - Required: An inflated value, which need not be an object.

=back

    package My::Type::Tags;    # 'a,b' text as ['a', 'b']
    use Carp qw/croak/;
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';

    sub inflate { my ($class, $raw, $field, $conn) = @_; [split /,/ => $raw] }

    # a tag must be non-empty and hold no comma, or it would not read back
    sub deflate {
        my ($class, $value, $field, $conn) = @_;
        croak "A tag must be non-empty and hold no comma" if grep { !length || m/,/ } @$value;
        return join ',' => @$value;
    }

    # an array of plain strings: a shallow copy is enough, and faster than dclone
    sub clone_inflated { my ($class, $value) = @_; [@$value] }

    package main;

    my $temp = $orm->temp_table(sub {
        my $t = shift;
        $t->add_column('id', {
            db_type     => 'integer',
            primary_key => 1,
        });
        $t->add_column('tags', {
            db_type => 'text',
            type    => '+My::Type::Tags',
        });
    });

    my $row = $temp->handle->insert({
        id   => 1,
        tags => ['a', 'b'],
    });

    push @{$row->field('tags')} => 'c';    # changes a copy
    my $tags = $row->field('tags');        # still ['a', 'b']

B<NOTES:>

=over 4

=item 1.

By default a plain value is returned as it is, and a reference is copied with C<dclone()> (L<Storable>).

=item 2.

The default croaks if C<dclone()> cannot copy the value, such as a code reference.

=back

=back

=cut

sub clone_inflated {
    my $class = shift;
    my ($value) = @_;
    return $value unless ref $value;

    my $copy;
    eval { $copy = Storable::dclone($value); 1 } or croak "$class cannot copy an inflated value with Storable::dclone, so it needs its own clone_inflated() or a true inflated_is_immutable_for_cache(): $@";
    return $copy;
}

sub _for_field {
    my $class = shift;
    my ($field) = @_;
    return '' unless $field && defined $field->{name};
    return ' for ' . join('.' => grep { defined } $field->{table}, $field->{name});
}

=pod

=head2 REQUIRED METHODS

=over 4

=item $value = $type->inflate($raw, \%field, $conn)

Returns the inflated value for a raw value returned by the database.

B<Arguments:>

=over 4

=item 1.

$raw - Required: The stored value, never undef.

=item 2.

\%field - Required: The field's record (L<DBIx::QuickORM::Map/FIELD RECORDS>). Any key may be missing.

=item 3.

$conn - Required: The L<DBIx::QuickORM::Connection>, for C<< $conn->dialect >> and C<< $conn->time_zone >>.

=back

    sub inflate { my ($class, $raw, $field, $conn) = @_; [split /,/ => $raw] }

=item $raw = $type->deflate($value, \%field, $conn)

Returns the raw value to send to the database for an inflated value.

B<Arguments:>

=over 4

=item 1.

$value - Required: The inflated value, never undef.

=item 2.

\%field - Required: The field's record (L<DBIx::QuickORM::Map/FIELD RECORDS>).

=item 3.

$conn - Required: The L<DBIx::QuickORM::Connection>.

=back

    sub deflate { my ($class, $value, $field, $conn) = @_; join ',' => @$value }

B<NOTES:>

=over 4

=item 1.

If the field has a C<format> hint, the hint then rewrites the text sent. See L<DBIx::QuickORM::Manual::Types/"REGISTERING TYPES">.

=back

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
