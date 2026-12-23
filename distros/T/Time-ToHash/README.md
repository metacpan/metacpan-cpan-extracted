# Time::ToHash

Turns an epoch or a date string into a hash of date parts and localized names,
using ICU through XS.

```perl
use Time::ToHash qw(format_datetime);
binmode STDOUT, ':encoding(UTF-8)';

my $dt = format_datetime("2025-12-17 13:15:00", "Europe/Berlin", "de_DE")
    or die "invalid date";
print "$dt->{weekday_long}, $dt->{date_name} $dt->{time_hm}\n";
```

Full documentation: `perldoc Time::ToHash` (POD in `lib/Time/ToHash.pm`).

## Build

Needs ICU headers and `pkg-config` (Debian/Ubuntu: `libicu-dev pkg-config`).

```bash
perl Makefile.PL && make && make test
dpkg-buildpackage -us -uc -b          # Debian package
dzil test && dzil release --trial     # CPAN test release
```

## Author and license

Milan Chrobok <mc@radiopiloten.de>, GPL-3.0+
