# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Type/DateTime.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has
# no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });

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

    my $when = $ann->field('created');             # date and timestamp fields are typed by default
    my $year = $when->datetime_ref->year;          # 2024
    my $next = $when->datetime->add(days => 1);    # a copy, so $when is unchanged
    $ann->update({created => $next});

    is($year,                      2024,                  "a timestamp inflates to a DateTime");
    is("$when",                    '2024-02-03T00:00:00', "add leaves the value alone");
    is($ann->raw_field('created'), '2024-02-04 00:00:00', "and its new value is written back");

    # canonical_key_value
    {
        my $type = 'DBIx::QuickORM::Type::DateTime';
        my $conn = $orm->connection;

        my $stamp = $type->canonical_key_value('2024-02-03 04:05:06.5', {type => 'timestamp'}, $conn);
        # 2024-02-03T04:05:06.500000000

        my $instant = $type->canonical_key_value('2024-02-03 04:05:06-07', {type => 'timestamptz'}, $conn);
        # 2024-02-03T11:05:06.000000000Z

        # no offset: taken to be in the ORM's time_zone, UTC by default
        my $utc = $type->canonical_key_value('2024-02-03 04:05:06', {type => 'timestamptz'}, $conn);
        # 2024-02-03T04:05:06.000000000Z

        my $day = $type->canonical_key_value('2024-02-03', {type => 'date'}, $conn);
        # 2024-02-03

        is($stamp,   '2024-02-03T04:05:06.500000000',  "a timestamp keys its wall clock");
        is($instant, '2024-02-03T11:05:06.000000000Z', "a timestamp with time zone keys its UTC instant");
        is($utc,     '2024-02-03T04:05:06.000000000Z', "one without an offset is in the ORM's time_zone");
        is($day,     '2024-02-03',                     "a date keys its date");
    }
};

done_testing;
