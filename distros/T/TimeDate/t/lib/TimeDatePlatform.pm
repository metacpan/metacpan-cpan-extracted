package TimeDatePlatform;

# Probes for the date ranges this perl's gmtime() and Time::Local can handle,
# so a test skips only the checks the platform cannot run (GH#181).
use strict;
use warnings;
use Exporter ();
use Time::Local ();

our @ISA       = qw(Exporter);
our @EXPORT_OK = qw(pre1970_ok post2038_ok year1000_epoch);

# False where gmtime() returns an empty list for a negative epoch (MSWin32)
# or where Time::Local croaks on a date before 1970.
sub pre1970_ok {
    my @t = eval { gmtime(Time::Local::timegm(0, 0, 0, 1, 0, 1969)) };
    return defined $t[5] && $t[5] == 69 ? 1 : 0;
}

# False where Time::Local croaks on a date after 2038 (32-bit epoch)
# or where gmtime() cannot read one back.
sub post2038_ok {
    my @t = eval { gmtime(Time::Local::timegm(0, 0, 0, 15, 2, 2068)) };
    return defined $t[5] && $t[5] == 168 ? 1 : 0;
}

# The epoch of 1000-01-01 00:00:00 UTC, or undef where Time::Local croaks on it.
sub year1000_epoch {
    return scalar eval { Time::Local::timegm(0, 0, 0, 1, 0, 1000) };
}

1;
