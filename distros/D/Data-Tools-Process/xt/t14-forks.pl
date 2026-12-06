#!/usr/bin/perl
use strict;
# forking/manual test, MANIFEST ships it but it must never run from
# CPAN clients or automated testing, only by hand
BEGIN
  {
  if( grep { $ENV{ $_ } } qw( AUTOMATED_TESTING NONINTERACTIVE_TESTING PERL_MM_USE_DEFAULT
                              PERL5_CPAN_IS_RUNNING PERL5_CPANPLUS_IS_RUNNING PERL5_CPANM_IS_RUNNING ) )
    {
    print "1..0 # SKIP forking/manual test, run by hand only\n";
    exit 0;
    }
  }
use lib '.', '../lib';
use Data::Tools;
use Data::Tools::Process::Forks;
use Data::Dumper;

my $MAX = 4; # max running forks, given to forks_start_one()
forks_set_start_wait_to( 3 );
forks_setup_signals();

print "parent [$$]\n";

print Data::Tools::Process::Forks::__get_max_machine_core_count();
#-----------------------------------------------------------------------------

my $c = 11;
while( $c-- )
{
  my $fr = forks_start_one( "inline-$c", $MAX );
  if( $fr eq '0E0' )
    {
    print "slot wait timeout or fork error [$!], retrying\n"; # 0E0: job not started, must be retried
    $c++;                                                     # retry the same job
    next;
    }
  next if $fr;  

  $SIG{ 'INT'  } = $SIG{ 'TERM' } = sub { print "+++ exit [$$]\n" };
  print "child [$$] $c started...\n";
  sleep 11 + int rand 5;
  exit;
}  

sleep 2;
printf "waiting all... 1\n";
forks_wait_all();
printf "done 1\n";
print_exits(); # show recorded exits

#-----------------------------------------------------------------------------

my $c = 11;
while( $c-- ) # retry on 0E0
  {
  $c++, print "slot wait timeout, retrying\n" if forks_start_one( "ccc-$c", $MAX, \&ccc ) eq '0E0';
  }

sleep 2;
printf "waiting all... 2\n";
forks_wait_all();
printf "done 2\n";
print_exits(); # show recorded exits

#-----------------------------------------------------------------------------

sub ccc
{
  print "ccc child [$$] $c started...\n";
  sleep 15 + int rand 5;
  return 0;
}

# print and clear the recorded exits
sub print_exits
{
  my $exits = forks_exits();
  while( my $x = shift @$exits )
    {
    my ( $pid, $exit, $sig, $name ) = @$x;
    print "exited: $name [$pid] exit $exit signal $sig\n";
    }
}
