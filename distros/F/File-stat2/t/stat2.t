use strict;
use warnings;

use Test::More;
use Fcntl qw (S_IRUSR S_IWUSR S_IXUSR);
use File::stat ();
use File::Temp qw (tempdir);
use Time::HiRes;

BEGIN { &use_ok ('File::stat2') };

my $dir = &tempdir (CLEANUP => 1);

sub bool
{
  return $_[0] ? 1 : 0;
}

# Some versions of Perl show large device numbers as negative numbers

sub unsigned
{
  return sprintf ('%u', $_[0]);
}

my $file = "$dir/file.txt";

{
  open (my $fh, '>', $file) or die ("Cannot open $file: $!");
  print $fh "x" x 10000;
  close ($fh);
}

my $script = "$dir/script.sh";

{
  open (my $fh, '>', $script) or die ("Cannot open $script: $!");
  close ($fh);
  chmod (0500, $script);
}

&ok (defined (&main::stat2), 'stat2 is exported');
&ok (! defined (&main::stat), 'stat is not exported');

# Compare with File::stat

for my $path ($file, $script, $dir, '/dev/null')
  {
    my $st1 = &File::stat::stat ($path);
    my $st2 = &stat2 ($path);

    &isa_ok ($st2, 'File::stat2');
    &isa_ok ($st2, 'File::stat');
    &is (scalar (@$st2), scalar (@$st1), "$path: same size");

    &is (&unsigned ($st2->dev ()), &unsigned ($st1->dev ()), "$path: dev");

    for my $attr (qw (ino mode nlink uid gid rdev size blksize blocks))
      {
        &is ($st2->$attr (), $st1->$attr (), "$path: $attr");
      }

    &is (&bool (-r $st2), &bool (-r $st1), "$path: -r");
    &is (&bool (-w $st2), &bool (-w $st1), "$path: -w");
    &is (&bool (-x $st2), &bool (-x $st1), "$path: -x");
    &is (&bool (-f $st2), &bool (-f $st1), "$path: -f");
    &is (&bool (-d $st2), &bool (-d $st1), "$path: -d");

    for my $mode (S_IRUSR, S_IWUSR, S_IXUSR)
      {
        &is (&bool ($st2->cando ($mode, 1)), &bool ($st1->cando ($mode, 1)), "$path: cando $mode");
      }
  }

# Known values; times are checked with an empty file, because other programs (antivirus,
# indexers) may read files with some contents, which changes the access time

&is (&stat2 ($file)->size (), 10000, 'size');

my $empty = "$dir/empty.txt";

{
  open (my $fh, '>', $empty) or die ("Cannot open $empty: $!");
  close ($fh);
  utime (1000000000, 1100000000, $empty);

  my $st = &stat2 ($empty);
  &is ($st->atime (), 1000000000, 'atime, whole seconds');
  &is ($st->mtime (), 1100000000, 'mtime, whole seconds');
  &ok (abs ($st->ctime () - time ()) < 3600, 'ctime is recent');
}

# Fractions of a second; Time::HiRes is the reference

SKIP:
  {
    &skip ('Time::HiRes cannot read fractions of a second here', 3)
      unless (eval { &Time::HiRes::d_hires_stat () });

    &Time::HiRes::utime (1733990636.8844, 1733990637.25, $empty)
      if (eval { &Time::HiRes::d_hires_utime () });

    my @st = &Time::HiRes::stat ($empty);
    my $st = &stat2 ($empty);

    &ok (abs ($st->atime () - $st[ 8]) < 2e-6, 'atime with fraction');
    &ok (abs ($st->mtime () - $st[ 9]) < 2e-6, 'mtime with fraction');
    &ok (abs ($st->ctime () - $st[10]) < 2e-6, 'ctime with fraction');
  }

# Symbolic links are followed

SKIP:
  {
    my $link = "$dir/link.txt";
    &skip ('no symbolic links here', 1) unless (eval { symlink ($file, $link) });
    &is (&stat2 ($link)->ino (), &stat2 ($file)->ino (), 'symbolic link');
  }

# Missing file

{
  $! = 0;
  my $st = &stat2 ("$dir/missing.txt");
  &ok ($!{ENOENT}, 'errno is set');
  &is ($st, undef, 'undef when the file does not exist');
  my @st = &stat2 ("$dir/missing.txt");
  &is (scalar (@st), 0, 'empty list when the file does not exist');
}

&done_testing ();
