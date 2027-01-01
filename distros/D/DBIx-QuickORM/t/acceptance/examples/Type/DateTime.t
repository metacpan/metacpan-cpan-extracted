# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Type/DateTime.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has
# no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DateTime;
use DBIx::QuickORM;
use DBIx::QuickORM::Type::DateTime;
use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });

    # SYNOPSIS
    {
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

        isa_ok($when, ['DBIx::QuickORM::Type::DateTime::Lazy'], "a lazy value");
        is($year,   2024,                        "a timestamp inflates to a DateTime");
        is("$when", '2024-02-03T00:00:00+00:00', "add leaves the value alone");
    }

    # deflate_in_queries
    {
        my $cutoff = DateTime->new(year => 2024, month => 6, day => 1);
        my @before = $orm->handle('users')->where({created => {'<' => $cutoff}})->all;

        is([map { $_->field('name') } @before], ['Ann'], "a DateTime is deflated in a where");
    }

    # db_type_map
    {
        my $names = DBIx::QuickORM::Type::DateTime->db_type_map->{common_names};    # ['datetime']
        is($names, ['datetime'], "db_type_map");
    }

    # inflate
    {
        my $lazy = DBIx::QuickORM::Type::DateTime->inflate('2024-02-03 04:05:06', {type => 'timestamp'}, $orm->connection);
        my $hour = $lazy->datetime_ref->hour;                                                                                 # 4
        is($hour, 4, "inflates to a lazy DateTime");
    }

    # deflate
    {
        my $dt = DateTime->new(
            year  => 2024,
            month => 2,
            day   => 3,
            hour  => 4,
        );
        my $day = DBIx::QuickORM::Type::DateTime->deflate($dt, {type => 'date'}, $orm->connection);                           # '2024-02-03'
        is($day, '2024-02-03', "a date keeps only its date");
    }

    # canonical_key_value
    {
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

        is($stamp,   '2024-02-03T04:05:06.500000000',  "a timestamp keys its wall clock");
        is($instant, '2024-02-03T11:05:06.000000000Z', "a timestamp with time zone keys its UTC instant");
        is($utc,     '2024-02-03T04:05:06.000000000Z', "one without an offset is in the ORM's time_zone");
        is($day,     '2024-02-03',                     "a date keys its date");
    }

    # TO_JSON
    {
        my $ann = $orm->insert(users => {name => 'Ann', created => DateTime->new(year => 2024, month => 2, day => 3, hour => 4, minute => 5, second => 6, time_zone => 'UTC')});

        my $json = $ann->TO_JSON->{created};    # 2024-02-03T04:05:06Z

        my $text = DBIx::QuickORM::Type::DateTime->TO_JSON('2024-02-03 04:05:06+05:30');    # 2024-02-02T22:35:06Z

        is($json, '2024-02-03T04:05:06Z', "TO_JSON() returns the UTC text");
        is($text, '2024-02-02T22:35:06Z', "from the text alone too");
    }

    # validate_raw
    {
        my $field = $orm->db_map->field(users => 'created');
        my $type  = 'DBIx::QuickORM::Type::DateTime';

        my $yes = $type->validate_raw('2024-06-01 10:00:00', field => $field, connection => $orm->connection);    # 1
        my $no  = $type->validate_raw('June 1st',            field => $field, connection => $orm->connection);    # 0

        is([$yes, $no], [1, 0], "validate_raw");
    }

    # TIME ZONES
    {
        my $connect = sub { $db->connect };
        my $id      = $orm->insert(users => {name => 'Zoe', created => '2024-02-03 04:05:06Z'})->field('id');

        my $orm = DBIx::QuickORM->new(
            connect   => $connect,
            time_zone => 'America/New_York',
        );

        my $created = $orm->find(users => $id)->field('created');
        my $utc     = $created->datetime->set_time_zone('UTC');     # the same instant, in UTC

        is("$created",                '2024-02-02T23:05:06-05:00', "PostgreSQL returns the value in the ORM's time_zone");
        is($utc->strftime('%F %T%z'), '2024-02-03 04:05:06+0000',  "the same instant in UTC");
    }

    # WRITING VALUES
    {
        my $ann = $orm->insert(users => {name => 'Ann'});

        $ann->update({created => DateTime->now});                   # written in the format of the database
        $ann->update({created => '2024-02-03 04:05:06'});           # sent as given

        is($ann->field('created')->string, '2024-02-03T04:05:06+00:00', "a string is sent as given");
    }
};

# is_inflated
{
    my $dt   = DBIx::QuickORM::Type::DateTime->is_inflated(DateTime->now);    # 1
    my $text = DBIx::QuickORM::Type::DateTime->is_inflated('2024-02-03');     # 0
    is([$dt, $text], [1, 0], "is_inflated");
}

# inflated_is_immutable_for_cache
{
    my $shared = DBIx::QuickORM::Type::DateTime->inflated_is_immutable_for_cache;    # 1
    is($shared, 1, "shared");
}

done_testing;
