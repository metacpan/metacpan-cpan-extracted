
#########################

# Several processes creating the same missing share file at once must
# all open it without error, and all end up using the same file.

use Test::More;
BEGIN {
  # perl's fork on Windows is thread emulation, which Cache::FastMmap
  # refuses
  if ($^O eq 'MSWin32') {
    plan skip_all => 'fork tests not supported on Windows';
  }
  plan tests => 4;
  use_ok('Cache::FastMmap');
}
use strict;
use POSIX qw(_exit);
use File::Temp qw(tempdir);
use Time::HiRes qw(time sleep);

#########################

my $Dir = tempdir(CLEANUP => 1);
my $Procs = 12;
my $Rounds = 30;

# Large enough that filling a new file takes a while, which is the window
# the race needs
my %Args = (
  serializer => '',
  num_pages  => 89,
  page_size  => 65536,
  unlink_on_exit => 0,
);

my (@Failed, @Split);
for my $Round (1 .. $Rounds) {
  my $File = "$Dir/race$Round.cache";
  my $Start = time + 0.2;

  my @Pids;
  for my $N (1 .. $Procs) {
    my $Pid = fork;
    die "fork failed: $!" unless defined $Pid;
    if (!$Pid) {
      sleep($Start - time) if $Start > time;
      my $FC = eval { Cache::FastMmap->new(%Args, share_file => $File) }
        or _exit(1);
      $FC->set("key$N", "value$N");
      _exit(0);
    }
    push @Pids, $Pid;
  }

  my $Failed = 0;
  for my $Pid (@Pids) {
    waitpid($Pid, 0);
    $Failed++ if $?;
  }
  push @Failed, $Round if $Failed;

  # A process that ended up on a file that was then replaced wrote its key
  # somewhere nobody else can see
  if (!$Failed) {
    my $FC = Cache::FastMmap->new(%Args, share_file => $File);
    my @Lost = grep { ($FC->get("key$_") // '') ne "value$_" } 1 .. $Procs;
    push @Split, $Round if @Lost;
  }
  unlink $File;
}

is("@Failed", "", "no process failed to create or open the cache");
is("@Split", "", "every process used the same file");

opendir(my $DH, $Dir) or die "opendir $Dir: $!";
my @Left = grep { !/^\.\.?$/ } readdir($DH);
is("@Left", "", "no temporary files left behind");
