use strict;
use warnings;

use Test::More;
use File::Temp qw (tempdir);
use POSIX qw (mkfifo);
use Time::HiRes;

BEGIN { &use_ok ('utime2', 'utime2') };

my $dir = &tempdir (CLEANUP => 1);

sub newFile
{
  my $file = "$dir/$_[0]";
  open (my $fh, '>', $file) or die ("Cannot open $file: $!");
  close ($fh);
  return $file;
}

sub near
{
  my ($x, $y, $name) = @_;
  &ok (abs ($x - $y) < 2e-6, $name) or &diag ("got $x, expected $y");
}

# Can we read fractions of a second, and does the file system store them ?

sub hasFraction
{
  return 0 unless (eval { &Time::HiRes::d_hires_stat () });
  return 1 unless (eval { &Time::HiRes::d_hires_utime () });
  my $file = &newFile ('fraction.txt');
  &Time::HiRes::utime (1000.5, 1000.5, $file);
  return (&Time::HiRes::stat ($file))[9] == 1000.5;
}

# Does the file system store times before 1970 ?

sub hasNegative
{
  my $file = &newFile ('negative.txt');
  utime (-10, -10, $file);
  return (stat ($file))[9] == -10;
}

my $has_fraction = &hasFraction ();

&ok (defined (&main::utime2), 'utime2 is exported on request');

# Whole seconds

{
  my $file = &newFile ('seconds.txt');
  &is (&utime2 (1000000000, 1100000000, $file), 1, 'returns 1');
  my @st = stat ($file);
  &is ($st[8], 1000000000, 'atime, whole seconds');
  &is ($st[9], 1100000000, 'mtime, whole seconds');

  &is (&utime2::utime2 (0, 0, $file), 1, 'call with full name');
  @st = stat ($file);
  &is ($st[8], 0, 'atime, epoch');
  &is ($st[9], 0, 'mtime, epoch');
}

# Fractions of a second

SKIP:
  {
    &skip ('no fractions of a second here', 9) unless ($has_fraction);

    my $file = &newFile ('fractions.txt');

    for my $t ([3600.52, 700.9], [1733990636.8844, 1733990637.000001], [4.9999999999, 0.25])
      {
        my ($atime, $mtime) = @$t;
        &ok (&utime2 ($atime, $mtime, $file), "set $atime, $mtime");
        my @st = &Time::HiRes::stat ($file);
        &near ($st[8], $atime, "atime $atime");
        &near ($st[9], $mtime, "mtime $mtime");
      }
  }

# Before 1970; Time::HiRes::stat is wrong for these times, and stat rounds down

SKIP:
  {
    &skip ('no times before 1970 here', 3) unless (&hasNegative ());

    my $file = &newFile ('before.txt');
    &ok (&utime2 (-1.5, -1000.25, $file), 'set times before 1970');
    my @st = stat ($file);
    &is ($st[8], -2, 'atime before 1970');
    &is ($st[9], -1001, 'mtime before 1970');
  }

# Missing file

{
  my $file = "$dir/missing.txt";
  $! = 0;
  &is (&utime2 (1, 1, $file), 0, 'returns 0 when the file does not exist');
  &ok ($!{ENOENT}, 'errno is set');
  &ok (! -e $file, 'file is not created');
}

# Read permission is not needed

{
  my $file = &newFile ('unreadable.txt');
  chmod (0200, $file);
  &ok (&utime2 (1000, 2000, $file), 'file without read permission');
  &is ((stat ($file))[9], 2000, 'mtime of file without read permission');
}

# Directory

{
  my $file = "$dir/directory";
  mkdir ($file) or die ("Cannot create $file: $!");
  &ok (&utime2 (1000, 2000, $file), 'directory');
  &is ((stat ($file))[9], 2000, 'mtime of directory');
}

# Symbolic links are followed

SKIP:
  {
    my ($file, $link) = (&newFile ('target.txt'), "$dir/link.txt");
    &skip ('no symbolic links here', 3) unless (eval { symlink ($file, $link) });
    my $mtime = (lstat ($link))[9];
    &ok (&utime2 (1000, 2000, $link), 'symbolic link');
    &is ((stat ($file))[9], 2000, 'mtime of target');
    &is ((lstat ($link))[9], $mtime, 'mtime of link is unchanged');
  }

# A named pipe without writer must not block

SKIP:
  {
    my $file = "$dir/fifo";
    &skip ('no named pipes here', 1) unless (eval { &mkfifo ($file, 0600) });
    my $rc = eval
      {
        local $SIG{ALRM} = sub { die ("blocked\n") };
        alarm (10);
        my $rc = &utime2 (1000, 2000, $file);
        alarm (0);
        $rc;
      };
    &is ($rc, 1, 'named pipe');
  }

&done_testing ();
