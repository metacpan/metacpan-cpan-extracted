package DBIx::QuickORM::Type::DateTime;
use strict;
use warnings;

our $VERSION = '0.000042';

use Carp qw/croak/;
use Hash::Util::FieldHash qw/fieldhash/;
use Scalar::Util qw/blessed/;

use DBIx::QuickORM::Util qw/load_class/;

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

=head1 TIME ZONES

    my $orm = DBIx::QuickORM->new(
        connect   => $connect,
        time_zone => 'America/New_York',
    );

    my $created = $orm->find(users => $id)->field('created');
    my $utc     = $created->datetime->set_time_zone('UTC');    # the same instant, in UTC

The ORM's C<time_zone> is the time zone of its sessions. The default is
C<UTC>.

=head2 Fields without a time zone

Dates, and timestamps without a time zone, are wall clock values, not
instants. So are C<DATETIME> fields on MySQL and MariaDB. The type reads these
fields as floating DateTimes, and never converts them.

If you write a DateTime that has a zone, its date and time are stored as they
are, and the zone is lost. For example, C<2024-02-03 23:05:06-05:00> is stored
as C<2024-02-03 23:05:06>.

=head2 Fields with a time zone

These fields hold an instant. On MySQL and MariaDB they are C<TIMESTAMP>
fields, and on SQL Server C<datetimeoffset> fields. A DateTime that you write
reads back as the same instant. Its time zone depends on the database:

=over 4

=item * PostgreSQL, MySQL, MariaDB, and Exasol - The ORM's C<time_zone>.

=item * SQLite, SQL Server, and Firebird - The offset that the value was written with.

=item * Oracle - The ORM's C<time_zone> for C<TIMESTAMP WITH LOCAL TIME ZONE>, and the offset that the value was written with for C<TIMESTAMP WITH TIME ZONE>.

=item * DuckDB - The time zone of the computer that runs your program. This is a fault of L<DBD::DuckDB>, reported at L<https://github.com/giterlizzi/perl-DBD-DuckDB/issues/58>.

=back

If you write a floating DateTime to one of these fields, it is taken to be in
the ORM's C<time_zone>.

On SQLite, stored text without an offset is taken to be in the ORM's
C<time_zone> too. C<CURRENT_TIMESTAMP> stores such text, always in UTC. If a
field with a time zone gets its value from C<CURRENT_TIMESTAMP>, keep
C<time_zone> at C<UTC>.

Keep C<time_zone> at C<UTC> for exact instants. In a zone with daylight saving
time, one hour repeats when clocks are set back. On MySQL and MariaDB, a
C<TIMESTAMP> in that hour may read back an hour off. On Oracle and Exasol, a
C<TIMESTAMP WITH LOCAL TIME ZONE> in that hour reads back as standard time.

For the session time zone on each database, see
L<DBIx::QuickORM::Manual::Dialects/"TIME ZONES">.

=head1 WRITING VALUES

    $ann->update({created => DateTime->now});            # written in the format of the database
    $ann->update({created => '2024-02-03 04:05:06'});    # sent as given

The type converts only a DateTime, lazy or not, in writes and in C<where()>
alike. A plain string is sent as given.

On SQLite, a date is written as C<YYYY-MM-DD>, and a timestamp as
C<YYYY-MM-DD HH:MM:SS>. A C<.fraction> follows only when the seconds have a
fraction. A C<+HH:MM> offset follows only for a timestamp with time zone.

On MySQL, pass a DateTime, not a string, when a C<TIMESTAMP> value has an
offset. With C<< read_back => 'off' >>, the returned row holds your string,
and L<DateTime::Format::MySQL> 0.08 cannot read it. If the string has a
fraction too, the row reads as another time, without an error. MariaDB refuses
a string with an offset.

=head1 READING VALUES

The parser of the dialect reads the text. If it cannot, the type tries
L<DateTime::Format::ISO8601>, then the ORM's C<datetime_parsers>
(L<DBIx::QuickORM/CONSTRUCTION>). If no parser can read the text, building the
DateTime croaks.

SQLite stores any text, so a timestamp field without a time zone can hold text
with an offset. Text such as C<2024-02-03T04:05:06Z> then reads as a DateTime
in UTC. An offset such as C<+02:00> is ignored, and the DateTime is floating.

PostgreSQL, SQLite, and DuckDB can store C<infinity> and C<-infinity>. On
PostgreSQL and SQLite, they read as infinite DateTimes. On DuckDB, they do
not. L<DBD::DuckDB> 0.16 returns a date far in the future for C<infinity>. For
C<-infinity>, it returns a date with a negative year, which does not parse.

The type does not take C<time> and C<interval> fields, so they return the text
of the database.

=head1 ATTRIBUTES AND METHODS

=over 4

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

=item \%map = $type->db_type_map

Returns the map that decides which fields get this type under C<autotype>, and
which column type is written for a column of this type. See
L<DBIx::QuickORM::Role::Type> for its entries.

    my $names = DBIx::QuickORM::Type::DateTime->db_type_map->{common_names};    # ['datetime']

B<NOTES:>

=over 4

=item 1.

Under C<autotype>, this type takes every field of a standard date, datetime or timestamp type, C<timestamp with local time zone> included. On DuckDB it also takes C<timestamp_s>, C<timestamp_ms>, C<timestamp_ns>, and C<timestamptz_ns>, but DBD::DuckDB 0.16 returns undef for every C<timestamptz_ns> value. On SQL Server it also takes C<smalldatetime>, C<datetime2>, and C<datetimeoffset>. It does not take C<timestamp> there, because that column holds a row's version number.

=item 2.

The C<time> entry of the field's record holds the kind of the value: a date, a timestamp, or a timestamp with time zone. It comes from the C<time> fact of the column type (C<db_type_map()> in L<DBIx::QuickORM::Dialect>).

=back

=back

=cut

sub is_inflated                     { blessed($_[1]) && ($_[1]->isa('DateTime') || $_[1]->isa('DBIx::QuickORM::Type::DateTime::Lazy')) ? 1 : 0 }
sub deflate_in_queries              { 1 }
sub inflated_is_immutable_for_cache { 1 }

my @CLAIMS = (
    qw/date datetime timestamptz/,
    'timestamp without time zone',
    'timestamp with time zone',
    'timestamp with local time zone',
    # SQL Server's TIMESTAMP is a row version.
    {
        sqlserver => [qw/smalldatetime datetime2 datetimeoffset/],
        duckdb    => [qw/timestamp timestamp_s timestamp_ms timestamp_ns timestamptz_ns/],
        any       => 'timestamp',
    },
);

sub db_type_map { {common_names => ['datetime'], claims => [@CLAIMS]} }

=pod

=over 4

=item $lazy = $type->inflate($raw, \%field, $conn)

Returns a L<DBIx::QuickORM::Type::DateTime::Lazy> over the raw text.

B<Arguments:>

=over 4

=item 1.

$raw - Required: The stored text.

=item 2.

\%field - Required: The field's record. Its C<time> entry determines whether the value is a date, a timestamp, or a timestamp with time zone. Without C<time>, C<db_type> determines it, or C<type> if there is no C<db_type> either.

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

    my ($parser, undef, $kind, $local) = $class->_facts($field, $conn);
    my $extra = $conn->datetime_parsers;
    my $zone  = $class->_zone($kind, $conn);

    return DBIx::QuickORM::Type::DateTime::Lazy->new(
        sub { $class->_parse($parser, $extra, $class->_local_parse_kind($kind, $local, $raw), $raw, $zone, $field) },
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
    my (undef, $formatter, $kind, $local) = $class->_facts($field, $conn);
    return $class->_format($formatter, $kind, $value, $class->_zone($kind, $conn), $local);
}

=pod

=over 4

=item $key = $type->canonical_key_value($value, \%field, $conn)

Returns the string that identifies a key value in the row cache.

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

For a date or timestamp field, a DateTime with a zone is not converted. The key is its date and time in its own zone, and C<deflate()> writes the same value.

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

    my ($parser, undef, $kind, $local) = $class->_facts($field, $conn);
    my $zone = $class->_zone($kind, $conn);

    my $dt = $class->_unwrap($value);
    $dt = $class->_parse($parser, $conn->datetime_parsers, $class->_local_parse_kind($kind, $local, $value), $value, $zone, $field) unless $class->is_inflated($dt);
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

Converts the value into ISO 8601 text:

=over 4

=item * A date - C<YYYY-MM-DD>.

=item * A timestamp with a zone - Its time in UTC, with C<Z> at the end, on every database.

=item * A timestamp without a zone - Its wall clock time, with no suffix.

=item * An infinite value - C<infinity> or C<-infinity>, even for a date.

=back

Fractional seconds appear only when there are any.

    my $json = $ann->TO_JSON->{created};    # 2024-02-03T04:05:06Z

    my $text = DBIx::QuickORM::Type::DateTime->TO_JSON('2024-02-03 04:05:06+05:30');    # 2024-02-02T22:35:06Z

B<Arguments:>

=over 4

=item 1.

\%field - Optional: The field's record. Its C<time> entry determines the kind of the value (see C<inflate()>). The record is used only when C<$conn> is also given.

=item 2.

$conn - Optional: The L<DBIx::QuickORM::Connection>, for its dialect, C<time_zone()>, and C<datetime_parsers()>.

=item 3.

$value - Required: The stored text, a lazy value, or a DateTime. It is always the last argument.

=back

B<NOTES:>

=over 4

=item 1.

If you pass the field's record and the connection, it reads text with the parser of the dialect, then with L<DateTime::Format::ISO8601>, then with the ORM's C<datetime_parsers>.

=item 2.

Without them, it reads text with L<DateTime::Format::Pg>, then with L<DateTime::Format::ISO8601>. Text of the form C<YYYY-MM-DD> is then a date. Other text is a timestamp, with a zone if the text has an offset. Text without an offset counts as UTC if its date is before 1901-12-14 or after 2038-01-18, because L<DateTime::Format::Pg> reads it that way.

=item 3.

If the text does not parse, it is returned unchanged. C<undef> is returned unchanged. It croaks if given a lazy value whose text does not parse.

=item 4.

A lazy value is formatted by its own kind. A DateTime is formatted by the kind of the field if you pass the field's record and the connection. Otherwise it is formatted as a timestamp.

=back

=back

=cut

sub TO_JSON {
    my $class = shift;
    my $value = pop;
    return $value unless defined $value;

    my ($dt, $kind) = $class->_json_datetime($value, @_);
    return $value unless $dt;
    return DBIx::QuickORM::Type::DateTime::Lazy->_text($dt, $kind, 'T') if $dt->is_infinite;
    return $dt->ymd                                                     if $kind eq 'date';

    my $zoned = $kind eq 'timestamptz' || !$dt->time_zone->is_floating;
    $dt = $dt->clone->set_time_zone('UTC') if $zoned;
    return DBIx::QuickORM::Type::DateTime::Lazy->_text($dt, 'timestamp', 'T') . ($zoned ? 'Z' : '');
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

    my ($parser, undef, $kind, $local) = $class->_facts(@params{qw/field connection/});
    $kind = $class->_local_parse_kind($kind, $local, $raw);
    $class->_load_datetime($parser);
    my $method = $parser->can("parse_$kind") ? "parse_$kind" : 'parse_datetime';
    local $@;
    return eval { $parser->$method($raw) } ? 1 : 0;
}

# The parse kind for a value of a field with a local time zone type (Oracle and Exasol TIMESTAMP WITH LOCAL TIME ZONE).
# The database sends a wall clock with no offset, which is parsed as a plain timestamp and then put in the session zone.
# parse_timestamptz() would read offset-less text as UTC outside the 32-bit time_t range (DateTime::Format::Pg 0.16014
# does so on purpose, for old PostgreSQL servers). Any other value, such as text with an offset, keeps the field's own
# kind. On Oracle, parse_timestamptz() keeps the offset, and Exasol's parser takes no offsets.
sub _local_parse_kind {
    my $class = shift;
    my ($kind, $local, $value) = @_;
    return $kind unless $local;
    return 'timestamp' if !ref($value) && $value =~ m/^\d{4}-\d\d-\d\d[ T]\d\d:\d\d(?::\d\d(?:\.\d+)?)?(?:\s+BC)?\z/;
    return $kind;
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

    my ($parser, $extra, $kind, $local, $parse_kind, $zone);
    if ($field && $conn) {
        ($parser, undef, $kind, $local) = $class->_facts($field, $conn);
        ($extra, $parse_kind, $zone) = ($conn->datetime_parsers, $class->_local_parse_kind($kind, $local, $value), $class->_zone($kind, $conn));
    }
    else {
        # parse_timestamptz() keeps a given offset. When the text has no offset, DateTime::Format::Pg 0.16014 returns a
        # floating time inside the 32-bit time_t range (late 1901 to early 2038), and on purpose a UTC time outside it.
        $kind       = !ref($value) && $value =~ m/^\d{4}-\d\d-\d\d\z/ ? 'date' : 'timestamp';
        $parse_kind = $kind eq 'date'                                 ? 'date' : 'timestamptz';
        ($parser, $extra) = ('DateTime::Format::Pg', []);
    }

    my $dt = $class->is_inflated($value) ? $value : $class->_try_parse($parser, $extra, $parse_kind, $value, $zone, $field) // return;
    $dt = $dt->clone->set_time_zone($zone) if defined($zone) && $dt->time_zone->is_floating;
    return ($dt, $kind);
}

# Keyed by field record: [$dialect, $parser, $formatter, $kind, $local]. $local is true when the database takes and
# returns an instant as a wall clock of the session zone, with no offset (TIMESTAMP WITH LOCAL TIME ZONE).
# _local_parse_kind() decides how to parse such text.
fieldhash my %FACTS;

sub _facts {
    my $class = shift;
    my ($field, $conn) = @_;

    my $dialect = $conn->dialect;
    my $facts   = $FACTS{$field};
    return @{$facts}[1 .. 4] if $facts && $facts->[0] == $dialect;

    my ($parser, $formatter) = $dialect->datetime_format;
    # A field record made by hand, or in a map saved by an older version, has no time entry.
    my $db_type = $field->{db_type} // $field->{type};
    my $kind    = $field->{time}    // (defined($db_type) ? $dialect->_time_fact($db_type) : undef) // '';
    my $local   = $kind eq 'timestamptz_local' ? 1 : 0;
    # Any other column holds the text of a plain timestamp.
    $kind = $local ? 'timestamptz' : 'timestamp' unless $kind eq 'date' || $kind eq 'timestamptz';
    $FACTS{$field} = [$dialect, $parser, $formatter, $kind, $local];
    return @{$FACTS{$field}}[1 .. 4];
}

sub _zone {
    my $class = shift;
    my ($kind, $conn) = @_;
    return $kind eq 'timestamptz' ? $conn->time_zone : undef;
}

my %LOADED;

# Loading DateTime and the format classes up front would slow every program that never reads or writes a date. So
# each class loads the first time a value is parsed or formatted. Building the map or fetching rows does not load them,
# since values inflate lazily. A class that can already parse or format, such as one defined in a script, is not loaded
# from a file.
sub _load_datetime {
    my $class = shift;
    local $@;
    require DateTime;
    require DateTime::Format::ISO8601;
    $LOADED{$_} //= ($_->can('parse_datetime') || $_->can('format_datetime')) ? 1 : load_class("The datetime class '$_'", $_) for grep { defined } @_;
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

    $class->_load_datetime($parser) unless $LOADED{$parser};
    local $@;
    my $method = $parser->can("parse_$kind") ? "parse_$kind" : 'parse_datetime';

    # If a parser dies or returns undef, the text is not in its format, so the next parser is tried.
    my $dt = eval { $parser->$method($raw) };
    for my $next ('DateTime::Format::ISO8601', @$extra) {
        last if defined $dt;
        $dt = eval { ref($next) eq 'CODE' ? $next->($raw) : $next->parse_datetime($raw) };
    }
    return undef unless defined $dt;

    croak "A datetime parser returned '$dt' for '$raw'" . $class->_for_field($field) . ", not a DateTime" unless blessed($dt) && $dt->isa('DateTime');
    $dt->set_time_zone($zone) if defined($zone) && $dt->time_zone->is_floating;
    return $dt;
}

sub _format {
    my $class = shift;
    my ($formatter, $kind, $dt, $zone, $local) = @_;

    $dt = $dt->clone;
    $dt->set_time_zone($zone) if defined($zone) && ($local || $dt->time_zone->is_floating);
    $kind = 'timestamp'       if $local;
    return DBIx::QuickORM::Type::DateTime::Lazy->_text($dt, $kind, ' ') unless $formatter;

    $class->_load_datetime($formatter);
    my $method = "format_$kind";
    return $formatter->$method($dt) if $formatter->can($method);
    $dt->set_time_zone($zone)       if $kind eq 'timestamptz';
    return $formatter->format_datetime($dt);
}

no Importer;    # imported functions are not methods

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
