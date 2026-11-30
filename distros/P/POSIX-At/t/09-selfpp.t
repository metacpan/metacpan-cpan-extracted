use strict;
my $ERR;
BEGIN { open($ERR,">&STDERR"); }; ## no critic
use warnings;
use Test::More;
use Nobody::Util;

# Load the working source, rather than a possibly stale blib copy.
BEGIN {
    require './Structs.pm'; ## no critic
    $INC{'POSIX/Structs.pm'} = './Structs.pm';
    require './At.pm'; ## no critic
}
my ($path) = tempfile(UNLINK => 1);
my @native = @{stat($path)};
{
  my $st = POSIX::Structs::Stat->new;
  is(POSIX::At::fstatat(POSIX::At::AT_FDCWD(), $path, $st, 0), 0,
    'fstatat fills the struct');
  my @names = qw(st_dev st_ino st_mode st_nlink st_uid st_gid st_rdev
  st_size st_atime st_mtime st_ctime st_blksize st_blocks);
  for my $i (0 .. $#names) {
    my $name = $names[$i];
    is($st->$name(), $native[$i], "$name matches native stat");
  }
  my @formatted = $st->selfpp;
  is(scalar @formatted, 1, 'selfpp returns one string in list context');
  say STDERR ($formatted[0]);
  #    like($formatted[0], qr/^POSIX::Structs::Stat\(st_dev=>\d+,st_ino=>\d+,st_nlink=>\d+,st_mode=>\d+,/,
  #         'stat formatting follows declaration order');
  like($formatted[0], qr/(?:\(|,)st_size=>$native[7](?:,|\))/, 'formatted size matches stat');
  unlike($formatted[0], qr/(?:\(|,)_/, 'padding fields are omitted');

  my $tv = POSIX::Structs::Timeval->new;
  $tv->tv_sec(123);
  $tv->tv_usec(456);
  {
    local $_ = bless {}, 'Unrelated';
    is($tv->selfpp, 'POSIX::Structs::Timeval(tv_sec=>123,tv_usec=>456)',
      'timeval uses the invocant, independent of $_');
  }
  SKIP: {
    skip 'Nobody::PP is optional', 2 unless eval { require Nobody::PP; 1 };
    is(Nobody::PP::pp($st), $st->selfpp, 'pp delegates stat formatting');
    is(Nobody::PP::pp($tv), $tv->selfpp, 'pp delegates timeval formatting');
  }
};
done_testing;
