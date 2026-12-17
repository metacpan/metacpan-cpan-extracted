#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp  qw(tempdir);
use File::Slurp qw(read_file write_file);
use System::Tasks::Type::bmc_config;
use System::InvAndConf::BMC::Config;
use System::Tasks;

my $C = 'System::Tasks::Type::bmc_config';

my $error_of = sub {
	my ($code) = @_;
	return eval { $code->(); 1 } ? '' : $EVAL_ERROR;
};

# checking the config
is( $C->can('plan')->( details => {} )->{missing}, 1, 'no config' );
like( $error_of->( sub { $C->can('plan')->( details => { config => [] } ) } ), qr/config is not a hash/, 'not a hash' );
# what the library's own check says, so its wording can change
my $bad_bmc = { anonymous => 'enabled' };
is( $error_of->( sub { $C->can('plan')->( details => { config => $bad_bmc } ) } ),
	'config is not valid, ' . join( ', ', System::InvAndConf::BMC::Config->check_config($bad_bmc) ) . "\n",
	'checked' );

# planning, with facts given
my $facts = {
	root     => 1,
	channels => {
		1 => {
			lan => {
				channel   => 1,
				ip_source => 'static',
				ip        => '192.0.2.10',
				raw       => { cipher_suite_privileges => 'XaaaXXaaaXXaaXX' }
			},
			slots => {
				max   => 4,
				slots => {
					2 => {
						name           => 'ADMIN',
						fixed          => 1,
						enabled        => 1,
						privilege      => 'administrator',
						ipmi_messaging => 1
					},
				}
			}
		}
	},
	password_ok => {},
};
my $plan = $C->can('plan')->(
	details => {
		config => {
			users => {
				ADMIN => { state     => 'disabled' },
				ops   => { privilege => 'administrator', password => 's3cret!x' }
			}
		},
	},
	facts => $facts,
);
is( $plan->{error}, undef, 'planned' );
is_deeply(
	[ map { $_->{summary} } @{ $plan->{plan}{steps} } ],
	[
		'name user 3 ops',
		'set the password of user ops',
		'enable user ops',
		'give user ops administrator on channel 1',
		'disable user ADMIN'
	],
	'steps'
);
is( System::Tasks::plan_failed($plan), 0, 'nothing refused' );

$plan = $C->can('plan')->(
	details => { config => { lan => { 1 => { ip_source => 'dhcp' } } } },
	facts   => $facts,
);
is( System::Tasks::plan_failed($plan), 1, 'LAN refused without allow_bmc_network' );
like(
	$C->can('report')->( $plan, [] ),
	qr/^lan 1: changing LAN settings needs allow_bmc_network$/m,
	'refusal reported'
);
$plan = $C->can('plan')->(
	details => { config => { lan => { 1 => { ip_source => 'dhcp' } }, allow_bmc_network => 1 }, dry_run => 1 },
	facts   => $facts,
);
is( System::Tasks::plan_failed($plan), 0, 'LAN with allow_bmc_network' );
is(
	$C->can('report')->($plan),
	"dry run, nothing was changed\nwould set the IP source to dhcp on channel 1\n",
	'dry run report'
);
is( $C->can('report')->( { missing => 1 } ), "no bmc config given, nothing to do\n", 'missing' );

# running, with a fake ipmitool first in the PATH that says how it was run
# without echoing the file
{
	my $tmp = tempdir( CLEANUP => 1 );
	mkdir("$tmp/bin");
	write_file( "$tmp/bin/ipmitool",
		qq{#!/bin/sh\nif [ "\$1" = exec ]; then\n  mode=\$(stat -c %a "\$2" 2>/dev/null || stat -f %Lp "\$2")\n  echo "exec mode \$mode lines \$(wc -l < "\$2" | tr -d ' ')"\n  echo "\$2" > "$tmp/exec_path"\n  exit 0\nfi\necho "ran \$*"\nexit 0\n}
	);
	chmod( 0755, "$tmp/bin/ipmitool" );
	my $env = { PATH => "$tmp/bin:/usr/bin:/bin", LC_ALL => 'C' };
	no warnings qw(redefine once);
	local *System::Tasks::Type::bmc_config::plan = sub {
		return {
			dry_run => 0,
			missing => 0,
			error   => undef,
			plan    => {
				skipped => [],
				steps   => [
					{
						name    => 'name',
						summary => 'name user 3 ops',
						command => [ 'ipmitool', 'user', 'set', 'name', 3, 'ops' ],
						env     => $env
					},
					{
						name     => 'password',
						summary  => 'set the password of user ops',
						command  => [ 'ipmitool', 'exec' ],
						arg_file => "user set password 3 s3cret!x 16\n",
						env      => $env
					},
					{ name => 'enable', summary => 'fails', command => [ '/bin/sh', '-c', 'exit 3' ], env => $env },
					{
						name    => 'disable',
						summary => 'disable user ADMIN',
						command => [ 'ipmitool', 'user', 'disable', 2 ],
						env     => $env
					},
				]
			}
		};
	}; ## end *System::Tasks::Type::bmc_config::plan = sub
	my $result = System::Tasks->new( tmp_dir => "$tmp/tmp" )->run(
		task       => { id => 6, job_type => 'bmc_config', job_details => {}, run_timeout => 60 },
		output_dir => "$tmp/out",
	);
	my $stdout   = read_file("$tmp/out/stdout");
	my $combined = read_file("$tmp/out/combined");
	is( $result->{state}, 'failed', 'a failed step fails the task' );
	is( $result->{exit},  3,        'with its exit' );
	like( $stdout, qr/^\+ ipmitool user set name 3 ops$/m, 'commands shown' );
	like( $stdout, qr/^\+ set the password of user ops$/m, 'password step shown by its summary' );
	like( $stdout, qr/^exec mode 600 lines 1$/m,           'password via a mode 0600 arg file' );
	unlike( $combined, qr/s3cret/, 'the password never in the output' );
	ok( !-e read_file("$tmp/exec_path") =~ s/\s+\z//r, 'arg file removed' );
	like( $stdout, qr/^ran user disable 2$/m,      'the rest still run' );
	like( $stdout, qr/^did: disable user ADMIN$/m, 'reported' );
}

done_testing;
