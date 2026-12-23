package Time::ToHash;

use strict;
use warnings;
use feature 'state';
use Exporter 'import';
require XSLoader;

our $VERSION = '1.100';

our @EXPORT_OK   = qw(format_datetime format_datetime_cached);
our %EXPORT_TAGS = ( all => \@EXPORT_OK );

XSLoader::load('Time::ToHash', $VERSION);

use constant CACHE_LIMIT => 10_000;

sub format_datetime_cached {
    my @args = @_[0 .. 3];
    return undef unless defined $args[0];

    state %cache;
    state @queue;

    # length-prefixed, so no argument value can collide with a separator
    my $key = join '', map { defined $_ ? length($_) . ":$_" : '-' } @args;

    unless (exists $cache{$key}) {
        delete $cache{ shift @queue } if @queue >= CACHE_LIMIT;
        $cache{$key} = format_datetime(@args);
        push @queue, $key;
    }

    # a copy, so callers cannot modify the cached entry
    my $hit = $cache{$key};
    return $hit ? {%$hit} : undef;
}

1;

__END__

=encoding UTF-8

=head1 NAME

Time::ToHash - turn an epoch or date string into a hash of localized date parts

=head1 SYNOPSIS

    use Time::ToHash qw(format_datetime format_datetime_cached);

    my $dt = format_datetime("2025-06-16T12:00:00", "Europe/Berlin", "de_DE")
        or die "invalid date";

    print $dt->{weekday_long}, "\n";    # Montag
    print $dt->{date_name}, "\n";       # 16.06.2025

    my $ev = format_datetime_cached(1735210800, "UTC", "en_US", "start_");
    print $ev->{start_month_long}, "\n";    # December

=head1 DESCRIPTION

An XS module that uses ICU to parse a date and return its parts in one hash,
without creating date objects. ICU handles are kept per interpreter and reused
while the time zone and locale stay the same. Changing either one rebuilds them,
so grouping large batches by zone and locale is faster than alternating.

=head1 FUNCTIONS

Nothing is exported by default.

=head2 format_datetime($input, $tz, $locale, $prefix)

All arguments but the first are optional. C<undef> or an empty string selects
the default.

=over

=item $input

Epoch seconds or a date string, see L</INPUT FORMATS>.

=item $tz

ICU time zone ID such as C<Europe/Berlin> or C<GMT+02:00>. Default C<UTC>.

=item $locale

ICU locale ID such as C<de_DE>. Default C<de_DE>.

=item $prefix

String put in front of every key.

=back

Returns a hash reference, or C<undef> if the input is not valid, the time zone
is unknown, an argument is too long (zone: 127 bytes, locale: 156 bytes), or
the result lies outside the years 1 to 9999. Bad data does not make it die.

=head2 format_datetime_cached($input, $tz, $locale, $prefix)

The same result, memoized (up to 10,000 entries per thread, oldest removed
first). Every call returns its own copy of the hash. Failures are cached too.

=head1 INPUT FORMATS

Numbers, or strings that look like one, are epoch seconds. Decimals are
allowed. Note that C<"20251226"> is therefore an epoch, not a date.

Date strings must match this form completely:

    YYYY-MM-DD[(T| )HH:MM[:SS[.fff]][Z|(+|-)HH[[:]MM]]]

All fields have a fixed width and are range checked. A date without a time
means 00:00:00. With C<Z> or an offset the string names an exact instant, which
is converted to C<$tz>. Without one it is local time in C<$tz>.

A local time skipped by daylight saving moves forward by the gap. A local time
that occurs twice resolves to the second occurrence.

=head1 OUTPUT KEYS

Examples are for C<2025-12-26 23:45:00> in C<Europe/Berlin>, C<de_DE>.

    year, month, day        2025, 12, 26
    hour, minute, second    23, 45, 0
    epoch                   1766789100
    dow_iso                 5    (Monday = 1)
    doy                     360
    date                    2025-12-26
    time                    23:45:00
    time_hm                 23:45
    datetime                2025-12-26 23:45:00
    iso8601_basic           20251226T234500
    rfc5545                 20251226T234500    (local time, for ICS)
    date_name               26.12.2025
    weekday_long            Freitag
    weekday_short           Fr.
    month_long              Dezember
    month_short             Dez.
    rfc822                  Fri, 26 Dec 2025 23:45:00 +0100    (English)
    rfc3339                 2025-12-26T22:45:00Z    (always UTC)

All values except C<rfc3339> are in C<$tz>. Localized values are Perl character
strings, so set an encoding layer for output. Their exact spelling depends on
the installed ICU version. Numeric fields use the proleptic Gregorian calendar;
locales with another default calendar use it for localized values.

=head1 THREADS

Safe with Perl ithreads. Each thread creates its own ICU handles.

=head1 INSTALLATION

ICU and its headers are required (Debian/Ubuntu: C<libicu-dev> and
C<pkg-config>). C<Makefile.PL> asks C<pkg-config> for the flags. Set
C<ICU_CFLAGS> and C<ICU_LIBS> to override them.

=head1 AUTHOR

Milan Chrobok <mc@radiopiloten.de>

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2025-2026 Milan Chrobok. This is free software under the GNU
General Public License, version 3 or later.

=cut
