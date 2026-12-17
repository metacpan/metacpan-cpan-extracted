#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use System::Tasks::Type::repo;
use System::Tasks;

# How repos are changed is tested in System::InvAndConf::Packages. This checks how
# tasks are planned per target, run, and reported.

my $R   = 'System::Tasks::Type::repo';
my $tmp = tempdir( CLEANUP => 1 );

# What each target has, before and after, and what plan was asked.
my %repos = (
	host => [ { name => 'epel',    url => 'https://x',     enabled => 1 } ],
	www  => [ { name => 'FreeBSD', url => 'pkg+https://y', enabled => 1 } ],
);
my %after;
my ( @facts_for, @plans );
my $steps
	= sub { return [ { group => 'repos', name => 'edit', path => "$tmp/file", original => "a\n", content => "b\n" } ] };
{
	no warnings qw(redefine once);
	*System::InvAndConf::Packages::Config::Repos::facts = sub {
		my ( $class, %opts ) = @_;
		my $label = $opts{target}{jail} // 'host';
		push( @facts_for, $label );
		return { root => 1, fs_root => '', repos => $repos{$label}, repos_known => 1 };
	};
	*System::InvAndConf::Packages::Config::Repos::plan = sub {
		my ( $class, %opts ) = @_;
		push( @plans, \%opts );
		my $label = $opts{target}{jail} // 'host';
		my $plan  = {
			action  => $opts{action},
			name    => $opts{name},
			updated => 0,
			skipped => [],
			steps   => $steps->($label),
			not_run => []
		};
		if ( $opts{dry_run} ) {
			$plan->{not_run} = $plan->{steps};
			$plan->{steps}   = [];
		}
		return $plan;
	}; ## end *System::InvAndConf::Packages::Config::Repos::plan = sub
	*System::InvAndConf::Packages::Inventory::Repos::collect = sub {
		my ( $class, %opts ) = @_;
		return $after{ $opts{target}{jail} // 'host' };
	};
}

my $plan = $R->can('plan')->( details => { action => 'disable', name => 'epel', update_db => 1, allow_unsigned => 0 } );
is_deeply( [ map { $_->{label} } @{ $plan->{targets} } ], ['host'], 'the host by default' );
is( $plans[0]{refresh}, 1, 'update_db is refresh' );
ok( $plans[0]{facts}, 'facts handed on' );
is_deeply( $plan->{targets}[0]{before}, $repos{host}, 'repos before kept' );

$plan = $R->can('plan')->( details => { action => 'disable', name => 'FreeBSD', jails => ['www'] } );
is_deeply( [ map { $_->{label} } @{ $plan->{targets} } ], ['jail www'], 'jails instead of the host' );
$plan = $R->can('plan')->( details => { action => 'disable', name => 'FreeBSD', jails => ['www'], host => 1 } );
is_deeply( [ map { $_->{label} } @{ $plan->{targets} } ], [ 'host', 'jail www' ], 'host as well' );

@plans = ();
$R->can('plan')->(
	details => {
		action         => 'add',
		name           => 'vendor',
		url            => 'https://vendor.example.com/apt',
		suites         => ['trixie'],
		components     => ['main'],
		key            => 'KEY',
		allow_unsigned => 0,
	}
);
is_deeply(
	[ @{ $plans[0] }{qw(action name url suites components key allow_unsigned dry_run)} ],
	[ 'add', 'vendor', 'https://vendor.example.com/apt', ['trixie'], ['main'], 'KEY', 0, 0 ],
	'add options passed on'
);

# reports
$plan = $R->can('plan')->( details => { action => 'disable', name => 'epel', dry_run => 1 } );
is(
	$R->can('report')->($plan),
	"dry run, nothing was changed\nwould edit $tmp/file\n-a\n+b\n",
	'dry run shows the edit'
);
$plan = $R->can('plan')->( details => { action => 'disable', name => 'FreeBSD', jails => ['www'], dry_run => 1 } );
is(
	$R->can('report')->($plan),
	"dry run, nothing was changed\njail www: would edit $tmp/file\njail www: -a\njail www: +b\n",
	'a jail dry run prefixes every line of it'
);

# each jail once, and none not a name
$plan = $R->can('plan')->( details => { action => 'disable', name => 'FreeBSD', jails => [ 'www', 'www' ] } );
is_deeply( [ map { $_->{label} } @{ $plan->{targets} } ], ['jail www'], 'a jail given twice is done once' );
foreach my $bad_jail ( undef, '' ) {
	my $refused_jail
		= eval { $R->can('plan')->( details => { action => 'disable', name => 'FreeBSD', jails => [$bad_jail] } ); 1 };
	ok( !$refused_jail, 'jail ' . ( defined($bad_jail) ? "''" : 'undef' ) . ' refused' );
	like( $EVAL_ERROR, qr/jail name "" is not valid/, 'saying so' );
}
$plan  = $R->can('plan')->( details => { action => 'disable', name => 'FreeBSD', jails => ['www'], host => 1 } );
%after = (
	host => [ { name => 'epel',    enabled => 0 } ],
	www  => [ { name => 'FreeBSD', enabled => 1 } ]
);
$plan->{targets}[1]{plan}{name} = 'FreeBSD';
$plan->{targets}[0]{plan}{name} = 'epel';
is( $R->can('report')->($plan), "disabled epel\njail www: not disabled FreeBSD\n", 'what took, per target' );

# through the runner, a file step and a command
open( my $fh, '>', "$tmp/file" ) or die($OS_ERROR);
print $fh "a\n";
close($fh);
$steps = sub {
	return [
		{ group => 'repos', name => 'edit',    path    => "$tmp/file", original => "a\n", content => "b\n" },
		{ group => 'repos', name => 'refresh', command => [ '/bin/sh', '-c', 'echo refreshed' ], env => {} },
	];
};
%after = ( host => [ { name => 'epel', enabled => 0 } ] );
my $runner = System::Tasks->new( tmp_dir => "$tmp/tmp" );
my $result = $runner->run(
	task => {
		id          => 9,
		job_type    => 'repo',
		job_details => { action => 'disable', name => 'epel' },
		run_timeout => 60
	},
	output_dir => "$tmp/out",
);
is( $result->{state}, 'ok', 'ran' );
open( $fh, '<', "$tmp/file" ) or die($OS_ERROR);
is( do { local $INPUT_RECORD_SEPARATOR; <$fh> }, "b\n", 'file edited' );
close($fh);
open( $fh, '<', "$tmp/out/stdout" ) or die($OS_ERROR);
my $stdout = do { local $INPUT_RECORD_SEPARATOR; <$fh> };
close($fh);
like( $stdout, qr/^\+ edit \Q$tmp\E\/file\nedited /m, 'file step shown' );
like( $stdout, qr/^refreshed$/m,                      'command run' );
like( $stdout, qr/^disabled epel$/m,                  'what changed' );

# a edit whose file changed since planned fails, and stops there
$result = $runner->run(
	task => {
		id          => 10,
		job_type    => 'repo',
		job_details => { action => 'disable', name => 'epel' },
		run_timeout => 60
	},
	output_dir => "$tmp/out-changed",
);
is( $result->{state}, 'failed', 'failed' );
open( $fh, '<', "$tmp/out-changed/stdout" ) or die($OS_ERROR);
$stdout = do { local $INPUT_RECORD_SEPARATOR; <$fh> };
close($fh);
unlike( $stdout, qr/^refreshed$/m, 'stopped at the failed step' );

done_testing;
