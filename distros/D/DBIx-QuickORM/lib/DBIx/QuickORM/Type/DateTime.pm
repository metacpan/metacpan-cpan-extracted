package DBIx::QuickORM::Type::DateTime;
use strict;
use warnings;

our $VERSION = '0.000039';

use Carp qw/croak/;
use Hash::Util::FieldHash qw/fieldhash/;
use Scalar::Util qw/blessed/;

use DBIx::QuickORM::Type::DateTime::Lazy();

use Role::Tiny::With qw/with/;
with 'DBIx::QuickORM::Role::Type';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Type::DateTime - Date and timestamp fields as DateTime objects.

=head1 DESCRIPTION

A field type for date, timestamp, and timestamp with time zone fields. It
inflates each value to a L<DBIx::QuickORM::Type::DateTime::Lazy>, which builds
the L<DateTime> the first time it is used. It deflates a DateTime into the
text format of the database.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    use DateTime;

    my $ann = $orm->insert(
        users => {
            name    => 'Ann',
            created => DateTime->new(
                year  => 2024,
                month => 2,
                day   => 3,
            ),
        },
    );

    my $when = $ann->field('created');             # a lazy DateTime
    my $year = $when->datetime_ref->year;          # 2024
    my $next = $when->datetime->add(days => 1);    # a copy, so $when is unchanged
    $ann->update({created => $next});

B<NOTES:>

=over 4

=item 1.

Dates and timestamps without a zone are floating wall clocks. The type keeps them as stored and never converts them.

=item 2.

If the stored text has an offset (SQLite's C<2024-02-03T04:05:06Z>), the DateTime keeps that zone.

=item 3.

A timestamp with time zone keeps its offset when read and when written. If you write a floating DateTime to such a field, the type treats it as being in the ORM's C<time_zone>.

=item 4.

PostgreSQL and DuckDB store the instant, so a value may come back in another offset.

=item 5.

On MySQL and MariaDB, C<TIMESTAMP> is the type with a time zone, and the type reads and writes it in the ORM's C<time_zone>. C<DATETIME> has no time zone.

=item 6.

If a MySQL or MariaDB C<TIMESTAMP> falls in the hour that repeats when clocks are set back, it may read back an hour off. Keep C<time_zone> at C<UTC> for exact instants.

=item 7.

L<DateTime::Format::MySQL> 0.08 ignores an offset after fractional seconds. Pass such a value as a DateTime.

=item 8.

C<time> and C<interval> fields are left alone.

=item 9.

The type deflates only a DateTime, lazy or not, in writes and in C<where()> alike. A plain string is sent as given.

=item 10.

If the dialect's parser cannot read the text, the type tries L<DateTime::Format::ISO8601>, then the ORM's C<datetime_parsers>. If no parser can read it, building the DateTime croaks.

=item 11.

On SQLite, values are written as C<YYYY-MM-DD HH:MM:SS>. A C<.fraction> follows only when the seconds have a fraction. A C<+HH:MM> offset follows only for a timestamp with time zone. A date is written as C<YYYY-MM-DD>.

=item 12.

SQLite's C<CURRENT_TIMESTAMP> is UTC whatever the ORM's zone.

=back

For more details see L<DBIx::QuickORM::Manual::ScanOverrides/"TIME ZONES">.

=head1 ATTRIBUTES AND METHODS

=over 4

=item @types = $type->base_types

Returns the database types whose fields get this type through C<autotype>.

    my @types = DBIx::QuickORM::Type::DateTime->base_types;
    # ('date', 'datetime', 'timestamp', 'timestamptz',
    #  'timestamp without time zone', 'timestamp with time zone')

=item $bool = $type->is_inflated($value)

Returns true for a DateTime or a lazy value. Calling it does not parse a
lazy value.

B<Arguments:>

=over 4

=item 1.

$value - Required: A value about to be sent.

=back

    my $dt   = DBIx::QuickORM::Type::DateTime->is_inflated(DateTime->now);    # 1
    my $text = DBIx::QuickORM::Type::DateTime->is_inflated('2024-02-03');     # 0

=item $bool = $type->deflate_in_queries

Returns true, so a DateTime given to C<where()> is written in the column's
format and zone.

    my $cutoff = DateTime->new(year => 2024, month => 6, day => 1);
    my @before = $orm->handle('users')->where({created => {'<' => $cutoff}})->all;

=item $bool = $type->inflated_is_immutable_for_cache

Returns true. Readers share one lazy value, and C<datetime()> on it returns a
copy.

    my $shared = DBIx::QuickORM::Type::DateTime->inflated_is_immutable_for_cache;    # 1

=item $db_type = $type->db_type_for($dialect)

Returns the column type for schema building and temporary tables.

B<Arguments:>

=over 4

=item 1.

$dialect - Required: Instance of L<DBIx::QuickORM::Dialect>.

=back

    my $db_type = DBIx::QuickORM::Type::DateTime->db_type_for($orm->connection->dialect);    # 'timestamptz'

B<NOTES:>

=over 4

=item 1.

The column type is C<timestamptz> on PostgreSQL and DuckDB, C<datetime(6)> on MySQL and MariaDB, and C<datetime> on SQLite.

=back

=back

=cut

my %DB_TYPE = (PostgreSQL => 'timestamptz', DuckDB => 'timestamptz', MySQL => 'datetime(6)', MariaDB => 'datetime(6)', SQLite => 'datetime');

sub base_types                      { ('date', 'datetime', 'timestamp', 'timestamptz', 'timestamp without time zone', 'timestamp with time zone') }
sub is_inflated                     { blessed($_[1]) && ($_[1]->isa('DateTime') || $_[1]->isa('DBIx::QuickORM::Type::DateTime::Lazy')) ? 1 : 0 }
sub deflate_in_queries              { 1 }
sub inflated_is_immutable_for_cache { 1 }
sub db_type_for                     { $DB_TYPE{$_[1]->name} }

=pod

=over 4

=item $lazy = $type->inflate($raw, \%field, $conn)

Returns a L<DBIx::QuickORM::Type::DateTime::Lazy> over the raw text.

B<Arguments:>

=over 4

=item 1.

$raw - Required: The stored text.

=item 2.

\%field - Required: The field's record. Its C<type> key determines whether the value is a date, a timestamp, or a timestamp with time zone.

=item 3.

$conn - Required: The L<DBIx::QuickORM::Connection>, which provides the dialect, C<time_zone()>, and C<datetime_parsers()>.

=back

    my $lazy = DBIx::QuickORM::Type::DateTime->inflate('2024-02-03 04:05:06', {type => 'timestamp'}, $orm->connection);
    my $hour = $lazy->datetime_ref->hour;    # 4

=back

=cut

sub inflate {
    my $class = shift;
    my ($raw, $field, $conn) = @_;

    my ($parser, undef, $kind) = $class->_facts($field, $conn);
    my $extra = $conn->datetime_parsers;
    my $zone  = $class->_zone($kind, $conn);

    return DBIx::QuickORM::Type::DateTime::Lazy->new(
        sub { $class->_parse($parser, $extra, $kind, $raw, $zone, $field) },
        $kind,
    );
}

=pod

=over 4

=item $raw = $type->deflate($datetime, \%field, $conn)

Returns the DateTime formatted for the field. For a date field it keeps only
the date.

B<Arguments:>

=over 4

=item 1.

$datetime - Required: A DateTime or a lazy value.

=item 2.

\%field - Required: The field's record.

=item 3.

$conn - Required: The L<DBIx::QuickORM::Connection>.

=back

    my $dt = DateTime->new(
        year  => 2024,
        month => 2,
        day   => 3,
        hour  => 4,
    );
    my $day = DBIx::QuickORM::Type::DateTime->deflate($dt, {type => 'date'}, $orm->connection);    # '2024-02-03'

B<NOTES:>

=over 4

=item 1.

Croaks if given anything but a DateTime or a lazy value.

=back

=back

=cut

sub deflate {
    my $class = shift;
    my ($value, $field, $conn) = @_;
    $value = $class->_unwrap($value);
    croak "Expected a DateTime object" . $class->_for_field($field) . ", got '$value'" unless blessed($value) && $value->isa('DateTime');
    my (undef, $formatter, $kind) = $class->_facts($field, $conn);
    return $class->_format($formatter, $kind, $value, $class->_zone($kind, $conn));
}

=pod

=over 4

=item $key = $type->canonical_key_value($value, \%field, $conn)

Returns the string the row cache files a key value under.

B<Arguments:>

=over 4

=item 1.

$value - Required: Database text, a DateTime, or a lazy value.

=item 2.

\%field - Required: The field's record.

=item 3.

$conn - Required: The L<DBIx::QuickORM::Connection>.

=back

    my $type = 'DBIx::QuickORM::Type::DateTime';
    my $conn = $orm->connection;

    my $stamp = $type->canonical_key_value('2024-02-03 04:05:06.5', {type => 'timestamp'}, $conn);
    # 2024-02-03T04:05:06.500000000

    my $instant = $type->canonical_key_value('2024-02-03 04:05:06-07', {type => 'timestamptz'}, $conn);
    # 2024-02-03T11:05:06.000000000Z

    # with no offset, the value is taken to be in the ORM's time_zone (UTC by default)
    my $utc = $type->canonical_key_value('2024-02-03 04:05:06', {type => 'timestamptz'}, $conn);
    # 2024-02-03T04:05:06.000000000Z

    my $day = $type->canonical_key_value('2024-02-03', {type => 'date'}, $conn);
    # 2024-02-03

B<NOTES:>

=over 4

=item 1.

For a timestamp with time zone the key is the UTC instant. For a timestamp it is the wall clock, and for a date it is C<YYYY-MM-DD>.

=item 2.

If a DateTime with a zone is given for a date or timestamp field, the key is the wall clock of the DateTime in its own zone, with no zone conversion. C<deflate()> writes the same value.

=item 3.

The fraction always has nine digits.

=item 4.

If a DateTime is more precise than the field stores, its key does not match the key of the stored, rounded value.

=item 5.

On DuckDB, if the fraction has a leading zero, the keys do not match either, because DBD::DuckDB prints 500 microseconds as C<.500>.

=back

=back

=cut

sub canonical_key_value {
    my $class = shift;
    my ($value, $field, $conn) = @_;

    my ($parser, undef, $kind) = $class->_facts($field, $conn);
    my $zone = $class->_zone($kind, $conn);

    my $dt = $class->_unwrap($value);
    $dt = $class->_parse($parser, $conn->datetime_parsers, $kind, $value, $zone, $field) unless $class->is_inflated($dt);
    if (defined $zone) {
        $dt = $dt->clone;
        $dt->set_time_zone($zone) if $dt->time_zone->is_floating;
        $dt->set_time_zone('UTC');
    }
    return $dt->ymd if $kind eq 'date';
    return $dt->ymd . 'T' . $dt->hms . sprintf('.%09d', $dt->nanosecond) . (defined($zone) ? 'Z' : '');
}

=pod

=over 4

=item $text = $type->TO_JSON(\%field, $conn, $value)

Converts the value into ISO 8601 text.

    my $json = $ann->TO_JSON->{created};    # 2024-02-03T04:05:06Z

    my $text = DBIx::QuickORM::Type::DateTime->TO_JSON('2024-02-03 04:05:06+05:30');    # 2024-02-02T22:35:06Z

B<Arguments:>

=over 4

=item 1.

\%field - Optional: The field's record. Its C<type> key determines whether the value is a date, a timestamp, or a timestamp with time zone. It is used only when C<$conn> is also given.

=item 2.

$conn - Optional: The L<DBIx::QuickORM::Connection>, for its dialect, C<time_zone()>, and C<datetime_parsers()>.

=item 3.

$value - Required: The stored text, a lazy value, or a DateTime. It is always the last argument.

=back

B<NOTES:>

=over 4

=item 1.

For a date it returns C<YYYY-MM-DD>.

=item 2.

A timestamp with a zone is converted to UTC, and the text ends in C<Z>. This holds on every database.

=item 3.

If a timestamp has no zone, the text is its wall clock, with no suffix.

=item 4.

Fractional seconds appear only when there are any.

=item 5.

With the field's record and the connection, it parses text with the dialect's parser, then L<DateTime::Format::ISO8601>, then the ORM's C<datetime_parsers>. Without them it reads text with L<DateTime::Format::Pg> and L<DateTime::Format::ISO8601> only, not the ORM's C<datetime_parsers>. Text of the form C<YYYY-MM-DD> is then a date, and other text is a timestamp with a zone only if it has an offset.

=item 6.

If the text does not parse, it is returned unchanged. C<undef> is returned unchanged. It croaks if given a lazy value whose text does not parse.

=item 7.

A lazy value is formatted according to its own kind. A DateTime is formatted as a timestamp unless the field's record and the connection are given and the field's C<type> is a date or a timestamp with time zone.

=item 8.

If the value is infinite, it returns C<infinity> or C<-infinity>, even for a date. PostgreSQL, DuckDB, and SQLite C<infinity> text parses to an infinite value.

=back

=back

=cut

sub TO_JSON {
    my $class = shift;
    my $value = pop;
    return $value unless defined $value;

    my ($dt, $kind) = $class->_json_datetime($value, @_);
    return $value unless $dt;
    return DBIx::QuickORM::Type::DateTime::Lazy->new(sub { $dt }, $kind)->string if $dt->is_infinite;
    return $dt->ymd                                                              if $kind eq 'date';

    my $zoned = $kind eq 'timestamptz' || !$dt->time_zone->is_floating;
    $dt = $dt->clone->set_time_zone('UTC') if $zoned;

    # The wall clock, formatted the way string() formats a timestamp without a zone.
    return DBIx::QuickORM::Type::DateTime::Lazy->new(sub { $dt }, 'timestamp')->string . ($zoned ? 'Z' : '');
}

=pod

=over 4

=item $bool = $type->validate_raw($raw, field => \%field, connection => $conn)

Returns true if the parser of the dialect reads C<$raw> as the field's kind:
a date, a timestamp, or a timestamp with time zone.

B<Arguments:>

=over 4

=item 1.

$raw - Required: The value to check.

=back

=over 4

=item * field => \%field - Required: The field's record.

=item * connection => $conn - Required: The L<DBIx::QuickORM::Connection>, for its dialect.

=back

    my $field = $orm->db_map->field(users => 'created');
    my $type  = 'DBIx::QuickORM::Type::DateTime';

    my $yes = $type->validate_raw('2024-06-01 10:00:00',    field => $field, connection => $orm->connection);    # 1
    my $no  = $type->validate_raw('June 1st',               field => $field, connection => $orm->connection);    # 0

B<NOTES:>

=over 4

=item 1.

The parsers in C<datetime_parsers> are not tried, since the database reads only its own format.

=back

=back

=cut

sub validate_raw {
    my $class = shift;
    my ($raw, %params) = @_;
    return 0 if ref $raw;

    my ($parser, undef, $kind) = $class->_facts(@params{qw/field connection/});
    $class->_load_datetime;
    my $method = $parser->can("parse_$kind") ? "parse_$kind" : 'parse_datetime';
    local $@;
    return eval { $parser->$method($raw) } ? 1 : 0;
}

sub _unwrap {
    my $class = shift;
    my ($value) = @_;
    return blessed($value) && $value->isa('DBIx::QuickORM::Type::DateTime::Lazy') ? $value->datetime_ref : $value;
}

# Returns the DateTime and kind for TO_JSON() to format, or an empty list if the text does not parse.
sub _json_datetime {
    my $class = shift;
    my ($value, $field, $conn) = @_;

    return ($value->datetime_ref, $value->('kind')) if blessed($value) && $value->isa('DBIx::QuickORM::Type::DateTime::Lazy');

    my ($parser, $extra, $kind, $parse_kind, $zone);
    if ($field && $conn) {
        ($parser, undef, $kind) = $class->_facts($field, $conn);
        ($extra, $parse_kind, $zone) = ($conn->datetime_parsers, $kind, $class->_zone($kind, $conn));
    }
    else {
        # parse_timestamptz() keeps a given offset. When the text has no offset, it returns a floating time inside the
        # 32-bit time_t range (late 1901 to early 2038), and a UTC time outside it.
        $kind       = !ref($value) && $value =~ m/^\d{4}-\d\d-\d\d\z/ ? 'date' : 'timestamp';
        $parse_kind = $kind eq 'date'                                 ? 'date' : 'timestamptz';
        ($parser, $extra) = ('DateTime::Format::Pg', []);
    }

    my $dt = $class->is_inflated($value) ? $value : $class->_try_parse($parser, $extra, $parse_kind, $value, $zone, $field) // return;
    $dt = $dt->clone->set_time_zone($zone) if defined($zone) && $dt->time_zone->is_floating;
    return ($dt, $kind);
}

# Keyed by field record: [$dialect, $parser, $formatter, $kind].
fieldhash my %FACTS;

sub _facts {
    my $class = shift;
    my ($field, $conn) = @_;

    my $dialect = $conn->dialect;
    my $facts   = $FACTS{$field};
    return @{$facts}[1 .. 3] if $facts && $facts->[0] == $dialect;

    my ($parser, $formatter, $instants) = $dialect->datetime_format;
    $FACTS{$field} = [$dialect, $parser, $formatter, $class->_kind($field, $instants)];
    return @{$FACTS{$field}}[1 .. 3];
}

sub _kind {
    my $class = shift;
    my ($field, $instants) = @_;
    my $type = $field->{type} // '';
    return 'date'        if $type eq 'date';
    return 'timestamptz' if $type eq 'timestamptz' || $type =~ m/with time zone$/ || ($instants && $instants->{$type});
    return 'timestamp';
}

sub _zone {
    my $class = shift;
    my ($kind, $conn) = @_;
    return $kind eq 'timestamptz' ? $conn->time_zone : undef;
}

sub _load_datetime {
    local $@;
    require DateTime;
    require DateTime::Format::ISO8601;
    require DateTime::Format::MySQL;
    require DateTime::Format::Pg;
}

sub _parse {
    my $class = shift;
    my ($parser, $extra, $kind, $raw, $zone, $field) = @_;
    return $class->_try_parse(@_) // croak "Cannot parse '$raw' as a $kind" . $class->_for_field($field) . ". Add a parser that reads it to 'datetime_parsers', or leave the field untyped with types => {\$table => {\$field => undef}}";
}

# Returns undef if no parser reads the text.
sub _try_parse {
    my $class = shift;
    my ($parser, $extra, $kind, $raw, $zone, $field) = @_;

    $class->_load_datetime;
    local $@;
    my $method = $parser->can("parse_$kind") ? "parse_$kind" : 'parse_datetime';
    my @tries  = (
        sub { $parser->$method($_[0]) },
        sub { DateTime::Format::ISO8601->parse_datetime($_[0]) },
        map {
            my $p = $_;
            ref($p) eq 'CODE' ? $p : sub { $p->parse_datetime($_[0]) }
        } @$extra,
    );

    for my $try (@tries) {
        # If a parser dies or returns undef, the text is not in its format, so the next parser is tried.
        my $dt = eval { $try->($raw) } // next;
        croak "A datetime parser returned '$dt' for '$raw'" . $class->_for_field($field) . ", not a DateTime" unless blessed($dt) && $dt->isa('DateTime');
        $dt->set_time_zone($zone) if defined($zone) && $dt->time_zone->is_floating;
        return $dt;
    }

    return undef;
}

sub _format {
    my $class = shift;
    my ($formatter, $kind, $dt, $zone) = @_;

    $class->_load_datetime;
    $dt = $dt->clone;
    $dt->set_time_zone($zone) if defined($zone) && $dt->time_zone->is_floating;
    return $class->_format_own($kind, $dt) unless $formatter;

    my $method = "format_$kind";
    return $formatter->$method($dt) if $formatter->can($method);
    $dt->set_time_zone($zone)       if $kind eq 'timestamptz';
    return $formatter->format_datetime($dt);
}

sub _format_own {
    my $class = shift;
    my ($kind, $dt) = @_;
    return $dt->ymd if $kind eq 'date';

    my $out = $dt->ymd . ' ' . $dt->hms;
    $out .= sprintf('.%09d', $dt->nanosecond) =~ s/0+$//r          if $dt->nanosecond;
    $out .= DateTime::TimeZone->offset_as_string($dt->offset, ':') if $kind eq 'timestamptz';
    return $out;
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
