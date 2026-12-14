use strict;
use warnings;
use Test::More;

use Time::Zone;

# tz2zone memoises each zone string a caller passes; a long-running process
# fed attacker-chosen strings must not grow that cache without limit.

sub letters { (my $s = sprintf '%06d', $_[0]) =~ tr/0-9/A-J/; $s }

# A zone _is_safe_tz rejects returns before any store: its lookup alone must
# not autovivify an entry, or the cap never applies to it.
tz2zone("../x$_/y", 0, 0) for 1 .. 5_000;
cmp_ok(scalar keys %Time::Zone::tzn_cache, '==', 0, 'rejected IANA-shaped zones leave no cache entry');

my $n = 20_000;
for my $i (1 .. $n) {
    tz2zone('X' . letters($i), 0, 0);         # plain-name branch
    tz2zone('ZZZ5' . letters($i), 0, 1);      # POSIX STDoffDST branch
}

for my $i (1 .. 2_000) {
    tz2zone('Bogus/' . letters($i), 0, 0);    # IANA-shaped branch (tzset per call)
}

my $size = scalar keys %Time::Zone::tzn_cache;
cmp_ok($size, '>', 0, 'tzn_cache is in use');
cmp_ok($size, '<=', 1024, "tzn_cache holds at most 1024 entries after 2 x $n + 2000 distinct zones (size $size)");

# Results are unchanged by the bound.
is(tz2zone('XAAAAAB', 0, 0), 'XAAAAAB', 'unknown name still returned as-is');
is(tz2zone('EST5EDT', 0, 0), 'EST', 'POSIX TZ std name');
is(tz2zone('EST5EDT', 0, 1), 'EDT', 'POSIX TZ dst name');
is(tz2zone('PST8', 0, 1), 'PST', 'POSIX TZ without dst part');
is(tz2zone('GMT', 0, 0), 'GMT', 'plain known name');

done_testing;
