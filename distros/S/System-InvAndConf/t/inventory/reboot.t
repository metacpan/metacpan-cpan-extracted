#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use POSIX      ();
use System::InvAndConf::Host::Inventory::Host;
use System::InvAndConf::Host::Inventory::Host::backends::Linux;
use System::InvAndConf::Host::Inventory::Host::backends::Linux::Debian;
use System::InvAndConf::Host::Inventory::Host::backends::Linux::RHEL;
use System::InvAndConf::Host::Inventory::Host::backends::Linux::SUSE;
use System::InvAndConf::OSRelease;

my $L = 'System::InvAndConf::Host::Inventory::Host::backends::Linux';

my $parse = System::InvAndConf::Host::Inventory::Host::backends::Linux::RHEL->can('parse_needs_restarting');
is(
	$parse->(
		"Core libraries or services have been updated since boot-up:\n  * kernel\n\nReboot is required to fully utilize these updates.\n"
	),
	1,
	'needs-restarting says reboot'
);
is( $parse->("No core libraries or services have been updated since boot-up.\nReboot should not be necessary.\n"),
	0, 'needs-restarting says no reboot' );
is( $parse->("No such command: needs-restarting.\n"), undef, 'needs-restarting missing' );
is( $parse->(undef),                                  undef, 'needs-restarting no output' );

my $modules = $L->can('modules_reboot_required');
is( $modules->( '6.12.48+deb13-amd64', '6.12.48+deb13-amd64' ), 0, 'only the running kernel' );
is( $modules->( '6.12.48+deb13-amd64', '6.12.48+deb13-amd64', '6.12.57+deb13-amd64' ),
	1, 'newer kernel of the same flavor' );
is( $modules->( '6.12.57+deb13-amd64', '6.12.48+deb13-amd64', '6.12.57+deb13-amd64' ), 0, 'running the newest' );
is( $modules->( '6.12.48+deb13-amd64', '6.12.48+deb13-amd64', '6.12.57+deb13-cloud-amd64' ),
	0, 'newer kernel of another flavor' );
is( $modules->( '6.11.1-arch1-1', '6.11.2-arch1-1' ),                          1, 'running kernel removed' );
is( $modules->( '6.6.52-1-lts', '6.6.52-1-lts', '6.11.1-arch1-1' ),            0, 'lts not compared with mainline' );
is( $modules->( '6.8.0-45-generic', '6.8.0-45-generic', '6.8.0-100-generic' ), 1, 'numbers compared as numbers' );
is( $modules->('6.8.0-45-generic'),                                            undef, 'no kernels installed' );

# Each release is sent to the backend its family picks, as collect does.
my $dir = tempdir( CLEANUP => 1 );
no warnings 'once';
local $System::InvAndConf::Host::Inventory::Host::backends::Linux::MODULES_DIR = $dir . '/modules';
local @System::InvAndConf::Host::Inventory::Host::backends::Linux::Debian::REBOOT_REQUIRED_FILES
	= ( $dir . '/reboot-required' );
my $running = ( POSIX::uname() )[2];
make_path( $dir . '/modules/' . $running . '/kernel' );
make_path( $dir . '/modules/extramodules-9.9-arch' );

my %found;
my @status;
no warnings 'redefine';
local *System::InvAndConf::Util::find_in_path       = sub { return $found{ $_[0] } };
local *System::InvAndConf::Util::run_command_status = sub { return @status };
my $required = sub {
	my ($release) = @_;
	my $backend = System::InvAndConf::Host::Inventory::Host->backend(
		os     => 'linux',
		family => System::InvAndConf::OSRelease::family( 'linux', $release )
	);
	return $backend->reboot_required($release);
};

is( $required->( { ID => 'debian' } ), 0, 'Debian falls back to the kernels, running the only one' );
open( my $fh, '>', $dir . '/reboot-required' ) or die $OS_ERROR;
close($fh);
is( $required->( { ID => 'debian' } ), 1, 'Debian reboot-required file' );
unlink( $dir . '/reboot-required' );
is( $required->( { ID => 'ubuntu', ID_LIKE => 'debian' } ), 0, 'Ubuntu without the file' );

%found  = ( 'needs-restarting' => '/usr/bin/needs-restarting' );
@status = ( "Reboot is required to fully utilize these updates.\n", 1 );
is( $required->( { ID => 'rocky', ID_LIKE => 'rhel centos fedora' } ), 1, 'RHEL needs-restarting' );
@status = ( "No such command: needs-restarting.\n", 1 );
is( $required->( { ID => 'rocky' } ), 0, 'RHEL unrecognized output falls back to the kernels' );

%found  = ( zypper => '/usr/bin/zypper' );
@status = ( '', 102 );
is( $required->( { ID => 'opensuse-leap', ID_LIKE => 'suse opensuse' } ), 1, 'zypper needs-rebooting' );
@status = ( '', 0 );
is( $required->( { ID => 'sles' } ), 0, 'zypper no reboot' );

%found = ();
is( $required->( { ID => 'unknown' } ), 0, 'unknown Linux uses the kernels' );
rmdir( $dir . '/modules/' . $running . '/kernel' );
rmdir( $dir . '/modules/' . $running );
make_path( $dir . '/modules/0.0.1-other/kernel' );
is( $required->( { ID => 'arch' } ), 1, 'running kernel gone' );

# under a root, its files are used, not the host's
{
	local $System::InvAndConf::Util::ROOT                                          = $dir;
	local $System::InvAndConf::Host::Inventory::Host::backends::Linux::MODULES_DIR = '/modules';
	local @System::InvAndConf::Host::Inventory::Host::backends::Linux::Debian::REBOOT_REQUIRED_FILES
		= ('/reboot-required');
	is( $required->( { ID => 'arch' } ), 1, 'kernels under the root' );
	open( my $flag_fh, '>', $dir . '/reboot-required' ) or die $OS_ERROR;
	close($flag_fh);
	is( $required->( { ID => 'ubuntu', ID_LIKE => 'debian' } ), 1, 'reboot-required under the root' );
}

done_testing;
