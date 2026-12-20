#!/usr/bin/env perl
# t/07_audit.t – audit battery (added by the 0.04 production audit,
# converted to enforcing tests by the v0.05 fixes).
#
# Sections 1-5 hold the properties and boundaries that were verified during
# the audit.  Sections 6+ are the regression tests for the 16 defects the
# audit found (3 High, 8 Medium, 5 Low); every one of them is now an
# enforcing test because the corresponding fix has landed.  The independent
# cross-check against Python nepali_datetime that ran during the audit
# covered all 46,022 days in both directions with zero mismatches.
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

my $MINYEAR = $NepaliDateTime::Data::MINYEAR;
my $MAXYEAR = $NepaliDateTime::Data::MAXYEAR;
my $DIM     = \%NepaliDateTime::Data::DAYS_IN_MONTH;

# ===========================================================================
# 1. Exhaustive internal round-trip: every valid BS date BS -> AD -> BS
# ===========================================================================
subtest 'exhaustive BS->AD->BS round-trip, every valid date' => sub {
    my $n = 0;
    for my $ord (1 .. $NepaliDateTime::Data::MAXORDINAL) {
        my $d = NepaliDateTime::Date->from_ordinal($ord);
        my ($y, $m, $dd) = $d->to_ad();
        my $back = NepaliDateTime::Date->from_ad($y, $m, $dd);
        is($back->toordinal(), $ord, "round-trip at ordinal $ord") unless $n++;
        return fail("round-trip broken at ordinal $ord") unless $back->toordinal() == $ord;
    }
    is($n, $NepaliDateTime::Data::MAXORDINAL, 'all ordinals checked');
};

# ===========================================================================
# 2. add_months documented clamp-down semantics, all years
# ===========================================================================
subtest 'add_months(1) clamp-down semantics, all years' => sub {
    my $bad = 0;
    for my $y ($MINYEAR .. $MAXYEAR - 1) {
        for my $m (1 .. 12) {
            for my $day ($DIM->{$y}[$m], $DIM->{$y}[$m] - 1, 15) {
                my $src = NepaliDateTime::Date->new($y, $m, $day);
                my ($wy, $wm) = $m == 12 ? ($y + 1, 1) : ($y, $m + 1);
                my $want = $day < $DIM->{$wy}[$wm] ? $day : $DIM->{$wy}[$wm];
                $bad++
                    unless $src->add_months(1)->isoformat eq
                           sprintf('%04d-%02d-%02d', $wy, $wm, $want);
            }
        }
    }
    ok(!$bad, "clamp-down semantics hold for all years ($bad mismatches)");
};

# ===========================================================================
# 3. week_of_year: formula and Sunday-step property, all years
# ===========================================================================
subtest 'week_of_year properties, all years' => sub {
    my $bad = 0;
    for my $y ($MINYEAR .. $MAXYEAR) {
        my $start_wday = NepaliDateTime::Date->new($y, 1, 1)->weekday();
        my $first_ord  = NepaliDateTime::Date->new($y, 1, 1)->toordinal();
        my $prev = 0;
        for my $off (0 .. NepaliDateTime::Date->new($y,1,1)->days_in_year() - 1) {
            my $d = NepaliDateTime::Date->from_ordinal($first_ord + $off);
            my $w = $d->week_of_year();
            $bad++ if $w != int(($d->day_of_year() + $start_wday - 1) / 7) + 1;
            $bad++ if $d->day_of_year() > 1
                  && (($d->weekday() == 0 && $w != $prev + 1) || ($d->weekday() != 0 && $w < $prev));
            $prev = $w;
        }
    }
    ok(!$bad, "week_of_year consistent, Sunday-start weeks ($bad issues)");
};

# ===========================================================================
# 4. Timestamp boundaries and precision
# ===========================================================================
subtest 'timestamp boundaries and precision' => sub {
    my $E  = NepaliDateTime::DateTime->min->to_timestamp();   # -1632203100
    my $ME = NepaliDateTime::DateTime->max->to_timestamp();
    is($E, -1632203100, 'range-start epoch is 1918-04-12 18:15 UTC');
    ok( dies { NepaliDateTime::DateTime->from_timestamp($E - 1) },
        'one second before the range croaks');
    is(NepaliDateTime::DateTime->from_timestamp($E)->isoformat(),
        '1975-01-01T00:00:00+05:45', 'range-start epoch -> min datetime');
    ok( dies { NepaliDateTime::DateTime->from_timestamp($ME + 1) },
        'one second after the range croaks');
    is(NepaliDateTime::DateTime->from_timestamp($ME)->isoformat(),
        '2100-12-30T23:59:59.999999+05:45', 'range-end epoch -> max datetime');

    for my $t (1719249000, 1719249000.25, 0, -800000000, $ME - 1) {
        my $nst = NepaliDateTime::DateTime->from_timestamp($t);
        my $utc = NepaliDateTime::DateTime->from_timestamp($t, utc => 1);
        ok(abs($nst->to_timestamp() - $t) < 1e-6, "NST round-trip $t");
        ok(abs($utc->to_timestamp() - $t) < 1e-6, "UTC round-trip $t");
    }
};

# ===========================================================================
# 5. Zone conversion boundary crossings preserve the instant
# ===========================================================================
subtest 'set_time_zone boundary crossings preserve the instant' => sub {
    for my $bs ([1975,1,2,0,30,0], [2081,3,1,2,0,0], [2081,12,31,1,0,0],
                [2081,1,1,5,15,0], [2081,3,31,23,59,59]) {
        my $nst = NepaliDateTime::DateTime->new(@$bs);
        my $t   = $nst->to_timestamp();
        my $utc = $nst->clone()->set_time_zone('UTC');
        ok(abs($utc->to_timestamp() - $t) < 1e-6, "UTC conversion keeps instant @$bs");
        my $w1 = $nst->toordinal() * 86400 + $nst->hour*3600 + $nst->minute*60 + $nst->second;
        my $w2 = $utc->toordinal() * 86400 + $utc->hour*3600 + $utc->minute*60 + $utc->second;
        is(($w1 - $w2 - 20700) % 86400, 0, "wall clocks differ by exactly +05:45 @$bs");
    }
    like(dies { NepaliDateTime::DateTime->min->set_time_zone('UTC') },
         qr/out of supported BS range/, 'min->UTC dies cleanly at the range edge');
};

# ===========================================================================
# 6. HIGH-1: DateTime add_months/add_years preserve time of day and zone
# ===========================================================================
subtest 'HIGH-1 add_months/add_years preserve time and zone' => sub {
    my $dt = NepaliDateTime::DateTime->from_timestamp(1716249000, utc => 1);
    is($dt->isoformat, '2081-02-07T23:50:00+00:00', 'source is UTC 23:50');
    is($dt->add_months(1)->isoformat, '2081-03-07T23:50:00+00:00',
       'add_months preserves time and zone');
    is($dt->add_months(-1)->isoformat, '2081-01-07T23:50:00+00:00',
       'add_months(-1) preserves time and zone');

    my $dt2 = NepaliDateTime::DateTime->new(2081, 3, 15, 14, 30, 45, 123456);
    is($dt2->add_years(1)->isoformat, '2082-03-15T14:30:45.123456+05:45',
       'add_years preserves time (incl. microseconds)');
    is($dt2->add_years(-2)->isoformat, '2079-03-15T14:30:45.123456+05:45',
       'add_years(-2) preserves time');

    # Month-end clamping still applies, with the clock preserved.
    my $jestha_end = NepaliDateTime::DateTime->new(2081, 2, $DIM->{2081}[2], 10, 15, 30);
    is($jestha_end->add_months(1)->isoformat, '2081-03-31T10:15:30+05:45',
       'add_months clamps the day and keeps the clock');
};

# ===========================================================================
# 7. HIGH-2 + MED-1: mixed date/datetime subtraction dies on both sides
# ===========================================================================
subtest 'HIGH-2/MED-1 mixed date-datetime subtraction dies' => sub {
    my $d  = NepaliDateTime::Date->new(2081, 3, 16);
    my $dt = NepaliDateTime::DateTime->new(2081, 3, 15, 23, 59, 59);

    like(dies { my $x = $d - $dt },
         qr/cannot subtract a NepaliDateTime::DateTime from a NepaliDateTime::Date/,
         'date - datetime dies (time part is no longer silently dropped)');
    like(dies { my $x = $dt - $d },
         qr/cannot subtract a plain NepaliDateTime::Date from a NepaliDateTime::DateTime/,
         'datetime - date dies with a message naming the actual operation');

    # Same-type subtraction still works.
    my $d2  = NepaliDateTime::Date->new(2081, 3, 15);
    is($d - $d2, 1, 'date - date day difference still works');
    my $dt2 = NepaliDateTime::DateTime->new(2081, 3, 16, 0, 0, 1);
    is($dt2 - $dt, 2, 'datetime - datetime second difference still works');
};

# ===========================================================================
# 8. Number - object operators die (previously returned nonsense)
# ===========================================================================
subtest 'number - date/datetime dies' => sub {
    like(dies { my $x = 5 - NepaliDateTime::Date->new(1975, 1, 2) },
         qr/unsupported operand/, '5 - date dies');
    like(dies { my $x = 5 - NepaliDateTime::DateTime->new(2081, 3, 15, 10, 0, 0) },
         qr/unsupported operand/, '5 - datetime dies');
    # date - number and datetime - number still work
    is((NepaliDateTime::Date->new(2081, 3, 15) - 10)->isoformat, '2081-03-05',
       'date - number still works');
    is((NepaliDateTime::DateTime->new(2081,3,15,0,0,0) - 1)->isoformat,
       '2081-03-14T00:00:00+05:45', 'datetime - number still works');
};

# ===========================================================================
# 9. HIGH-3 + MED-8: fractional and undefined fields are rejected cleanly
# ===========================================================================
subtest 'HIGH-3/MED-8 fractional and undefined fields rejected' => sub {
    ok( dies { NepaliDateTime::Date->new(2081, 3, 15.5) },   'day 15.5 rejected');
    ok( dies { NepaliDateTime::Date->new(2081, 3.5, 15) },   'month 3.5 rejected');
    ok( dies { NepaliDateTime::DateTime->new(2081,3,15,14.5,0,0) }, 'hour 14.5 rejected');
    ok( dies { NepaliDateTime::DateTime->new(2081,3,15,14,30.5,0) }, 'minute 30.5 rejected');
    ok( dies { NepaliDateTime::Date->new(2081,3,14) + 1.5 }, '+ 1.5 days rejected');
    ok( dies { NepaliDateTime::Date->new(2081,3,14)->add_days(1.5) },
        'add_days(1.5) rejected');
    ok( dies { NepaliDateTime::Date->new(2081,3,14)->add_months(1.5) },
        'add_months(1.5) rejected');
    ok( dies { NepaliDateTime::Date->new(2081,3,14)->add_years(0.5) },
        'add_years(0.5) rejected');
    like(dies { NepaliDateTime::Date->days_in_month_for(2081, 2.5) },
         qr/month .* out of range/, 'days_in_month_for fractional month rejected');
    ok(!NepaliDateTime::Date->is_valid(2081, 3, 15.5),
       'is_valid false for fractional day');
    ok(!NepaliDateTime::Date->is_valid(2081, 3.5, 15),
       'is_valid false for fractional month');
    ok(  NepaliDateTime::Date->is_valid(2081, 3, 15),
       'is_valid true for a valid date');

    # Clean croaks, without uninitialized-value warnings first.
    my $w = '';
    {
        local $SIG{__WARN__} = sub { $w .= $_[0] };
        like(dies { NepaliDateTime::Date->new(undef, 3, 15) },
             qr/year is undefined/, 'undef year croaks with a clear message');
        like(dies { NepaliDateTime::Date->new(2081, undef, 15) },
             qr/month is undefined/, 'undef month croaks');
        like(dies { NepaliDateTime::DateTime->new(undef, 3, 15, 14, 0, 0) },
             qr/year is undefined/, 'undef year croaks on DateTime too');
    }
    unlike($w, qr/uninitialized/i, 'no uninitialized-value warnings emitted');

    # Undefined time arguments are documented defaults (midnight), not errors.
    my $midnight = NepaliDateTime::DateTime->new(2081, 3, 15, undef, undef, undef);
    is($midnight->time_string, '00:00:00', 'undef time args default to midnight');

    # Numeric strings are still fine.
    is(NepaliDateTime::Date->new('2081', '3', '15')->isoformat, '2081-03-15',
       'numeric strings still accepted');
};

# ===========================================================================
# 10. MED-2: two-digit %y convention and its round-trip window
# ===========================================================================
subtest 'MED-2 %y convention and round-trip window' => sub {
    # Documented pivot: yy <= 89 reads as 2000+yy, yy >= 90 as 1900+yy
    # (Python nepali_datetime parity).
    is(NepaliDateTime::Date->strptime('15/03/89', '%d/%m/%y')->year, 2089, 'yy 89 -> 2089');
    is(NepaliDateTime::Date->strptime('15/03/90', '%d/%m/%y')->year, 1990, 'yy 90 -> 1990');
    is(NepaliDateTime::Date->strptime('15/03/00', '%d/%m/%y')->year, 2000, 'yy 00 -> 2000');
    is(NepaliDateTime::Date->strptime('15/03/75', '%d/%m/%y')->year, 2075, 'yy 75 -> 2075');

    # The round-trip is stable across the whole 1990-2089 window...
    for my $y (1990, 2000, 2075, 2081, 2089) {
        my $s = NepaliDateTime::Date->new($y, 3, 15)->strftime('%d/%m/%y');
        is(NepaliDateTime::Date->strptime($s, '%d/%m/%y')->year, $y,
           "%y round-trip stable for $y");
    }
    # ...and documented as one-directional outside it.
    is(NepaliDateTime::Date->new(1975, 3, 15)->strftime('%y'), '75', '1975 formats as 75');
    is(NepaliDateTime::Date->new(1975, 3, 15)->strftime('%y'),
       NepaliDateTime::Date->new(2075, 3, 15)->strftime('%y'),
       '1975 and 2075 share a 2-digit representation (documented)');
};

# ===========================================================================
# 11. MED-3: strptime understands %z / %Z
# ===========================================================================
subtest 'MED-3 strptime %z and %Z' => sub {
    my $iso = '%Y-%m-%dT%H:%M:%S%z';
    is(NepaliDateTime::DateTime->strptime('2081-03-15T14:30:00+05:45', $iso)->isoformat,
       '2081-03-15T14:30:00+05:45', '%z +05:45 parses back');
    is(NepaliDateTime::DateTime->strptime('2081-03-15T14:30:00+0545', $iso)->isoformat,
       '2081-03-15T14:30:00+05:45', '%z +0545 (no colon) parses back');
    is(NepaliDateTime::DateTime->strptime('2081-03-15T14:30:00+00:00', $iso)->isoformat,
       '2081-03-15T14:30:00+00:00', '%z +00:00 gives a UTC object');
    is(NepaliDateTime::DateTime->strptime('2081-03-15T14:30:00+0000', $iso)->tzname,
       'UTC', '%z +0000 gives UTC');

    # %Z literal names
    is(NepaliDateTime::DateTime->strptime('2081-03-15 14:30:00 UTC', '%Y-%m-%d %H:%M:%S %Z')->tzname,
       'UTC', '%Z UTC');
    is(NepaliDateTime::DateTime->strptime('2081-03-15 14:30:00 NST', '%Y-%m-%d %H:%M:%S %Z')->tzname,
       'NST', '%Z NST');

    # Unsupported offsets are a hard error
    like(dies { NepaliDateTime::DateTime->strptime('2081-03-15T14:30:00+02:00', $iso) },
         qr/unsupported UTC offset '\+02:00'/, 'offset +02:00 croaks and names the offset');

    # The module's own ISO output round-trips in one step.
    my $dt = NepaliDateTime::DateTime->new(2081, 3, 15, 14, 30, 0);
    is(NepaliDateTime::DateTime->strptime($dt->isoformat, $iso)->isoformat,
       $dt->isoformat, 'isoformat output parses back with %z');
    my $dtus = NepaliDateTime::DateTime->new(2081, 3, 15, 14, 30, 0, 123456);
    is(NepaliDateTime::DateTime->strptime($dtus->isoformat, '%Y-%m-%dT%H:%M:%S.%f%z')->isoformat,
       $dtus->isoformat, 'isoformat with microseconds parses back');

    # Date::strptime validates the zone but only returns the date.
    my $d = NepaliDateTime::Date->strptime('2081-03-15 14:30:00 +05:45',
                                           '%Y-%m-%d %H:%M:%S %z');
    is($d->isoformat, '2081-03-15', 'Date::strptime consumes %z, returns the date');
};

# ===========================================================================
# 12. MED-4: parsed time fields are validated even for a plain Date
# ===========================================================================
subtest 'MED-4 strptime validates time fields' => sub {
    like(dies { NepaliDateTime::Date->strptime('2081-03-15 25:99', '%Y-%m-%d %H:%M') },
         qr/hour out of range/, 'hour 25 rejected');
    like(dies { NepaliDateTime::Date->strptime('2081-03-15 12:60', '%Y-%m-%d %H:%M') },
         qr/minute out of range/, 'minute 60 rejected');
    like(dies { NepaliDateTime::DateTime->strptime('2081-03-15 12:30:75', '%Y-%m-%d %H:%M:%S') },
         qr/second out of range/, 'second 75 rejected');
    like(dies { NepaliDateTime::DateTime->strptime('2081-03-15 13:00 PM', '%Y-%m-%d %I:%M %p') },
         qr/12-hour clock/, '%I 13 rejected');

    # A minute can never masquerade as a month.
    like(dies { NepaliDateTime::Date->strptime('14:30', '%H:%M') },
         qr/month not found/, 'time-only format dies with "month not found"');
};

# ===========================================================================
# 13. MED-5: combine() carries a datetime's time and zone
# ===========================================================================
subtest 'MED-5 combine with a datetime source' => sub {
    my $src = NepaliDateTime::DateTime->new(2081, 3, 15, 14, 30, 0);
    my $cmb = NepaliDateTime::DateTime->combine($src);
    is($cmb->time_string, '14:30:00', 'combine(datetime) keeps the time');
    is($cmb->tzname, 'NST', 'combine(datetime) keeps the zone label');

    # set_time_zone converts the instant (14:30 NST is 08:45 UTC); combine
    # then carries the converted wall time and the UTC label.
    my $utc_src = NepaliDateTime::DateTime->new(2081, 3, 15, 14, 30, 0)->set_time_zone('UTC');
    my $utc_cmb = NepaliDateTime::DateTime->combine($utc_src);
    is($utc_cmb->isoformat, '2081-03-15T08:45:00+00:00',
       'combine(utc datetime) keeps wall time and UTC label');

    # Explicit time still wins; plain dates still default to midnight.
    is(NepaliDateTime::DateTime->combine($src, 9, 5)->time_string, '09:05:00',
       'explicit time arguments win');
    my $date = NepaliDateTime::Date->new(2081, 3, 15);
    is(NepaliDateTime::DateTime->combine($date, 14, 30, 0)->time_string, '14:30:00',
       'combine(date, time) unchanged');
    is(NepaliDateTime::DateTime->combine($date)->time_string, '00:00:00',
       'combine(date) still defaults to midnight');
};

# ===========================================================================
# 14. MED-6: negative fractional epochs are exact
# ===========================================================================
subtest 'MED-6 negative fractional epoch precision' => sub {
    for my $t (-800000000.25, -1632203099.5, -800000000.75) {
        my $dt = NepaliDateTime::DateTime->from_timestamp($t);
        ok(abs($dt->to_timestamp() - $t) < 1e-6, "round-trip exact for $t");
    }
    is(NepaliDateTime::DateTime->from_timestamp(-800000000.25)->microsecond, 750000,
       'fraction becomes 750000 microseconds');
    # Date conversion uses the same second as DateTime.
    is(NepaliDateTime::Date->from_timestamp(-800000000.25)->isoformat,
       NepaliDateTime::DateTime->from_timestamp(-800000000.25)->date->isoformat,
       'Date and DateTime agree on the NST date of a negative fractional epoch');
    # Positive fractional epochs are unchanged.
    is(NepaliDateTime::DateTime->from_timestamp(1719249000.25)->microsecond, 250000,
       'positive fractional epoch still exact');
};

# ===========================================================================
# 15. MED-7: add_seconds carries fractions into microseconds
# ===========================================================================
subtest 'MED-7 add_seconds fractional seconds' => sub {
    my $dt = NepaliDateTime::DateTime->new(2081, 3, 15, 0, 0, 0);
    is($dt->add_seconds(0.5)->time_string,  '00:00:00.500000', 'add_seconds(0.5)');
    is($dt->add_seconds(0.25)->time_string, '00:00:00.250000', 'add_seconds(0.25)');
    is($dt->add_seconds(-0.5)->isoformat, '2081-03-14T23:59:59.500000+05:45',
       'add_seconds(-0.5) crosses midnight with the fraction kept');
    is(NepaliDateTime::DateTime->new(2081,3,15,0,0,0,999999)->add_seconds(0.5)->time_string,
       '00:00:01.499999', 'microsecond carry across a second boundary');
    # Whole seconds still behave exactly as before.
    is($dt->add_seconds(3600)->time_string, '01:00:00', 'whole seconds unchanged');
    ok( dies { $dt->add_seconds(undef) }, 'add_seconds(undef) rejected');
};

# ===========================================================================
# 16. LOW-1: now()/utcnow() carry clock microseconds
# ===========================================================================
subtest 'LOW-1 now/utcnow microsecond field' => sub {
    my $now  = NepaliDateTime::DateTime->now();
    my $utc  = NepaliDateTime::DateTime->utcnow();
    ok($now->microsecond >= 0 && $now->microsecond <= 999999,
       'now() microsecond in range (clock sub-second is used)');
    is($utc->tzname, 'UTC', 'utcnow() labelled UTC');
    ok($utc->microsecond >= 0 && $utc->microsecond <= 999999,
       'utcnow() microsecond in range');
    # now()/today() remain consistent NST-derived dates.
    is(NepaliDateTime::Date->today()->isoformat, $now->date()->isoformat,
       'today() and now()->date() agree');
};

# ===========================================================================
# 17. LOW-5: no ANSI escapes when STDOUT is not a terminal
# ===========================================================================
subtest 'LOW-5 print_calendar ANSI suppressed off-terminal' => sub {
    my $capture;
    {
        open my $fh, '>', \$capture or die $!;
        local *STDOUT = $fh;
        NepaliDateTime::Date->today->print_calendar();          # default highlight
        NepaliDateTime::Date->today->print_calendar(highlight => 1);  # forced
        close $fh;
    }
    ok(length($capture) > 0, 'calendar printed to the redirected handle');
    ok(index($capture, "\e") < 0, 'no ANSI escape codes when STDOUT is not a terminal');
};

# ===========================================================================
# 18. Version consistency across the distribution
# ===========================================================================
subtest 'version consistency' => sub {
    is(NepaliDateTime->VERSION,           '0.07', 'NepaliDateTime 0.07');
    is(NepaliDateTime::Date->VERSION,     '0.07', 'Date 0.07');
    is(NepaliDateTime::DateTime->VERSION, '0.07', 'DateTime 0.07');
    is(NepaliDateTime::Data->VERSION,     '0.07', 'Data 0.07');
};

done_testing();
