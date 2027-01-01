package DBIx::QuickORM::Type::UUID;
use strict;
use warnings;

our $VERSION = '0.000042';

use Carp qw/croak/;
use UUID();

use Role::Tiny::With qw/with/;
with 'DBIx::QuickORM::Role::Type';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Type::UUID - UUIDs stored as text or as 16 bytes.

=head1 DESCRIPTION

A field type for UUIDs. Your code reads and writes the 36-character UUID
string. A binary field stores the 16 bytes. Any other field, including a
native C<uuid> field, stores the string. The type can also generate version 7 UUIDs for primary
keys.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $uuid = '0190a6e8-1d2c-7c3b-9f00-123456789abc';
    my $ann  = $orm->insert(
        users => {
            name => 'Ann',
            uuid => $uuid,
        },
    );

    my $same = $ann->field('uuid');    # $uuid, a plain string

B<NOTES:>

=over 4

=item 1.

If an insert has no value for a primary key field of this type, the field gets a new version 7 UUID, unless the database fills it and can return it. To change this, set the field's C<generate> hint (see L<DBIx::QuickORM::Manual::Keys/"GENERATED KEYS">).

=item 2.

The UUIDs that the type writes or makes are in lower case, or in upper case on SQL Server. C<uuid_case()> on the dialect returns the letter case (L<DBIx::QuickORM::Dialect>).

=item 3.

A field that is not binary, including a native C<uuid> or C<uniqueidentifier> field, reads as the database sends it.

=back

For more details see L<DBIx::QuickORM::Manual::Values>.

=cut

my $UUID      = qr/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\z/i;
my $FORMATTED = qr/^\{?([0-9a-f]{8})-?([0-9a-f]{4})-?([0-9a-f]{4})-?([0-9a-f]{4})-?([0-9a-f]{12})\}?\z/i;

=head1 ATTRIBUTES AND METHODS

=over 4

=item $bool = $type->inflated_is_immutable_for_cache

Returns true. A UUID inflates to a plain string, so readers share it.

    my $shared = DBIx::QuickORM::Type::UUID->inflated_is_immutable_for_cache;    # 1

=item $bool = $type->deflate_in_queries

Returns true, so a UUID string given to C<where()> matches a binary field's 16
bytes.

    my $ann = $orm->handle('users')->where({uuid => '0190a6e8-1d2c-7c3b-9f00-123456789abc'})->first;

B<NOTES:>

=over 4

=item 1.

If the value is not a UUID string, such as the 16 bytes themselves, it is sent as given.

=back

=back

=cut

sub deflate_in_queries              { 1 }
sub inflated_is_immutable_for_cache { 1 }

=pod

=over 4

=item \%map = $type->db_type_map

Returns the map that decides which fields get this type under C<autotype>, and
which column type is written for a column of this type. See
L<DBIx::QuickORM::Role::Type> for its entries.

    my $names = DBIx::QuickORM::Type::UUID->db_type_map->{common_names};    # ['uuid', 'guid']

B<NOTES:>

=over 4

=item 1.

Under C<autotype>, this type takes every C<uuid> field, and every C<uniqueidentifier> field on SQL Server.

=item 2.

It also takes a field named C<uuid>, C<..._uuid>, C<uuid_...>, or C<..._uuid_...> if the field can hold a UUID. Such a field holds binary data of size 16, text of size 36, or either with no size. On Exasol it also takes such a field if the column type is C<HASHTYPE(16 BYTE)>. On Oracle it does not take a C<RAW(16)> field, which L<DBD::Oracle> reads and writes as hexadecimal text.

=item 3.

On a database that stores a UUID in a general column type, such as C<binary(16)> on MySQL, this type takes a field only by its name.

=back

=back

=cut

sub db_type_map {
    return {
        common_names => [qw/uuid guid/],
        claims       => ['uuid', {sqlserver => 'uniqueidentifier'}],
        db_types     => [qw/binary.16 varchar.36/],
        patterns     => [qr/(?:^|_)uuid(?:_|\z)/i],
    };
}

=pod

=over 4

=item $bool = $type->is_inflated($value)

Returns true for a 36-character UUID string.

B<Arguments:>

=over 4

=item 1.

$value - Required: A plain value about to be sent.

=back

    my $yes = DBIx::QuickORM::Type::UUID->is_inflated('0190a6e8-1d2c-7c3b-9f00-123456789abc');    # 1
    my $no  = DBIx::QuickORM::Type::UUID->is_inflated('not a uuid');                              # 0

=back

=cut

sub is_inflated {
    my $class = shift;
    my ($value) = @_;
    return $value =~ $UUID ? 1 : 0;
}

=pod

=over 4

=item $uuid = $type->inflate($raw, \%field, $conn)

For a binary field, returns the 16 bytes as a UUID string, in the letter case
of the connection's dialect. For any other field, returns the text as stored.

B<Arguments:>

=over 4

=item 1.

$raw - Required: The stored value.

=item 2.

\%field - Required: The field's record. Only C<affinity> is read, plus C<table> and C<name> for error messages.

=item 3.

$conn - Optional: The L<DBIx::QuickORM::Connection>. The string is in the letter case of its dialect. Without it, the string is in lower case.

=back

    my $type = 'DBIx::QuickORM::Type::UUID';
    my $uuid = '0190a6e8-1d2c-7c3b-9f00-123456789abc';

    my $bytes = $type->deflate($uuid, {affinity => 'binary'});     # 16 bytes
    my $back  = $type->inflate($bytes, {affinity => 'binary'});    # $uuid again

    my $text = $type->inflate($uuid, {affinity => 'string'});      # $uuid as stored

B<NOTES:>

=over 4

=item 1.

Croaks if a binary value is not 16 bytes.

=back

=back

=cut

sub inflate {
    my $class = shift;
    my ($raw, $field, $conn) = @_;
    return $raw unless ($field->{affinity} // '') eq 'binary';

    croak "A binary UUID must be 16 bytes, got " . length($raw) . $class->_for_field($field) unless length($raw) == 16;

    my $str;
    UUID::unparse_lower($raw, $str);
    return $class->_upper($conn) ? uc($str) : $str;
}

# True when the connection's dialect wants UUIDs in upper case. The connection caches the dialect's uuid_case().
sub _upper { $_[1] && $_[1]->_uuid_upper }

=pod

=over 4

=item $text = $type->TO_JSON(\%field, $conn, $raw)

Converts 16 binary bytes into the UUID string, in the letter case of the connection's dialect. Any other value is returned unchanged.

    my $type  = 'DBIx::QuickORM::Type::UUID';
    my $bytes = $type->deflate('0190a6e8-1d2c-7c3b-9f00-123456789abc', {affinity => 'binary'});

    my $text = $type->TO_JSON($bytes);    # '0190a6e8-1d2c-7c3b-9f00-123456789abc'

B<NOTES:>

=over 4

=item 1.

With three arguments, C<TO_JSON()> uses the letter case of the dialect of C<$conn>. With only the raw value, it returns lower case.

=item 2.

If the field's record says that the field is not binary, a text of 16 characters is returned unchanged. With only the raw value, any 16 characters are taken for the bytes of a UUID.

=back

=back

=cut

sub TO_JSON {
    my $class = shift;
    my $raw   = pop;
    my ($field, $conn) = @_;
    return $raw unless length($raw) == 16 && ($field->{affinity} // 'binary') eq 'binary';
    return $class->inflate($raw, {affinity => 'binary'}, $conn);
}

=pod

=over 4

=item $bool = $type->inflate_is_identity(\%field)

Returns true for any field that is not binary, since C<inflate()> returns its value as stored.

B<Arguments:>

=over 4

=item 1.

\%field - Required: The field's record. Only C<affinity> is used.

=back

    my $text   = DBIx::QuickORM::Type::UUID->inflate_is_identity({affinity => 'string'});    # 1
    my $binary = DBIx::QuickORM::Type::UUID->inflate_is_identity({affinity => 'binary'});    # 0

=back

=cut

sub inflate_is_identity { ($_[1]->{affinity} // '') ne 'binary' ? 1 : 0 }

=pod

=over 4

=item $raw = $type->deflate($uuid, \%field, $conn)

For a binary field, returns the 16 bytes. For any other field, returns the
UUID from C<text_form()>, in the letter case of the connection's dialect.

B<Arguments:>

=over 4

=item 1.

$uuid - Required: The UUID string.

=item 2.

\%field - Required: The field's record. Only C<affinity> is read, plus C<table> and C<name> for error messages.

=item 3.

$conn - Optional: The L<DBIx::QuickORM::Connection>. The text is in the letter case of its dialect. Without it, the text is in lower case.

=back

    my $type = 'DBIx::QuickORM::Type::UUID';
    my $uuid = '0190a6e8-1d2c-7c3b-9f00-123456789abc';

    my $bytes = $type->deflate($uuid,    {affinity => 'binary'});    # 16 bytes
    my $text  = $type->deflate(uc $uuid, {affinity => 'string'});    # $uuid, in lower case

B<NOTES:>

=over 4

=item 1.

Croaks if given a reference.

=item 2.

For a binary field, croaks if given anything but a UUID string.

=item 3.

C<deflate()> does not apply the field's C<format> hint. When the ORM writes the field, it applies the hint to the value returned by C<deflate()>.

=back

=back

=cut

sub deflate {
    my $class = shift;
    my ($value, $field, $conn) = @_;

    my $binary = ($field->{affinity} // '') eq 'binary';
    croak "'$value' is not a UUID" . $class->_for_field($field) if ref($value) || ($binary && $value !~ $UUID);
    return $class->text_form($value, $conn) unless $binary;

    my $bin;
    UUID::parse($value, $bin);
    return $bin;
}

=pod

=over 4

=item $uuid = $type->generate_key_value(\%field, $conn)

Returns a new version 7 UUID string, made by L<UUID/uuid7>, in the letter case
of the connection's dialect.

B<Arguments:>

=over 4

=item 1.

\%field - Optional: Not used.

=item 2.

$conn - Optional: The L<DBIx::QuickORM::Connection>. The string is in the letter case of its dialect. Without it, the string is in lower case.

=back

    my $new = DBIx::QuickORM::Type::UUID->generate_key_value;    # lower case

=back

=cut

sub generate_key_value {
    my $class = shift;
    my (undef, $conn) = @_;
    my $uuid = UUID::uuid7();
    return $class->_upper($conn) ? uc($uuid) : $uuid;
}

=pod

=over 4

=item $key = $type->canonical_key_value($value, \%field, $conn)

Returns the UUID as a lowercase string, used as the key value in the row cache.

B<Arguments:>

=over 4

=item 1.

$value - Required: The UUID string, in upper or lower case, or its 16 bytes.

=item 2.

\%field - Optional: The field's record. The type uses only its C<format> hint.

=item 3.

$conn - Optional: Not used.

=back

    my $type = 'DBIx::QuickORM::Type::UUID';
    my $uuid = '0190a6e8-1d2c-7c3b-9f00-123456789abc';

    # each gives $uuid
    my $from_text  = $type->canonical_key_value($uuid);
    my $from_upper = $type->canonical_key_value(uc $uuid);
    my $from_bytes = $type->canonical_key_value($type->deflate($uuid, {affinity => 'binary'}));

B<NOTES:>

=over 4

=item 1.

The type tells the forms apart by length alone, and does not check the digits.

=item 2.

If the field has a C<format> hint, a UUID in braces or without dashes gives the same key as the plain string.

=item 3.

If the value has any other form, it is returned as given.

=back

=back

=cut

sub canonical_key_value {
    my $class = shift;
    my ($value, $field) = @_;
    my $len = length($value);
    return $value     if $value !~ m/[A-F]/ && $len == 36;
    return lc($value) if $len == 36;

    # The database can return the plain string for a key that a format hint sent in braces or without dashes.
    return lc join '-' => $1, $2, $3, $4, $5 if $field && $field->{format} && $value =~ $FORMATTED;
    return $value unless $len == 16;

    # Not inflate(), which follows the dialect's case.
    my $str;
    UUID::unparse_lower($value, $str);
    return $str;
}

=pod

=over 4

=item $text = $type->text_form($uuid, $conn)

Returns the UUID string in the letter case of the connection's dialect, or in
lower case without a connection. This is the text stored in a field that is
not binary. C<deflate()> calls it for every text UUID it sends, in writes and
in query values.

B<Arguments:>

=over 4

=item 1.

$uuid - Required: A UUID string, in upper or lower case.

=item 2.

$conn - Optional: The L<DBIx::QuickORM::Connection>. The string is in the letter case of its dialect.

=back

    my $text = DBIx::QuickORM::Type::UUID->text_form('0190A6E8-1D2C-7C3B-9F00-123456789ABC');
    # '0190a6e8-1d2c-7c3b-9f00-123456789abc'

A subclass may override C<text_form()> to store another form. To change the
text of one field, give it a C<format> hint. The ORM applies the hint to the
value returned by C<text_form()>:

    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        types       => {
            users => {
                uuid => {
                    class  => 'UUID',
                    format => sub { uc $_[0] },
                },
            },
        },
    );

B<NOTES:>

=over 4

=item 1.

The row cache keeps keys in lower case whatever C<text_form()> returns, so a row is found by its key in upper or lower case.

=back

=back

=cut

sub text_form { $_[0]->_upper($_[2]) ? uc($_[1]) : lc($_[1]) }

=pod

=over 4

=item $bool = $type->validate_raw($raw, field => \%field, connection => $conn)

Returns true if C<$raw> is a value this type would store in the field. A
binary field must hold 16 bytes. Any other field must hold the UUID text in
the exact form produced by C<text_form()> and the field's C<format> hint.

B<Arguments:>

=over 4

=item 1.

$raw - Required: The value to check.

=back

=over 4

=item * field => \%field - Required: The field's record. Only C<affinity> and C<format> are used.

=item * connection => $conn - Optional: The L<DBIx::QuickORM::Connection>. C<text_form()> uses the letter case of its dialect.

=back

    my $type = 'DBIx::QuickORM::Type::UUID';
    my $uuid = '0190a6e8-1d2c-7c3b-9f00-123456789abc';

    my $yes = $type->validate_raw($uuid,    field => {affinity => 'string'});    # 1
    my $no  = $type->validate_raw(uc $uuid, field => {affinity => 'string'});    # 0, not lower case
    my $bin = $type->validate_raw($uuid,    field => {affinity => 'binary'});    # 0, not 16 bytes

=back

=cut

sub validate_raw {
    my $class = shift;
    my ($raw, %params) = @_;
    my $field = $params{field};
    return 0                          if ref $raw;
    return length($raw) == 16 ? 1 : 0 if ($field->{affinity} // '') eq 'binary';
    return 0 unless $raw =~ $UUID;
    my $want = $class->text_form($raw, $params{connection});
    ($want) = $field->{format}->($want) if $field->{format};
    return $raw eq $want ? 1 : 0;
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
