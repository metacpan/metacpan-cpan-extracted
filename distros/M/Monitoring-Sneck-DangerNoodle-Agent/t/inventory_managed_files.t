#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp  qw(tempdir);
use File::Path  qw(make_path);
use File::Slurp qw(write_file);
use Digest::SHA qw(sha256_hex);
use System::Tasks::Type::files_deploy;
use Monitoring::Sneck::DangerNoodle::Agent::Inventory::ManagedFiles;

my $root = tempdir( CLEANUP => 1 );
$System::Tasks::Type::files_deploy::ROOT = $root;
make_path( "$root/etc/nginx", "$root/etc/other", "$root/real" );
write_file( "$root/etc/nginx/nginx.conf", "worker_processes 4;\n" );
chmod( 0644, "$root/etc/nginx/nginx.conf" );
write_file( "$root/etc/nginx/same.conf", "x\n" );
write_file( "$root/etc/other/x",         "y\n" );
symlink( "$root/real", "$root/etc/nginx/link" );

# the group comes from the dir on BSD, not the EGID, so take it from the file
my ( $uid, $gid ) = ( $EUID, ( stat("$root/etc/nginx/nginx.conf") )[5] );

my %report = ( skipped => [] );
Monitoring::Sneck::DangerNoodle::Agent::Inventory::ManagedFiles::add( \%report,
	file_paths => [ '/etc/nginx/**', '/etc/motd' ] );
is_deeply(
	[ map { $_->{path} } @{ $report{managed_files} } ],
	[ '/etc/nginx/nginx.conf', '/etc/nginx/same.conf' ],
	'files under file_paths, not symlinks or others'
);
is_deeply(
	{ map { $_ => $report{managed_files}[0]{$_} } qw(sha256 mode owner owner_group size) },
	{
		sha256      => sha256_hex("worker_processes 4;\n"),
		mode        => '0644',
		owner       => scalar( getpwuid($uid) ),
		owner_group => scalar( getgrgid($gid) ),
		size        => 20
	},
	'with hash, mode, and owner'
);
my %none = ( skipped => [] );
Monitoring::Sneck::DangerNoodle::Agent::Inventory::ManagedFiles::add( \%none, file_paths => [] );
is_deeply( $none{skipped}, ['managed_files'], 'no file_paths, skipped' );

# a FIFO under the glob, left out rather than hanging
SKIP: {
	require POSIX;
	skip( 'can not make a FIFO here', 2 ) if !POSIX::mkfifo( "$root/etc/nginx/fifo", 0644 );
	my %fifo  = ( skipped => [] );
	my $added = eval {
		local $SIG{ALRM} = sub { die("hung\n") };
		alarm(10);
		Monitoring::Sneck::DangerNoodle::Agent::Inventory::ManagedFiles::add( \%fifo,
			file_paths => ['/etc/nginx/**'] );
		alarm(0);
		1;
	};
	alarm(0);
	ok( $added, 'did not hang on a FIFO' );
	is_deeply(
		[ map { $_->{path} } @{ $fifo{managed_files} } ],
		[ '/etc/nginx/nginx.conf', '/etc/nginx/same.conf' ],
		'and left it out'
	);
	unlink("$root/etc/nginx/fifo");
} ## end SKIP:

# /proc and /sys not walked into
make_path( "$root/proc/1", "$root/sys/kernel" );
write_file( "$root/proc/1/status", "x\n" );
write_file( "$root/sys/kernel/x",  "x\n" );
my %everything = ( skipped => [] );
Monitoring::Sneck::DangerNoodle::Agent::Inventory::ManagedFiles::add( \%everything, file_paths => ['/**'] );
is_deeply(
	[ map { $_->{path} } @{ $everything{managed_files} } ],
	[ '/etc/nginx/nginx.conf', '/etc/nginx/same.conf', '/etc/other/x' ],
	'/proc and /sys left out of a walk'
);

# more than the most reported, skipped saying why rather than cut short
{
	local $Monitoring::Sneck::DangerNoodle::Agent::Inventory::ManagedFiles::MAX_FILES = 2;
	my %at_most = ( skipped => [] );
	Monitoring::Sneck::DangerNoodle::Agent::Inventory::ManagedFiles::add( \%at_most, file_paths => ['/etc/nginx/**'] );
	is( scalar( @{ $at_most{managed_files} } ), 2, 'as many as the most, reported' );
	is_deeply( $at_most{skipped}, [], 'not skipped' );

	my %too_many = ( skipped => [] );
	Monitoring::Sneck::DangerNoodle::Agent::Inventory::ManagedFiles::add( \%too_many, file_paths => ['/etc/**'] );
	ok( !exists( $too_many{managed_files} ), 'one more, none reported' );
	is_deeply( $too_many{skipped}, ['managed_files'], 'skipped' );
	like( $too_many{system}{raw}{errors}{managed_files}, qr/more than 2 files match file_paths/, 'saying why' );

	local $Monitoring::Sneck::DangerNoodle::Agent::Inventory::ManagedFiles::MAX_FILES = 1;
	my %named = ( skipped => [] );
	Monitoring::Sneck::DangerNoodle::Agent::Inventory::ManagedFiles::add( \%named,
		file_paths => [ '/etc/nginx/nginx.conf', '/etc/nginx/same.conf' ] );
	is_deeply( $named{skipped}, ['managed_files'], 'files named without a wildcard count too' );
}

done_testing;
