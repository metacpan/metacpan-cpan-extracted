# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::SQLite;
use DBIx::QuickORM::Test::TypeMapper;

use DBI;
use DBIx::QuickORM;
use DBIx::QuickORM::Type::UUID;
use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Value qw/sql/;

my $T    = 'DBIx::QuickORM::Type::UUID';
my $UUID = '0190a6e8-1d2c-7c3b-9f00-123456789abc';
my $BIN  = pack('H*', '0190a6e81d2c7c3b9f00123456789abc');

my %TEXT   = (affinity => 'string');
my %BINARY = (affinity => 'binary', size => 16);

subtest claims => sub {
    my @claims = (
        [postgresql => 'uuid', 1], [mariadb => 'uuid', 1],    [sqlserver => 'uniqueidentifier', 1],
        [mysql => 'binary', 0],    [firebird => 'binary', 0], [oracle => 'varchar2', 0], [exasol => 'hashtype', 0],
    );
    for (@claims) {
        my ($name, $type, $claimed) = @$_;
        is(takes($T, DBIx::QuickORM::Dialect->for_name($name), 'id', {type => $type}), $claimed, "$name: a '$type' field is " . ($claimed ? '' : 'not ') . "claimed by its type");
    }
    my $D = DBIx::QuickORM::Dialect->for_name('sqlite');
    ok(takes($T,  $D, 'id', {type => 'uuid'}),             "A uuid field is claimed on any database");
    ok(!takes($T, $D, 'id', {type => 'uniqueidentifier'}), "but uniqueidentifier only on SQL Server");
    ok(takes($T,  $D, $_,   \%TEXT), "'$_' matches by name") for qw/uuid owner_uuid uuid_owner a_uuid_b USER_UUID/;
    ok(!takes($T, $D, $_,   \%TEXT), "'$_' does not")        for qw/uuids xuuid myuuid id/;

    ok(takes($T,  $D, 'owner_uuid', {affinity => 'string', size => 36}), "A string sized for one");
    ok(takes($T,  $D, 'owner_uuid', \%BINARY),                           "16 bytes");
    ok(takes($T,  $D, 'owner_uuid', {affinity => 'binary'}),             "Binary with no size");
    ok(!takes($T, $D, 'uuid_count', {affinity => 'numeric'}),            "uuid_count int is not a UUID");
    ok(!takes($T, $D, 'owner_uuid', {affinity => 'string', size => 10}), "nor is a string too short");
    ok(!takes($T, $D, 'owner_uuid', {affinity => 'binary', size => 32}), "or binary of another size");
    ok(!takes($T, $D, 'owner_uuid', {affinity => 'boolean'}),            "or a boolean");
};

subtest convert => sub {
    is($T->deflate($UUID, \%BINARY),     $BIN,  "A binary field stores 16 bytes");
    is($T->inflate($BIN, \%BINARY),      $UUID, "which inflate to the lowercase string");
    is($T->deflate(uc($UUID), \%BINARY), $BIN,  "Upper case deflates too");

    is($T->deflate($UUID, \%TEXT),    $UUID, "A text field stores the string");
    is($T->deflate(uc $UUID, \%TEXT), $UUID, "in lower case");
    is($T->text_form(uc $UUID),       $UUID, "through text_form()");
    is($T->inflate($UUID, \%TEXT),    $UUID, "and reads it as stored");
    ok($T->inflate_is_identity(\%TEXT),    "so inflate is the identity for a text field");
    ok(!$T->inflate_is_identity(\%BINARY), "but not for a binary one");

    my %UNIQUE = (type => 'uniqueidentifier', affinity => 'string');
    is($T->inflate(uc $UUID, \%UNIQUE), uc $UUID, "A uniqueidentifier, which SQL Server returns in upper case, reads as sent");
    ok($T->inflate_is_identity(\%UNIQUE), "so inflate is the identity for one");

    ok($T->is_inflated($UUID),              "The string is inflated");
    ok(!$T->is_inflated($BIN),              "16 bytes are not");
    ok(!$T->is_inflated('abc'),             "nor is other text");
    ok($T->inflated_is_immutable_for_cache, "Inflated UUIDs are immutable strings, so rows hand out the cached value");

    my $new = $T->generate_key_value(\%BINARY);
    like($new, qr/^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/, "A generated key is a lowercase version 7 UUID string");
    isnt($T->generate_key_value(\%BINARY), $new, "and a new one each time");
    is(length($T->deflate($new, \%BINARY)), 16, "which deflates to 16 bytes for a binary field");

    like(dies { $T->deflate('abc', \%BINARY) },                                  qr/^'abc' is not a UUID/,               "Anything else croaks for a binary field");
    like(dies { $T->deflate([],    \%TEXT) },                                    qr/is not a UUID/,                      "A reference croaks for any field");
    like(dies { $T->deflate('abc', {%BINARY, table => 'users', name => 'id'}) }, qr/^'abc' is not a UUID for users\.id/, "naming the field when its record names it");

    like(dies { $T->inflate('short', {%BINARY, table => 'users', name => 'id'}) }, qr/^A binary UUID must be 16 bytes, got 5 for users\.id/, "Inflating fewer than 16 bytes croaks, naming the field");
    like(dies { $T->inflate($UUID,   \%BINARY) },                                  qr/^A binary UUID must be 16 bytes, got 36/,              "and so does more, such as the text form in a binary column");
};

subtest TO_JSON => sub {
    is($T->TO_JSON(\%BINARY, undef, $BIN),  $UUID, "TO_JSON() converts 16 binary bytes to the lowercase string");
    is($T->TO_JSON(\%TEXT,   undef, $UUID), $UUID, "Text is returned as is");
    is($T->TO_JSON(uc $UUID), uc $UUID, "even in upper case, with only the raw value given");

    is($T->TO_JSON(\%TEXT, undef, '9774d56d682e549c'), '9774d56d682e549c', "Text of 16 characters is not taken for the bytes of a UUID");
    is($T->TO_JSON({},     undef, $BIN),               $UUID,              "A record with no affinity does not rule out bytes");
};

subtest missing_keys => sub {
    my $warnings = warnings {
        ok(!takes($T, DBIx::QuickORM::Dialect->for_name('sqlite'), 'owner_uuid', {}), "A record with no affinity is not claimed by name");
        is($T->inflate($UUID, {}), $UUID, "inflate returns the value as stored");
        ok($T->inflate_is_identity({}), "which is the identity");
        is($T->deflate($UUID, {}), $UUID, "deflate sends it in lower case");
    };
    is($warnings, [], "A field record missing its keys gives no warnings");

    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $dbh->do("CREATE TABLE t (id INTEGER PRIMARY KEY, created DATETIME, u CHAR(36))");
    $dbh->do("INSERT INTO t (created, u) VALUES ('2024-07-01 04:05:06', '$UUID')");
    my $orm = DBIx::QuickORM->new(dbh => $dbh);
    my $row;
    $warnings = warnings {
        $row = $orm->handle('t')->fields({
            x => {sql => sql('MAX(created)'), type => 'DateTime'},
            y => {sql => sql('MAX(u)'),       type => 'UUID'},
        })->only;
        $row->field($_) for qw/x y/;
    };
    is($warnings,        [],    "Typed sql() columns with no db_type read without warnings");
    is($row->field('y'), $UUID, "and the UUID reads as stored");
};

subtest canonical_key_value => sub {
    is($T->canonical_key_value($UUID),                $UUID,                "Lowercase text is the key");
    is($T->canonical_key_value(uc $UUID),             $UUID,                "upper case is lowercased");
    is($T->canonical_key_value(uc($UUID) =~ s/-//gr), uc($UUID) =~ s/-//gr, "32 hex digits are left as given, since nothing converts them for the database");
    is($T->canonical_key_value($BIN),                 $UUID,                "16 bytes become the string");
    is($T->canonical_key_value('abc'),                'abc',                "anything else is left as given");

    my %hint = (format => sub { $_[0] });
    is($T->canonical_key_value($_,        \%hint), $UUID,     "With a format hint, $_ is keyed by the string") for "{$UUID}", uc("{$UUID}"), $UUID =~ s/-//gr, $UUID;
    is($T->canonical_key_value($_,        \%hint), $_,        "but '$_' is left as given") for 'abc', "x$UUID", "{$UUID}x";
    is($T->canonical_key_value($BIN,      \%hint), $UUID,     "and 16 bytes become the string as before");
    is($T->canonical_key_value("{$UUID}", {}),     "{$UUID}", "Without a hint, braces are left as given too");
};

subtest through_the_orm => sub {
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $dbh->do("CREATE TABLE ids (id BINARY(16) PRIMARY KEY, ident UUID, owner_uuid CHAR(36), uuid_count INTEGER)");
    my $orm = DBIx::QuickORM->new(dbh => $dbh, row_class => undef);

    is($orm->db_map->field(ids  => $_)->{orm_type}, $T, "'$_' is autotyped") for qw/ident owner_uuid/;
    ok(!$orm->db_map->field(ids => $_)->{orm_type}, "'$_' is not")           for qw/id uuid_count/;

    $orm = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, types => {ids => {id => 'UUID'}});
    my $row = $orm->insert(ids => {id => $UUID, ident => $UUID});
    is($row->{id}, $BIN, "A UUID string going to a binary field is deflated to its bytes");
    ref_is($orm->refresh_row('ids', {id => $UUID}), $row, "and so is the primary key of a lookup");

    $dbh->do("CREATE TABLE texts (uuid CHAR(36) PRIMARY KEY)");
    $orm = DBIx::QuickORM->new(dbh => $dbh);
    my $held = $orm->insert(texts => {uuid => $UUID});
    my $hex  = $UUID =~ s/-//gr;
    is($orm->find(texts => $hex),             undef, "A key given as 32 hex digits does not find the held row");
    is($orm->find(texts => $hex, cache => 0), undef, "just as the database does not");
};

# Test origin: AI
subtest text_form => sub {

    package My::Test::UpperUUID {
        use parent -norequire, 'DBIx::QuickORM::Type::UUID';
        sub text_form { uc $_[1] }
    }
    my $U = 'My::Test::UpperUUID';
    is($U->deflate($UUID, \%TEXT),   uc($UUID), "A subclass's text_form() decides the text");
    is($U->deflate($UUID, \%BINARY), $BIN,      "but not the bytes");
    is($U->canonical_key_value(uc $UUID), $UUID, "Keys stay lower case");
    ok($U->validate_raw(uc $UUID, field => \%TEXT), "validate_raw() wants the subclass's form");
    ok(!$U->validate_raw($UUID,   field => \%TEXT), "and refuses lower case");
};

# Test origin: AI
subtest dialect_case => sub {

    package My::Test::CaseDialect {
        sub new       { bless {case => $_[1]}, $_[0] }
        sub uuid_case { $_[0]->{case} }
    }

    package My::Test::CaseConn {
        sub new         { bless {dialect => My::Test::CaseDialect->new($_[1])}, $_[0] }
        sub dialect     { $_[0]->{dialect} }
        sub _uuid_upper { $_[0]->{dialect}->uuid_case eq 'upper' }
    }

    my $lower = My::Test::CaseConn->new('lower');
    my $upper = My::Test::CaseConn->new('upper');
    my $UPPER = uc $UUID;
    my $V7    = qr/^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/;

    like($T->generate_key_value(\%TEXT, $lower), $V7,                            "A lower-case dialect generates lower-case keys");
    like($T->generate_key_value(\%TEXT, $upper), qr/^[0-9A-F]{8}-[0-9A-F]{4}-7/, "an upper-case one upper-case keys");
    like($T->generate_key_value(\%TEXT), $V7, "and no connection lower case");

    is($T->inflate($BIN, \%BINARY, $lower), $UUID,  "16 bytes inflate in lower case for a lower-case dialect");
    is($T->inflate($BIN, \%BINARY, $upper), $UPPER, "in upper case for an upper-case one");
    is($T->inflate($BIN, \%BINARY), $UUID, "and in lower case with no connection");

    is($T->TO_JSON(\%BINARY, $lower, $BIN), $UUID,  "TO_JSON() follows a lower-case dialect");
    is($T->TO_JSON(\%BINARY, $upper, $BIN), $UPPER, "and an upper-case one");
    is($T->TO_JSON(\%BINARY, undef, $BIN),  $UUID,  "lower case with no connection");
    is($T->TO_JSON($BIN),                   $UUID,  "or with only the raw value");
    is($T->TO_JSON(\%TEXT, $upper, $UUID),  $UUID,  "Text is returned as is, whatever the dialect");

    for my $conn ($lower, $upper) {
        my $case = $conn->dialect->uuid_case;
        is($T->inflate($_, \%TEXT, $conn), $_, "A $case-case dialect reads text as sent") for $UUID, $UPPER;
        ok($T->inflate_is_identity(\%TEXT), "so inflate is the identity for a text field");
    }

    is($T->deflate($UUID,  \%TEXT,   $upper), $UPPER, "A text field gets an upper-case dialect's case");
    is($T->deflate($UPPER, \%TEXT,   $lower), $UUID,  "and a lower-case dialect's case");
    is($T->deflate($UPPER, \%BINARY, $upper), $BIN,   "A binary field gets the bytes either way");

    my $key = $T->generate_key_value(\%TEXT, $upper);
    is($T->deflate($key,                                \%TEXT, $upper), $key,   "A generated key deflates unchanged in its dialect");
    is($T->deflate($T->inflate($BIN, \%BINARY, $upper), \%TEXT, $upper), $UPPER, "and so does text made from bytes");

    ok($T->validate_raw($UPPER, field => \%TEXT, connection => $upper), "validate_raw() wants the dialect's case");
    ok(!$T->validate_raw($UUID, field => \%TEXT, connection => $upper), "and refuses the other");

    is($T->canonical_key_value($UPPER), $UUID, "Cache keys stay lower case");
};

# Test origin: AI
subtest validate_raw => sub {
    ok($T->validate_raw($BIN,      field => \%BINARY),                            "16 bytes fit a binary field");
    ok(!$T->validate_raw($UUID,    field => \%BINARY),                            "text does not");
    ok($T->validate_raw($UUID,     field => \%TEXT),                              "Lower-case text fits a text field");
    ok(!$T->validate_raw(uc $UUID, field => \%TEXT),                              "upper case does not");
    ok(!$T->validate_raw($BIN,     field => \%TEXT),                              "nor do bytes");
    ok(!$T->validate_raw('abc',    field => \%TEXT),                              "nor other text");
    ok(!$T->validate_raw([],       field => \%TEXT),                              "nor a reference");
    ok($T->validate_raw(uc $UUID,  field => {%TEXT, format => sub { uc $_[0] }}), "A format hint decides the form");
    ok(!$T->validate_raw($UUID,    field => {%TEXT, format => sub { uc $_[0] }}), "after text_form()");

    my $match = sub { uc($_[0]) =~ m/^(.+)\z/ };
    ok($T->validate_raw(uc $UUID, field => {%TEXT, format => $match}), "A format hint is called in list context, as everywhere else");
};

subtest column_types => sub {
    my %d = map {
        $_ => do { require "DBIx/QuickORM/Dialect/$_.pm"; "DBIx::QuickORM::Dialect::$_"->new(server_version => $_ eq 'MariaDB' ? 10_007_000 : $_ eq 'PostgreSQL' ? 170000 : 1) }
    } qw/PostgreSQL MySQL MariaDB SQLite DuckDB/;
    my $column = sub { column_for($T, @_) };
    is({map { $_ => $column->($d{$_}) } keys %d},                                      {PostgreSQL => 'uuid', MySQL => 'binary(16)', MariaDB => 'uuid', SQLite => 'uuid', DuckDB => 'uuid'}, "The column type for each backend");
    is($column->(DBIx::QuickORM::Dialect::MariaDB->new(server_version => 10_006_999)), 'binary(16)',                                                                                         "MariaDB before 10.7 has no uuid type");

    is($column->($d{$_}, {uuid => undef}), 'varchar(36)', "$_: with uuid skipped, the column is UUID text")         for qw/SQLite PostgreSQL/;
    is($column->($d{$_}, {uuid => undef}), 'binary(16)',  "$_: with uuid skipped, the column holds the UUID bytes") for qw/MySQL MariaDB/;
};

done_testing;
