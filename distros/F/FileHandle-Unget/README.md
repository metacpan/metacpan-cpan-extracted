# FileHandle::Unget

[![CI](https://github.com/coppit/filehandle-unget/actions/workflows/ci.yml/badge.svg)](https://github.com/coppit/filehandle-unget/actions/workflows/ci.yml)

A FileHandle which supports ungetting of multiple bytes.

FileHandle::Unget is a drop-in replacement for FileHandle which allows more
than one byte to be placed back on the input. It supports an `ungetc(ORD)`
which can be called more than once in a row, and an `ungets(SCALAR)` which
places a string of bytes back on the input.

## Dependencies

To use this module, you need perl 5.8.1 or newer and:

- Scalar::Util 1.14 or newer

## Installation

The easiest way to install is with a CPAN client:

    cpanm FileHandle::Unget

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

## Installation problems

If you get warnings about weak references not being implemented in your
version of Perl, try upgrading your installation of Scalar::Util.

If `make test` fails, run

    make test TEST_VERBOSE=1

and include the output when you report the problem, as described in
[Reporting bugs](#reporting-bugs) below.

## Documentation

Run `perldoc FileHandle::Unget`, or read it on
[MetaCPAN](https://metacpan.org/pod/FileHandle::Unget). After installation on
Unix systems, you can also run `man FileHandle::Unget`.

## Reporting bugs

Please report bugs and feature requests at
<https://github.com/coppit/filehandle-unget/issues>.

## Copyright

Copyright (c) 1998-Sep 1 2000 Broc Seib. Copyright (c) Sep 1 2000-2026 David
Coppit. All rights reserved, save those granted by the license. See the file
LICENSE for licensing terms.

## Author

David Coppit <david@coppit.org>
