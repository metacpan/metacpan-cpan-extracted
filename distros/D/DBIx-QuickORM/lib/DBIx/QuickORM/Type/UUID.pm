package DBIx::QuickORM::Type::UUID;
use strict;
use warnings;

our $VERSION = '0.000038';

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

If you insert a row without a primary key of this type, the key gets a new version 7 UUID, unless the database fills it and can return it.

=item 2.

The field's C<generate> hint changes that (see L<DBIx::QuickORM::Manual::Keys/"GENERATED KEYS">).

=item 3.

Any field that is not binary, including a native C<uuid> field, gets the string in lower case, from C<text_form()>.

=back

For more details see L<DBIx::QuickORM::Manual::Values>.

=cut

my $UUID = qr/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\z/i;

=head1 ATTRIBUTES AND METHODS

=over 4

=item @types = $type->base_types

Returns C<uuid>. Fields of this database type get this type through C<autotype>.

    my @types = DBIx::QuickORM::Type::UUID->base_types;    # ('uuid')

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

sub base_types                      { 'uuid' }
sub deflate_in_queries              { 1 }
sub inflated_is_immutable_for_cache { 1 }

=pod

=over 4

=item $db_type = $type->db_type_for($dialect)

Returns the column type for schema building and temporary tables.

B<Arguments:>

=over 4

=item 1.

$dialect - Required: Instance of L<DBIx::QuickORM::Dialect>.

=back

    my $db_type = DBIx::QuickORM::Type::UUID->db_type_for($orm->connection->dialect);    # 'uuid'

B<NOTES:>

=over 4

=item 1.

The column type is C<uuid> on PostgreSQL, SQLite, DuckDB, and MariaDB 10.7 and later.

=item 2.

The column type is C<binary(16)> on MySQL and older MariaDB.

=back

=back

=cut

sub db_type_for {
    my $self      = shift;
    my ($dialect) = @_;
    my $name      = $dialect->name;
    return 'binary(16)' if $name eq 'MySQL';
    return 'binary(16)' if $name eq 'MariaDB' && ($dialect->server_version // 0) < 10_007_000;
    return 'uuid';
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

=item $bool = $type->matches($field_name, \%field, $dialect)

Returns true for a field named C<uuid>, C<..._uuid>, C<uuid_...>, or
C<..._uuid_...> that can hold a UUID.

B<Arguments:>

=over 4

=item 1.

$field_name - Required: The field's name.

=item 2.

\%field - Required: The field's record. Only C<affinity> and C<size> are used.

=item 3.

$dialect - Optional: Not used.

=back

    my $owner = DBIx::QuickORM::Type::UUID->matches(
        'owner_uuid',
        {
            affinity => 'binary',
            size     => 16,
        },
    );    # 1

    my $count = DBIx::QuickORM::Type::UUID->matches('uuid_count', {affinity => 'numeric'});    # 0

B<NOTES:>

=over 4

=item 1.

A field can hold a UUID if it has C<binary> affinity and size 16, C<string> affinity and size 36, or either affinity and no size.

=back

=back

=cut

sub matches {
    my $class = shift;
    my ($name, $field) = @_;

    return 0 unless $name =~ m/(?:^|_)uuid(?:_|$)/i;
    my $size     = $field->{size};
    my $affinity = $field->{affinity} // '';
    return 1 if $affinity eq 'binary' && (!$size || $size == 16);
    return 1 if $affinity eq 'string' && (!$size || $size == 36);
    return 0;
}

=pod

=over 4

=item $uuid = $type->inflate($raw, \%field, $conn)

For a binary field, returns the lowercase string for the 16 bytes. For any
other field, returns the text as stored.

B<Arguments:>

=over 4

=item 1.

$raw - Required: The stored value.

=item 2.

\%field - Required: The field's record. Only C<affinity> is read, plus C<table> and C<name> for error messages.

=item 3.

$conn - Optional: Not used.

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
    my ($raw, $field) = @_;
    return $raw unless ($field->{affinity} // '') eq 'binary';

    croak "A binary UUID must be 16 bytes, got " . length($raw) . $class->_for_field($field) unless length($raw) == 16;

    my $str;
    UUID::unparse_lower($raw, $str);
    return $str;
}

=pod

=over 4

=item $text = $type->TO_JSON(\%field, $conn, $raw)

Converts 16 binary bytes into the lowercase UUID string. Any other value is
returned unchanged.

    my $type  = 'DBIx::QuickORM::Type::UUID';
    my $bytes = $type->deflate('0190a6e8-1d2c-7c3b-9f00-123456789abc', {affinity => 'binary'});

    my $text = $type->TO_JSON($bytes);    # '0190a6e8-1d2c-7c3b-9f00-123456789abc'

B<NOTES:>

=over 4

=item 1.

C<TO_JSON()> uses only its last argument, the raw value.

=back

=back

=cut

sub TO_JSON {
    my $class = shift;
    my $raw   = $_[-1];
    return length($raw) == 16 ? $class->inflate($raw, {affinity => 'binary'}) : $raw;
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
result of C<text_form()>. By default that is the UUID in lower case.

B<Arguments:>

=over 4

=item 1.

$uuid - Required: The UUID string.

=item 2.

\%field - Required: The field's record. Only C<affinity> is read, plus C<table> and C<name> for error messages.

=item 3.

$conn - Optional: Not used.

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
    my ($value, $field) = @_;

    my $binary = ($field->{affinity} // '') eq 'binary';
    croak "'$value' is not a UUID" . $class->_for_field($field) if ref($value) || ($binary && $value !~ $UUID);
    return $class->text_form($value) unless $binary;

    my $bin;
    UUID::parse($value, $bin);
    return $bin;
}

=pod

=over 4

=item $uuid = $type->generate_key_value(\%field, $conn)

Returns a new version 7 UUID string, made by L<UUID/uuid7>.

B<Arguments:>

=over 4

=item 1.

\%field, $conn - Optional: Not used.

=back

    my $new = DBIx::QuickORM::Type::UUID->generate_key_value;

=back

=cut

sub generate_key_value { UUID::uuid7() }

=pod

=over 4

=item $key = $type->canonical_key_value($value, \%field, $conn)

Returns the UUID as a lowercase string, used as the key value in the row cache.

B<Arguments:>

=over 4

=item 1.

$value - Required: The UUID string in any case, or its 16 bytes.

=item 2.

\%field, $conn - Optional: Not used.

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

If the value has any other length, it is returned as given.

=back

=back

=cut

sub canonical_key_value {
    my $class   = shift;
    my ($value) = @_;
    my $len     = length($value);
    return $value                                          if $value !~ m/[A-F]/ && $len == 36;
    return lc($value)                                      if $len == 36;
    return $class->inflate($value, {affinity => 'binary'}) if $len == 16;
    return $value;
}

=pod

=over 4

=item $text = $type->text_form($uuid)

Returns the UUID string in lower case. This is the text stored in a field
that is not binary. C<deflate()> calls it for every text UUID it sends, in writes and
in query values.

B<Arguments:>

=over 4

=item 1.

$uuid - Required: A UUID string in any case.

=back

    my $text = DBIx::QuickORM::Type::UUID->text_form('0190A6E8-1D2C-7C3B-9F00-123456789ABC');
    # '0190a6e8-1d2c-7c3b-9f00-123456789abc'

A subclass that stores upper case overrides it:

    package My::Type::UpperUUID;
    use parent 'DBIx::QuickORM::Type::UUID';
    sub text_form { uc $_[1] }

    package main;

    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        types       => {users => {uuid => '+My::Type::UpperUUID'}},
    );

A C<format> hint also changes the stored text, for one field and without a
subclass. The ORM applies the hint to the value returned by C<text_form()>:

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

The row cache keeps keys in lower case whatever C<text_form()> returns, so rows match in any case.

=back

=back

=cut

sub text_form { lc $_[1] }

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

=item * connection => $conn - Optional: Not used.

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
    my $want = $class->text_form($raw);
    $want = $field->{format}->($want) if $field->{format};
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
