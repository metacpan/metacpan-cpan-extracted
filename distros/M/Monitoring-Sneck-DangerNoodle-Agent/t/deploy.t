#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp  qw(tempdir);
use File::Path  qw(make_path);
use File::Slurp qw(read_file write_file);
use System::InvAndConf::Services;
use System::InvAndConf::Services::backends::FreeBSD;
use System::InvAndConf::Steps;
use System::InvAndConf::Util;
use System::InvAndConf::Services::Vars;
use Monitoring::Sneck::DangerNoodle::Agent::Deploy;
use Monitoring::Sneck::DangerNoodle::Agent::RcFiles;

my $plan_of   = \&Monitoring::Sneck::DangerNoodle::Agent::Deploy::plan;
my $report_of = \&Monitoring::Sneck::DangerNoodle::Agent::Deploy::report;

my $root_dir = tempdir( CLEANUP => 1 );
$System::InvAndConf::Util::ROOT = $root_dir;

my $base_dir = tempdir( CLEANUP => 1 );
my $bin      = $EXECUTABLE_NAME;

# Where OpenWrt is registered, rather than /etc/dangernoodle_agent.
my $persist_dir = tempdir( CLEANUP => 1 );
write_file( $persist_dir . '/agent.json', '{}' );
$Monitoring::Sneck::DangerNoodle::Agent::Deploy::OPENWRT_PERSIST_DIR = $persist_dir;

# What status says of agent_dangernoodle.
my %status = ( exists => 0, enabled => 0, running => 0, masked => 0 );
{
	no warnings qw(redefine once);
	*System::InvAndConf::Services::status = sub {
		return { agent_dangernoodle => {%status} };
	};
	*System::InvAndConf::Services::backends::FreeBSD::var_facts = sub {
		return { kind => 'sysrc', path => undef, current => undef, vars => {} };
	};
}

# Returns the error plan dies with, or '' if it does not.
sub plan_error {
	my (%opts) = @_;
	my $error = '';
	if ( !eval { $plan_of->(%opts); 1 } ) {
		$error = $EVAL_ERROR;
	}
	return $error;
}

like(
	plan_error( base_dir => $base_dir, bin => $bin, rc => 'systemd', root => 1 ),
	qr/agent\.json not found, run agent_dangernoodle -b \Q$base_dir\E register first/,
	'refuses until registered'
);
write_file( $base_dir . '/agent.json', '{}' );

like(
	plan_error( base_dir => $base_dir, bin => $bin, rc => 'upstart', root => 1 ),
	qr/rc "upstart" is not one of freebsd, openrc, openwrt, systemd/,
	'a unknown rc'
);
like(
	plan_error( base_dir => $base_dir . ' x', bin => $bin, rc => 'systemd', root => 1 ),
	qr/base_dir .* is not a absolute path/,
	'a path with a space'
);
like(
	plan_error( base_dir => $base_dir, bin => $bin, rc => 'systemd', root => 0 ),
	qr/needs to run as root/,
	'root is needed'
);
like(
	plan_error( base_dir => $base_dir, bin => $bin, os => 'linux', init => undef, root => 1 ),
	qr/no service file for this OS and init system/,
	'a unknown init system'
);

my $plan = $plan_of->( base_dir => $base_dir, bin => $bin, os => 'linux', init => 'procd', root => 0, dry_run => 1 );
is( $plan->{rc}, 'openwrt', 'procd is openwrt' );

# systemd, not installed yet
$plan = $plan_of->( base_dir => $base_dir, bin => $bin, rc => 'systemd', root => 1, dry_run => 1 );
is( $plan->{path}, '/etc/systemd/system/agent_dangernoodle.service', 'systemd path' );
is_deeply( $plan->{steps}, [], 'a dry run has no steps' );
is_deeply(
	[ map { $_->{name} } @{ $plan->{not_run} } ],
	[ 'write', 'daemon-reload', 'enable', 'start' ],
	'written, reloaded, enabled, started'
);
my $unit = $plan->{not_run}[0]{content};
like( $unit, qr/^ExecStart=\Q$bin\E -b \$\{DANGERNOODLE_AGENT_BASE_DIR\} daemon$/m, 'the bin is put in' );
like( $unit, qr/^Environment=DANGERNOODLE_AGENT_BASE_DIR=\Q$base_dir\E$/m,          'the base dir is put in' );
is( $plan->{not_run}[0]{mode}, oct('0644'), 'unit mode' );
is_deeply(
	$plan->{not_run}[2]{command},
	[ 'systemctl', '--no-ask-password', 'enable', '--', 'agent_dangernoodle' ],
	'enable command'
);
like( $report_of->($plan), qr/\Adry run, nothing was changed\nwould write \/etc\/systemd/, 'dry run report' );

# applied, with the commands faked
$plan = $plan_of->( base_dir => $base_dir, bin => $bin, rc => 'systemd', root => 1 );
my @ran;
my $result = System::InvAndConf::Steps::apply( $plan,
	run => sub { push( @ran, join( ' ', @{ $_[0]{command} } ) ); return ( 0, '' ) } );
ok( $result->{ok}, 'applied' );
my $unit_file = $root_dir . '/etc/systemd/system/agent_dangernoodle.service';
is( read_file($unit_file),                 $unit,                     'the unit is written' );
is( ( stat($unit_file) )[2] & oct('7777'), oct('0644'),               'with its mode' );
is( $ran[0],                               'systemctl daemon-reload', 'then reloaded' );
like( $report_of->( $plan, $result ),
	qr/\Awrote \/etc\/systemd\/system\/agent_dangernoodle\.service\ndone: systemctl daemon-reload\n/, 'report' );

# installed, enabled, and running
%status = ( exists => 1, enabled => 1, running => 1, masked => 0 );
$plan   = $plan_of->( base_dir => $base_dir, bin => $bin, rc => 'systemd', root => 1 );
is_deeply( $plan->{steps}, [], 'nothing to do' );
is_deeply(
	[ map { $_->{kind} . ' ' . $_->{why} } @{ $plan->{skipped} } ],
	[ 'file already up to date', 'service already enabled', 'service already running' ],
	'each skipped'
);
ok( !System::InvAndConf::Steps::plan_failed($plan), 'skips for what is already so do not fail it' );
ok( System::InvAndConf::Steps::apply($plan)->{ok},  'so it applies ok' );

# the unit edited by hand
write_file( $unit_file, $unit . "# local\n" );
like(
	plan_error( base_dir => $base_dir, bin => $bin, rc => 'systemd', root => 1 ),
	qr/differs from what would be installed, use force to replace it\n-# local\n/,
	'a changed file is refused, with the diff'
);
$plan = $plan_of->( base_dir => $base_dir, bin => $bin, rc => 'systemd', root => 1, force => 1 );
is_deeply(
	[ map { $_->{name} } @{ $plan->{steps} } ],
	[ 'edit', 'daemon-reload', 'restart' ],
	'forced, the running service is restarted'
);
ok( !( grep { $_->{group} ne 'deploy' } @{ $plan->{steps} } ), 'every step is in the deploy group' );

$plan = $plan_of->(
	base_dir  => $base_dir,
	bin       => $bin,
	rc        => 'systemd',
	root      => 1,
	force     => 1,
	no_start  => 1,
	no_enable => 1
);
is_deeply( [ map { $_->{name} } @{ $plan->{steps} } ], [ 'edit', 'daemon-reload' ], 'no enable, no start' );

# the unit as it would be installed, but with another mode
write_file( $unit_file, $unit );
chmod( oct('0666'), $unit_file );
$plan = $plan_of->( base_dir => $base_dir, bin => $bin, rc => 'systemd', root => 1 );
is_deeply(
	[ map { $_->{name} } @{ $plan->{steps} } ],
	[ 'write', 'daemon-reload', 'restart' ],
	'a wrong mode is written anew, even with the content matching'
);
is( $plan->{steps}[0]{mode}, oct('0644'), 'with the unit mode' );
$result = System::InvAndConf::Steps::apply( $plan, run => sub { return ( 0, '' ) } );
ok( $result->{ok}, 'applied' );
is( ( stat($unit_file) )[2] & oct('7777'), oct('0644'), 'the mode is fixed' );

# a link to a file of mode 0666
my $null_file = $root_dir . '/null';
write_file( $null_file, '' );
chmod( oct('0666'), $null_file );
unlink($unit_file);
symlink( $null_file, $unit_file ) or die( 'symlink failed: ' . $OS_ERROR );
like(
	plan_error( base_dir => $base_dir, bin => $bin, rc => 'systemd', root => 1 ),
	qr/differs from what would be installed, use force to replace it/,
	'a link to what differs is refused without force'
);
$plan = $plan_of->( base_dir => $base_dir, bin => $bin, rc => 'systemd', root => 1, force => 1 );
is( $plan->{steps}[0]{name}, 'write',     'a link is written anew' );
is( $plan->{steps}[0]{mode}, oct('0644'), 'with the unit mode' );
$result = System::InvAndConf::Steps::apply( $plan, run => sub { return ( 0, '' ) } );
ok( $result->{ok},  'applied' );
ok( !-l $unit_file, 'the link is replaced by a file' );
is( ( lstat($unit_file) )[2] & oct('7777'), oct('0644'), 'with the unit mode, not the 0666 of its target' );
is( read_file($unit_file),                  $unit,       'and the unit' );
is( read_file($null_file),                  '',          'its target left alone' );
is( ( stat($null_file) )[2] & oct('7777'),  oct('0666'), 'as is its mode' );

# masked, refused even with force, so the mask is not undone
%status = ( exists => 1, enabled => 0, running => 0, masked => 1 );
foreach my $masked_case ( [ 'as is', {} ], [ 'with force', { force => 1 } ], [ 'in a dry run', { dry_run => 1 } ] ) {
	my ( $how, $masked_opts ) = @{$masked_case};
	like(
		plan_error( base_dir => $base_dir, bin => $bin, rc => 'systemd', root => 1, %{$masked_opts} ),
		qr/\Aagent_dangernoodle is masked, run systemctl unmask agent_dangernoodle first\n\z/,
		'a masked unit is refused, ' . $how
	);
}
is( read_file($unit_file), $unit, 'and left alone' );

# a skip that fails the service plan fails the deploy, and its dry run
%status = ( exists => 1, enabled => 0, running => 0, masked => 0 );
{
	no warnings qw(redefine once);
	local *System::InvAndConf::Services::plan = sub {
		return {
			steps   => [],
			not_run => [],
			skipped => [ { name => 'agent_dangernoodle', why => 'its vars could not be read', fail => 1 } ]
		};
	};
	$plan = $plan_of->( base_dir => $base_dir, bin => $bin, rc => 'systemd', root => 1 );
	ok( System::InvAndConf::Steps::plan_failed($plan), 'the failing skip is kept' );
	$result = System::InvAndConf::Steps::apply( $plan, run => sub { return ( 0, '' ) } );
	ok( !$result->{ok}, 'so it does not apply ok' );
	like(
		$report_of->( $plan, $result ),
		qr/^skipped service start, its vars could not be read$/m,
		'saying what was skipped'
	);
	$plan = $plan_of->( base_dir => $base_dir, bin => $bin, rc => 'systemd', root => 1, dry_run => 1 );
	ok( System::InvAndConf::Steps::plan_failed($plan), 'and a dry run of it fails' );
}

# FreeBSD, the paths as rc.conf vars
%status = ( exists => 0, enabled => 0, running => 0, masked => 0 );
$plan   = $plan_of->( base_dir => $base_dir, bin => $bin, rc => 'freebsd', root => 1 );
is(
	$plan->{steps}[0]{content},
	$Monitoring::Sneck::DangerNoodle::Agent::RcFiles::SCRIPTS{freebsd},
	'the rc.d script as is'
);
is( $plan->{steps}[0]{mode}, oct('0555'), 'rc.d mode' );
my @sysrc = grep { defined( $_->{command} ) && $_->{command}[0] =~ /sysrc\z/ } @{ $plan->{steps} };
like(
	join( "\n", map { join( ' ', @{ $_->{command} } ) } @sysrc ),
	qr/agent_dangernoodle_base_dir=\Q$base_dir\E/,
	'the base dir is set via sysrc'
);
is_deeply( [ map { $_->{name} } @{ $plan->{steps} }[ -2, -1 ] ], [ 'enable', 'start' ], 'then enabled and started' );

# OpenRC, the paths in conf.d
my $vars_root = tempdir( CLEANUP => 1 );
make_path( $vars_root . '/etc/conf.d' );
$System::InvAndConf::Services::Vars::ROOT = $vars_root;
$plan = $plan_of->( base_dir => $base_dir, bin => $bin, rc => 'openrc', root => 1, dry_run => 1 );
my ($conf_step) = grep { ( $_->{path} // '' ) =~ /conf\.d\/agent_dangernoodle\z/ } @{ $plan->{not_run} };
like( $conf_step->{content} // '', qr/^agent_dangernoodle_bin="?\Q$bin\E"?$/m, 'the bin is set in conf.d' );
$System::InvAndConf::Services::Vars::ROOT = '';

# OpenWrt, via the script, registered in PERSIST_DIR
my $unregistered_dir = tempdir( CLEANUP => 1 );
$Monitoring::Sneck::DangerNoodle::Agent::Deploy::OPENWRT_PERSIST_DIR = $unregistered_dir;
like(
	plan_error( base_dir => $base_dir, bin => $bin, rc => 'openwrt', root => 1 ),
	qr/\Q$unregistered_dir\E\/agent\.json not found, run agent_dangernoodle -b \Q$unregistered_dir\E register first/,
	'OpenWrt is registered in PERSIST_DIR'
);
$Monitoring::Sneck::DangerNoodle::Agent::Deploy::OPENWRT_PERSIST_DIR = $persist_dir;
$plan = $plan_of->( base_dir => $base_dir, bin => $bin, rc => 'openwrt', root => 1 );
my $script = $plan->{steps}[0]{content};
like( $script, qr/^PROG=\Q$bin\E$/m,                       'PROG is put in' );
like( $script, qr/^BASE_DIR=\Q$base_dir\E$/m,              'BASE_DIR is put in' );
like( $script, qr/^PERSIST="agent\.json keyring\.json"$/m, 'agent.json and keyring.json always kept' );
is_deeply(
	[ map { $_->{summary} } @{ $plan->{steps} } ],
	[
		'write /etc/init.d/agent_dangernoodle',
		'write /etc/sysupgrade.conf',
		'/etc/init.d/agent_dangernoodle enable',
		'/etc/init.d/agent_dangernoodle start'
	],
	'script and sysupgrade.conf written, then enabled and started via the script'
);
is_deeply( $plan->{notes}, [], 'no notes' );

$plan = $plan_of->(
	base_dir           => $base_dir,
	bin                => $bin,
	rc                 => 'openwrt',
	root               => 1,
	keep_signed_jobs   => 1,
	keep_template_runs => 1
);
like(
	$plan->{steps}[0]{content},
	qr/^PERSIST="agent\.json keyring\.json signed_jobs\.json template_runs\.json"$/m,
	'each keep option adds its file'
);
like(
	plan_error( base_dir => $base_dir, bin => $bin, rc => 'systemd', root => 1, keep_cron_runs => 1 ),
	qr/keep_cron_runs is only for openwrt/,
	'keep options are only for OpenWrt'
);

# sysupgrade.conf
my $sysupgrade_file = $root_dir . '/etc/sysupgrade.conf';
my $block           = join( "\n",
	'# BEGIN agent_dangernoodle, managed by agent_dangernoodle deploy', $persist_dir . '/',
	$bin,                                                               '/etc/init.d/agent_dangernoodle',
	'/etc/rc.d/S99agent_dangernoodle',                                  '/etc/rc.d/K10agent_dangernoodle',
	'# END agent_dangernoodle' ) . "\n";
my $sysupgrade_step_of = sub {
	my ($sysupgrade_plan) = @_;
	my ($step)            = grep { ( $_->{path} // '' ) eq '/etc/sysupgrade.conf' } @{ $sysupgrade_plan->{steps} };
	return $step;
};
$plan = $plan_of->( base_dir => $base_dir, bin => $bin, rc => 'openwrt', root => 1, force => 1 );
is( $sysupgrade_step_of->($plan)->{content}, $block, 'the block, when there is no sysupgrade.conf' );

make_path( $root_dir . '/etc' );
write_file( $sysupgrade_file, "/etc/foo.conf" );
$plan = $plan_of->( base_dir => $base_dir, bin => $bin, rc => 'openwrt', root => 1, force => 1 );
is( $sysupgrade_step_of->($plan)->{name},    'edit',                     'sysupgrade.conf edited' );
is( $sysupgrade_step_of->($plan)->{content}, "/etc/foo.conf\n" . $block, 'the block added after what is there' );

my $old_block = $block;
$old_block =~ s/^\Q$bin\E$/\/usr\/bin\/old_agent/m;
write_file( $sysupgrade_file, "/etc/foo.conf\n" . $old_block . "/etc/bar.conf\n" );
$plan = $plan_of->( base_dir => $base_dir, bin => $bin, rc => 'openwrt', root => 1, force => 1 );
is(
	$sysupgrade_step_of->($plan)->{content},
	"/etc/foo.conf\n" . $block . "/etc/bar.conf\n",
	'a block that differs is replaced, the rest left alone'
);

write_file( $sysupgrade_file, "/etc/foo.conf\n" . $block );
$plan = $plan_of->( base_dir => $base_dir, bin => $bin, rc => 'openwrt', root => 1, force => 1 );
ok( !defined( $sysupgrade_step_of->($plan) ), 'a matching block is left alone' );
ok( ( grep { $_->{name} eq '/etc/sysupgrade.conf' && $_->{why} eq 'already up to date' } @{ $plan->{skipped} } ),
	'and noted as skipped' );

done_testing();
