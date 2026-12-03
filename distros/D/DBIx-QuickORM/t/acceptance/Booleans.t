# Test origin: AI
use Test2::V0;
use lib 't/lib';

use JSON::PP();
use DBIx::QuickORM;
use DBIx::QuickORM::Test;

my $BOOL   = 'DBIx::QuickORM::Type::Boolean';
my $STRICT = 'DBIx::QuickORM::Type::Boolean::Strict';

do_for_all_dbs {
    my ($db, $set) = @_;
    my $family = $set->{family};
    my $mysql  = $family =~ m/^(?:MySQL|MariaDB)\z/;

    my $dbh = $db->connect;
    $dbh->do("CREATE TABLE flags (id INTEGER NOT NULL PRIMARY KEY, v BOOLEAN, n SMALLINT" . ($mysql ? ', small TINYINT(1)' : '') . ")");
    $dbh->do("INSERT INTO flags (id, v, n) VALUES (1, TRUE, 1), (2, FALSE, 0)");
    $dbh->do("UPDATE flags SET small = v") if $mysql;

    # What the driver returns for false: DuckDB gives an empty string.
    my $false = $family eq 'DuckDB' ? '' : 0;
    my $raw   = sub { $dbh->selectrow_array("SELECT v FROM flags WHERE id = ?", undef, $_[0]) };

    my $orm = DBIx::QuickORM->new(dbh => $dbh);
    my $h   = $orm->handle('flags');

    subtest autotype => sub {
        my $map = $orm->db_map;
        is($map->field(flags => 'v')->{orm_type}, $BOOL, "A BOOLEAN field gets the Boolean type");
        is($map->field(flags => 'n')->{orm_type}, undef, "A SMALLINT field does not");
        return unless $mysql;
        is(lc $map->field(flags => 'v')->{db_type},     'tinyint(1)', "$family stores a BOOLEAN as tinyint(1)");
        is($map->field(flags => 'small')->{orm_type}, $BOOL,        "and a tinyint(1) field gets the Boolean type");
    };

    subtest reads => sub {
        my ($t, $f) = map { $_->field('v') } $h->order_by('id')->all;
        isa_ok($t, ['JSON::PP::Boolean'], "true reads as a JSON::PP boolean");
        isa_ok($f, ['JSON::PP::Boolean'], "and so does false");
        ok($t == 1 && $t,  "true is 1, and true");
        ok($f == 0 && !$f, "false is 0, and false");
        is(JSON::PP->new->encode([$t, $f]), '[true,false]', "They encode as JSON true and false");
        is($h->where({id => 2})->first->raw_field('v'), $false, "raw_field() gives the driver's false");
        is($raw->(2),                                   $false, "as stored");
    };

    subtest writes => sub {
        my %given = (
            3 => ['true',            1],
            4 => [\0,                0],
            5 => [JSON::PP::false(), 0],
            6 => ['F',               0],
            7 => [\1,                1],
            8 => [undef,             undef],
        );
        for my $id (sort keys %given) {
            my ($value, $truth) = @{$given{$id}};
            $orm->insert(flags => {id => $id, v => $value});
            my $read = $h->find($id, cache => 0)->field('v');
            if (defined $truth) {
                is(0 + $read, $truth, "id $id: written and read back as $truth");
            }
            else {
                is($read, undef, "id $id: undef is NULL");
            }
        }
        is($raw->(3), 1,      "True is stored as the database's true");
        is($raw->(4), $false, "and false as its false");

        like(dies { $orm->insert(flags => {id => 9, v => 'banana'}) }, qr/^'banana' is not a boolean for flags\.v/, "An unknown value croaks, naming the field");
        like(dies { $orm->insert(flags => {id => 9, v => 2}) },        qr/^'2' is not a boolean for flags\.v/,      "and so does 2");

        my $row = $h->find(3);
        $row->update({v => 'false'});
        is($raw->(3), $false, "A row update deflates the value");
        is($h->where({id => 3})->update({v => \1}), 1, "A handle update does too");
        is($raw->(3), 1, "and stores true");
    };

    subtest where => sub {
        my $true_ids  = [1, 3, 7];
        my $false_ids = [2, 4, 5, 6];
        my $ids       = sub { [map { $_->field('id') } $h->where($_[0])->order_by('id')->all] };

        is($ids->({v => 'true'}),            $true_ids,  "'true' matches true");
        is($ids->({v => \1}),                $true_ids,  "\\1 matches true");
        is($ids->({v => JSON::PP::true()}),  $true_ids,  "JSON::PP::true matches true");
        is($ids->({v => 1}),                 $true_ids,  "1 matches true");
        is($ids->({v => \0}),                $false_ids, "\\0 matches false");
        is($ids->({v => 'f'}),               $false_ids, "'f' matches false");
        is($ids->({v => ''}),                $false_ids, "'' matches false");
        is($ids->({v => {'!=' => 'true'}}),  $false_ids, "under an operator");
        is($ids->({v => {-in => ['t', 0]}}), [1 .. 7],   "in a list");
        is($ids->({v => undef}),             [8],        "undef is NULL");
        like(dies { $h->where({v => 'banana'})->all }, qr/^'banana' is not a boolean for flags\.v/, "An unknown value croaks in a where too");
    };

    subtest strict => sub {
        my $strict = DBIx::QuickORM->new(dbh => $dbh, autotype => ['Boolean::Strict']);
        my $field  = $strict->db_map->field(flags => 'v');
        my $first  = $strict->handle('flags')->find(1, cache => 0);

        if ($mysql) {
            is($field->{orm_type},  undef, "On $family, Boolean::Strict leaves a tinyint(1) field untyped");
            is($first->field('v'),  1,     "so it reads as a number");
            is(ref($first->field('v')), '', "not an object");
        }
        else {
            is($field->{orm_type}, $STRICT, "Boolean::Strict still claims a BOOLEAN field");
            isa_ok($first->field('v'), ['JSON::PP::Boolean'], "which reads as a JSON::PP boolean");
        }

        my $plain = DBIx::QuickORM->new(dbh => $dbh, types => {flags => {v => undef}});
        is(ref($plain->handle('flags')->find(1, cache => 0)->field('v')), '', "types => {flags => {v => undef}} leaves one field untyped");
    };
};

done_testing;
