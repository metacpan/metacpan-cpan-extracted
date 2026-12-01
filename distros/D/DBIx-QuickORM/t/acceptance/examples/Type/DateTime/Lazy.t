# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Type/DateTime/Lazy.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has
# no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DateTime;
use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });
    my $row = $orm->insert(users => {name => 'Ann', created => '2024-02-03 04:05:06'});

    # SYNOPSIS
    my $at   = $row->field('created');     # nothing parsed yet
    my $year = $at->datetime_ref->year;    # builds the DateTime once
    my $text = "$at";                      # 2024-02-03T04:05:06
    my $soon = $at < DateTime->now;        # compares the dates

    is($year, 2024,                  "datetime_ref reads the DateTime");
    is($text, '2024-02-03T04:05:06', "stringifies to ISO 8601");
    ok($soon, "compares with a DateTime");

    # DESCRIPTION
    {
        my $at = $row->field('created');

        my $year = $at->datetime_ref->year;          # read: no copy
        my $next = $at->datetime->add(days => 1);    # change a copy
        $row->update({created => $next});

        is($year,                      2024,                  "read without a copy");
        is("$at",                      '2024-02-03T04:05:06', "the copy's change leaves the value alone");
        is($row->raw_field('created'), '2024-02-04 04:05:06', "and is written back");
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

    # share one lazy value: dclone cannot copy it
    sub inflated_is_immutable_for_cache { 1 }

    package main;

    do_for_pg {
        my ($db) = @_;
        $db->connect->do("CREATE TABLE events (id SERIAL PRIMARY KEY, day CHAR(8) NOT NULL)");
        my $orm = DBIx::QuickORM->new(connect => sub { $db->connect }, types => {events => {day => '+My::Type::Compact'}});

        my $row = $orm->insert(events => {day => DateTime->new(year => 2024, month => 2, day => 3)});
        is($row->raw_field('day'), '20240203', "a DateTime is deflated to the stored form");

        my $builds = 0;
        my $new    = \&DateTime::new;
        no warnings 'redefine';
        local *DateTime::new = sub { $builds++; goto &$new };

        my $read = $orm->handle('events')->no_cache->only;
        my $day  = $read->field('day');
        is($builds, 0, "reading the row builds no DateTime");
        isa_ok($day, ['DBIx::QuickORM::Type::DateTime::Lazy'], "the field is a lazy value");

        is("$day",                   '2024-02-03', "its string is the date");
        is($day->datetime_ref->year, 2024,         "and its DateTime is built from the raw value");
        is($read->field('day')->datetime_ref->month, 2, "a second read gets the cached value");
        is($builds, 1, "the builder ran once");
    };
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
    my $lazy = sub { DBIx::QuickORM::Type::DateTime::Lazy->new(sub { $dt }, $_[0]) };

    my $instant = $lazy->('timestamptz')->string;    # 2024-02-03T04:05:06.5-07:00
    my $stamp   = $lazy->('timestamp')->string;      # 2024-02-03T04:05:06.5
    my $day     = $lazy->('date')->string;           # 2024-02-03

    is($instant, '2024-02-03T04:05:06.5-07:00', "a timestamp with time zone has its offset");
    is($stamp,   '2024-02-03T04:05:06.5',       "a timestamp has none");
    is($day,     '2024-02-03',                  "a date is its date");
}

done_testing;
