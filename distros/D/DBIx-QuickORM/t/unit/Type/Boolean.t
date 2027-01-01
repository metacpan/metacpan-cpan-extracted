# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::TypeMapper;

use JSON::PP();
use Cpanel::JSON::XS();
use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Type::Boolean;

my $T     = 'DBIx::QuickORM::Type::Boolean';
my %FIELD = (table => 'flags', name => 'on');

subtest claims => sub {
    my %dialect;
    for my $name (qw/MySQL MariaDB PostgreSQL SQLite DuckDB SQLServer/) {
        $dialect{$name} = DBIx::QuickORM::Dialect->for_name(lc $name);
    }
    my $claims = sub { my ($db_type, $name) = @_; takes($T, $dialect{$name}, on => $db_type // {}) };
    ok($claims->('tinyint(1)',          $_),      "$_: tinyint(1) is a boolean") for qw/MySQL MariaDB/;
    ok($claims->('TINYINT(1) unsigned', 'MySQL'), "in any case, unsigned too");
    ok(!$claims->($_,           'MySQL'),         "'$_' is not")                     for 'tinyint', 'tinyint(4)', 'tinyint(10)', 'smallint(1)';
    ok(!$claims->('tinyint(1)', $_),              "$_: tinyint(1) is not claimed")   for qw/PostgreSQL SQLite DuckDB/;
    ok($claims->($_,            'PostgreSQL'),    "'$_' is claimed on any database") for qw/boolean bool/;
    ok(!$claims->(undef,        'MySQL'),         "Nor a field with no db_type");
    ok($claims->('bit',         'SQLServer'),     "SQLServer: bit is a boolean");
    ok(!$claims->('bit',        $_),              "$_: bit is not claimed") for qw/PostgreSQL MySQL MariaDB/;
    ok(!$claims->('tinyint(1)', 'SQLServer'),     "SQLServer: tinyint(1) is not claimed");

    is(column_for($T, $dialect{$_}), 'tinyint(1)', "$_ declares tinyint(1)") for qw/MySQL MariaDB/;
    is(column_for($T, $dialect{$_}), 'boolean',    "$_ declares boolean")    for qw/PostgreSQL SQLite DuckDB/;

    is($T->deflate_in_queries,   1, "Query values are deflated");
    is($T->inflate_on_each_read, 1, "Rows convert the value on each read, which is cheaper than caching it");
    ok(!$T->inflated_is_immutable_for_cache, "which works only if this is false");
};

subtest inflate => sub {
    for my $raw (1, '1', 't', 'T', 'true', 'TRUE', 'True') {
        my $got = $T->inflate($raw, \%FIELD);
        ref_is($got, JSON::PP::true(), "'$raw' inflates to JSON::PP::true");
    }
    for my $raw (0, '0', 'f', 'F', 'false', 'FALSE', '') {
        my $got = $T->inflate($raw, \%FIELD);
        ref_is($got, JSON::PP::false(), "'$raw' inflates to JSON::PP::false");
    }
    ok($T->inflate(1) == 1 && $T->inflate(0) == 0, "They compare as 1 and 0");
    is(JSON::PP->new->encode([$T->inflate('t'), $T->inflate('f')]), '[true,false]', "and encode as JSON booleans");

    like(dies { $T->inflate($_, \%FIELD) }, qr/^'\Q$_\E' is not a boolean for flags\.on/, "'$_' croaks, naming the field") for 2, 'yes', 'banana', '-1';
};

subtest TO_JSON => sub {
    ref_is($T->TO_JSON(\%FIELD, undef, 't'), JSON::PP::true(),  "TO_JSON() converts a true raw value to JSON::PP::true");
    ref_is($T->TO_JSON(\%FIELD, undef, 0),   JSON::PP::false(), "and a false one to JSON::PP::false");
    ref_is($T->TO_JSON('f'), JSON::PP::false(), "with only the raw value given too");
    like(dies { $T->TO_JSON(\%FIELD, undef, 'maybe') }, qr/^'maybe' is not a boolean for flags\.on/, "Croaks on anything else, naming the field");
};

subtest deflate => sub {
    my @true  = (1, '1', 'true',  'TRUE',  't', 'T', \1, \'1', JSON::PP::true(), Cpanel::JSON::XS::true(), !!1);
    my @false = (0, '0', 'false', 'False', 'f', 'F', '', \0, \'0', JSON::PP::false(), Cpanel::JSON::XS::false(), !!0);
    is($T->deflate($_, \%FIELD), 1, "A true value deflates to 1")  for @true;
    is($T->deflate($_, \%FIELD), 0, "A false value deflates to 0") for @false;

    if ($] >= 5.036) {
        no warnings;
        is($T->deflate(builtin::true(),  \%FIELD), 1, "builtin::true deflates to 1");
        is($T->deflate(builtin::false(), \%FIELD), 0, "builtin::false deflates to 0");
    }

    ok(Cpanel::JSON::XS::true()->isa('JSON::PP::Boolean'), "Cpanel::JSON::XS booleans are JSON::PP booleans");

    like(dies { $T->deflate($_, \%FIELD) }, qr/is not a boolean for flags\.on/, "'$_' croaks, naming the field") for 2, '2', 'yes', 'banana', [1], {}, \2, \'', \undef, sub { 1 };

    is($T->canonical_key_value('t'), 1, "The key of a true value is 1");
    is($T->canonical_key_value(\0),  0, "and of a false one 0");
};

subtest is_inflated => sub {
    is($T->is_inflated($_), 0, "'$_' is sent as it is") for 1, 0, '1', '0';
    is($T->is_inflated($_), 1, "'$_' is converted first") for 'true', 't', 'f', '', 2, 'banana';
};

# Test origin: AI
subtest validate_raw => sub {
    ok($T->validate_raw($_),  "'$_' fits")     for 1, 0;
    ok(!$T->validate_raw($_), "'$_' does not") for 'true', 't', '', 2;
    ok(!$T->validate_raw(JSON::PP::true()), "nor does a boolean object");
};

done_testing;
