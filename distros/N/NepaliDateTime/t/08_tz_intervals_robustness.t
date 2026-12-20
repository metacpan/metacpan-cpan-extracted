#!/usr/bin/env perl
# t/08_tz_intervals_robustness.t – v0.06 tests for UTC/time zones,
# time-interval arithmetic, IEEE 754 microsecond rounding, operator symmetry,
# strict validation, and POD cleanliness.
use strict;
use warnings;
use utf8;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Test2::V1 '-ipP';

use NepaliDateTime;
use NepaliDateTime::Date;
use NepaliDateTime::DateTime;
use NepaliDateTime::Data qw();

# ===========================================================================
# 1. UTC & time-zone handling across date/month/year/range boundaries
# ===========================================================================
subtest 'UTC/NST conversions across date, month, and year boundaries' => sub {
    # 01:00 NST on 1 Baishakh 2081 -> previous BS year (30 Chaitra 2080 19:15 UTC)
    my $new_year_nst = NepaliDateTime::DateTime->new(2081, 1, 1, 1, 0, 0);
    my $new_year_utc = $new_year_nst->clone()->set_time_zone('UTC');
    is($new_year_utc->isoformat(), '2080-12-30T19:15:00+00:00',
       'Baishakh 1 01:00 NST crosses back into Chaitra of previous BS year in UTC');
    ok($new_year_nst == $new_year_utc, 'NST and UTC across BS year boundary compare equal');
    is($new_year_nst - $new_year_utc, 0, 'interval between same instant across BS year boundary is 0');

    # Round-trip back to NST
    my $back = $new_year_utc->clone()->set_time_zone('NST');
    is($back->isoformat(), $new_year_nst->isoformat(), 'UTC -> NST round-trip across year boundary');

    # 32-day month boundary: 2081-02-32 23:00 UTC -> 2081-03-01 04:45 NST
    my $m32_utc = NepaliDateTime::DateTime->new(2081, 2, 32, 23, 0, 0)
                    ->replace(time_zone => 'UTC');
    my $m32_nst = $m32_utc->clone()->set_time_zone('NST');
    is($m32_nst->isoformat(), '2081-03-01T04:45:00+05:45',
       '32-day month end 23:00 UTC rolls into next month 04:45 NST');
    ok($m32_utc == $m32_nst, '32-day month boundary instants compare equal');

    # Failed set_time_zone at range boundary leaves object intact
    my $min = NepaliDateTime::DateTime->min();
    like(dies { $min->set_time_zone('UTC') }, qr/out of supported BS range/,
         'min->set_time_zone(UTC) croaks');
    is($min->isoformat(), '1975-01-01T00:00:00+05:45',
       'object unchanged after failed set_time_zone');

    my $max_utc = NepaliDateTime::DateTime->max()->replace(time_zone => 'UTC');
    like(dies { $max_utc->set_time_zone('NST') }, qr/out of supported BS range/,
         'max(UTC)->set_time_zone(NST) croaks');
    is($max_utc->isoformat(), '2100-12-30T23:59:59.999999+00:00',
       'UTC max object unchanged after failed set_time_zone');

    # to_ad_datetime vs to_timestamp consistency in both zones
    my $t = 1719249000;
    my $nst = NepaliDateTime::DateTime->from_timestamp($t);
    my $utc = NepaliDateTime::DateTime->from_timestamp($t, time_zone => 'UTC');
    my ($uy, $um, $ud, $uh, $umi, $us, $uus) = $utc->to_ad_datetime();
    is([$uy, $um, $ud, $uh, $umi, $us, $uus], [2024, 6, 24, 17, 10, 0, 0],
       'to_ad_datetime on UTC object returns UTC AD wall time');
    my ($ny, $nm, $nd, $nh, $nmi, $ns, $nus) = $nst->to_ad_datetime();
    is([$ny, $nm, $nd, $nh, $nmi, $ns, $nus], [2024, 6, 24, 22, 55, 0, 0],
       'to_ad_datetime on NST object returns NST AD wall time');
};

# ===========================================================================
# 2. replace(time_zone => ...) and unknown-key rejection
# ===========================================================================
subtest 'replace time_zone re-labelling and unknown keys' => sub {
    my $dt = NepaliDateTime::DateTime->new(2081, 3, 15, 10, 0, 0);
    my $relabelled = $dt->replace(time_zone => 'UTC');
    is($relabelled->isoformat(), '2081-03-15T10:00:00+00:00',
       'replace(time_zone => UTC) keeps wall time, changes zone');
    is($relabelled - $dt, 20700,
       're-labelled UTC 10:00 is 20700s (5h45m) later than NST 10:00');
    is($dt->tzname(), 'NST', 'original object unchanged');

    like(dies { $dt->replace(time_zone => 'EST') }, qr/time_zone/,
         'replace rejects invalid time_zone');
    like(dies { $dt->replace(hours => 5) }, qr/unknown field/,
         'DateTime->replace rejects unknown keys');
    like(dies { NepaliDateTime::Date->new(2081, 3, 15)->replace(days => 1) },
         qr/unknown field/, 'Date->replace rejects unknown keys');
};

# ===========================================================================
# 3. strptime ISO-8601 Z support and %z/%Z conflict detection
# ===========================================================================
subtest 'strptime Z designator and %z/%Z conflict checks' => sub {
    my $dt_z = NepaliDateTime::DateTime->strptime('2081-03-15T14:30:00Z', '%Y-%m-%dT%H:%M:%S%z');
    is($dt_z->isoformat(), '2081-03-15T14:30:00+00:00', '%z accepts ISO-8601 Z as UTC');
    ok($dt_z->is_utc(), 'Z produces UTC object');

    # Matching %z and %Z succeed
    my $ok1 = NepaliDateTime::DateTime->strptime('2081-03-15 14:30:00 +05:45 NST', '%Y-%m-%d %H:%M:%S %z %Z');
    is($ok1->tzname(), 'NST', 'matching +05:45 and NST succeeds');
    my $ok2 = NepaliDateTime::DateTime->strptime('2081-03-15 14:30:00 Z UTC', '%Y-%m-%d %H:%M:%S %z %Z');
    is($ok2->tzname(), 'UTC', 'matching Z and UTC succeeds');

    # Contradictory %z and %Z croak
    like(dies { NepaliDateTime::DateTime->strptime('2081-03-15 14:30:00 +05:45 UTC', '%Y-%m-%d %H:%M:%S %z %Z') },
         qr/conflicting time zone/, 'conflicting +05:45 and UTC croaks');
    like(dies { NepaliDateTime::DateTime->strptime('2081-03-15 14:30:00 +00:00 NST', '%Y-%m-%d %H:%M:%S %z %Z') },
         qr/conflicting time zone/, 'conflicting +00:00 and NST croaks');
    like(dies { NepaliDateTime::DateTime->strptime('2081-03-15 14:30:00 Z NST', '%Y-%m-%d %H:%M:%S %z %Z') },
         qr/conflicting time zone/, 'conflicting Z and NST croaks');
};

# ===========================================================================
# 4. Time-interval arithmetic, zone invariance, and microsecond precision
# ===========================================================================
subtest 'time intervals: zone invariance, microseconds, and variable BS months' => sub {
    my $a_nst = NepaliDateTime::DateTime->new(2081, 3, 15, 10, 0, 0, 800000);
    my $b_nst = NepaliDateTime::DateTime->new(2081, 3, 15, 10, 0, 1, 200000);
    ok(abs(($b_nst - $a_nst) - 0.4) < 1e-9, '0.4s across second boundary');
    ok(abs(($a_nst - $b_nst) + 0.4) < 1e-9, '-0.4s reversed');

    # Zone invariance of subtraction
    my $a_utc = $a_nst->clone()->set_time_zone('UTC');
    my $b_utc = $b_nst->clone()->set_time_zone('UTC');
    ok(abs(($b_utc - $a_nst) - 0.4) < 1e-9, 'UTC - NST interval matches NST - NST');
    ok(abs(($b_nst - $a_utc) - 0.4) < 1e-9, 'NST - UTC interval matches NST - NST');
    ok(abs(($b_utc - $a_utc) - 0.4) < 1e-9, 'UTC - UTC interval matches NST - NST');

    # Sorting mixed NST and UTC datetimes
    my $t1 = NepaliDateTime::DateTime->from_timestamp(1719249000, utc => 1);
    my $t2 = NepaliDateTime::DateTime->from_timestamp(1719249060);              # NST, +60s
    my $t3 = NepaliDateTime::DateTime->from_timestamp(1719249120, utc => 1);  # UTC, +120s
    my @sorted = sort { $a <=> $b } ($t3, $t1, $t2);
    is([map { $_->to_timestamp() } @sorted], [1719249000, 1719249060, 1719249120],
       'sort { $a <=> $b } orders mixed NST/UTC datetimes by instant');

    # Variable BS month-length intervals (BS 2081: Baishakh=31, Jestha=32, Asar=31, Poush=29)
    my $bai  = NepaliDateTime::DateTime->new(2081, 1, 1, 12, 0, 0);
    my $jes  = NepaliDateTime::DateTime->new(2081, 2, 1, 12, 0, 0);
    my $pou  = NepaliDateTime::DateTime->new(2081, 9, 1, 12, 0, 0);
    is($bai->add_months(1) - $bai, 31 * 86400, '31-day BS month interval = 31*86400s');
    is($jes->add_months(1) - $jes, 32 * 86400, '32-day BS month interval = 32*86400s');
    is($pou->add_months(1) - $pou, 29 * 86400, '29-day BS month interval = 29*86400s');

    # Fractional add_minutes / add_hours
    my $base = NepaliDateTime::DateTime->new(2081, 3, 15, 10, 0, 0);
    is($base->add_hours(0.5) - $base, 1800, 'add_hours(0.5) = 1800s');
    is($base->add_minutes(1.5) - $base, 90, 'add_minutes(1.5) = 90s');
};

# ===========================================================================
# 5. IEEE 754 microsecond rounding & carry in from_timestamp / add_seconds
# ===========================================================================
subtest 'IEEE 754 microsecond rounding and carry' => sub {
    # Values notorious for binary float representation (x.29 -> .2899999...)
    is(NepaliDateTime::DateTime->from_timestamp(1719249000.29)->microsecond(), 290000,
       'from_timestamp(.29) rounds to 290000 us (not 289999)');
    is(NepaliDateTime::DateTime->from_timestamp(1719249000.14)->microsecond(), 140000,
       'from_timestamp(.14) rounds to 140000 us');
    is(NepaliDateTime::DateTime->from_timestamp(1719249000.07)->microsecond(), 70000,
       'from_timestamp(.07) rounds to 70000 us');

    # Rounding up to 1_000_000 carries cleanly into next second
    my $carry = NepaliDateTime::DateTime->from_timestamp(1719249000.9999999, utc => 1);
    is($carry->isoformat(), '2081-03-10T17:10:01+00:00',
       'from_timestamp(.9999999) carries cleanly into next second');

    my $dt = NepaliDateTime::DateTime->new(2081, 3, 15, 10, 0, 0);
    is($dt->add_seconds(0.29)->microsecond(), 290000,
       'add_seconds(0.29) gives 290000 us');
    is($dt->add_seconds(-0.07)->time_string(), '09:59:59.930000',
       'add_seconds(-0.07) gives 930000 us');
    is($dt->add_seconds(0.9999999)->time_string(), '10:00:01',
       'add_seconds(0.9999999) carries cleanly into next second');
};

# ===========================================================================
# 6. Mixed Date/DateTime comparison symmetry and non-object comparisons
# ===========================================================================
subtest 'mixed Date/DateTime comparisons croak symmetrically' => sub {
    my $d  = NepaliDateTime::Date->new(2081, 3, 15);
    my $dt = NepaliDateTime::DateTime->new(2081, 3, 15, 14, 30, 0);

    for my $op (qw(== != < <= > >= <=>)) {
        ok(dies { eval "\$d $op \$dt"  or die $@ if $@; my $r = eval "\$d $op \$dt";  die $@ if $@ },
           "Date $op DateTime dies");
        ok(dies { my $r = eval "\$dt $op \$d";  die $@ if $@ },
           "DateTime $op Date dies");
    }

    ok(dies { my $x = ($d == 5) },     'Date == number dies');
    ok(dies { my $x = (5 < $d) },      'number < Date dies');
    ok(dies { my $x = ($dt == 5) },    'DateTime == number dies');
    ok(dies { my $x = (5 < $dt) },     'number < DateTime dies');
};

# ===========================================================================
# 7. Strict input validation (zero warnings)
# ===========================================================================
subtest 'strict validation without warnings' => sub {
    my $warnings = '';
    local $SIG{__WARN__} = sub { $warnings .= $_[0] };

    # Invalid Gregorian dates in from_ad / from_ad_datetime
    ok(dies { NepaliDateTime::Date->from_ad(2023, 2, 29) }, 'non-leap Feb 29 rejected');
    ok(dies { NepaliDateTime::Date->from_ad(2024, 2, 30) }, 'Feb 30 rejected');
    ok(dies { NepaliDateTime::Date->from_ad(2024, 4, 31) }, 'Apr 31 rejected');
    ok(dies { NepaliDateTime::Date->from_ad(2024, 13, 1) }, 'month 13 rejected');
    ok(dies { NepaliDateTime::Date->from_ad(2024, 0, 15) }, 'month 0 rejected');
    ok(dies { NepaliDateTime::Date->from_ad(2024, 2, 0) },  'day 0 rejected');
    ok(dies { NepaliDateTime::Date->from_ad(2024, 2, 15.5) }, 'fractional AD day rejected');
    ok(dies { NepaliDateTime::Date->from_ad(undef, 1, 1) }, 'undef AD year rejected');
    ok(dies { NepaliDateTime::DateTime->from_ad_datetime(2023, 2, 29, 12, 0, 0) },
       'from_ad_datetime rejects invalid AD date');
    # Valid leap day works
    is(NepaliDateTime::Date->from_ad(2024, 2, 29)->to_ad_string(), '2024-02-29',
       'leap day 2024-02-29 round-trips cleanly');

    # Non-numeric / undef arguments
    my $d  = NepaliDateTime::Date->new(2081, 3, 15);
    my $dt = NepaliDateTime::DateTime->new(2081, 3, 15, 10, 0, 0);
    ok(dies { NepaliDateTime::Date->new(2081, 3, 'abc') },     'non-numeric day dies');
    ok(dies { NepaliDateTime::Date->new(2081, 3, '15abc') },   'trailing-garbage day dies');
    ok(dies { $d + 'abc' },                                    'date + non-numeric dies');
    ok(dies { $dt->add_minutes(undef) },                       'add_minutes(undef) dies');
    ok(dies { $dt->add_hours(undef) },                         'add_hours(undef) dies');
    ok(dies { $dt->add_seconds('abc') },                       'add_seconds(abc) dies');
    ok(dies { NepaliDateTime::Date->from_ordinal(1.5) },       'from_ordinal(1.5) dies');
    ok(dies { NepaliDateTime::Date->from_ordinal(undef) },     'from_ordinal(undef) dies');
    ok(dies { NepaliDateTime::Date->from_timestamp(undef) },   'from_timestamp(undef) dies');
    ok(dies { NepaliDateTime::Date->from_timestamp('abc') },   'from_timestamp(abc) dies');
    ok(dies { NepaliDateTime::DateTime->from_timestamp('abc') }, 'DateTime from_timestamp(abc) dies');

    # Trailing newline rejection in from_iso and strptime
    ok(dies { NepaliDateTime::Date->from_iso("2081-03-15\n") }, 'from_iso rejects trailing newline');
    ok(dies { NepaliDateTime::Date->from_iso(undef) },          'from_iso(undef) dies');
    ok(dies { NepaliDateTime::Date->strptime("2081-03-15\n", '%Y-%m-%d') },
       'strptime rejects trailing newline');
    ok(dies { NepaliDateTime::Date->strptime(undef, '%Y-%m-%d') }, 'strptime(undef, ...) dies');

    # Weekday helper validation
    ok(dies { $d->nth_weekday_of_month(0, 6) },  'nth_weekday_of_month n=0 dies');
    ok(dies { $d->nth_weekday_of_month(1, 7) },  'nth_weekday_of_month weekday=7 dies');
    ok(dies { $d->last_weekday_of_month(-1) },   'last_weekday_of_month weekday=-1 dies');
    ok(dies { $d->next_weekday(7) },             'next_weekday weekday=7 dies');
    ok(dies { $d->prev_weekday(undef) },         'prev_weekday undef dies');

    # is_valid / days_in_month_for without warnings
    ok(!NepaliDateTime::Date->is_valid(undef, 3, 15),   'is_valid(undef) false');
    ok(!NepaliDateTime::Date->is_valid(2081, 'abc', 1), 'is_valid(abc) false');
    ok(dies { NepaliDateTime::Date->days_in_month_for(undef, 3) }, 'days_in_month_for(undef) dies');

    is($warnings, '', 'zero warnings emitted during all validation checks');
};

# ===========================================================================
# 8. POD cleanliness check (Pod::Checker)
# ===========================================================================
subtest 'POD syntax and internal links check' => sub {
    require Pod::Checker;
    for my $mod (qw(
        lib/NepaliDateTime.pm
        lib/NepaliDateTime/Data.pm
        lib/NepaliDateTime/Date.pm
        lib/NepaliDateTime/DateTime.pm
    )) {
        my $path = "$FindBin::Bin/../$mod";
        my $err_out = '';
        open my $efh, '>', \$err_out or die $!;
        my $checker = Pod::Checker->new(-warnings => 1);
        $checker->parse_from_file($path, $efh);
        close $efh;
        is($checker->num_errors(),   0, "$mod has 0 POD errors" . ($err_out ? " ($err_out)" : ''));
        is($checker->num_warnings(), 0, "$mod has 0 POD warnings" . ($err_out ? " ($err_out)" : ''));
    }
};

done_testing();
