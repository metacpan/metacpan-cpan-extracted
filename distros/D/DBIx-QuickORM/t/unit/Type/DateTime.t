# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::TypeMapper;
use DBIx::QuickORM::Test::SQLite;

use DBI;
use DateTime;
use DateTime::Format::Strptime;
use DBIx::QuickORM;
use DBIx::QuickORM::Type::DateTime;
use DBIx::QuickORM::Dialect;

my $T = 'DBIx::QuickORM::Type::DateTime';

my %DATE = (affinity => 'string', type => 'date');
my %TS   = (affinity => 'string', type => 'timestamp');
my %TZ   = (affinity => 'string', type => 'timestamptz');

sub conn {
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $dbh->do("CREATE TABLE events (id INTEGER PRIMARY KEY, day DATE, at DATETIME, at_tz TIMESTAMP WITH TIME ZONE, t TIME, n INTERVAL)");
    return DBIx::QuickORM->new(dbh => $dbh, row_class => undef, time_zone => 'Asia/Kolkata', @_);
}

subtest claims => sub {
    my $map = conn()->db_map;
    is($map->field(events  => $_)->{orm_type}, $T, "'$_' is autotyped") for qw/day at at_tz/;
    ok(!$map->field(events => $_)->{orm_type}, "'$_' is not")           for qw/t n/;

    my $D = DBIx::QuickORM::Dialect->for_name('sqlite');
    ok(takes($T, $D, 'at', {type => $_}), "'$_' is claimed") for 'date', 'datetime', 'timestamp', 'timestamptz', 'timestamp with time zone', 'timestamp without time zone';
    is(warnings { ok(!takes($T, $D, 'at', {}), "A record with no type is not") }, [], "and gives no warnings");

    for my $name (qw/postgresql mysql mariadb sqlite duckdb oracle sqlserver firebird exasol/) {
        my $dialect = DBIx::QuickORM::Dialect->for_name($name);
        my @dates   = grep { ($dialect->type_facts($_)->{time} // 'time') ne 'time' } sort keys %{$dialect->type_info->{db_types}};
        is([grep { !takes($T, $dialect, 'at', $_) } @dates], [], "Every date and timestamp type of $name is claimed");
    }
};

package My::Dialect::Stamps {
    use parent 'DBIx::QuickORM::Dialect::SQLite';
    my %TYPES = (
        smalldatetime                    => {alias_of => 'datetime'},
        'timestamp with time zone'       => {category => 'time', affinity => 'string', time => 'timestamptz'},
        'timestamp with local time zone' => {category => 'time', affinity => 'string', time => 'timestamptz_local'},
        zoned                            => {alias_of => 'timestamp with time zone'},
        wallzone                         => {alias_of => 'timestamp with local time zone'},
    );

    sub db_type_map {
        my $map = $_[0]->SUPER::db_type_map;
        return {%$map, db_types => {%{$map->{db_types}}, %TYPES}};
    }
}

subtest dialect_types => sub {
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $dbh->do("CREATE TABLE stamps (id INTEGER PRIMARY KEY, small SMALLDATETIME, z ZONED, w WALLZONE, other STAMPY)");

    my $orm = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, time_zone => 'Asia/Kolkata', dialect => 'My::Dialect::Stamps');
    my $map = $orm->db_map;
    is($map->field(stamps  => $_)->{orm_type}, $T, "The dialect's '$_' type is claimed by DateTime") for qw/small z w/;
    ok(!$map->field(stamps => 'other')->{orm_type}, "A type the dialect does not list is not");

    my $conn = $orm->connection;
    is($T->inflate('2024-02-03 04:05:06',       $map->field(stamps => 'small'), $conn)->('kind'),         'timestamp', "The dialect's timestamp type");
    is($T->inflate('2024-02-03 04:05:06+02:00', $map->field(stamps => 'z'),     $conn)->datetime->offset, 7200,        "The dialect's timestamptz type keeps an offset");
    is($T->deflate(DateTime->new(year => 2024, month => 2, day => 3, time_zone => 'UTC'), $map->field(stamps => 'w'), $conn), '2024-02-03 05:30:00', "The dialect's local time zone type is written in the session zone, with no offset");

    my $plain = DBIx::QuickORM->new(dbh => $dbh, row_class => undef);
    ok(!$plain->db_map->field(stamps => $_)->{orm_type}, "Without the dialect, '$_' is not claimed") for qw/small z w/;
};

subtest formats => sub {
    my $dt0 = DateTime->new(year => 2024, month => 2, day => 3, hour => 4, nanosecond => 5_000_000, time_zone => '+05:30');
    is($T->_format(undef, 'timestamptz', $dt0, 'UTC'), '2024-02-03 04:00:00.005+05:30', "An undef formatter means the type's own form, keeping the colon");

    my $dt = $T->_parse('DateTime::Format::Pg', [], 'timestamp', '2024-02-03T04:05:06.0123', 'UTC');
    is([$dt->ymd, $dt->hms, $dt->nanosecond, $dt->time_zone->name], ['2024-02-03', '04:05:06', 12300000, 'UTC'], "A value without a zone is put in the given zone");
    ok($T->_parse('DateTime::Format::Pg', [], 'timestamp',   '2024-02-03 04:05:06',       undef)->time_zone->is_floating, "and stays floating without one");
    is($T->_parse('DateTime::Format::Pg', [], 'timestamptz', '2024-02-03 04:05:06+05:30', 'UTC')->offset, 19800, "An offset is kept");

    my $my = $T->_parse('DateTime::Format::MySQL', [], 'timestamptz', '2024-02-03 04:05:06.25', '+05:30');
    is([$my->nanosecond, $my->offset], [250_000_000, 19800], "A parser without the kind's method uses parse_datetime");
    is($T->_format('DateTime::Format::MySQL', 'timestamp', $my, '+05:30'), '2024-02-03 04:05:06.250000', "and a formatter format_datetime");
    is($T->_format('DateTime::Format::MySQL', 'date',      $my, '+05:30'), '2024-02-03',                 "but a date stays a date");

    my $utc = DateTime->new(year => 2024, month => 2, day => 3, hour => 22, time_zone => 'UTC');
    is($T->_format('DateTime::Format::MySQL', 'timestamptz', $utc, '+05:30'), '2024-02-04 03:30:00', "A formatter that writes no offset gets a timestamp with time zone in the session zone");
    is($T->_format(undef, 'timestamptz', $utc, '+05:30', 1), '2024-02-04 03:30:00', "A local time zone instant is written in the session zone, with no offset");
};

subtest convert => sub {
    my $conn = conn()->connection;
    my $dt   = DateTime->new(year => 2024, month => 2, day => 3, hour => 22, minute => 5, second => 6, nanosecond => 500_000_000, time_zone => 'UTC');

    is($T->deflate($dt, \%TS,   $conn), '2024-02-03 22:05:06.5',       "A timestamp is written as its own wall clock, whatever its zone");
    is($T->deflate($dt, \%DATE, $conn), '2024-02-03',                  "A date keeps its own date");
    is($T->deflate($dt, \%TZ,   $conn), '2024-02-03 22:05:06.5+00:00', "A timestamp with time zone keeps its offset, with a colon");

    my $floating = DateTime->new(year => 2024, month => 2, day => 3, hour => 4);
    is($T->deflate($floating, \%TZ, $conn), '2024-02-03 04:00:00+05:30', "A floating DateTime is taken to be in the ORM's zone");

    my $lazy = $T->inflate('2024-02-04 03:35:06.5', \%TS, $conn);
    isa_ok($lazy, ['DBIx::QuickORM::Type::DateTime::Lazy'], "inflate gives a lazy DateTime");
    is("$lazy", '2024-02-04T03:35:06.5', "which stringifies to ISO 8601");
    my $ref = $lazy->datetime_ref;
    is([$ref->ymd, $ref->hms], ['2024-02-04', '03:35:06'], "and holds the stored wall clock");
    ok($ref->time_zone->is_floating, "floating, in no zone");
    is($T->deflate($lazy, \%DATE, $conn), '2024-02-04', "A lazy value deflates like a DateTime");
    ok($T->inflate('2024-02-04', \%DATE, $conn)->datetime_ref->time_zone->is_floating, "A date is floating too");

    my $tz = $T->inflate('2024-02-03 04:05:06-0700', \%TZ, $conn);
    is($tz->datetime_ref->offset, -25200, "A value with an offset keeps it");

    ok($T->is_inflated($dt),                "A DateTime is inflated");
    ok($T->is_inflated($lazy),              "and so is a lazy one");
    ok(!$T->is_inflated('2024-02-03'),      "a string is not");
    ok($T->inflated_is_immutable_for_cache, "Lazy values change only by copy, so rows hand out the cached value");
    like(dies { $T->deflate('2024-02-03', \%DATE, $conn) }, qr/^Expected a DateTime object, got '2024-02-03'/, "Deflating anything else croaks");
};

subtest canonical_key_value => sub {
    my $conn = conn()->connection;                                     # SQLite, in Asia/Kolkata
    my $key  = sub { $T->canonical_key_value($_[0], $_[1], $conn) };

    my $utc = DateTime->new(year => 2024, month => 2, day => 3, hour => 22, minute => 5, second => 6, nanosecond => 120_000_000, time_zone => 'UTC');
    is($key->($utc,                                                                                                               \%TZ), '2024-02-03T22:05:06.120000000Z', "A timestamp with time zone is its UTC instant, nine fraction digits");
    is($key->('2024-02-04 03:35:06.12+05:30',                                                                                     \%TZ), '2024-02-03T22:05:06.120000000Z', "from text in another offset too");
    is($key->('2024-02-03 22:05:06.120000000+0000',                                                                               \%TZ), '2024-02-03T22:05:06.120000000Z', "and from what deflate gives");
    is($key->(DateTime->new(year => 2024, month => 2, day => 4, hour => 3, minute => 35, second => 6, nanosecond => 120_000_000), \%TZ), '2024-02-03T22:05:06.120000000Z', "A floating DateTime is in the ORM's zone");
    is($key->('2024-02-04 03:35:06.12',                                                                                           \%TZ), '2024-02-03T22:05:06.120000000Z', "and so is text without an offset");

    is($key->($utc,                                               \%TS), '2024-02-03T22:05:06.120000000', "A timestamp is its own wall clock, whatever its zone, as deflate writes it");
    is($key->('2024-02-03 22:05:06.12',                           \%TS), '2024-02-03T22:05:06.120000000', "as text");
    is($key->($T->inflate('2024-02-03 22:05:06.12', \%TS, $conn), \%TS), '2024-02-03T22:05:06.120000000', "and as a lazy value");
    is($key->($utc->clone->set_time_zone('-0700'),                \%TS), '2024-02-03T15:05:06.120000000', "Another offset is another wall clock, so another key");

    is($key->($utc,         \%DATE), '2024-02-03', "A date is its own date");
    is($key->('2024-02-03', \%DATE), '2024-02-03', "as text too");

    # Local times the zone skips keep their wall clock rather than croak.
    my $ny = conn(time_zone => 'America/New_York')->connection;
    is($T->canonical_key_value('2024-03-10 02:30:00',                                                       \%TS, $ny), '2024-03-10T02:30:00.000000000', "A timestamp in a daylight saving gap keeps its wall clock");    # banned-words-ok
    is($T->canonical_key_value(DateTime->new(year => 2024, month => 3, day => 10, hour => 2, minute => 30), \%TS, $ny), '2024-03-10T02:30:00.000000000', "as a floating DateTime too");
    my $sp = conn(time_zone => 'America/Sao_Paulo')->connection;
    is($T->canonical_key_value('2018-11-04', \%DATE, $sp), '2018-11-04', "A date whose midnight the zone skips keeps its date");
};

subtest parsers => sub {
    my $orm = conn();
    my $dbh = $orm->connection->dbh;
    $dbh->do("CREATE TABLE stamps (stamp DATETIME PRIMARY KEY, name TEXT)");
    $dbh->do("INSERT INTO stamps (stamp, name) VALUES ('2024-02-03T04:05:06Z', 'iso')");
    $orm = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, time_zone => 'Asia/Kolkata');

    my $row = $orm->handle('stamps')->find('2024-02-03T04:05:06Z');
    my $at  = $T->inflate($row->{stamp}, $orm->db_map->field(stamps => 'stamp'), $orm->connection)->datetime_ref;
    is([$at->ymd, $at->hms, $at->offset], ['2024-02-03', '04:05:06', 0], "ISO text the dialect's parser cannot read is read by DateTime::Format::ISO8601");
    my $utc = DateTime->new(year => 2024, month => 2, day => 3, hour => 4, minute => 5, second => 6, time_zone => 'UTC');
    ref_is($orm->refresh_row(stamps => {stamp => $utc}, db => 0), $row, "and keyed by it: a DateTime finds the cached row");

    my @seen;
    my $custom = conn(
        datetime_parsers => [
            sub { push @seen => 'die';   die "not mine\n" },
            sub { push @seen => 'undef'; undef },
            DateTime::Format::Strptime->new(pattern => '%d/%m/%Y %H:%M', on_error => 'undef'),
            sub { push @seen => 'late'; DateTime->now },
        ],
    )->connection;
    my $lazy = $T->inflate('03/02/2024 04:05', \%TS, $custom)->datetime_ref;
    is([$lazy->ymd, $lazy->hms], ['2024-02-03', '04:05:00'], "A Strptime object reads its pattern");
    is(\@seen,                   ['die',        'undef'],    "after parsers that die or return undef, and the first DateTime wins");
    is($T->canonical_key_value('03/02/2024 04:05', \%TS, $custom), '2024-02-03T04:05:00.000000000', "Keys use the same parsers");

    my $epoch = conn(datetime_parsers => [sub { $_[0] =~ m/^\d+\z/ ? DateTime->from_epoch(epoch => $_[0]) : undef }])->connection;
    is($T->inflate('86400', \%TS, $epoch)->datetime_ref->ymd, '1970-01-02', "A code reference parses too");

    my $bad = conn(datetime_parsers => [sub { 'not a date' }])->connection;
    like(dies { $T->inflate('soon', \%TS, $bad)->datetime_ref }, qr/^A datetime parser returned 'not a date' for 'soon', not a DateTime/, "A parser returning something else croaks");
    like(
        dies { $T->inflate('soon', \%TS, conn()->connection)->datetime_ref },
        qr/^Cannot parse 'soon' as a timestamp\. Add a parser that reads it to 'datetime_parsers', or leave the field untyped with types => \{\$table => \{\$field => undef\}\}/,
        "Text no parser reads croaks naming the ways out, when the value is first used"
    );
    like(dies { $T->inflate('soon', {%TS, table => 'events', name => 'at'}, conn()->connection)->datetime_ref }, qr/^Cannot parse 'soon' as a timestamp for events\.at\./, "and the field, when its record names it");
    ok(lives { ok($T->is_inflated($T->inflate('soon', \%TS, conn()->connection)), "A lazy value over unparseable text is inflated") }, "and answering does not parse it");
    like(dies { $T->deflate('soon', {%TS, table => 'events', name => 'at'}, conn()->connection) }, qr/^Expected a DateTime object for events\.at, got 'soon'/, "Deflating names the field too");

    $@ = 'kept';
    $T->_parse('DateTime::Format::Pg', [], 'timestamp', '2024-02-03T04:05:06Z', undef);
    is($@, 'kept', "A parser that fails on the way to the one that reads the text leaves \$@ alone");
};

subtest postgresql_format => sub {
    my $dt = $T->_parse('DateTime::Format::Pg', [], 'timestamptz', '2024-02-03 04:05:06.25+05:30', 'UTC');
    is($T->_format('DateTime::Format::Pg', 'timestamptz', $dt, 'UTC'), '2024-02-03 04:05:06.250000000+0530', "DateTime::Format::Pg formats a timestamp with time zone with its offset");
    is($T->_format('DateTime::Format::Pg', 'timestamp',   $dt, undef), '2024-02-03 04:05:06.250000000',      "and a timestamp without one as its wall clock");
};

subtest through_the_orm => sub {
    my $orm = conn();
    my $dt  = DateTime->new(year => 2024, month => 2, day => 3, hour => 4, minute => 5, second => 6, time_zone => 'Asia/Kolkata');
    $orm->insert(events => {id => 1, at => $dt, day => '2024-01-01', t => '10:00:00'});
    is([$orm->connection->dbh->selectrow_array('SELECT at, day, t FROM events')], ['2024-02-03 04:05:06', '2024-01-01', '10:00:00'], "A DateTime is deflated; strings and time fields are sent as given");
};

subtest loaded_on_first_use => sub {
    skip_all "Passing a program to a child perl is not portable to Windows" if $^O eq 'MSWin32';

    # A fresh perl, since this test loaded DateTime itself.
    my $child = <<'EOT';
use DBI;
use DBIx::QuickORM;
my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
$dbh->do("CREATE TABLE events (id INTEGER PRIMARY KEY, at DATETIME)");
$dbh->do("INSERT INTO events (id, at) VALUES (1, '2024-02-03 04:05:06')");
my $orm = DBIx::QuickORM->new(dbh => $dbh);
print "type: ", $orm->db_map->field(events => 'at')->{orm_type}, "\n";
print "built: ", ($INC{'DateTime.pm'} ? 1 : 0), "\n";
my $at = $orm->find(events => 1)->field('at');
print "read: ", ($INC{'DateTime.pm'} ? 1 : 0), "\n";
$@ = 'kept';
print "year: ", $at->datetime_ref->year, "\n";
print "used: ", ($INC{'DateTime.pm'} ? 1 : 0), "\n";
print "mysql: ", ($INC{'DateTime/Format/MySQL.pm'} ? 1 : 0), "\n";
print "error: $@\n";
EOT
    open(my $fh, '-|', $^X, (map { "-I$_" } grep { !ref } @INC), '-e', $child) or die "Could not run perl: $!";
    my %got = map { m/^(\w+): (.*)$/ ? ($1 => $2) : () } <$fh>;
    close($fh);

    is(
        \%got,
        {type => $T, built => 0, read => 0, year => 2024, used => 1, mysql => 0, error => 'kept'},
        "A build with the DateTime type, and reading a field of it, do not load DateTime. Using the value does, leaving \$\@ alone, and loads only the dialect's parser",
    );
};

subtest inline_classes => sub {
    # Classes with no .pm of their own, as a script or a test file defines them.
    my $fmt = mock 'My::Inline::Formatter' => (add => [format_datetime => sub { 'formatted' }]);
    my $par = mock 'My::Inline::Parser'    => (add => [parse_datetime  => sub { DateTime->new(year => 2001) }]);

    is($T->_format('My::Inline::Formatter', 'timestamp', DateTime->now, undef, 0), 'formatted', "A formatter class defined inline is used without loading a file");
    is($T->_parse('My::Inline::Parser', [], 'timestamp', 'anything', undef)->year, 2001,        "and so is a parser class");
    like(dies { $T->_format('My::Not::Defined', 'timestamp', DateTime->now, undef, 0) }, qr/The datetime class 'My::Not::Defined' could not be loaded/, "A class that is not defined is still loaded, and croaks when missing");
};

subtest hand_built_lazy => sub {
    skip_all "Passing a program to a child perl is not portable to Windows" if $^O eq 'MSWin32';

    # A fresh perl, since this test loaded DateTime itself.
    my $child = <<'EOT';
use DBIx::QuickORM::Type::DateTime::Lazy;
my $at = DBIx::QuickORM::Type::DateTime::Lazy->new(sub { DateTime->new(year => 2024, month => 2, day => 3) }, 'date');
print "built: ", ($INC{'DateTime.pm'} ? 1 : 0), "\n";
$@ = 'kept';
print "year: ", $at->datetime_ref->year, "\n";
print "error: $@\n";
EOT
    open(my $fh, '-|', $^X, (map { "-I$_" } grep { !ref } @INC), '-e', $child) or die "Could not run perl: $!";
    my %got = map { m/^(\w+): (.*)$/ ? ($1 => $2) : () } <$fh>;
    close($fh);

    is(\%got, {built => 0, year => 2024, error => 'kept'}, "A builder may call DateTime->new without loading DateTime, which loads on first use, leaving \$@ alone");
};

subtest TO_JSON => sub {
    my $conn = conn()->connection;    # time_zone Asia/Kolkata

    my $sent = $T->deflate(DateTime->new(year => 2024, month => 2, day => 3, time_zone => '+02:00'), \%TZ, $conn);

    is($T->TO_JSON(\%DATE, $conn, '2024-02-03'),                  '2024-02-03',                 "A date is YYYY-MM-DD");
    is($T->TO_JSON(\%TS,   $conn, '2024-02-03 04:05:06'),         '2024-02-03T04:05:06',        "A timestamp with no zone is its wall clock, with no suffix");
    is($T->TO_JSON(\%TS,   $conn, '2024-02-03 04:05:06.000001'),  '2024-02-03T04:05:06.000001', "with fractional seconds when there are any");
    is($T->TO_JSON(\%TS,   $conn, '2024-02-03T04:05:06Z'),        '2024-02-03T04:05:06Z',       "A timestamp stored with a zone ends in Z");
    is($T->TO_JSON(\%TZ,   $conn, '2024-02-03 04:05:06+05:30'),   '2024-02-02T22:35:06Z',       "A timestamp with time zone is the UTC instant");
    is($T->TO_JSON(\%TZ,   $conn, '2024-02-03 04:05:06.5-07:00'), '2024-02-03T11:05:06.5Z',     "converted to UTC, keeping fractional seconds");
    is($T->TO_JSON(\%TZ,   $conn, '2024-02-03 04:05:06'),         '2024-02-02T22:35:06Z',       "read in the ORM's time_zone when the text has no offset");
    is($T->TO_JSON(\%TZ,   $conn, $sent),                         '2024-02-02T22:00:00Z',       "A deflated DateTime too, as it is in row data before it is written");

    my $orm = conn();
    $orm->connection->dbh->do(q{INSERT INTO events (id, day, at, at_tz) VALUES (1, '2024-02-03', '2024-02-03T04:05:06Z', '2024-02-03 04:05:06+05:30')});
    is($orm->handle('events')->row_class('DBIx::QuickORM::Row')->fields([qw/id day at at_tz/])->only->TO_JSON, {id => 1, day => '2024-02-03', at => '2024-02-03T04:05:06Z', at_tz => '2024-02-02T22:35:06Z'}, "TO_JSON() on a row returns each value with a zone in UTC");
};

subtest local_time_zone => sub {
    my $dialect = DBIx::QuickORM::Dialect->for_name('oracle');
    my $conn    = mock {} => (add => [dialect => sub { $dialect }, time_zone => sub { 'Asia/Tokyo' }, datetime_parsers => sub { [] }]);
    my %LTZ     = (affinity => 'string', type => 'timestamp with local time zone');

    # DateTime::Format::Pg reads offset-less text as UTC, not floating, outside 1901 to 2038.
    for my $year (2026, 2050, 1850) {
        my $utc = DateTime->new(year => $year, month => 3, day => 4, hour => 5, minute => 6, second => 7, time_zone => 'Asia/Tokyo')->set_time_zone('UTC');
        my $dt  = $T->inflate("$year-03-04 05:06:07", \%LTZ, $conn)->datetime;
        is([$dt->hour, $dt->time_zone->name, $dt->epoch],                 [5, 'Asia/Tokyo', $utc->epoch], "$year: the wall clock is read in the session zone");
        is($T->canonical_key_value("$year-03-04 05:06:07", \%LTZ, $conn), $utc->iso8601 . '.000000000Z',  "$year: the key is its UTC instant");
        is($T->TO_JSON(\%LTZ, $conn, "$year-03-04 05:06:07"),             $utc->iso8601 . 'Z',            "$year: TO_JSON() gives its UTC instant");
    }

    is($T->inflate('2050-03-04 05:06:07', \%LTZ, $conn)->('kind'), 'timestamptz', "The lazy value is a timestamp with time zone");

    my $bc = DateTime->new(year => -1849, month => 3, day => 4, hour => 5, minute => 6, second => 7, time_zone => 'Asia/Tokyo')->set_time_zone('UTC');
    is($T->inflate('1850-03-04 05:06:07 BC', \%LTZ, $conn)->datetime->epoch, $bc->epoch, "A BC wall clock is read in the session zone");

    # Text given with an offset keeps it.
    is($T->inflate('2026-03-04 05:06:07+02', \%LTZ, $conn)->datetime->epoch,      DateTime->new(year => 2026, month => 3, day => 4, hour => 3, minute => 6, second => 7, time_zone => 'UTC')->epoch, "A given offset is kept by inflate()");
    is($T->canonical_key_value('2026-03-04 05:06:07.123+05:30:00', \%LTZ, $conn), '2026-03-03T23:36:07.123000000Z',                                                                                  "An offset with seconds is kept too");
    is($T->canonical_key_value('2026-03-04 05:06:07+02', \%LTZ, $conn),           '2026-03-04T03:06:07.000000000Z',                                                                                  "A given offset is kept for the key");
    is($T->TO_JSON(\%LTZ, $conn, '2026-03-04 05:06:07+02'),                       '2026-03-04T03:06:07Z',                                                                                            "A given offset is kept by TO_JSON()");
};

subtest TO_JSON_without_context => sub {
    my $conn = conn()->connection;    # time_zone Asia/Kolkata

    is($T->TO_JSON('2024-02-03 04:05:06+05:30'),                     '2024-02-02T22:35:06Z',        "Text with an offset is the UTC instant");
    is($T->TO_JSON('2024-02-03T04:05:06Z'),                          '2024-02-03T04:05:06Z',        "in ISO 8601 form too");
    is($T->TO_JSON('2024-02-03 04:05:06.000001-07:00'),              '2024-02-03T11:05:06.000001Z', "keeping its fraction");
    is($T->TO_JSON('2024-02-03 04:05:06'),                           '2024-02-03T04:05:06',         "Text with no offset is its wall clock");
    is($T->TO_JSON('2024-02-03'),                                    '2024-02-03',                  "A date stays a date");
    is($T->TO_JSON('June 1st'),                                      'June 1st',                    "Text that does not parse is returned unchanged");
    is($T->TO_JSON(\%TS, $conn, 'June 1st'),                         'June 1st',                    "with the field and connection too");
    is($T->TO_JSON($T->inflate('2024-02-03', \%DATE, $conn)),        '2024-02-03',                  "A lazy value is formatted according to its own kind");
    is($T->TO_JSON($T->inflate('2024-02-03 04:05:06', \%TZ, $conn)), '2024-02-02T22:35:06Z',        "and a timestamp with time zone becomes the UTC instant");

    ok(no_warnings { is($T->TO_JSON(undef), undef, "undef is returned unchanged") }, "with no warning");

    my $zoned    = DateTime->new(year => 2024, month => 2, day => 3, hour => 4, nanosecond => 5_000_000, time_zone => '+05:30');
    my $floating = DateTime->new(year => 2024, month => 2, day => 3, hour => 4);
    is($T->TO_JSON($zoned),                 '2024-02-02T22:30:00.005Z', "A DateTime with a zone is the UTC instant");
    is($T->TO_JSON($floating),              '2024-02-03T04:00:00',      "A floating DateTime is its wall clock");
    is($T->TO_JSON(\%DATE, $conn, $zoned),  '2024-02-03',               "For a date field, a DateTime is returned as its date");
    is($T->TO_JSON(\%TZ, $conn, $floating), '2024-02-02T22:30:00Z',     "For a timestamp with time zone field, a floating DateTime is read in the ORM's zone");
    ok($floating->time_zone->is_floating, "without changing it");
};

subtest deflate_infinite => sub {
    my $conn = conn()->connection;
    for my $field (\%DATE, \%TS, \%TZ) {
        my $kind = $field->{type};
        is($T->deflate(DateTime::Infinite::Future->new,         $field, $conn), 'infinity',  "An infinite future $kind is written as 'infinity'");
        is($T->deflate(DateTime::Infinite::Past->new,           $field, $conn), '-infinity', "and an infinite past $kind as '-infinity'");
        is($T->deflate($T->inflate('-infinity', $field, $conn), $field, $conn), '-infinity', "A lazy infinite $kind is written as it was read");
    }
};

subtest TO_JSON_infinite => sub {
    my $conn = conn()->connection;

    for my $field (\%DATE, \%TS, \%TZ) {
        my $kind = $field->{type};
        is($T->TO_JSON($field, $conn, 'infinity'),                      'infinity',  "Text 'infinity' in a $kind field is 'infinity'");
        is($T->TO_JSON($field, $conn, '-infinity'),                     '-infinity', "Text '-infinity' in a $kind field is '-infinity'");
        is($T->TO_JSON($field, $conn, DateTime::Infinite::Future->new), 'infinity',  "An infinite future DateTime in a $kind field is 'infinity'");
        is($T->TO_JSON($field, $conn, DateTime::Infinite::Past->new),   '-infinity', "An infinite past DateTime in a $kind field is '-infinity'");
        is($T->TO_JSON($T->inflate('infinity', $field, $conn)),         'infinity',  "A lazy infinite future $kind is 'infinity'");
        is($T->TO_JSON($T->inflate('-infinity', $field, $conn)),        '-infinity', "A lazy infinite past $kind is '-infinity'");
    }

    is($T->TO_JSON('infinity'),                      'infinity',  "Text 'infinity' without the field and connection is 'infinity'");
    is($T->TO_JSON('-infinity'),                     '-infinity', "Text '-infinity' without the field and connection is '-infinity'");
    is($T->TO_JSON(DateTime::Infinite::Future->new), 'infinity',  "An infinite future DateTime alone is 'infinity'");
    is($T->TO_JSON(DateTime::Infinite::Past->new),   '-infinity', "An infinite past DateTime alone is '-infinity'");
};

subtest column_types => sub {
    my %d = map {
        $_ => do { require "DBIx/QuickORM/Dialect/$_.pm"; "DBIx::QuickORM::Dialect::$_"->new(server_version => $_ eq 'MariaDB' ? 10_007_000 : $_ eq 'PostgreSQL' ? 170000 : 1) }
    } qw/PostgreSQL MySQL MariaDB SQLite DuckDB/;
    my $column = sub { column_for($T, @_) };
    is({map { $_ => $column->($d{$_}) } keys %d}, {PostgreSQL => 'timestamptz', MySQL => 'datetime(6)', MariaDB => 'datetime(6)', SQLite => 'datetime', DuckDB => 'timestamptz'}, "The column type for each backend");
};

# Test origin: AI
subtest validate_raw => sub {
    my $conn = conn()->connection;
    my $dt   = DateTime->new(year => 2024, month => 2, day => 3, hour => 22, time_zone => 'UTC');
    for my $field (\%DATE, \%TS, \%TZ) {
        ok($T->validate_raw($T->deflate($dt, $field, $conn), field => $field, connection => $conn), "What deflate() writes for a $field->{type} fits");
    }
    ok(!$T->validate_raw('June 1st', field => \%TS, connection => $conn), "Other text does not");
    ok(!$T->validate_raw($dt,        field => \%TS, connection => $conn), "nor does a reference");
};

done_testing;
