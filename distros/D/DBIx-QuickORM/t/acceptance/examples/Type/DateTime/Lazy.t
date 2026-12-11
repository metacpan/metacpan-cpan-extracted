# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Type/DateTime/Lazy.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has
# no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DateTime;
use DBIx::QuickORM;
use DBIx::QuickORM::Type::DateTime::Lazy;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });
    my $ann = $orm->insert(users => {name => 'Ann', created => '2024-02-03 04:05:06'});

    # SYNOPSIS
    my $at   = $ann->field('created');           # nothing parsed yet
    my $year = $at->datetime_ref->year;          # builds the DateTime once
    my $next = $at->datetime->add(days => 1);    # a copy to change
    my $text = "$at";                            # 2024-02-03T04:05:06+00:00
    my $past = $at < DateTime->now;              # compares as DateTime does

    is($year,      2024,                        "datetime_ref reads the DateTime");
    is($next->day, 4,                           "datetime gives a copy to change");
    is($text,      '2024-02-03T04:05:06+00:00', "stringifies to ISO 8601");
    ok($past, "compares with a DateTime");

    # datetime
    {
        my $tomorrow = $at->datetime->add(days => 1);    # $at is unchanged
        is([$tomorrow->day, $at->datetime_ref->day], [4, 3], "a copy");
    }

    # datetime_ref
    {
        my $month = $at->datetime_ref->month;
        is($month, 2, "reads the DateTime");
    }

    # TO_JSON
    {
        my $json = $at->TO_JSON;                         # 2024-02-03T04:05:06Z

        is($json, '2024-02-03T04:05:06Z', "TO_JSON() returns the UTC text");
    }
};

# new
{

    package My::Type::Compact;    # dates stored as 20240203
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';
    use DBIx::QuickORM::Type::DateTime::Lazy;

    sub inflate {
        my ($class, $raw, $field, $conn) = @_;
        return DBIx::QuickORM::Type::DateTime::Lazy->new(
            sub {
                my ($y, $m, $d) = unpack('A4 A2 A2', $raw);
                return DateTime->new(
                    year  => $y,
                    month => $m,
                    day   => $d,
                );
            },
            'date',
        );
    }

    sub deflate {
        my ($class, $value, $field, $conn) = @_;
        $value = $value->datetime_ref if $value->isa('DBIx::QuickORM::Type::DateTime::Lazy');
        return $value->ymd('');
    }

    # share one lazy value, since dclone cannot copy it
    sub inflated_is_immutable_for_cache { 1 }

    package main;

    my $day = My::Type::Compact->inflate('20240203');
    isa_ok($day, ['DBIx::QuickORM::Type::DateTime::Lazy'], "a lazy value");
    is("$day",                           '2024-02-03', "its string is the date");
    is(My::Type::Compact->deflate($day), '20240203',   "deflates back");
}

# string
{
    use DateTime;

    my $dt = DateTime->new(
        year       => 2024,
        month      => 2,
        day        => 3,
        hour       => 4,
        minute     => 5,
        second     => 6,
        nanosecond => 500_000_000,
        time_zone  => '-07:00',
    );

    # a lazy value of the given kind over $dt
    my $lazy = sub {
        DBIx::QuickORM::Type::DateTime::Lazy->new(sub { $dt }, $_[0]);
    };

    my $instant = $lazy->('timestamptz')->string;    # 2024-02-03T04:05:06.5-07:00
    my $stamp   = $lazy->('timestamp')->string;      # 2024-02-03T04:05:06.5
    my $day     = $lazy->('date')->string;           # 2024-02-03

    is($instant, '2024-02-03T04:05:06.5-07:00', "a timestamp with time zone has its offset");
    is($stamp,   '2024-02-03T04:05:06.5',       "a timestamp has none");
    is($day,     '2024-02-03',                  "a date is its date");
}

done_testing;
