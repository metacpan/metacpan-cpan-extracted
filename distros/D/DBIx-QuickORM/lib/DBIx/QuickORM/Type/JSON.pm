package DBIx::QuickORM::Type::JSON;
use strict;
use warnings;

our $VERSION = '0.000038';

use Cpanel::JSON::XS();

use Role::Tiny::With qw/with/;
with 'DBIx::QuickORM::Role::Type';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Type::JSON - Perl data structures stored as JSON text.

=head1 DESCRIPTION

A field type that inflates JSON text into Perl data and deflates Perl data
into canonical JSON text (hash keys sorted). JSON fields get it by default,
and so do text fields whose name has C<json> as a word, such as C<meta_json>.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $ann = $orm->insert(
        users => {
            name  => 'Ann',
            prefs => {
                theme => 'dark',
                tags  => ['a', 'b'],
            },
        },
    );

    my $theme = $ann->field('prefs')->{theme};    # 'dark'
    my $text  = $ann->raw_field('prefs');         # the JSON text, not decoded

    # a plain string is JSON text, sent as is
    my $bo = $orm->insert(
        users => {
            name  => 'Bo',
            prefs => '{"theme":"light"}',
        },
    );

    # keep a JSON field as text
    my $plain = DBIx::QuickORM->new(
        credentials => \%credentials,
        types       => {users => {prefs => undef}},
    );

B<NOTES:>

=over 4

=item 1.

The type treats a plain value as JSON text, even inside C<inflated()>. So C<'foo'> is not valid JSON, but C<'"foo"'> is.

=item 2.

Any JSON value may be stored, even a plain string or number at the top level.

=item 3.

The text is decoded again on every read, so changing the returned data changes neither the row nor the next read.

=item 4.

Write changed data back with C<< $row->update >>.

=back

For more details see L<DBIx::QuickORM::Manual::Values>.

=cut

my $JSON       = Cpanel::JSON::XS->new->canonical(1)->allow_nonref(1);
my $JSON_BYTES = Cpanel::JSON::XS->new->utf8(1)->allow_nonref(1);

=head1 ATTRIBUTES AND METHODS

=over 4

=item @types = $type->base_types

Returns C<json> and C<jsonb>. Fields of these database types get this type
through C<autotype>.

    my @types = DBIx::QuickORM::Type::JSON->base_types;    # ('json', 'jsonb')

=item $bool = $type->is_inflated($value)

Returns true for a reference. For a plain value it returns undef, and the
value is sent as given.

B<Arguments:>

=over 4

=item 1.

$value - Required: A value about to be sent.

=back

    my $data = DBIx::QuickORM::Type::JSON->is_inflated({a => 1});     # 1
    my $text = DBIx::QuickORM::Type::JSON->is_inflated('{"a":1}');    # undef

=item $bool = $type->inflate_on_each_read

Returns true, so rows decode the text on every read instead of caching and
copying the data.

    my $each = DBIx::QuickORM::Type::JSON->inflate_on_each_read;    # 1

B<NOTES:>

=over 4

=item 1.

Decoding was faster than copying decoded data at every size measured.

=item 2.

For a large document read often, C<< $row->raw_field >> skips the decoding.

=back

=item $db_type = $type->db_type_for($dialect)

Returns the column type for schema building and temporary tables.

B<Arguments:>

=over 4

=item 1.

$dialect - Required: Instance of L<DBIx::QuickORM::Dialect>.

=back

    my $db_type = DBIx::QuickORM::Type::JSON->db_type_for($orm->connection->dialect);    # 'jsonb'

B<NOTES:>

=over 4

=item 1.

The column type is C<jsonb> on PostgreSQL 9.4 and later, and C<json> elsewhere.

=back

=back

=cut

sub base_types           { qw/json jsonb/ }
sub db_type_for          { $_[1]->name eq 'PostgreSQL' && ($_[1]->server_version // 0) >= 90400 ? 'jsonb' : 'json' }
sub is_inflated          { ref($_[1])                                                           ? 1       : undef }
sub inflate_on_each_read { 1 }

=pod

=over 4

=item $bool = $type->matches($field_name, \%field, $dialect)

Returns true for a text field named C<json>, C<..._json>, C<json_...>, or
C<..._json_...>.

B<Arguments:>

=over 4

=item 1.

$field_name - Required: The field's name.

=item 2.

\%field - Required: The field's record. Only C<affinity> is used.

=item 3.

$dialect - Optional: Not used.

=back

    my $named = DBIx::QuickORM::Type::JSON->matches('settings_json', {affinity => 'string'});    # 1

B<NOTES:>

=over 4

=item 1.

Matching by name catches MariaDB C<JSON> fields, which report themselves as C<longtext>.

=back

=back

=cut

sub matches {
    my $class = shift;
    my ($name, $field) = @_;
    return ($field->{affinity} // '') eq 'string' && $name =~ m/(?:^|_)json(?:_|$)/i ? 1 : 0;
}

=pod

=over 4

=item $data = $type->inflate($raw, \%field, $conn)

Decodes the JSON text.

B<Arguments:>

=over 4

=item 1.

$raw - Required: The JSON text.

=item 2.

\%field, $conn - Optional: Not used.

=back

    my $data = DBIx::QuickORM::Type::JSON->inflate('{"a":[1,2]}');    # {a => [1, 2]}

B<NOTES:>

=over 4

=item 1.

If the text lacks Perl's UTF-8 flag, the type decodes it as UTF-8 bytes.

=back

=back

=cut

sub inflate {
    my $class = shift;
    my ($raw) = @_;
    return utf8::is_utf8($raw) ? $JSON->decode($raw) : $JSON_BYTES->decode($raw);
}

=pod

=over 4

=item $data = $type->TO_JSON(\%field, $conn, $raw)

Converts JSON text into the decoded data.

    my $data = DBIx::QuickORM::Type::JSON->TO_JSON('{"a":[1,2]}');    # {a => [1, 2]}

B<NOTES:>

=over 4

=item 1.

C<TO_JSON()> uses only its last argument, the raw value.

=item 2.

If the value is already a reference, it is returned unchanged.

=back

=back

=cut

sub TO_JSON { ref($_[-1]) ? $_[-1] : $_[0]->inflate($_[-1]) }

=pod

=over 4

=item $raw = $type->deflate($value, \%field, $conn)

Given a reference, it returns canonical JSON text. Given a plain value, it returns the value unchanged.

B<Arguments:>

=over 4

=item 1.

$value - Required: The data, or JSON text.

=item 2.

\%field, $conn - Optional: Not used.

=back

    my $text = DBIx::QuickORM::Type::JSON->deflate({b => 2, a => 1});    # '{"a":1,"b":2}'
    my $same = DBIx::QuickORM::Type::JSON->deflate('{"b":2}');           # '{"b":2}'

=back

=cut

sub deflate {
    my $class = shift;
    my ($value) = @_;
    return ref($value) ? $JSON->encode($value) : $value;
}

=pod

=over 4

=item $bool = $type->validate_raw($raw, field => \%field, connection => $conn)

Returns true if C<$raw> is valid JSON text.

B<Arguments:>

=over 4

=item 1.

$raw - Required: The value to check.

=back

=over 4

=item * field => \%field, connection => $conn - Optional: Not used.

=back

    my $yes = DBIx::QuickORM::Type::JSON->validate_raw('{"a":1}');    # 1
    my $no  = DBIx::QuickORM::Type::JSON->validate_raw('{a:1}');      # 0

=back

=cut

sub validate_raw {
    my $class = shift;
    my ($raw) = @_;
    return 0 if ref $raw;
    local $@;
    return eval { $class->inflate($raw); 1 } ? 1 : 0;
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
