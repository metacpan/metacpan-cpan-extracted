# Benchmark::Timer

[![CI](https://github.com/coppit/benchmark-timer/actions/workflows/ci.yml/badge.svg)](https://github.com/coppit/benchmark-timer/actions/workflows/ci.yml)

Benchmark code, with or without statistical confidence.

Benchmark::Timer lets you time portions of code conveniently, and benchmark
code by timing repeated trials. Wrap the code you want to time in `start()`
and `stop()` calls, then ask for a report. If you give it error and
confidence values, `need_more_samples()` tells you whether you have collected
enough data to be statistically confident in the result.

```perl
use Benchmark::Timer;
my $t = Benchmark::Timer->new(skip => 1, confidence => 97.5, error => 2);

while ($t->need_more_samples('tag')) {
    $t->start('tag');
    long_running_operation();
    $t->stop('tag');
}
print $t->report;
```

Benchmark::Timer::Compare runs two or more versions of some code in turn
until it is clear which is faster and by roughly how much, or that they take
the same time:

```perl
use Benchmark::Timer::Compare qw(compare);
my $comparison = compare({ old => \&old_version, new => \&new_version },
                         baseline => 'old');
print $comparison->summary;
# new is 31% faster than old (27-35%), after 19 and 17 trials
```

## Dependencies

To use this module, you need perl 5.8.1 or newer.

The statistical features (the confidence and error options, and
`need_more_samples()`) and Benchmark::Timer::Compare also need
Statistics::Distributions. CPAN clients list
it as a recommended module; with cpanm, add `--with-recommends` to install it.

## Installation

The easiest way to install is with a CPAN client:

    cpanm Benchmark::Timer

To install by hand, change to the directory where you unpacked this
distribution and run:

    perl Makefile.PL
    make
    make test
    make install

To install without root access, use local::lib or `cpanm -l <directory>`, or
pass `INSTALL_BASE` to Makefile.PL:

    perl Makefile.PL INSTALL_BASE=$HOME/perl5

Then add `$HOME/perl5/lib/perl5` to the `PERL5LIB` environment variable so
that perl can find the module.

## Documentation

Run `perldoc Benchmark::Timer`, or read it on
[MetaCPAN](https://metacpan.org/pod/Benchmark::Timer). After installation on
Unix systems, you can also run `man Benchmark::Timer`.

## Reporting bugs

Please report bugs and feature requests at
<https://github.com/coppit/benchmark-timer/issues>.

## Copyright

Copyright (c) 2001-2002 Andrew Ho. Copyright (c) 2004-2026 David Coppit. All
rights reserved, save those granted by the license. See the file LICENSE for
licensing terms.

## Authors

- David Coppit <david@coppit.org> (current maintainer)
- Andrew Ho <andrew@zeuscat.com> (original author)
