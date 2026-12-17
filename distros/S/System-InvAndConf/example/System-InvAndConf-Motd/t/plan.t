#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp  qw(tempdir);
use File::Slurp qw(read_file);
use System::InvAndConf::Util;
use System::InvAndConf::Test qw(plan_ok);
use System::InvAndConf::Motd::Config;

my $C = 'System::InvAndConf::Motd::Config';

is_deeply( [ System::InvAndConf::Motd::Config->check_config( { text => "Hi.\n" } ) ], [], 'a good config' );
is_deeply(
	[ System::InvAndConf::Motd::Config->check_config( { text => 'Hi.', color => 'red' } ) ],
	[ 'unknown key "color", only text', 'text does not end in a newline' ],
	'a bad config'
);

# dry runs, from made-up facts rather than facts(), so they run the
# same on any host, and need no root
my $facts = { os => 'linux', root => 0, path => '/etc/motd', text => "Welcome.\n" };
my $plan  = $C->plan( config => { text => "Hi.\n" }, facts => $facts, dry_run => 1 );
plan_ok( $plan, 'a dry run changing the motd' );
is( $plan->{not_run}[0]{name},     'edit',       'it edits the motd there' );
is( $plan->{not_run}[0]{original}, "Welcome.\n", 'from what it was' );

$plan = $C->plan( config => { text => "Welcome.\n" }, facts => $facts, dry_run => 1 );
plan_ok( $plan, 'a dry run with nothing to do' );
is_deeply( $plan->{not_run}, [], 'nothing to do' );

$plan = $C->plan( config => { text => "Hi.\n" }, facts => { %{$facts}, os => 'solaris', path => undef }, dry_run => 1 );
plan_ok( $plan, 'a dry run on an OS with no motd known' );
is( $plan->{skipped}[0]{fail}, 1, 'it fails the plan' );

# on FreeBSD, motd is restarted after, so /var/run/motd is rebuilt
my $freebsd_facts = { %{$facts}, os => 'freebsd', path => '/etc/motd.template' };
$plan = $C->plan( config => { text => "Hi.\n" }, facts => $freebsd_facts, dry_run => 1 );
plan_ok( $plan, 'a dry run on FreeBSD' );
is_deeply( $plan->{not_run}[1]{command}, [ 'service', 'motd', 'restart' ], 'it restarts motd' );
is( $plan->{not_run}[1]{needs}, 'motd', 'only if the edit worked' );

# start_plan refuses a real run without root
ok( !eval { $C->plan( config => { text => "Hi.\n" }, facts => $facts ); 1 }, 'not root and not a dry run dies' );

# planned and applied under a temp root. Util::ROOT is put in front of
# the path both when facts() reads the motd and when apply writes it,
# so neither touches the real /etc. root is forced to 1, as start_plan
# refuses a real run without it, and tests are rarely run as root.
my $root = tempdir( CLEANUP => 1 );
local $System::InvAndConf::Util::ROOT = $root;
$facts = { %{ $C->facts( os => 'linux' ) }, root => 1 };
$plan  = $C->plan( config => { text => "Hi.\n" }, facts => $facts );
plan_ok( $plan, 'a plan writing the motd' );
is( $plan->{steps}[0]{name}, 'write', 'it writes a new motd' );
ok( $C->apply($plan)->{ok}, 'it applied' );
is( read_file( $root . '/etc/motd' ), "Hi.\n", 'the motd is set' );

done_testing;
