#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English     qw(-no_match_vars);
use File::Slurp qw(read_file);
use FindBin     qw($Bin);
use Test::More;
use System::InvAndConf::BMC::Config;
use System::InvAndConf::Test qw(plan_ok);
use System::InvAndConf::BMC::IPMItool;

no warnings qw(redefine once);

my $M = 'System::InvAndConf::BMC::Config';

sub fixture {
	my ($name) = @_;

	return scalar( read_file( $Bin . '/../data/' . $name ) );
}

# config checks
is_deeply( [ $M->check_config( {} ) ], [],                   'empty config' );
is_deeply( [ $M->check_config('x') ],  ['it is not a hash'], 'not a hash' );
is_deeply(
	[
		$M->check_config(
			{
				users => {
					'bad name!' => {},
					ops         =>
						{ state => 'gone', privilege => 'root', password => 'has space', channels => [0], extra => 1 },
				},
				anonymous               => 'enabled',
				cipher_suite_privileges => { 1 => 'XaaaXX', 16 => 'XaaaXXaaaXXaaXX' },
				lan                     => {
					1 => { ip_source => 'static', ip => '192.0.2.300' },
					2 => { ip => '192.0.2.10', vlan_id => 5000, mtu => 9000 },
				},
				other => 1,
			}
		)
	],
	[
		'unknown key "other", only users, anonymous, cipher_suite_privileges, lan, force, and allow_bmc_network',
		'user name "bad name!" is not 1 to 16 letters, digits, ., _, -, or @',
		'user ops has an unknown key "extra", only state, privilege, password, and channels',
		'state of user ops is not enabled or disabled',
		'privilege of user ops is not administrator, callback, no_access, operator, user',
		'password of user ops is not 1 to 20 characters without whitespace, quotes, #, or control characters',
		'channels of user ops is not an array of channels, 1 to 15',
		'anonymous "enabled" is not disabled',
		'cipher_suite_privileges of channel 1 is not 15 of X, c, u, o, a, or O',
		'cipher_suite_privileges channel "16" is not 1 to 15',
		'ip of lan channel 1 is not an IPv4 address',
		'lan channel 1 is static, so needs ip and netmask',
		'lan channel 2 has an unknown key "mtu", only ip_source, ip, netmask, gateway, and vlan_id',
		'ip of lan channel 2 needs ip_source static',
		'vlan_id of lan channel 2 is not 1 to 4094 or null',
	],
	'config errors'
);
is( $M->can('valid_password')->('s3cret!x'), 1, 'password' );
is( $M->can('valid_password')->( 'x' x 21 ), 0, 'password too long' );
is( $M->can('valid_password')->(q{it's}),    0, 'password with a quote' );
is( $M->can('valid_password')->('ab#cd'),    0, 'password with a #' );
is( $M->can('valid_password')->('pa$$w%rd'), 1, 'password with $ and %' );
is( $M->can('valid_password')->('ab"cd'),    0, 'password with a double quote' );
is( $M->can('valid_ipv4')->('192.0.2.10'),   1, 'IPv4' );
is( $M->can('valid_ipv4')->('192.0.2'),      0, 'not IPv4' );

# slots
my $slots = $M->can('parse_slots')->( fixture('getaccess.txt') );
is( $slots->{max}, 10, 'slots, max' );
is_deeply(
	$slots->{slots},
	{
		1 => { name => undef,     fixed => 1, enabled => 0, privilege => 'no_access',     ipmi_messaging => 0 },
		2 => { name => 'ADMIN',   fixed => 1, enabled => 1, privilege => 'administrator', ipmi_messaging => 1 },
		3 => { name => 'monitor', fixed => 0, enabled => 0, privilege => 'user',          ipmi_messaging => 1 },
		4 => { name => undef,     fixed => 0, enabled => 0, privilege => 'no_access',     ipmi_messaging => 0 },
	},
	'slots, empty ones too'
);

# facts as found on a host, channel 1 the only LAN one
my $lan       = System::InvAndConf::BMC::IPMItool::parse_lan( fixture('lan-print-static.txt'), 1 );
my $facts_for = sub {
	my (%extra) = @_;
	return {
		root        => 1,
		channels    => { 1 => { lan => $lan, slots => $M->can('parse_slots')->( fixture('getaccess.txt') ) } },
		password_ok => {},
		%extra,
	};
};
my $plan_of = sub {
	my ( $config, %opts ) = @_;
	my $made = $M->plan( config => $config, facts => $facts_for->( %{ delete( $opts{facts} ) // {} } ), %opts );
	plan_ok( $made, 'the plan is well formed' );
	return $made;
};
my $summaries = sub {
	my ($plan) = @_;
	return [ map { $_->{summary} } @{ $plan->{steps} } ];
};

# a new admin, the default ADMIN disabled
my $plan = $plan_of->(
	{
		users => {
			ADMIN => { state     => 'disabled' },
			ops   => { privilege => 'administrator', password => 's3cret!x' },
		}
	}
);
is_deeply(
	$summaries->($plan),
	[
		'name user 4 ops',
		'set the password of user ops',
		'enable user ops',
		'give user ops administrator on channel 1',
		'disable user ADMIN',
	],
	'new admin first, then the default one disabled'
);
is_deeply( $plan->{skipped}, [], 'nothing skipped' );
my ($password_step) = grep { $_->{name} eq 'password' } @{ $plan->{steps} };
like( $password_step->{arg_file}, qr/\Auser set password 4 \{secret:[0-9a-f]+\} 16\n\z/, 'password via an arg file' );
{
	require Data::Dumper;
	local $Data::Dumper::Indent = 0;
	unlike( Data::Dumper::Dumper($plan), qr/s3cret/, 'the password is nowhere in the plan' );
}
is_deeply( $password_step->{command}, [ 'ipmitool', 'exec' ], 'password not on the command line' );
ok( ( !grep { /s3cret/ } map { @{ $_->{command} // [] } } @{ $plan->{steps} } ), 'password in no command' );
is_deeply(
	( grep { $_->{name} eq 'privilege' } @{ $plan->{steps} } )[0]{command},
	[ 'ipmitool', 'channel', 'setaccess', 1, 4, 'callin=on', 'ipmi=on', 'link=on', 'privilege=4' ],
	'privilege command'
);
is( $plan->{steps}[0]{env}{LC_ALL}, 'C', 'env' );

# the same, already done, the password matching
$plan = $plan_of->(
	{ users => { ADMIN => { state => 'enabled', privilege => 'administrator', password => 'pw12345' } } },
	facts => { password_ok => { ADMIN => 1 } }
);
is_deeply( $summaries->($plan), [], 'already so, nothing to do' );
$plan = $plan_of->( { users => { ADMIN => { password => 'pw12345' } } }, facts => { password_ok => { ADMIN => 0 } } );
is_deeply( $summaries->($plan), ['set the password of user ADMIN'], 'password differing set' );

# the last administrator
$plan = $plan_of->( { users => { ADMIN => { state => 'disabled' } } } );
is_deeply( $summaries->($plan), [], 'last administrator not disabled' );
is_deeply(
	$plan->{skipped},
	[
		{
			kind => 'user',
			name => 'ADMIN',
			why  => 'would leave no enabled administrator on a LAN channel, so needs force',
			fail => 1
		}
	],
	'last administrator, why'
);
$plan = $plan_of->( { users => { ADMIN => { privilege => 'user' } } } );
is( $plan->{skipped}[0]{name}, 'ADMIN', 'last administrator not demoted' );
$plan = $plan_of->( { users => { ADMIN => { state => 'disabled' } }, force => 1 } );
is_deeply( $summaries->($plan), ['disable user ADMIN'], 'last administrator disabled with force' );

# administrator moved from one user to another, the one given it first,
# whatever their names, so if that fails the other keeps it
$plan
	= $plan_of->( { users => { ADMIN => { privilege => 'operator' }, monitor => { privilege => 'administrator' } } } );
is_deeply(
	[ grep { /\Agive/ } @{ $summaries->($plan) } ],
	[ 'give user monitor administrator on channel 1', 'give user ADMIN operator on channel 1' ],
	'administrator given before taken away'
);
{
	my @ran;
	my $applied = $M->apply(
		$plan,
		run => sub {
			my ($step) = @_;
			push( @ran, $step->{summary} );
			return ( $step->{summary} =~ /monitor administrator/ ? 1 : 0, '' );
		}
	);
	ok( !( grep { /ADMIN operator/ } @ran ), 'not taken away when giving it failed' );
}

# new users
$plan = $plan_of->( { users => { ops => { privilege => 'operator' } } } );
is_deeply(
	$plan->{skipped}[0],
	{ kind => 'user', name => 'ops', why => 'not there yet, so needs a password', fail => 1 },
	'new user without a password'
);
$plan = $plan_of->( { users => { ghost => { state => 'disabled' } } } );
is_deeply( [ $summaries->($plan), $plan->{skipped} ], [ [], [] ], 'disabled user not there, nothing to do' );
my $full = $facts_for->();
$full->{channels}{1}{slots}{max}            = 4;
$full->{channels}{1}{slots}{slots}{4}{name} = 'taken';
$plan = $M->plan( config => { users => { ops => { password => 'pw12345' } } }, facts => $full );
is_deeply(
	$plan->{skipped}[0],
	{ kind => 'user', name => 'ops', why => 'no empty user slot for it', fail => 1 },
	'no empty slot'
);
$plan = $plan_of->( { users => { ops => { password => 'pw12345', channels => [8] } } } );
is( $plan->{skipped}[0]{why}, 'channel 8 is not a LAN channel', 'channel not LAN' );
$plan = $plan_of->( { users => { ops => { password => 'a' x 18 } } } );
like(
	( grep { $_->{name} eq 'password' } @{ $plan->{steps} } )[0]{arg_file},
	qr/\Auser set password 4 \{secret:[0-9a-f]+\} 20\n\z/,
	'20 byte password'
);

# anonymous
my $anonymous = $facts_for->();
$anonymous->{channels}{1}{slots}{slots}{1}
	= { name => undef, fixed => 1, enabled => undef, privilege => 'administrator', ipmi_messaging => 1 };
$plan = $M->plan( config => { anonymous => 'disabled' }, facts => $anonymous );
is_deeply(
	$summaries->($plan),
	[ 'disable the anonymous user', "take the anonymous user's access away on channel 1" ],
	'anonymous disabled and its access taken'
);
$plan = $plan_of->( { anonymous => 'disabled' } );
is_deeply( $summaries->($plan), [], 'anonymous already disabled' );

# cipher suites
$plan = $plan_of->( { cipher_suite_privileges => { 1 => 'XaaaXXaaaXXaaXX' } } );
is_deeply( $summaries->($plan), [], 'cipher suites already so' );
$plan = $plan_of->( { cipher_suite_privileges => { 1 => 'XXaaXXaaaXXaaXX', 2 => 'XaaaXXaaaXXaaXX' } } );
is_deeply(
	$summaries->($plan),
	['set the cipher suite privileges of channel 1 to XXaaXXaaaXXaaXX'],
	'cipher suites set'
);
is( $plan->{skipped}[0]{why}, 'not a LAN channel', 'cipher suites, channel not LAN' );

# LAN
my $network = {
	lan => {
		1 => {
			ip_source => 'static',
			ip        => '192.0.2.20',
			netmask   => '255.255.255.0',
			gateway   => '192.0.2.1',
			vlan_id   => 40
		}
	}
};
$plan = $plan_of->($network);
is_deeply( $summaries->($plan), [], 'LAN refused without allow_bmc_network' );
is_deeply( $plan->{skipped},
	[ { kind => 'lan', name => 1, why => 'changing LAN settings needs allow_bmc_network', fail => 1 } ],
	'LAN, why' );
$plan = $plan_of->( { %{$network}, allow_bmc_network => 1 } );
is_deeply(
	$summaries->($plan),
	[ 'set the ip to 192.0.2.20 on channel 1', 'set the VLAN to 40 on channel 1' ],
	'LAN changed with allow_bmc_network'
);
is_deeply( $plan->{steps}[1]{command}, [ 'ipmitool', 'lan', 'set', 1, 'vlan', 'id', 40 ], 'VLAN command' );
$plan = $plan_of->( { lan => { 1 => { ip_source => 'static', ip => '192.0.2.10', netmask => '255.255.255.0' } } } );
is_deeply( [ $summaries->($plan), $plan->{skipped} ], [ [], [] ], 'LAN already so, not refused' );
$plan = $plan_of->( { lan => { 1 => { ip_source => 'dhcp', vlan_id => undef } }, allow_bmc_network => 1 } );
is_deeply( $summaries->($plan), ['set the IP source to dhcp on channel 1'], 'to DHCP, VLAN already off' );

# users and LAN together, the LAN refused but the users still done
$plan = $plan_of->( { users => { ops => { password => 'pw12345', privilege => 'operator' } }, %{$network} } );
is( scalar( @{ $plan->{steps} } ), 4,     'users done though the LAN is refused' );
is( $plan->{skipped}[0]{kind},     'lan', 'only the LAN refused' );

# dry runs
$plan = $plan_of->( { users => { ops => { password => 'pw12345' } } }, dry_run => 1, facts => { root => 0 } );
is_deeply(
	[ scalar( @{ $plan->{steps} } ), scalar( @{ $plan->{not_run} } ) ],
	[ 0,                             3 ],
	'dry run, steps not run, no root needed'
);
ok( !eval { $plan_of->( {}, facts => { root => 0 } ); 1 }, 'not root' );
like( $EVAL_ERROR, qr/need to run as root/, 'not root, why' );
ok( !eval { $plan_of->( { users => [] } ); 1 }, 'bad config dies' );

# facts, with ipmitool and the password test mocked
{
	my @tested;
	local *System::InvAndConf::BMC::Detect::device = sub { return '/dev/ipmi0' };
	local *System::InvAndConf::Util::find_in_path  = sub { return '/usr/bin/' . $_[0] };
	local *System::InvAndConf::Steps::run_step     = sub {
		push( @tested, $_[0]{arg_file} =~ s/\{secret:[0-9a-f]+\}/{secret}/r );
		return ( $tested[-1] =~ / 16 / ? 1 : 0, "Success\n" );
	};
	local *System::InvAndConf::Util::run_command_status = sub {
		my $call = join( ' ', @_ );
		return ( fixture('channel-info-lan.txt'), 0 ) if $call eq 'ipmitool channel info 1';
		return ( fixture('lan-print-static.txt'), 0 ) if $call eq 'ipmitool lan print 1';
		return ( fixture('getaccess.txt'),        0 ) if $call eq 'ipmitool channel getaccess 1';
		return ( '',                              1 );
	};
	my $facts
		= $M->facts( config => { users => { ADMIN => { password => 'pw12345' }, new => { password => 'x1234567' } } } );
	is_deeply( [ keys( %{ $facts->{channels} } ) ], [1], 'facts, LAN channels' );
	is( $facts->{channels}{1}{slots}{slots}{2}{name}, 'ADMIN',      'facts, slots' );
	is( $facts->{channels}{1}{lan}{ip},               '192.0.2.10', 'facts, LAN' );
	is_deeply( $facts->{password_ok}, { ADMIN => 1 }, 'facts, password tested for those there' );
	is_deeply(
		\@tested,
		[ "user test 2 16 {secret}\n", "user test 2 20 {secret}\n" ],
		'facts, password tested via an arg file, a short one as 20 bytes too'
	);

	local *System::InvAndConf::BMC::Detect::device = sub { return undef };
	ok( !eval { $M->facts( config => {} ); 1 }, 'facts without a device dies' );
}

# apply, with the commands mocked
{
	my @ran;
	local *System::InvAndConf::Steps::run_step = sub {
		if ( defined( $_[0]{arg_file} ) ) {
			push( @ran, 'exec: ' . ( $_[0]{arg_file} =~ s/\n\z//r =~ s/\{secret:[0-9a-f]+\}/{secret}/r ) );
			return ( 0, "Set User Password command successful\n" );
		}
		push( @ran, join( ' ', @{ $_[0]{command} } ) );
		return ( ( $ran[-1] =~ /disable/ ? 1 : 0 ), '' );
	};
	my $applied = $M->apply(
		$plan_of->(
			{
				users => {
					ADMIN => { state     => 'disabled' },
					ops   => { privilege => 'administrator', password => 's3cret!x' }
				}
			}
		)
	);
	is_deeply(
		\@ran,
		[
			'ipmitool user set name 4 ops',
			'exec: user set password 4 {secret} 16',
			'ipmitool user enable 4',
			'ipmitool channel setaccess 1 4 callin=on ipmi=on link=on privilege=4',
			'ipmitool user disable 2',
		],
		'apply, in order, the password via exec'
	);
	is( $applied->{ok},                   0,                              'apply, a step failing fails it' );
	is( scalar( @{ $applied->{steps} } ), 5,                              'apply, the rest still done' );
	is( $applied->{steps}[1]{summary},    'set the password of user ops', 'apply, password summary only' );
}

# the new admin's password failing, so ADMIN is left enabled
{
	my @ran;
	local *System::InvAndConf::Steps::run_step = sub {
		if ( defined( $_[0]{arg_file} ) ) {
			push( @ran, 'exec' );
			return ( 1, "Set User Password command failed\n" );
		}
		push( @ran, join( ' ', @{ $_[0]{command} } ) );
		return ( 0, '' );
	};
	$M->apply(
		$plan_of->(
			{
				users => {
					ADMIN => { state     => 'disabled' },
					ops   => { privilege => 'administrator', password => 's3cret!x' }
				}
			}
		)
	);
	is_deeply( \@ran, [ 'ipmitool user set name 4 ops', 'exec' ], 'ADMIN not disabled when its replacement failed' );
}

# what was set last run is not set again
{
	my $slots = $M->can('parse_slots')->( fixture('getaccess.txt') );
	$slots->{slots}{3} = { %{ $slots->{slots}{3} }, privilege => 'no_access', ipmi_messaging => 0, enabled => undef };
	my $set = $plan_of->(
		{ users => { monitor => { privilege => 'no_access' } } },
		facts => { channels => { 1 => { lan => $lan, slots => $slots } } }
	);
	is_deeply( $set->{steps}, [], 'no_access with messaging off, and an enable state old ipmitool does not say, left' );
}

done_testing;
