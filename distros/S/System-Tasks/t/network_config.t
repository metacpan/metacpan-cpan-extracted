#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp   qw(tempdir);
use File::Slurp  qw(read_file write_file);
use File::Path   qw(make_path);
use MIME::Base64 qw(encode_base64);
use System::Tasks::Type::network_config;
use System::Tasks;
use System::Tasks::Type::files_deploy;
use System::InvAndConf::Network::Config;

my $C = 'System::Tasks::Type::network_config';

my $error_of = sub {
	my ($code) = @_;
	return eval { $code->(); 1 } ? '' : $EVAL_ERROR;
};

# reading
is( $C->can('plan')->( details => {} )->{missing}, 1, 'no config' );
like( $error_of->( sub { $C->can('plan')->( details => { config => [] } ) } ), qr/config is not a hash/, 'bad JSON' );
# what the library's own check says, so its wording can change
my $bad_network = { interfaces => { igb3 => { mtu => 10 } } };
is( $error_of->( sub { $C->can('plan')->( details => { config => $bad_network } ) } ),
	'config is not valid, ' . join( ', ', System::InvAndConf::Network::Config->check_config($bad_network) ) . "\n",
	'checked' );

# planning, with facts given, against a rc.conf under a fake root
my $root = tempdir( CLEANUP => 1 );
make_path("$root/etc");
write_file( "$root/etc/rc.conf", qq{hostname="nas"\nifconfig_igb3="DHCP"\n} );
my $facts = {
	os                   => 'freebsd',
	root                 => 1,
	backend              => 'rcconf',
	network              => { interfaces => [ { name => 'igb3' } ], addresses => [], routes => [] },
	management_interface => 'igb3',
};
my $config = { interfaces => { igb3 => { addresses => ['192.0.2.10/24'], gateway => '192.0.2.1' } } };
my $plan;
{
	local $System::InvAndConf::Util::ROOT = $root;
	$plan = $C->can('plan')->( details => { config => $config }, facts => $facts );
}
is( $plan->{error}, undef, 'planned' );
is_deeply( [ map { $_->{summary} } @{ $plan->{plan}{steps} } ],
	[ 'set the network vars in /etc/rc.conf', 'restart igb3', 'route add default 192.0.2.1' ], 'steps' );
is( System::Tasks::plan_failed($plan), 0, 'nothing failed' );
is_deeply( $plan->{plan}{rollback_paths}, ['/etc/rc.conf'], 'what to copy for a rollback' );
is( $plan->{plan}{touches_management}, 1, 'the management interface is touched' );
my $refused = $C->can('plan')->(
	details => { config => { interfaces => { bond0 => { kind => 'bond', members => ['igb0'] } } } },
	facts   => $facts
);
is( System::Tasks::plan_failed($refused), 1, 'a bond named bond0 refused on FreeBSD' );
like(
	$C->can('report')->( $refused, [] ),
	qr/^interface bond0: a bond must be named laggN on FreeBSD$/m,
	'refusal reported'
);
{
	local $System::InvAndConf::Util::ROOT = $root;
	my $dry = $C->can('plan')->( details => { config => $config, dry_run => 1 }, facts => $facts );
	like(
		$C->can('report')->($dry),
		qr/\Adry run, nothing was changed\ntouches igb3\nthat includes the management interface\nwould set the network vars in \/etc\/rc.conf\nwould restart igb3\nwould route add default 192.0.2.1\n\z/,
		'dry run report'
	);
}
is( $C->can('report')->( { missing => 1 } ), "no network config given, nothing to do\n", 'nothing to do' );

# through the runner, with the plan a stand in and the commands fakes
{
	my $tmp          = tempdir( CLEANUP => 1 );
	my $rollback_dir = "$tmp/rollback";
	my $root         = "$tmp/root";
	make_path("$root/etc");
	write_file( "$root/etc/rc.conf", qq{hostname="nas"\nifconfig_igb3="DHCP"\n} );
	local $System::Tasks::Type::files_deploy::ROOT = $root;
	local $System::InvAndConf::Util::ROOT          = $root;
	no warnings qw(redefine once);
	my $planned;
	local *System::Tasks::Type::network_config::plan = sub { return $planned };
	my $runner = System::Tasks->new(
		tmp_dir          => "$tmp/tmp",
		rollback_dir     => $rollback_dir,
		confirm_interval => 0.2,
	);
	my $number = 0;
	my $run    = sub {
		my ( $details, %opts ) = @_;
		$number++;
		my $output_dir = "$tmp/out$number";
		my $result     = $runner->run(
			task =>
				{ id => 30 + $number, job_type => 'network_config', job_details => $details, run_timeout => 60 },
			output_dir => $output_dir,
			%opts
		);
		return ( $result, scalar( read_file("$output_dir/stdout") ), scalar( read_file("$output_dir/stderr") ) );
	}; ## end $run = sub
	my $new_conf = qq{hostname="nas"\nifconfig_igb3="inet 192.0.2.10/24"\n};
	my $fresh    = sub {
		write_file( "$root/etc/rc.conf", qq{hostname="nas"\nifconfig_igb3="DHCP"\n} );
		return {
			dry_run => 0,
			missing => 0,
			error   => undef,
			plan    => {
				dry_run => 0,
				backend => 'rcconf',
				skipped => [],
				not_run => [],
				steps   => [
					{
						group    => 'network',
						name     => 'edit',
						kind     => 'rc.conf',
						item     => '/etc/rc.conf',
						path     => '/etc/rc.conf',
						original => qq{hostname="nas"\nifconfig_igb3="DHCP"\n},
						content  => $new_conf,
						summary  => 'set the network vars in /etc/rc.conf',
					},
					{
						group   => 'network',
						name    => 'service',
						kind    => 'network',
						item    => 'igb3',
						summary => 'restart igb3',
						command => [ '/bin/sh', '-c', 'echo restarted' ],
						env     => {}
					},
				],
				touches            => ['igb3'],
				touches_management => 1,
				rollback_paths     => ['/etc/rc.conf'],
				reapply            => [ [ '/bin/sh', '-c', 'echo reapplied' ] ],
			},
		};
	}; ## end $fresh = sub

	# no window, no run
	$planned = $fresh->();
	my ( $result, $stdout, $stderr ) = $run->( {} );
	is( $result->{state}, 'errored', 'refused without a confirm window' );
	like( $stderr, qr/network_config tasks need a confirm window/, 'saying so' );
	is( read_file("$root/etc/rc.conf"), qq{hostname="nas"\nifconfig_igb3="DHCP"\n}, 'nothing changed' );

	# a dry run needs none
	$planned                  = $fresh->();
	$planned->{dry_run}       = 1;
	$planned->{plan}{dry_run} = 1;
	$planned->{plan}{not_run} = delete( $planned->{plan}{steps} );
	$planned->{plan}{steps}   = [];
	( $result, $stdout ) = $run->( { dry_run => 1 } );
	is( $result->{state}, 'ok', 'dry run without a window' );
	like( $stdout, qr/would set the network vars in \/etc\/rc.conf/, 'dry run says what it would do' );

	# reached, so kept
	$planned = $fresh->();
	( $result, $stdout ) = $run->( { confirm => 5 }, confirm => sub { return 1 } );
	is( $result->{state},               'ok',      'confirmed' );
	is( $result->{rolled_back},         0,         'not rolled back' );
	is( read_file("$root/etc/rc.conf"), $new_conf, 'rc.conf edited' );
	like( $stdout, qr/^restarted$/m,                                            'restarted' );
	like( $stdout, qr/^touches igb3\nthat includes the management interface$/m, 'the management interface noted' );
	is_deeply( [ System::Tasks::Confirm->records($rollback_dir) ], [], 'record removed' );

	# not reached, so put back and reapplied
	$planned = $fresh->();
	( $result, $stdout, $stderr ) = $run->( { confirm => 1 }, confirm => sub { return 0 } );
	is( $result->{state},               'failed',                                   'rolled back task fails' );
	is( $result->{rolled_back},         1,                                          'rolled back' );
	is( read_file("$root/etc/rc.conf"), qq{hostname="nas"\nifconfig_igb3="DHCP"\n}, 'rc.conf put back' );
	like(
		$stdout,
		qr/=== reapply ===\n\+ \/bin\/sh -c echo reapplied\nreapplied/,
		'reapply commands run after the files are put back'
	);
	is_deeply( [ System::Tasks::Confirm->records($rollback_dir) ], [], 'record removed' );

	# a failed file write stops the rest
	$planned = $fresh->();
	$planned->{plan}{steps}[0]{original} = "something else\n";
	( $result, $stdout, $stderr ) = $run->( { confirm => 5 }, confirm => sub { return 1 } );
	is( $result->{state}, 'failed', 'a failed edit fails the task' );
	unlike( $stdout, qr/^restarted$/m, 'and the restart is not run' );
	# why is the library's to say, but it names the file
	like( $stderr, qr{\Q/etc/rc.conf\E}, 'saying why' );

	# one that could not be planned fails saying why, not asking for a window
	$planned = { dry_run => 0, missing => 0, error => 'package changes need to run as root', plan => undef };
	( $result, $stdout, $stderr ) = $run->( {} );
	is( $result->{state}, 'failed', 'not planned fails, without a window' );
	is( $result->{exit},  1,        'with exit 1' );
	like( $stdout, qr/^not done, package changes need to run as root$/m, 'saying why' );
	unlike( $stderr, qr/confirm window/, 'not asking for a window' );

	# a copy failing leaves no task dir behind
	$planned = $fresh->();
	$planned->{plan}{rollback_paths} = ['/etc'];
	( $result, $stdout, $stderr ) = $run->( { confirm => 5 }, confirm => sub { return 1 } );
	is( $result->{state}, 'errored', 'a copy that can not be made errors the task' );
	like( $stderr, qr/\/etc is not a plain file/, 'saying why' );
	is( scalar( my @left_dirs = glob("$tmp/tmp/task-*") ), 0,                       'no task dir left' );
	is( read_file("$root/etc/rc.conf"), qq{hostname="nas"\nifconfig_igb3="DHCP"\n}, 'nothing changed' );
}

done_testing;
