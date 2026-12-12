#!/usr/bin/perl
##############################################################################
#
#  Data::Tools test suite -- Data::Tools::Process modules load (no forking)
#  Copyright (c) 2013-2026 Vladi Belperchinov-Shabanski "Cade"
#        <cade@noxrun.com> <cade@bis.bg> <cade@cpan.org>
#  http://cade.noxrun.com/
#
#  GPL
#
##############################################################################
# install test: loads all modules and calls only functions which do
# not fork, so a compile error in Forks or ForkPool fails make test
use strict;
use lib 'lib', '../lib';
use Test::More;

##############################################################################
# all modules load and export their functions
##############################################################################

use_ok( 'Data::Tools::Process' );
use_ok( 'Data::Tools::Process::Forks' );
use_ok( 'Data::Tools::Process::ForkPool' );

for my $m ( qw( Data::Tools::Process Data::Tools::Process::Forks Data::Tools::Process::ForkPool ) )
  {
  no strict 'refs';
  is( ${ "${m}::VERSION" }, $Data::Tools::Process::VERSION, "$m has the distribution version" );
  can_ok( 'main', @{ "${m}::EXPORT" } );
  }

##############################################################################
# Data::Tools::Process import tags
##############################################################################

{
package T::All;
Data::Tools::Process->import( ':all' );
package T::None;
Data::Tools::Process->import( ':none' );
}
ok(   defined &T::All::fork_exec_cmd,  'Data::Tools::Process :all imports the functions' );
ok( ! defined &T::None::fork_exec_cmd, 'Data::Tools::Process :none imports nothing' );

##############################################################################
# Data::Tools::Process::Forks without forking
##############################################################################

cmp_ok( Data::Tools::Process::Forks::__get_max_machine_core_count(), '>', 0, 'Forks core count is positive' );

is( forks_count(), 0, 'forks_count() is zero' );
is_deeply( [ forks_pids() ], [], 'forks_pids() is empty' );
is_deeply( forks_names(), {}, 'forks_names() is an empty hash' );
is_deeply( forks_exits(), [], 'forks_exits() is an empty list' );

is( forks_start_one( 'never', 0,  sub { 0 } ), '0E0', 'forks_start_one() with $max 0 returns 0E0 without forking' );
is( forks_start_one( 'never', -5, sub { 0 } ), '0E0', 'forks_start_one() with $max below -1 returns 0E0 without forking' );
is( forks_count(), 0, 'forks_start_one() with $max below 1 did not fork' );

is( forks_wait_few(), 0, 'forks_wait_few() returns 0 with no forks' );
is( forks_wait_all(), 0, 'forks_wait_all() returns 0 with no forks' );
is( forks_wait_count( 3 ), 0, 'forks_wait_count() returns 0 with no forks' );
is( forks_signal_all(), undef, 'forks_signal_all() without a signal returns undef' );

is( forks_set_exits_max(), undef, 'forks_set_exits_max() is unlimited by default' );
is( forks_set_exits_max( 3 ), 3, 'forks_set_exits_max( 3 )' );
is( forks_set_exits_max( -1 ), undef, 'forks_set_exits_max() negative is unlimited' );

is( forks_set_max( 3 ), 3, 'forks_set_max( 3 ) returns the new default max' );
is( forks_set_max(), -1, 'forks_set_max() without argument is -1 (core count)' );
forks_set_max( 0 );
is( forks_start_one( 'never', undef, sub { 0 } ), '0E0', 'forks_start_one() with undef $max uses forks_set_max() default (0: no fork)' );
is( forks_count(), 0, 'forks_set_max( 0 ) default did not fork' );
forks_set_max( 8 );
forks_set_start_wait_to( 2 );
forks_reset_state();
is( forks_count(), 0, 'forks_reset_state() with no forks' );
forks_set_start_wait_to( 0 );

##############################################################################
# Data::Tools::Process::ForkPool without forking
##############################################################################

is( fpool_count( 'nopool' ),      undef, 'fpool_count() of a missing pool is undef' );
is( fpool_busy_count( 'nopool' ), undef, 'fpool_busy_count() of a missing pool is undef' );
is_deeply( [ fpool_pids( 'nopool' ) ], [], 'fpool_pids() of a missing pool is empty' );
is( fpool_stats( 'nopool' ),      undef, 'fpool_stats() of a missing pool is undef' );
is( fpool_discard( 'nopool' ),    undef, 'fpool_discard() of a missing pool is undef' );
is( fpool_pid( 'nopool', 1 ),    undef, 'fpool_pid() of a missing pool is undef' );
is( fpool_recv_from( 'nopool', 1 ), undef, 'fpool_recv_from() of a missing pool is undef' );
is( fpool_update_state( 'nopool' ), undef, 'fpool_update_state() of a missing pool is undef' );
# fpool_manage() needs a policy, without one it returns undef and does not fork
is( fpool_manage( 'nopool', sub { 0 } ), undef, 'fpool_manage() without a policy is undef' );
is( fpool_count( 'nopool' ), undef, 'fpool_manage() without a policy does not create the pool' );
is( fpool_set_policy( 'nofork', MIN => 2, MAX => 4, STEP => 1, WAIT => 0 ), 1, 'fpool_set_policy() named returns 1' );
is( fpool_set_policy( 'nofork', [ 2, 4, 1, 0 ] ), 1, 'fpool_set_policy() ordered arrayref returns 1' );
is( fpool_set_policy( 'nofork', min => 2, Wait => 0 ), 1, 'fpool_set_policy() names are case insensitive' );
is( fpool_set_policy( 'nofork', MIN => 2, 'MAX' ), undef, 'fpool_set_policy() odd named list is undef' );
is( fpool_set_policy( 'nofork', MIN => 2, MANAGE_WAIT => 1 ), undef, 'fpool_set_policy() unknown name is undef' );
is( fpool_set_policy( 'nofork', [ 2, 4 ], 1 ), undef, 'fpool_set_policy() args after arrayref is undef' );
is( fpool_set_policy( 'nofork', 2, 4, 1, 0 ), undef, 'fpool_set_policy() positional list is undef (not names)' );
is( fpool_count( 'nofork' ), 0, 'fpool_set_policy() creates an empty pool' );
is( fpool_manage( 'nofork', 'notcode' ), undef, 'fpool_manage() with non-code sub is undef' );
is( fpool_discard( 'nofork' ), 1, 'fpool_discard() of an empty policy pool' );
# fpool_recv_super() returns message or undef, SOCK_E_INVAL outside a forked process
is( fpool_recv_super(), undef, 'fpool_recv_super() in the supervisor is undef' );
is( $Net::Tools::Socket::Err::SOCK_ERR, Net::Tools::Socket::Err::SOCK_E_INVAL(), 'fpool_recv_super() in the supervisor sets SOCK_E_INVAL' );

##############################################################################

done_testing();
