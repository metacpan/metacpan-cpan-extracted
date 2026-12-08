# Getargs::Long

[![CI](https://github.com/coppit/getargs-long/actions/workflows/ci.yml/badge.svg)](https://github.com/coppit/getargs-long/actions/workflows/ci.yml)

Named subroutine arguments, with optional type checking.

The Getargs::Long module allows usage of named parameters in function calls,
along with optional argument type-checking. It provides an easy way to get at
the parameters within the routine, and yields concise descriptions for the
common cases of all-mandatory and all-optional parameter lists.

```perl
use Getargs::Long;

sub draw {
  # x and y are mandatory, color is optional; x must be an integer
  my ($x, $y, $color) = xgetargs(@_,
    'x'     => 'i',
    'y'     => 'i',
    'color' => ['s', 'black'],
  );
  ...
}

draw(-x => 10, -y => 20);
```

## Dependencies

To use this module, you need perl 5.8.1 or newer and this module:

- Log::Agent

## Installation

The easiest way to install is with a CPAN client:

    cpanm Getargs::Long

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

Run `perldoc Getargs::Long`, or read it on
[MetaCPAN](https://metacpan.org/pod/Getargs::Long). After installation on
Unix systems, you can also run `man Getargs::Long`.

## Reporting bugs

Please report bugs and feature requests at
<https://github.com/coppit/getargs-long/issues>.

## Copyright

Copyright (c) Mar 2 2001-Mar 20 2001 Raphael Manfredi. Copyright (c) Mar 20
2001-2026 David Coppit. All rights reserved, save those granted by the
license. See the file LICENSE for licensing terms.

## Authors

- David Coppit <david@coppit.org> (current maintainer)
- Raphael Manfredi <Raphael_Manfredi@pobox.com> (original author)
