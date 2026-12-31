package File::stat2;

=head1 NAME

File::stat2 - Similar to File::stat, but times have fractions of a second

=head1 SYNOPSIS

  use File::stat;
  use File::stat2;

  my $st1 = stat  ($file) or die ("Cannot stat $file: $!");
  my $st2 = stat2 ($file) or die ("Cannot stat $file: $!");

  print $st1->mtime (); # 1733990636
  print $st2->mtime (); # 1733990636.8844

  print $st2->size ();
  print "$file is executable\n" if (-x $st2);

=head1 DESCRIPTION

L<File::stat> gives access to the result of C<stat> by name, but times are
whole numbers of seconds. This module provides C<stat2>, which returns the
same kind of object, with times as floating point numbers.

=head1 FUNCTIONS

=head2 stat2 ($path)

Return a C<File::stat2> object describing the file C<$path>. Symbolic links
are followed.

If the file cannot be examined, return false (C<undef>, or the empty list in
list context); the reason of the failure is then in C<$!>.

This function is exported by default. The builtin C<stat> is not modified,
unless C<File::stat> is also used.

=head1 METHODS

C<File::stat2> is a subclass of C<File::stat>, and has the same methods:

=over 4

=item atime, mtime, ctime

Access time, modification time, and time of the last change of the inode
(which is not the creation time), in seconds since the epoch, with a
fractional part.

=item dev, ino, mode, nlink, uid, gid, rdev, size, blksize, blocks

Same values as with C<File::stat>.

=item cando

Permission checks; see L<File::stat/DESCRIPTION>.

=back

File test operators supported by C<File::stat> (C<-f>, C<-d>, C<-r>, C<-x>,
C<-s>, etc.) can also be applied to the object.

=head1 LIMITS

=over 4

=item *

C<stat2> takes a path; unlike the C<stat> function of C<File::stat>, it does
not accept file handles, and does not use C<$_> by default.

=item *

There is no equivalent of C<lstat>, nor of the C<:FIELDS> import tag of
C<File::stat>.

=item *

The system gives times in nanoseconds, but Perl numbers are usually double
precision numbers, with 53 significant bits: for current dates, this makes a
resolution of about 0.24 microsecond. The file system may also have a lower
resolution.

=item *

Windows is not supported.

=back

=head1 SEE ALSO

L<utime2>, to set times with fractions of a second.

L<Time::HiRes>, which has C<stat> and C<lstat> functions returning lists, with
fractions of a second.

L<File::stat>, stat (2)

=head1 SOURCE CODE

L<https://github.com/pmarguinaud/File-stat2>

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

use base qw (File::stat);

our @EXPORT = qw (stat2);
our $VERSION = '0.04';

require XSLoader;
XSLoader::load ('File::stat2', $VERSION);

sub stat2
{
  my @st = &_stat2 ($_[0]) or return;
  return bless \@st, __PACKAGE__;
}

1;
