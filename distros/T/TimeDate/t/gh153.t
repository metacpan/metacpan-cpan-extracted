use strict;
use warnings;
use Test::More tests => 5;
use Time::Zone qw(tz_name);

# GH#153: tz_name() fallback lost the minus sign for negative offsets under
# one hour, because int(-1800/3600) truncates to 0 and "%+03d" renders "+00".

is(tz_name(-1800, 0), '-0030', 'tz_name(-1800) keeps the minus sign');
is(tz_name(-900,  0), '-0015', 'tz_name(-900) keeps the minus sign');
is(tz_name(1800,  0), '+0030', 'tz_name(1800) stays positive');
is(tz_name(-5400, 0), '-0130', 'tz_name(-5400) gives -0130');
is(tz_name(-2700, 0), '-0045', 'tz_name(-2700) keeps the minus sign');
