#!/usr/bin/env perl
# ABSTRACT: CachedContent reads its RFC 3339 stamps through Langertha::Moment->from_wire

use strict;
use warnings;

our $NOW;
BEGIN {
  # Freeze the clock age_seconds / is_expired compare against. Installed before
  # Langertha::CachedContent is compiled, so its `time` calls see it.
  *CORE::GLOBAL::time = sub () { defined $NOW ? $NOW : CORE::time() };
}

use Test2::Bundle::More;

use Langertha::CachedContent;

# createTime / updateTime / expireTime of a Gemini cachedContent are provider
# timestamps, so they go through the one lenient inbound door for those,
# Langertha::Moment->from_wire (ADR 0017, ADR 0018), not a second hand-rolled
# parser (k432). The stamps Google sends -- Z, fractional seconds, +HH:MM -- give
# the same epochs as before. Where from_wire reads more or less than the old regex
# did, the case is pinned below on purpose; and a bad stamp no longer makes
# age_seconds / is_expired die.

my $epoch = 1786442700;    # 2026-08-11T10:05:00Z

sub cache_with {
  my ( $field, $stamp ) = @_;
  return Langertha::CachedContent->from_hash({
    name  => 'cachedContents/stamp',
    model => 'models/gemini-2.5-pro',
    defined $stamp ? ( $field => $stamp ) : (),
  });
}

# age_seconds 1000 s after $epoch, or undef when the stamp is not read.
sub age_of {
  my ( $stamp ) = @_;
  local $NOW = $epoch + 1000;
  return cache_with( updateTime => $stamp )->age_seconds;
}

# is_expired one second before and exactly at $epoch.
sub expired_around {
  my ( $stamp ) = @_;
  my $cc = cache_with( expireTime => $stamp );
  my @at = map { local $NOW = $_; $cc->is_expired } $epoch - 1, $epoch;
  return \@at;
}

subtest 'the stamps Google sends: same epoch as before' => sub {
  for my $stamp (
    '2026-08-11T10:05:00Z',
    '2026-08-11T10:05:00.123456Z',
    '2026-08-11T10:05:00.999999999Z',    # the fraction is dropped, not rounded up
    '2026-08-11T12:05:00+02:00',
    '2026-08-11T05:05:00-05:00',
    '2026-08-11T10:05:00.5+00:00',
  ) {
    is( age_of($stamp), 1000, "$stamp: age_seconds" );
    is_deeply( expired_around($stamp), [ 0, 1 ], "$stamp: expires at the instant" );
  }
};

subtest 'unreadable before and after: no age, never expired' => sub {
  is( cache_with( updateTime => undef )->age_seconds, undef, 'no updateTime: age undef' );
  for my $stamp (
    'garbage',
    '2026-08-11',                  # a date is not an instant
    '2026-08-11T10:05:00',         # no offset: whose local time?
    ' 2026-08-11T10:05:00Z',       # surrounding whitespace is not trimmed
  ) {
    is( age_of($stamp), undef, "'$stamp': age_seconds undef" );
    is_deeply( expired_around($stamp), [ 0, 0 ], "'$stamp': is_expired stays false" );
  }
};

subtest 'more lenient than the old regex: these now read' => sub {
  for my $stamp (
    '2026-08-11T10:05Z',           # no seconds
    '2026-08-11 10:05:00Z',        # space instead of the T
    '2026-08-11t10:05:00z',        # lowercase t / z
    '2026-08-11T12:05:00+0200',    # offset without its colon
    '1786442700',                  # a bare epoch
  ) {
    is( age_of($stamp), 1000, "'$stamp': age_seconds" );
    is_deeply( expired_around($stamp), [ 0, 1 ], "'$stamp': expires at the instant" );
  }
};

subtest 'a bare integer is a Unix epoch, not a date' => sub {
  # The old regex read none of these: no age, never expired. from_wire takes a
  # digit string as epoch seconds (ADR 0017), so each is an instant in 1970 and
  # the cache is decades old and expired. Kept on purpose -- the door is lenient
  # by design (ADR 0017, ADR 0018) -- and pinned so a change shows up here.
  for my $int ( 3600, 2026, 20260811 ) {
    is( age_of("$int"), $epoch + 1000 - $int, "'$int': age_seconds counts from epoch $int" );
    is_deeply( expired_around("$int"), [ 1, 1 ], "'$int': is_expired is true (was false)" );
  }
};

subtest 'stricter than the old regex: no made-up instant' => sub {
  # Go's zero time.Time; Time::Local read the year 1 as 2001.
  is( age_of('0001-01-01T00:00:00Z'), undef, 'a year before 1000 is no instant' );
  is_deeply( expired_around('0001-01-01T00:00:00Z'), [ 0, 0 ],
    'a year before 1000: is_expired false (was true, as 2001)' );
  # Time::Local accepted any HH:MM, so the old parser shifted by 99 hours.
  is( age_of('2026-08-11T10:05:00+99:00'), undef, 'an offset past +18:00 is no instant' );
  is_deeply( expired_around('2026-08-11T10:05:00+99:00'), [ 0, 0 ],
    'an offset past +18:00: is_expired false (was true, 99 hours early)' );
};

subtest 'an impossible stamp no longer dies' => sub {
  for my $stamp (
    '2026-02-30T10:00:00Z',        # Time::Local croaked: Day '30' out of range
    '2026-08-11T10:05:60Z',        # Time::Local croaked: Second '60' out of range
  ) {
    my ( $age, $expired );
    my $lived = eval { $age = age_of($stamp); $expired = expired_around($stamp); 1 };
    ok( $lived, "'$stamp': age_seconds and is_expired return" ) or diag $@;
    is( $age, undef, "'$stamp': age_seconds undef" );
    is_deeply( $expired, [ 0, 0 ], "'$stamp': is_expired stays false" );
  }
  ok( eval { age_of('2026-08-11T24:00:00Z'); 1 }, '24:00 does not die either' ) or diag $@;
};

done_testing;
