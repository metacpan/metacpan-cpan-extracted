#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use Digest::SHA qw(sha256_hex);
use File::Path  qw(make_path);
use File::Temp  qw(tempdir);
use System::InvAndConf::Audit;

my $A = 'System::InvAndConf::Audit';

my $put_in = sub {
	my ( $root, $path, $content ) = @_;
	( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
	make_path($dir);
	open( my $fh, '>', $root . $path ) or die($OS_ERROR);
	print $fh $content;
	close($fh);
};

my %not_installed = (
	daemon        => undef,
	running       => 0,
	enabled       => 0,
	immutable     => undef,
	failure       => undef,
	backlog_limit => undef,
	rules         => 0,
	rules_sha256  => undef,
	flags         => undef,
	naflags       => undef,
);

# Linux
{
	no warnings 'redefine';
	my $installed = 0;
	my %outputs   = (
		'-s' => "enabled 2\nfailure 1\npid 812\nrate_limit 0\nbacklog_limit 8192\nlost 0\nbacklog 0\n",
		'-l' => "-w /etc/passwd -p wa -k identity\n-a always,exit -F arch=b64 -S execve -k exec\n",
	);
	local *System::InvAndConf::Util::find_in_path = sub { return $installed ? '/sbin/auditctl' : undef };
	local *System::InvAndConf::Util::run_command  = sub {
		my ( $command, $flag ) = @_;
		return $outputs{$flag};
	};
	is_deeply( $A->collect( os => 'linux' ), \%not_installed, 'linux without auditctl' );

	$installed = 1;
	is_deeply(
		$A->collect( os => 'linux' ),
		{
			%not_installed,
			daemon        => 'auditd',
			running       => 1,
			enabled       => 1,
			immutable     => 1,
			failure       => 'printk',
			backlog_limit => 8192,
			rules         => 2,
			rules_sha256  => sha256_hex( $outputs{'-l'} ),
		},
		'linux, locked rules'
	);

	$outputs{'-s'} = "enabled 0\nfailure 0\npid 0\nbacklog_limit 64\n";
	$outputs{'-l'} = "No rules\n";
	my $audit = $A->collect( os => 'linux' );
	is_deeply(
		[ @{$audit}{qw(running enabled immutable failure rules rules_sha256)} ],
		[ 0, 0, 0, 'silent', 0, undef ],
		'linux, off and no rules'
	);

	delete( $outputs{'-s'} );
	ok( !eval { $A->collect( os => 'linux' ); 1 }, 'auditctl failing dies' );
}

# FreeBSD
{
	no warnings 'redefine';
	my $installed = 1;
	local *System::InvAndConf::Util::find_in_path = sub { return $installed ? '/usr/sbin/auditd' : undef };
	my $root    = tempdir( CLEANUP => 1 );
	my $control = "#\n# comment\ndir:/var/audit\nflags:lo,aa\nminfree:5\nnaflags:lo,aa\n\n";
	$put_in->( $root, '/etc/security/audit_control', $control );
	$put_in->( $root, '/etc/security/audit_user',    "# user:always:never\nroot:lo:no\n" );
	$put_in->( $root, '/var/run/auditd.pid',         $PID . "\n" );
	local $System::InvAndConf::Util::ROOT = $root;
	is_deeply(
		$A->collect( os => 'freebsd' ),
		{
			%not_installed,
			daemon       => 'auditd',
			running      => 1,
			enabled      => 1,
			rules        => 2,
			rules_sha256 => sha256_hex("dir:/var/audit\nflags:lo,aa\nminfree:5\nnaflags:lo,aa\nroot:lo:no\n"),
			flags        => 'lo,aa',
			naflags      => 'lo,aa',
		},
		'freebsd, running'
	);
	# init, running as root, so only signalable as root, which must still count
	$put_in->( $root, '/var/run/auditd.pid', "1\n" );
	is( $A->collect( os => 'freebsd' )->{running}, 1, 'auditd run by another user still found' );

	unlink( $root . '/var/run/auditd.pid' );
	$put_in->( $root, '/etc/security/audit_control', "dir:/var/audit\nflags:\n" );
	$put_in->( $root, '/etc/security/audit_user',    "" );
	my $audit = $A->collect( os => 'freebsd' );
	is_deeply(
		[ @{$audit}{qw(running enabled rules rules_sha256 flags)} ],
		[ 0, 0, 0, undef, undef ],
		'freebsd, stopped and no rules'
	);

	$installed = 0;
	is_deeply( $A->collect( os => 'freebsd' ), \%not_installed, 'freebsd without auditd' );
}

ok( !eval { $A->collect( os => 'MSWin32' ); 1 }, 'other OSes die' );

done_testing;
