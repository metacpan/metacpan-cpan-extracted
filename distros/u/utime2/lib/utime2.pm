package utime2;

=head1 NAME

utime2 - Set the access and modification times of a file, with fractions of a second

=head1 SYNOPSIS

  use utime2 qw (utime2);

  &utime2 (1733990636.25, 1733990637.75, $file)
    or die ("Cannot set times of $file: $!");

Copy the times of a file to another one, using L<File::stat2>:

  use File::stat2;
  use utime2 qw (utime2);

  my $st = stat2 ($file1)
    or die ("Cannot stat $file1: $!");

  &utime2 ($st->atime (), $st->mtime (), $file2)
    or die ("Cannot set times of $file2: $!");

=head1 DESCRIPTION

The C<utime> function of Perl sets the access and modification times of a file
to a whole number of seconds. This module provides C<utime2>, which takes
floating point numbers and keeps the fractional part.

=head1 FUNCTIONS

Nothing is exported by default. C<utime2> is exported on request; it can also
be called with its full name, C<utime2::utime2>.

=head2 utime2 ($atime, $mtime, $path)

Set the access time of the file C<$path> to C<$atime>, and its modification
time to C<$mtime>. Both are numbers of seconds since the epoch; they may have
a fractional part, and may be negative (times before 1970).

Return 1 if the times were set, 0 otherwise; the reason of the failure is
then in C<$!>.

As with C<utime>:

=over 4

=item *

You have to be the owner of the file (or the superuser). Read permission on
the file is not necessary.

=item *

Symbolic links are followed.

=item *

The change time (ctime) of the file is set to the current time by the system.

=back

There are two differences with C<utime>: C<utime2> takes a single file, and
C<undef> does not mean the current time (use C<Time::HiRes::time ()> for that).

=head1 PRECISION

Times are given to the system in nanoseconds, but the actual precision is
lower:

=over 4

=item *

Perl numbers are usually double precision numbers, with 53 significant bits.
For current dates, this makes a resolution of about 0.24 microsecond.

=item *

The file system may have a lower resolution (one second or more for some of
them).

=item *

On systems without C<utimensat> (FreeBSD 9 for instance), C<utimes> is used,
and times are rounded to the microsecond.

=back

=head1 PORTABILITY

This module needs a POSIX system. Windows is not supported.

=head1 SEE ALSO

L<File::stat2>, to read times with fractions of a second.

L<Time::HiRes>, whose recent versions also have a C<utime> function accepting
fractions of a second.

L<perlfunc/utime>, utimensat (2)

=head1 SOURCE CODE

L<https://github.com/pmarguinaud/utime2>

=head1 AUTHOR

Philippe Marguinaud, pmarguinaud@hotmail.com

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2024-2026 Philippe Marguinaud

This library is free software; you can redistribute it and/or modify it
under the same terms as Perl itself.

=cut

use 5.016003;
use strict;
use warnings;

use Exporter qw (import);

our @EXPORT_OK = qw (utime2);
our $VERSION = '0.02';

require XSLoader;
XSLoader::load ('utime2', $VERSION);

1;
