use strict;
use warnings;

BEGIN {
  use Config;
  if (! $Config{'useithreads'}) {
    print("1..0 # SKIP Perl not compiled with 'useithreads'\n");
    exit(0);
  }
}

$| = 1;

our $NumThreads    = 5;
our $NumOperations = 2000;
our $MaxIndex      = 500;

if ($ENV{AUTHOR_TESTING}) {
  $NumThreads    = 16;
  $NumOperations = 50000;
  $MaxIndex      = 2000;
}

print "1.." . ($NumThreads * 3 + 1) . "\n";

use threads;
use Class::XSAccessor::Array;

my @t;
foreach (1 .. $NumThreads) {
  push @t, threads->new(\&_thread_main, $_);
}
$_->join for @t;

print "ok - all reaped\n";

sub _thread_main {
  my $no = shift;
  my $obj = bless([] => 'ArrThreadTest');

  print "ok - starting array method generation, thread $no\n";
  my @indices;
  for my $i (1 .. int($NumOperations * 0.25)) {
    my $idx = int(rand($MaxIndex));
    push @indices, $idx;
    my $g = "get_$idx";
    my $s = "set_$idx";
    Class::XSAccessor::Array->import(
      replace => 1,
      class   => 'ArrThreadTest',
      getters => { $g => $idx },
      setters => { $s => $idx },
    );
  }
  print "ok - done with array method generation, thread $no\n";

  for my $i (1 .. int($NumOperations * 0.75)) {
    my $idx = $indices[rand @indices];
    my $s = "set_$idx";
    my $g = "get_$idx";
    $obj->$s($idx);
    my $got = $obj->$g();
    die "Mismatch for index $idx: got $got" unless defined($got) && $got == $idx;
  }
  print "ok - done, thread $no\n";
}
