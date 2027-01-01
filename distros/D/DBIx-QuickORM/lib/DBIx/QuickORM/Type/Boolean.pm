package DBIx::QuickORM::Type::Boolean;
use strict;
use warnings;

our $VERSION = '0.000042';

use Carp qw/croak/;
use JSON::PP();
use Scalar::Util qw/blessed/;

use Role::Tiny::With qw/with/;
with 'DBIx::QuickORM::Role::Type';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Type::Boolean - Booleans read as JSON::PP::true and JSON::PP::false.

=head1 DESCRIPTION

A field type that reads a boolean as C<JSON::PP::true> or C<JSON::PP::false>,
and writes 1 or 0. Boolean fields get it by default, and so do C<tinyint(1)>
fields on MySQL and MariaDB, and C<bit> fields on SQL Server.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $flags = $orm->temp_table({
        id     => {db_type => 'integer', primary_key => 1},
        active => {type    => 'Boolean'},
    });

    my $row = $flags->handle->insert({id => 1, active => 'true'});

    my $active = $row->field('active');        # JSON::PP::true
    my $stored = $row->raw_field('active');    # 1

    my $label = $active ? 'on' : 'off';                        # 'on'
    my $json  = JSON::PP->new->encode({active => $active});    # {"active":true}

    my $off = $flags->handle->where({active => \0})->count;    # 0

B<NOTES:>

=over 4

=item 1.

C<JSON::PP::true> is 1 in numeric and string use, and C<JSON::PP::false> is 0.

=item 2.

Values given to C<where()> are converted too, so C<'true'>, C<\1>, and C<JSON::PP::true> all match a true field.

=item 3.

To keep MySQL and MariaDB C<tinyint(1)> fields, and SQL Server C<bit> fields, as numbers, list C<Boolean::Strict> (L<DBIx::QuickORM::Type::Boolean::Strict>) in C<autotype> in place of C<Boolean>.

=back

For more details see L<DBIx::QuickORM::Manual::Dialects/"COLUMN TYPES">.

=cut

my %TRUE  = map { $_ => 1 } qw/1 t true/;
my %FALSE = map { $_ => 1 } ('0', 'f', 'false', '');

=head1 ATTRIBUTES AND METHODS

=over 4

=item $bool = $type->inflate_on_each_read

Returns true, so a row converts the stored value on every read and caches
nothing.

    my $each = DBIx::QuickORM::Type::Boolean->inflate_on_each_read;    # 1

B<NOTE:> C<inflated_is_immutable_for_cache()> returns false, although nothing
changes a C<JSON::PP> boolean. If it returned true, the row would cache the
value, which takes longer than converting it.

=item $bool = $type->deflate_in_queries

Returns true, so C<'true'>, C<\0>, or a C<JSON::PP> boolean given to C<where()>
is sent as 1 or 0.

    my $on = $flags->handle->where({active => 'true'})->count;

=back

=cut

sub inflate_on_each_read { 1 }
sub deflate_in_queries   { 1 }

=pod

=over 4

=item \%map = $type->db_type_map

Returns the map that decides which fields get this type under C<autotype>, and
which column type is written for a column of this type. See
L<DBIx::QuickORM::Role::Type> for its entries.

    my $names = DBIx::QuickORM::Type::Boolean->db_type_map->{common_names};    # ['boolean', 'bool']

B<NOTES:>

=over 4

=item 1.

Under C<autotype>, this type takes every C<boolean> and C<bool> field. It also takes every C<tinyint(1)> field on MySQL and MariaDB, which store a C<BOOLEAN> column that way, and every C<bit> field on SQL Server, which has no C<boolean> type.

=item 2.

To leave one field a number, give it no type with C<< types => {$table => {$field => undef}} >>.

=back

=back

=cut

sub db_type_map {
    return {
        common_names => [qw/boolean bool/],
        claims       => ['boolean', 'bool', {any_mysql => 'tinyint.1', sqlserver => 'bit'}],
    };
}

=pod

=over 4

=item $bool = $type->is_inflated($value)

Returns false for 1 and 0, which are sent as they are, and true for any other
plain value, which is converted (or refused) first.

B<Arguments:>

=over 4

=item 1.

$value - Required: A plain value about to be sent.

=back

    my $no  = DBIx::QuickORM::Type::Boolean->is_inflated(1);         # 0
    my $yes = DBIx::QuickORM::Type::Boolean->is_inflated('true');    # 1

=back

=cut

sub is_inflated { defined($_[1]) && ($_[1] eq '1' || $_[1] eq '0') ? 0 : 1 }

=pod

=over 4

=item $bool = $type->inflate($raw, \%field, $conn)

Returns C<JSON::PP::true> or C<JSON::PP::false> for a value returned by the
database.

B<Arguments:>

=over 4

=item 1.

$raw - Required: The stored value.

=item 2.

\%field - Optional: The field's record, used only in error messages.

=item 3.

$conn - Optional: Not used.

=back

    my $type = 'DBIx::QuickORM::Type::Boolean';

    my $true  = $type->inflate('t');    # JSON::PP::true
    my $false = $type->inflate('');     # JSON::PP::false. DuckDB returns '' for false

B<NOTES:>

=over 4

=item 1.

True is 1, C<t>, or C<true>. False is 0, C<f>, C<false>, or an empty string. Case does not matter.

=item 2.

Croaks if given anything else.

=back

=back

=cut

sub inflate {
    my $class = shift;
    my ($raw, $field) = @_;
    my $key = lc $raw;
    return JSON::PP::true()  if $TRUE{$key};
    return JSON::PP::false() if $FALSE{$key};
    croak "'$raw' is not a boolean" . $class->_for_field($field);
}

=pod

=over 4

=item $bool = $type->TO_JSON(\%field, $conn, $raw)

Converts a raw value from the database into C<JSON::PP::true> or
C<JSON::PP::false>.

    my $true = DBIx::QuickORM::Type::Boolean->TO_JSON('t');    # JSON::PP::true

B<NOTES:>

=over 4

=item 1.

C<TO_JSON()> converts only its last argument, the raw value. It uses the field's record only in error messages.

=item 2.

Croaks if the raw value is not a recognized boolean.

=back

=back

=cut

sub TO_JSON {
    my $class = shift;
    my $raw   = pop;
    return $class->inflate($raw, @_);
}

=pod

=over 4

=item $raw = $type->deflate($value, \%field, $conn)

Returns 1 for a true value and 0 for a false one.

B<Arguments:>

=over 4

=item 1.

$value - Required: The value to send.

=item 2.

\%field - Optional: The field's record, used only in error messages.

=item 3.

$conn - Optional: Not used.

=back

    my $type = 'DBIx::QuickORM::Type::Boolean';

    my @ones  = map { $type->deflate($_) } (1, 'true', 'T', \1, JSON::PP::true);    # all 1
    my @zeros = map { $type->deflate($_) } (0, 'false', 'f', '', \0, JSON::PP::false);    # all 0

B<NOTES:>

=over 4

=item 1.

C<deflate()> also accepts the strings returned by the database, such as C<t> and C<f>. Perl's own booleans (C<!!1>, C<builtin::true>) are 1 and an empty string, so they work too.

=item 2.

L<Cpanel::JSON::XS> booleans are C<JSON::PP> booleans, so they work too.

=item 3.

Croaks if given anything else, such as 2, C<'yes'>, or another reference.

=back

=back

=cut

sub deflate {
    my $class = shift;
    my ($value, $field) = @_;

    if (ref $value) {
        return $$value ? 1 : 0 if blessed($value) && $value->isa('JSON::PP::Boolean');
        return $$value ? 1 : 0 if ref($value) eq 'SCALAR' && defined($$value) && ($$value eq '1' || $$value eq '0');
    }
    else {
        my $key = lc $value;
        return 1 if $TRUE{$key};
        return 0 if $FALSE{$key};
    }

    croak "'$value' is not a boolean" . $class->_for_field($field);
}

=pod

=over 4

=item $key = $type->canonical_key_value($value, \%field, $conn)

Returns 1 or 0, the string used as the key value in the row cache.

B<Arguments:>

=over 4

=item 1.

$value - Required: Any value accepted by C<deflate()>.

=item 2.

\%field, $conn - Optional: Only C<\%field> is used, in error messages.

=back

    my $key = DBIx::QuickORM::Type::Boolean->canonical_key_value('t');    # 1

=back

=cut

sub canonical_key_value {
    my $class = shift;
    my ($value, $field) = @_;
    return $class->deflate($value, $field);
}

=pod

=over 4

=item $bool = $type->validate_raw($raw, field => \%field, connection => $conn)

Returns true if C<$raw> is 1 or 0, the values written by C<deflate()>.

B<Arguments:>

=over 4

=item 1.

$raw - Required: The value to check.

=back

=over 4

=item * field => \%field, connection => $conn - Optional: Not used.

=back

    my $yes = DBIx::QuickORM::Type::Boolean->validate_raw(1);         # 1
    my $no  = DBIx::QuickORM::Type::Boolean->validate_raw('true');    # 0

=back

=cut

sub validate_raw { defined($_[1]) && !ref($_[1]) && ($_[1] eq '1' || $_[1] eq '0') ? 1 : 0 }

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
