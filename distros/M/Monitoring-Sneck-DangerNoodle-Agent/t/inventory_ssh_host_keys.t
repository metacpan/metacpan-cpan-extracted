#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use Monitoring::Sneck::DangerNoodle::Agent::Inventory;
use Monitoring::Sneck::DangerNoodle::Agent::Inventory::SSHHostKeys;

my $K = 'Monitoring::Sneck::DangerNoodle::Agent::Inventory::SSHHostKeys';

# The fingerprint is what ssh-keygen -l gives for this key.
my $public_key  = 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAID6XFanyAjqqTzHPsVMYCYdEFLRXjdMftympduRnOhkk test';
my $fingerprint = 'SHA256:r+SYI7C3XFeBSyn8dNBb9XXTF+vGodwJQ8JioYPWSXY';

my $dir   = tempdir( CLEANUP => 1 );
my $write = sub {
	my ( $name, $content ) = @_;
	open( my $fh, '>', $dir . '/' . $name ) or die $OS_ERROR;
	print $fh $content;
	close($fh);
};
$write->( 'ssh_host_ed25519_key.pub', $public_key . "\n" );
# the same key twice is listed once
$write->( 'ssh_host_ecdsa_key.pub', $public_key . "\n" );
$write->( 'ssh_host_rsa_key.pub',   "not a key\n" );
# private keys are never read
$write->( 'ssh_host_dsa_key', "secret\n" );

is( $K->can('fingerprint')->( $dir . '/ssh_host_ed25519_key.pub' ), $fingerprint, 'fingerprint as ssh-keygen gives it' );
is( $K->can('fingerprint')->( $dir . '/ssh_host_rsa_key.pub' ),     undef,        'no key, no fingerprint' );
is( $K->can('fingerprint')->( $dir . '/missing.pub' ),              undef,        'missing file' );

my $report = Monitoring::Sneck::DangerNoodle::Agent::Inventory::new_report();
$K->can('add')->( $report, dir => $dir );
is( $report->{system}{ssh_host_keys}, $fingerprint, 'added to system, deduplicated' );

my $empty = Monitoring::Sneck::DangerNoodle::Agent::Inventory::new_report();
$K->can('add')->( $empty, dir => $dir . '/nope' );
ok( !exists( $empty->{system}{ssh_host_keys} ), 'left unset without keys' );

done_testing();
