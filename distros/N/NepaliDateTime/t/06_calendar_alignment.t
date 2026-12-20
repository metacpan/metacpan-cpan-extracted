#!/usr/bin/env perl
# t/06_calendar_alignment.t – tests for print_calendar column alignment
#
# Since v0.04 print_calendar() prints an ENGLISH calendar only: the
# Devanagari calendar rendering was withdrawn because its cell columns
# could not be aligned reliably across real-world renderers (they advance
# Devanagari per codepoint, per shaped grapheme, or double width).  The
# removed options (devanagari, devanagari_width, zero_pad, full_names)
# must croak with an explanatory message instead of silently printing
# something else.
#
# For the English calendar:
#   * every cell is right-justified within a $width-column slot, so
#     cell k spans columns [k*(width+1) .. k*(width+1)+width-1] and every
#     column shares its right edge with the weekday name above it —
#     byte-identical to the Python nepali_datetime calendar() layout;
#   * the title is centred over the grid;
#   * the last, partial week row has no trailing space;
#   * every month of 1975-2100 renders perfectly aligned (1,512 calendars).
use FindBin;
use lib "$FindBin::Bin/../lib";
use Test2::V1 '-ipP';
use Encode qw(decode);

use NepaliDateTime::Date;

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

# Capture print_calendar output as decoded characters.
sub capture_cal {
    my ($date, %opts) = @_;
    open(my $fh, '>:encoding(UTF-8)', \my $buf) or die $!;
    my $old = select $fh;
    $date->print_calendar(%opts);
    select $old;
    close $fh;
    return decode('UTF-8', $buf);
}

# Strip leading/trailing blank lines of a calendar block.
sub trim_lines {
    my @lines = split /\n/, $_[0], -1;
    shift @lines while @lines && $lines[0] =~ /^\s*$/;
    pop    @lines while @lines && $lines[-1] =~ /^\s*$/;
    return @lines;
}

# Non-space runs of a line as [start, exclusive_end].  The calendar is
# pure ASCII, so columns are plain character indices.
sub runs {
    my ($line) = @_;
    my @runs;
    while ($line =~ /(\S+)/g) {
        push @runs, [ $-[0], $+[0] ];
    }
    return @runs;
}

# Every grid cell (rows after the title) must end exactly at its slot's
# right edge k*(width+1)+width and start inside its slot.
sub count_exact_failures {
    my ($lines, $width) = @_;
    my $bad = 0;
    for my $row (@$lines[1 .. $#$lines]) {
        for my $run (runs($row)) {
            my ($s, $e) = @$run;
            my $k = int($s / ($width + 1));
            $bad++ if $e != $k * ($width + 1) + $width;
            $bad++ if $s % ($width + 1) == $width;   # starts in separator
        }
    }
    return $bad;
}

# ---------------------------------------------------------------------------
# 1. _pad_cell – ASCII right-justification and truncation
# ---------------------------------------------------------------------------
subtest '_pad_cell' => sub {
    is(NepaliDateTime::Date::_pad_cell('Sun', 4), ' Sun', 'right-justified');
    is(NepaliDateTime::Date::_pad_cell('9', 4),    '   9', 'digit right-justified');
    is(NepaliDateTime::Date::_pad_cell('Sun', 2),   'Su', 'truncated to width');
    is(NepaliDateTime::Date::_pad_cell('Sun', 3),  'Sun', 'exact fit, no padding');
    is(NepaliDateTime::Date::_pad_cell('', 3),    '   ', 'empty cell is all spaces');
};

# ---------------------------------------------------------------------------
# 2. Removed Devanagari calendar options croak with an explanation
# ---------------------------------------------------------------------------
subtest 'removed Devanagari calendar options croak' => sub {
    my $d = NepaliDateTime::Date->new(2081, 3, 1);
    for my $opt (qw(devanagari devanagari_width zero_pad full_names)) {
        my $err = dies { $d->print_calendar($opt => 1) };
        ok($err, "print_calendar($opt => 1) dies");
        like($err, qr/\Q$opt\E/, "message names the '$opt' option");
        like($err, qr/removed in v0\.04/, 'message mentions the removal version');
        like($err, qr/English calendar only/, 'message states the English-only behaviour');
    }
    my $err = dies { $d->print_year_calendar(devanagari => 1) };
    ok($err, 'print_year_calendar(devanagari => 1) dies too (options are forwarded)');
    ok(lives { capture_cal($d, highlight => 0) }, 'valid options still work');
};

# ---------------------------------------------------------------------------
# 3. English calendar matches the Python nepali_datetime layout
# ---------------------------------------------------------------------------
subtest 'English calendar layout (Python parity)' => sub {
    my $d = NepaliDateTime::Date->new(2083, 8, 1);    # Mangsir 2083
    my @lines = trim_lines(capture_cal($d, highlight => 0));

    is($lines[1], ' Sun  Mon  Tue  Wed  Thu  Fri  Sat',
        'weekday header right-justified like Python nepali_datetime');
    is($lines[2], '             1    2    3    4    5', 'first week row');
    is($lines[3], '   6    7    8    9   10   11   12', 'second week row');
    is($lines[-1], '  27   28   29', 'last row has no trailing space');
    is(index($lines[0], 'Mangsir 2083'), 11, 'title centred (11 leading columns)');

    is(count_exact_failures(\@lines, 4), 0,
        'every cell ends exactly at its column right edge (width 4)');

    # All days 1..29 present exactly once (Mangsir 2083 has 29 days)
    my $all = join ' ', @lines[2 .. $#lines];
    my $sum = 0; my $count = 0;
    while ($all =~ /(\d+)/g) { $sum += $1; $count++; }
    is($count, 29, 'all 29 day numbers present');
    is($sum, 29 * 30 / 2, 'day numbers are 1..29 each exactly once');

    # The output is pure ASCII (romanised names, ASCII digits)
    ok($all !~ /[^\x20-\x7E]/, 'calendar body is pure ASCII');
};

# ---------------------------------------------------------------------------
# 4. Custom widths
# ---------------------------------------------------------------------------
subtest 'custom widths' => sub {
    for my $width (3, 5, 6, 8) {
        for my $case ([2083, 8], [2081, 3], [2100, 12]) {
            my ($y, $m) = @$case;
            my $d = NepaliDateTime::Date->new($y, $m, 1);
            my @lines = trim_lines(capture_cal($d, highlight => 0, width => $width));
            is(count_exact_failures(\@lines, $width), 0,
                sprintf('%d-%d width=%d: aligned', $y, $m, $width));
        }
    }
};

# ---------------------------------------------------------------------------
# 5. Whole-range sweep (every month 1975..2100): perfectly aligned
# ---------------------------------------------------------------------------
subtest 'alignment sweep 1975-2100' => sub {
    my $fails = 0;
    my $n = 0;
    for my $y (1975 .. 2100) {
        for my $m (1 .. 12) {
            my $d = NepaliDateTime::Date->new($y, $m, 1);
            my @lines = trim_lines(capture_cal($d, highlight => 0));
            $fails += count_exact_failures(\@lines, 4);
            $n++;
        }
    }
    is($fails, 0, "all $n English calendars perfectly aligned");
};

done_testing();
