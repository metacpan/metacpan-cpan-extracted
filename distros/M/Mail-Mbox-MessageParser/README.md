# Mail::Mbox::MessageParser

[![CI](https://github.com/coppit/mail-mbox-messageparser/actions/workflows/ci.yml/badge.svg)](https://github.com/coppit/mail-mbox-messageparser/actions/workflows/ci.yml)

A fast and simple mbox folder reader.

Mail::Mbox::MessageParser is a feature-poor but very fast mbox parser. It uses
the best of two strategies for parsing a mailbox: either using cached folder
information or highly optimized Perl. It reads mailboxes compressed with
bzip2, gzip, lzip or xz too.

```perl
use Mail::Mbox::MessageParser;

my $folder_reader = Mail::Mbox::MessageParser->new({
    'file_name'    => 'mail/saved-mail.xz',
    'enable_cache' => 0,
});
die $folder_reader unless ref $folder_reader;

while (!$folder_reader->end_of_file()) {
    my $email = $folder_reader->read_next_email();
    print $$email;
}
```

## Dependencies

To use this module, you need perl 5.8.1 or newer, and FileHandle::Unget on perls older than 5.10.

To read compressed mailboxes, you need the matching program: bzip2, gzip, lzip
or xz. The module looks for them in your PATH when it is loaded. To use a
specific program instead, set `MMMP_BZIP2`, `MMMP_GZIP`, `MMMP_LZIP` or
`MMMP_XZ` to its path, or to an empty string to disable it.

## Installation

The easiest way to install is with a CPAN client:

    cpanm Mail::Mbox::MessageParser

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

Run `perldoc Mail::Mbox::MessageParser`, or read it on
[MetaCPAN](https://metacpan.org/pod/Mail::Mbox::MessageParser). After
installation on Unix systems, you can also run `man Mail::Mbox::MessageParser`.
The cache and Perl implementations have their own pages:
Mail::Mbox::MessageParser::Cache and Mail::Mbox::MessageParser::Perl.

## Reporting bugs

Please report bugs and feature requests at
<https://github.com/coppit/mail-mbox-messageparser/issues>.

If `make test` fails, run `make test TEST_VERBOSE=1` and include the output.

If the bug is about a particular mailbox, trim the mailbox to the smallest set
of emails that still shows the problem. Then run the `anonymize_mailbox`
program that comes with the distribution to remove any sensitive information,
and attach the mailbox to the issue.

## Copyright

Copyright (c) 2000-2026 David Coppit. All rights reserved, save those granted
by the license. See the file LICENSE for licensing terms.

## Author

David Coppit <david@coppit.org>
