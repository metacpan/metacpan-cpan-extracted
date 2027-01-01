# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DateTime;
use JSON::PP();
use DBIx::QuickORM;
use DBIx::QuickORM::Test;

our $FAMILY;    # each database set runs in its own process

BEGIN { $INC{'RJT/ORM.pm'} = 1 }

package RJT::ORM {
    use DBIx::QuickORM::DSL ':orm';
    orm {
        table people => sub {
            omit 'note';
            schema {
                column id    => sub { db_type 'integer'; primary_key };
                column uuid  => sub { type 'UUID' };
                column name  => sub { db_type 'varchar(50)' };
                column email => sub { db_type 'varchar(50)' };
                column flag  => sub { type 'Boolean' };
                column prefs => sub { type 'JSON' };
                column at    => sub { type 'DateTime' };
                column day   => sub { db_type 'date' };
                column note  => sub { db_type 'varchar(50)' };
            };
        };
    };
}

package RJT::Person {
    use parent -norequire, 'DBIx::QuickORM::Row';

    # An app's own form: plain 0 and 1 for booleans.
    sub TO_JSON {
        my $self = shift;
        my $json = $self->SUPER::TO_JSON();
        $json->{flag} = $json->{flag} ? 1 : 0 if defined $json->{flag};
        return $json;
    }
}

package main;

do_for_all_dbs {
    my ($db, $set) = @_;
    local $FAMILY = $set->{family};

    my $orm = RJT::ORM->new(dbh  => $db->connect, build_schema => 1, autotype => [qw/UUID JSON DateTime Boolean/]);
    my $at  = DateTime->new(year => 2024, month => 2, day => 3, hour => 4, minute => 5, second => 6, nanosecond => 500_000_000, time_zone => '+02:00');

    $orm->insert(
        people => {
            id    => 1,
            uuid  => '0190A6E8-1D2C-7C3B-9F00-123456789ABC',
            name  => 'Ann',
            flag  => 1,
            prefs => {theme => 'dark', tags => ['a', 'b']},
            at    => $at,
            day   => DateTime->new(year => 2024, month => 2, day => 3),
            note  => 'private',
        },
    );
    $orm->insert(people => {id => 2, name => 'Bob', flag => 0});

    # PostgreSQL and DuckDB store the instant, given in UTC. The other columns keep the wall clock, with no zone.
    my $stamp = $FAMILY =~ m/^(?:PostgreSQL|DuckDB)\z/ ? '2024-02-03T02:05:06.5Z' : '2024-02-03T04:05:06.5';

    subtest fields => sub {
        my $ann  = $orm->handle('people')->find(1);
        my $json = $ann->TO_JSON;
        is(
            $json,
            {
                id    => 1,
                uuid  => '0190a6e8-1d2c-7c3b-9f00-123456789abc',
                name  => 'Ann',
                email => undef,
                flag  => T(),
                prefs => {theme => 'dark', tags => ['a', 'b']},
                at    => $stamp,
                day   => '2024-02-03',
            },
            "$FAMILY: TO_JSON() returns each loaded field in its JSON form and leaves out an omitted field",
        );
        isa_ok($json->{flag}, ['JSON::PP::Boolean'], "a Boolean becomes a JSON boolean");
        ok(!exists($json->{note}), "The omitted field is not fetched");

        my $bob = $orm->handle('people')->find(2)->TO_JSON;
        ok(!$bob->{flag}, "a false Boolean becomes JSON false");
        is([@{$bob}{qw/uuid prefs at day/}], [undef, undef, undef, undef], "NULL is undef");

        my $encoded = JSON::PP->new->canonical->convert_blessed->encode($ann);
        like($encoded, qr/"flag":true/,                  "A JSON encoder calls TO_JSON()");
        like($encoded, qr/"prefs":\{"tags":\["a","b"\]/, "and gets the JSON data as data");

        is($orm->handle('people')->where({id => 1})->fields(['id', 'name'])->only->TO_JSON, {id => 1, name => 'Ann'}, "TO_JSON() returns only the fields the row has loaded");
    };

    subtest unsaved => sub {
        my $draft = $orm->vivify(people => {id => 3, name => 'Cy'});
        $draft->modify({at => $at, flag => 0});
        is($draft->TO_JSON, {id => 3, name => 'Cy', at => $stamp, flag => F()}, "A value set but not yet written is converted from the form the row will write");
    };

    subtest aggregate => sub {
        my $stat = $orm->handle('people')->fields({count => [count => '*'], newest => [max => 'at']})->only;
        is($stat->TO_JSON, {count => 2, newest => $stamp}, "TO_JSON() on an aggregate row converts typed values the same way");
    };

    subtest no_table => sub {
        my $row = $orm->handle(\'SELECT id, name FROM people WHERE id = 1')->only;
        is($row->TO_JSON, {id => 1, name => 'Ann'}, "TO_JSON() on a row of a query returns its values as they are");
    };

    subtest override => sub {
        my $ann = $orm->handle('people')->row_class('RJT::Person')->find(1);
        is($ann->TO_JSON->{flag}, 1, "A row class can override TO_JSON()");
    };

    subtest text_of_16_characters => sub {
        my $dbh = $db->connect;
        $dbh->do('CREATE TABLE phones (id INTEGER NOT NULL PRIMARY KEY, device_uuid TEXT)');

        my $phones = DBIx::QuickORM->new(rescan => 1, dbh => $dbh);
        my $data   = {id => 1, device_uuid => '9774d56d682e549c'};
        is($phones->db_map->field(phones => 'device_uuid')->{orm_type}, 'DBIx::QuickORM::Type::UUID', "The name gives a text field the UUID type");
        is($phones->insert(phones => $data)->TO_JSON,                   $data,                        "$FAMILY: TO_JSON() does not take its 16 characters for the bytes of a UUID");
    };

    # The MySQL family's TIMESTAMP is its timestamp with time zone, an instant read in the session zone.
    return unless $FAMILY =~ m/^(?:MySQL|MariaDB)\z/;
    subtest mysql_timestamp => sub {
        my $dbh = $db->connect;
        $dbh->do('CREATE TABLE stamps (id INTEGER PRIMARY KEY, at TIMESTAMP(6))');

        # An offset, since the MySQL test servers have no zone tables.
        my $tz = DBIx::QuickORM->new(rescan => 1, dbh => $dbh, time_zone => '+05:30');
        $tz->insert(stamps => {id => 1, at => $at});
        is($tz->handle('stamps')->find(1)->TO_JSON, {id => 1, at => '2024-02-03T02:05:06.5Z'}, "$FAMILY: TO_JSON() returns a TIMESTAMP as the UTC instant");
    };
};

done_testing;
