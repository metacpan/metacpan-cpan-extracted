#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp   ();
use MIME::Base64 qw(encode_base64);
use System::InvAndConf::Users::Inventory::Local;
use System::InvAndConf::Test qw(plan_ok);
use System::InvAndConf;
use System::InvAndConf::Users::Config;

my $M      = 'System::InvAndConf::Users::Config';
my $L      = 'System::InvAndConf::Users::Inventory::Local';
my $hash   = '$6$saltsalt$abcdefghijklmnop';
my $other  = '$6$saltsalt$qrstuvwxyz';
my $key_of = sub {
	return 'ssh-ed25519 ' . encode_base64( pack( 'N/a* N/a*', 'ssh-ed25519', $_[0] x 32 ), '' ) . ( $_[1] // '' );
};
my $key_one = $key_of->('a');
my $key_two = $key_of->('b');

local *System::InvAndConf::Util::find_in_path = sub { return '/usr/sbin/' . $_[0] };

# The facts of a made up host.
my $facts_of = sub {
	my (%extra) = @_;
	my $users
		= $L->can('parse_passwd')
		->(   "root:x:0:0:root:/root:/bin/sh\n"
			. "www:x:33:33::/var/www:/usr/sbin/nologin\n"
			. "jdoe:x:2001:2001:Jane Doe:/home/jdoe:/bin/bash\n"
			. "locked:x:2002:2002::/home/locked:/bin/sh\n"
			. "nopass:x:2003:2003::/home/nopass:/bin/sh\n" );
	$L->can('parse_shadow')
		->( $users,
			"root:$hash:1::::::\njdoe:$hash:1::::::\nlocked:!$hash:1::::::\nnopass:!:1::::::\nwww:*:1::::::\n" );
	return {
		users  => $users,
		groups => $L->can('parse_group')->(
			"root:x:0:\nwheel:x:10:root\nwww:x:33:\njdoe:x:2001:\nlocked:x:2002:\nnopass:x:2003:\nops:x:2000:jdoe\nold:x:2010:\n"
		),
		password_known => 1,
		keys_known     => 1,
		keys           => { root => '', www => '', jdoe => $key_one . "\n", locked => '', nopass => '' },
		min_uid        => 1000,
		min_gid        => 1000,
		root           => 1,
		nss            => { users => {}, groups => {} },
		%extra,
	};
}; ## end $facts_of = sub
# the flags go in the config, the rest to plan
my $plan = sub {
	my (%opts) = @_;
	my $facts = $facts_of->( %{ delete( $opts{facts} ) // {} } );
	if ( ref( $opts{config} ) eq 'HASH' ) {
		$opts{config} = { %{ $opts{config} } };
		foreach my $flag (@System::InvAndConf::Users::Config::FLAGS) {
			$opts{config}{$flag} = delete( $opts{$flag} ) if exists( $opts{$flag} );
		}
	}
	my $made = $M->plan( os => 'linux', facts => $facts, %opts );
	plan_ok( $made, 'the plan is well formed' );
	return $made;
}; ## end $plan = sub
my $error_of = sub {
	my ($code) = @_;
	my $error = '';
	if ( !eval { $code->(); 1 } ) {
		$error = $EVAL_ERROR;
	}
	return $error;
};
my $steps = sub {
	return [ map { $_->{name} . ' ' . join( ' ', @{ $_->{command} } ) } @{ $_[0]{steps} } ];
};
my $skipped = sub {
	return { map { $_->{name} => [ $_->{why}, $_->{fail} ] } @{ $_[0]{skipped} } };
};

# config checks
my $check = sub { return $M->check_config(@_) };
is_deeply( [ $check->( { users => { jdoe => { shell => '/bin/sh' } } } ) ], [], 'fine' );
foreach my $bad (
	[ [], qr/it is not a hash/ ],
	[ { people      => {} },                             qr/unknown key "people"/ ],
	[ { remove_home => 'sure' },                         qr/remove_home is not true or false/ ],
	[ { jails       => { www => { force => 'sure' } } }, qr/force is not true or false in jail www/ ],
	[ { users       => { '-o' => {} } },                 qr/user name "-o" is not valid/ ],
	[ { users => { jdoe => { state   => 'gone' } } },                   qr/state of user jdoe "gone"/ ],
	[ { users => { jdoe => { colour  => 'red' } } },                    qr/unknown key "colour"/ ],
	[ { users => { jdoe => { uid     => 'x' } } },                      qr/uid of user jdoe "x" is not a number/ ],
	[ { users => { a    => { uid     => 5 }, b => { uid => 5 } } },     qr/same as user a's/ ],
	[ { users => { jdoe => { shell   => 'sh' } } },                     qr/shell of user jdoe is not an absolute path/ ],
	[ { users => { jdoe => { comment => 'a:b' } } },                    qr/comment of user jdoe may not have :/ ],
	[ { users => { jdoe => { expire  => '2027-02-30' } } },             qr/expire of user jdoe is not YYYY-MM-DD/ ],
	[ { users => { jdoe => { password_hash        => 'hunter2' } } },   qr/not a crypt hash/ ],
	[ { users => { jdoe => { password_hash_secret => 'pw' } } },        qr/was not filled in/ ],
	[ { users => { jdoe => { password_update      => 'sometimes' } } }, qr/not always or on_create/ ],
	[
		{ users => { jdoe => { ssh_keys => ['ssh-ed25519 nope'] } } },
		qr/ssh_keys of user jdoe line 1 is not a valid key/
	],
	[
		{ users => { jdoe => { groups_exclusive => 'yes' } } },
		qr/groups_exclusive of user jdoe is not true or false/
	],
	[
		{ groups => { ops => { state => 'absent' } }, users => { jdoe => { groups => ['ops'] } } },
		qr/has ops, which is wanted absent/
	],
	[ { groups => { a => { gid => 7 }, b => { gid => 7 } } },           qr/same as group a's/ ],
	[ { jails  => [] },                                                 qr/jails is not a hash/ ],
	[ { jails  => { '-x' => {} } },                                     qr/jail name "-x" is not valid/ ],
	[ { jails  => { www => { users => { jdoe => { uid => 'x' } } } } }, qr/uid of user jdoe in jail www/ ],
	)
{
	like( join( ', ', $check->( $bad->[0] ) ), $bad->[1], 'refused: ' . $bad->[1] );
} ## end foreach my $bad ( [ [], qr/it is not a hash/ ],...)
ok( $M->can('valid_password_hash')->('*'),             'no password' );
ok( $M->can('valid_password_hash')->('$y$j9T$salt$h'), 'yescrypt' );
ok( !$M->can('valid_password_hash')->('$6$a b'),       'no spaces' );

# adding
my $added = $plan->(
	config => {
		groups => { devs => { gid => 3000 } },
		users  => {
			newbie => {
				uid           => 3001,
				groups        => [ 'devs', 'ops', 'devs' ],
				shell         => '/bin/sh',
				comment       => 'New Person',
				expire        => '2027-01-01',
				password_hash => $hash,
				ssh_keys      => [$key_one],
			}
		},
	}
);
is_deeply(
	$steps->($added),
	[
		'group_add groupadd -g 3000 devs',
		'user_add useradd -u 3001 -G devs,ops -s /bin/sh -c New Person -m -e 2027-01-01 newbie',
		'password chpasswd -e',
		'ssh_keys /bin/sh -c ' . $System::InvAndConf::Users::Config::KEYS_SCRIPT . ' sh',
	],
	'group, user, password, and keys'
) or diag explain $steps->($added);
is( $added->{steps}[2]{stdin}, 'newbie:' . $hash . "\n", 'hash on stdin, not in the command' );
is_deeply(
	[ map { $_->{group} } @{ $added->{steps} } ],
	[ ('users') x @{ $added->{steps} } ],
	'all in the users group'
);
is( $added->{steps}[3]{stdin},       $key_one . "\n", 'keys on stdin' );
is( $added->{steps}[3]{run_as},      'newbie',        'keys written as the user' );
is( $added->{steps}[0]{env}{LC_ALL}, 'C',             'env set' );
is_deeply( $plan->( config => { groups => { jdoe => {} }, users => { jdoe => {} } } )->{steps}, [], 'nothing to do' );
like(
	$steps->( $plan->( config => { groups => { newbie => {} }, users => { newbie => { create_home => 0 } } } ) )
		->[1],
	qr/\Auser_add useradd -g newbie -M newbie\z/,
	'a group by its name is its primary group'
);
is_deeply(
	$skipped->( $plan->( config => { users => { newbie => { groups => ['nope'] } } } ) ),
	{ newbie => [ 'group nope does not exist', 1 ] },
	'groups must exist'
);
is_deeply(
	$skipped->( $plan->( config => { users => { newbie => { uid => 2001 } } } ) ),
	{ newbie => [ 'uid 2001 is already jdoe\'s', 1 ] },
	'uid taken'
);
is_deeply(
	$skipped->( $plan->( config => { groups => { devs => { gid => 2000 } } } ) ),
	{ devs => [ 'gid 2000 is already ops\'s', 1 ] },
	'gid taken'
);
is_deeply(
	$skipped->( $plan->( config => { users => { jdoe => { login_class => 'staff' } } } ) ),
	{ jdoe => [ 'login_class is only for FreeBSD', 1 ] },
	'no login classes on Linux'
);

# NSS
my $nss = { nss => { users => { ldapuser => 1 }, groups => { ldapgroup => 1 } } };
is_deeply(
	$skipped->(
		$plan->( config => { users => { ldapuser => {} }, groups => { ldapgroup => {} } }, facts => $nss )
	),
	{
		ldapuser  => [ 'not in the local files, but a user by that name comes from NSS',  1 ],
		ldapgroup => [ 'not in the local files, but a group by that name comes from NSS', 1 ]
	},
	'NSS names refused'
);
is( scalar( @{ $plan->( config => { users => { ldapuser => {} } }, facts => $nss, force => 1 )->{steps} } ),
	1, 'with force' );

# changing
is_deeply(
	$steps->( $plan->( config => { users => { jdoe => { shell => '/bin/sh', groups => ['wheel'] } } } ) ),
	['user_mod usermod -G ops,wheel -s /bin/sh jdoe'],
	'groups added to, shell changed'
);
is_deeply(
	$steps->( $plan->( config => { users => { jdoe => { groups => ['wheel'], groups_exclusive => 1 } } } ) ),
	['user_mod usermod -G wheel jdoe'],
	'exclusive groups'
);
is_deeply(
	$steps->( $plan->( config => { users => { jdoe => { groups => [], groups_exclusive => 1 } } } ) ),
	['user_mod usermod -G  jdoe'],
	'out of every group'
);
is_deeply( $steps->( $plan->( config => { users => { jdoe => { groups => ['ops'], group => 'jdoe' } } } ) ),
	[], 'already so' );
is_deeply(
	$steps->( $plan->( config => { users => { jdoe => { group => 'ops', expire => 'never' } } } ) ),
	['user_mod usermod -g ops jdoe'],
	'primary group, expire already never'
);
is_deeply( $steps->( $plan->( config => { users => { jdoe => { expire => '2027-01-01' } } } ) ),
	['user_mod usermod -e 2027-01-01 jdoe'], 'expire' );
is_deeply(
	$skipped->( $plan->( config => { users => { jdoe => { uid => 2500 } } } ) ),
	{ jdoe => [ 'uid is 2001, changing it to 2500 needs force, as files keep the old one', 1 ] },
	'uid change refused'
);
is_deeply(
	$steps->( $plan->( config => { users => { jdoe => { uid => 2500 } } }, force => 1 ) ),
	['user_mod usermod -u 2500 jdoe'],
	'uid change with force'
);
is_deeply(
	$skipped->( $plan->( config => { groups => { ops => { gid => 2500 } } } ) ),
	{ ops => [ 'gid is 2000, changing it to 2500 needs force, as files keep the old one', 1 ] },
	'gid change refused'
);
is_deeply(
	$steps->( $plan->( config => { groups => { ops => { gid => 2500 } } }, force => 1 ) ),
	['group_mod groupmod -g 2500 ops'],
	'gid change with force'
);

# moving homes
my $moving = { users => { jdoe => { home => '/home2/jdoe', move_home => 1 } } };
is_deeply(
	$skipped->( $plan->( config => $moving ) ),
	{ jdoe => [ 'home not moved or changed, moving homes is not allowed', 0 ] },
	'moving not allowed'
);
is_deeply( $plan->( config => $moving )->{steps}, [], 'and the home left alone' );
my $moved = $plan->( config => $moving, allow_move_home => 1 );
is_deeply(
	[ map { $_->{name} } @{ $moved->{steps} } ],
	[ 'move_home', 'user_mod' ],
	'moved, then changed in the passwd file'
);
is_deeply(
	$moved->{steps}[0]{command},
	[
		'/bin/sh', '-c', $System::InvAndConf::Users::Config::MOVE_HOME_SCRIPT,
		'sh', '/home/jdoe', '/home2/jdoe', 'jdoe'
	],
	'the move'
);
is( $moved->{steps}[1]{command}[-2], '/home2/jdoe', 'usermod -d, without -m' );
is_deeply(
	$steps->( $plan->( config => { users => { jdoe => { home => '/home2/jdoe' } } } ) ),
	['user_mod usermod -d /home2/jdoe jdoe'],
	'without move_home, only the passwd file'
);
is_deeply(
	$skipped->(
		$plan->( config => { users => { www => { home => '/srv/www', move_home => 1 } } }, allow_move_home => 1 )
	),
	{ www => [ 'moving its home needs force', 1 ] },
	'protected'
);

# passwords and locking
is_deeply( $steps->( $plan->( config => { users => { jdoe => { password_hash => $hash } } } ) ), [], 'same hash' );
is_deeply( $steps->( $plan->( config => { users => { jdoe => { password_hash => $other } } } ) ),
	['password chpasswd -e'], 'other hash' );
is_deeply(
	$steps->(
		$plan->( config => { users => { jdoe => { password_hash => $other, password_update => 'on_create' } } } )
	),
	[],
	'on_create leaves an existing user alone'
);
is_deeply( $steps->( $plan->( config => { users => { jdoe => { state => 'locked' } } } ) ),
	['lock usermod -L jdoe'], 'lock' );
is_deeply( $steps->( $plan->( config => { users => { locked => { state => 'locked' } } } ) ), [], 'already locked' );
is_deeply(
	$steps->( $plan->( config => { users => { locked => { state => 'locked', password_hash => $other } } } ) ),
	[ 'password chpasswd -e', 'lock usermod -L locked' ],
	'a new hash unlocks, so locked again'
);
is_deeply( $steps->( $plan->( config => { users => { locked => {} } } ) ), ['unlock usermod -U locked'], 'unlock' );
is_deeply(
	$skipped->( $plan->( config => { users => { nopass => { state => 'locked' } } } ) ),
	{ nopass => [ 'not locked, it has no password to lock', 0 ] },
	'nothing to lock'
);
is_deeply(
	$skipped->( $plan->( config => { users => { root => { state => 'locked' } } } ) ),
	{ root => [ 'locking it needs force', 1 ] },
	'root not locked'
);
is_deeply(
	$skipped->( $plan->( config => { users => { jdoe => { state => 'locked' } } }, protect => ['jdoe'] ) ),
	{ jdoe => [ 'locking it needs force', 1 ] },
	'protected user not locked'
);

# keys
is_deeply( $steps->( $plan->( config => { users => { jdoe => { ssh_keys => [$key_one] } } } ) ), [], 'key there' );
my $keys = $plan->( config => { users => { jdoe => { ssh_keys => [ $key_one . ' new', $key_two ] } } } );
is( $keys->{steps}[0]{stdin}, $key_one . " new\n" . $key_two . "\n", 'replaced and added' );
$keys = $plan->( config => { users => { jdoe => { ssh_keys => [$key_two], ssh_keys_exclusive => 1 } } } );
is( $keys->{steps}[0]{stdin}, $key_two . "\n", 'exclusive' );
is_deeply(
	$skipped->( $plan->( config => { users => { jdoe => { ssh_keys => [], ssh_keys_exclusive => 1 } } } ) ),
	{ jdoe => [ 'removing every key it has needs force', 1 ] },
	'every key refused'
);
is(
	$plan->( config => { users => { jdoe => { ssh_keys => [], ssh_keys_exclusive => 1 } } }, force => 1 )
		->{steps}[0]{stdin},
	'',
	'with force'
);
is_deeply(
	$skipped->(
		$plan->(
			config => { users => { jdoe => { ssh_keys => [$key_two] } } },
			facts  => { keys  => { jdoe => undef } }
		)
	),
	{ jdoe => [ 'its authorized_keys could not be read, so keys were not written', 1 ] },
	'keys not known'
);

# removing
my $removal = {
	users  => { jdoe => { state => 'absent' }, gone => { state => 'absent' } },
	groups => { old  => { state => 'absent' } }
};
is_deeply(
	$skipped->( $plan->( config => $removal ) ),
	{ jdoe => [ 'not removed, removing is not allowed', 0 ], old => [ 'not removed, removing is not allowed', 0 ] },
	'removing not allowed'
);
is_deeply(
	$steps->( $plan->( config => $removal, allow_remove => 1, remove_home => 1 ) ),
	[ 'user_del userdel -r jdoe', 'group_del groupdel old' ],
	'removed, with homes'
);
is_deeply(
	$skipped->(
		$plan->(
			config       => { users => { www => { state => 'absent' } }, groups => { wheel => { state => 'absent' } } },
			allow_remove => 1
		)
	),
	{ www => [ 'removing it needs force', 1 ], wheel => [ 'removing it needs force', 1 ] },
	'system users and groups refused'
);
is_deeply(
	$skipped->( $plan->( config => { groups => { jdoe => { state => 'absent' } } }, allow_remove => 1 ) ),
	{ jdoe => [ 'it is the primary group of jdoe', 1 ] },
	'primary groups kept'
);
is_deeply(
	$steps->(
		$plan->(
			config       => { users => { jdoe => { state => 'absent' } }, groups => { jdoe => { state => 'absent' } } },
			allow_remove => 1
		)
	),
	['user_del userdel jdoe'],
	'unless its user goes too, userdel taking it'
);
is_deeply(
	$skipped->(
		$plan->(
			config       => { users => { jdoe => { state => 'absent' } }, groups => { jdoe => { state => 'absent' } } },
			allow_remove => 1
		)
	),
	{ jdoe => [ 'removed with the user of its name', 0 ] },
	'said so, not failing'
);

# dry runs and root
my $dry = $plan->( config => { users => { jdoe => { shell => '/bin/sh' } } }, dry_run => 1, facts => { root => 0 } );
is_deeply( $dry->{steps}, [], 'dry run runs nothing' );
is( $dry->{not_run}[0]{summary}, 'change shell of user jdoe', 'what would be done' );
like( $error_of->( sub { $plan->( config => {}, facts => { root => 0 } ) } ), qr/need to run as root/, 'root needed' );
like(
	$error_of->( sub { $plan->( config => { users => { jdoe => { uid => 'x' } } } ) } ),
	qr/is not valid, uid/,
	'bad config'
);
like(
	$error_of->( sub { $plan->( config => { jails => { www => {} } } ) } ),
	qr/only managed on FreeBSD/,
	'jails only on FreeBSD'
);
like(
	$error_of->( sub { $plan->( config => {}, target => { jail => 'www' } ) } ),
	qr/via jails in the config, not a target/,
	'a target refused, as jails go in the config'
);

# FreeBSD and jails
my $jail = $M->plan(
	os     => 'freebsd',
	facts  => $facts_of->( jails => { www => $facts_of->() } ),
	config => {
		jails => {
			www => {
				groups => { devs => {} },
				users  => {
					newbie => {
						groups        => ['devs'],
						expire        => '2027-01-01',
						login_class   => 'staff',
						password_hash => $hash,
						ssh_keys      => [$key_one]
					},
					jdoe => { state => 'locked', expire => 'never', shell => '/bin/sh' },
				},
			},
		},
	},
);
plan_ok( $jail, 'a plan of a jail is well formed' );
is_deeply(
	$steps->($jail),
	[
		'group_add jexec www pw groupadd -n devs',
		'user_mod jexec www pw usermod -n jdoe -s /bin/sh',
		'lock jexec www pw lock jdoe',
		'user_add jexec www pw useradd -n newbie -G devs -e 1798761600 -L staff -m',
		'password jexec www pw usermod -n newbie -H 0',
		'ssh_keys jexec -l -U newbie www /bin/sh -c ' . $System::InvAndConf::Users::Config::KEYS_SCRIPT . ' sh',
	],
	'jail commands via jexec'
) or diag explain $steps->($jail);
is( $jail->{steps}[4]{stdin},  $hash . "\n", 'hash alone on stdin' );
is( $jail->{steps}[5]{run_as}, undef,        'jexec runs it as the user' );
is_deeply(
	[ map { [ @{$_}{qw(group jail)} ] } @{ $jail->{steps} } ],
	[ ( [ 'users jail www', 'www' ] ) x 6 ],
	'in a group of the jail, saying so'
);
is( $jail->{steps}[0]{summary}, 'add group devs in jail www', 'and where, in the summary' );

# the host and several jails, in one plan
my $several = $M->plan(
	os     => 'freebsd',
	facts  => $facts_of->( jails => { www => $facts_of->(), db => undef } ),
	config => {
		groups => { devs => {} },
		jails  => {
			www  => { groups       => { web => {} }, users => { jdoe => { state => 'absent' } } },
			db   => { groups       => { dba => {} } },
			idle => { allow_remove => 1 },
		},
	},
);
plan_ok( $several, 'a plan of several targets is well formed' );
is_deeply(
	[ map { [ $_->{group}, $_->{summary} ] } @{ $several->{steps} } ],
	[ [ 'users', 'add group devs' ], [ 'users jail www', 'add group web in jail www' ] ],
	'the host, then each jail, in its own group'
);
is_deeply(
	[ map { [ @{$_}{qw(kind name jail fail)} ] } @{ $several->{skipped} } ],
	[ [ 'jail', 'db', undef, 1 ], [ 'user', 'jdoe', 'www', 0 ] ],
	'a jail not read skipped, failing, and what is skipped in one saying which'
);
is_deeply(
	$steps->(
		$M->plan(
			os     => 'freebsd',
			facts  => $facts_of->( jails => { www => $facts_of->() } ),
			config => { jails => { www => { groups => { web => {} } } } }
		)
	),
	['group_add jexec www pw groupadd -n web'],
	'only jails, the host left alone'
);

# facts of each jail the config names
{
	no warnings qw(redefine once);
	local *System::InvAndConf::Users::Inventory::Local::collect = sub {
		my ( $class, %opts ) = @_;
		my $jail = $opts{target}{jail} // 'host';
		die("jexec failed\n") if $jail eq 'db';
		return { users => {}, groups => {}, from => $jail };
	};
	my $read = $M->facts( os => 'freebsd', config => { jails => { www => {}, db => {} } } );
	is_deeply(
		[ $read->{from}, $read->{jails}{www}{from}, exists( $read->{jails}{db} ), $read->{jails}{db} ],
		[ 'host',        'www',                     1,                            undef ],
		'facts of the host and each jail, undef for one not read'
	);
	is_deeply( $M->facts( os => 'linux', config => { jails => { www => {} } } )->{jails},
		{}, 'no jails read off FreeBSD' );
}

# via System::InvAndConf->plan, the whole config
{
	no warnings qw(redefine once);
	local *System::InvAndConf::Users::Inventory::Local::collect = sub { return $facts_of->() };
	my $whole = System::InvAndConf->plan(
		os      => 'freebsd',
		dry_run => 1,
		config  => { users => { jails => { www => { groups => { web => {} } } } } },
	);
	is_deeply( $whole->{errors}, {}, 'jails in the users config planned' );
	is( $whole->{plans}{users}{not_run}[0]{summary}, 'add group web in jail www', 'inside the jail' );
}
is_deeply(
	$steps->(
		$M->plan(
			os     => 'freebsd',
			facts  => $facts_of->(),
			config => {
				users        => { jdoe => { state => 'absent', expire => 'never' } },
				groups       => { old  => { state => 'absent' } },
				allow_remove => 1,
				remove_home  => 1,
			},
		)
	),
	[ 'user_del pw userdel -n jdoe -r', 'group_del pw groupdel -n old' ],
	'FreeBSD host removal'
);
is_deeply(
	$skipped->(
		$M->plan(
			os     => 'freebsd',
			facts  => $facts_of->(),
			config => { users => { nopass => { state => 'locked' } } }
		)
	),
	{},
	'FreeBSD locks without a password too'
);

# apply
my $result = $M->apply(
	{
		steps => [
			{
				group   => 'users',
				name    => 'one',
				item    => 'a',
				summary => 'cat',
				command => ['/bin/cat'],
				env     => {},
				stdin   => "hello\n"
			},
			{
				group   => 'users',
				name    => 'two',
				item    => 'a',
				summary => 'no stdin',
				command => ['/bin/cat'],
				env     => {}
			},
			{
				group   => 'users',
				name    => 'three',
				item    => 'a',
				summary => 'fails',
				command => [ '/bin/sh', '-c', 'echo $X; exit 3' ],
				env     => { X => 'set' }
			},
			{
				group   => 'users',
				name    => 'four',
				item    => 'a',
				summary => 'not run',
				command => ['/bin/true'],
				env     => {}
			},
		]
	}
);
is( $result->{ok}, 0, 'failed' );
is_deeply(
	[ map { [ $_->{name}, $_->{exit}, $_->{output} ] } @{ $result->{steps} } ],
	[
		[ 'one',    0, "hello\n" ],
		[ 'two',    0, '' ],
		[ 'three',  3, "set\n" ],
		[ 'four',  -1, "not done, as an earlier step of users failed\n" ]
	],
	'stdin, /dev/null, env, stops at a failure'
);
is(
	$M->apply(
		{ steps => [ { command => [ '/bin/sh', '-c', 'cat >/dev/null' ], env => {}, stdin => 'x' x 300000 } ] }
	)->{ok},
	1,
	'a large stdin does not block'
);
is( $M->apply( { steps => [ { command => ['/no/such/command'], env => {} } ] } )->{steps}[0]{exit}, 127, 'not found' );
SKIP: {
	skip( 'not root', 2 ) if $EUID != 0;
	my @nobody = getpwnam('nobody');
	skip( 'no nobody user', 2 ) if !defined( $nobody[0] );
	my $as = $M->apply(
		{ steps => [ { command => [ '/bin/sh', '-c', 'id -u; echo $HOME' ], env => {}, run_as => 'nobody' } ] } );
	is( $as->{steps}[0]{output}, $nobody[2] . "\n" . $nobody[7] . "\n", 'run as the user, with their HOME' );
	is(
		$M->apply( { steps => [ { command => ['/bin/true'], env => {}, run_as => 'no-such-user-here' } ] } )
			->{steps}[0]{exit},
		126,
		'no such user'
	);
} ## end SKIP:

# the move script itself
{
	my $dir = File::Temp::tempdir( CLEANUP => 1 );
	mkdir("$dir/old");
	open( my $fh, '>', "$dir/old/file" ) or die $OS_ERROR;
	close($fh);
	my $move = sub {
		my ( $old, $new ) = @_;
		return $M->apply(
			{
				steps => [
					{
						command => [
							'/bin/sh', '-c', $System::InvAndConf::Users::Config::MOVE_HOME_SCRIPT,
							'sh', $old, $new, 'no-such-user-here'
						],
						env => {}
					}
				]
			}
		)->{steps}[0];
	}; ## end $move = sub
	is( $move->( "$dir/old", "$dir/deep/new" )->{exit}, 0, 'moved' );
	ok( -f "$dir/deep/new/file" && !-e "$dir/old", 'with what was in it, parent made' );
	mkdir("$dir/taken");
	is_deeply(
		[ @{ $move->( "$dir/deep/new", "$dir/taken" ) }{qw(exit output)} ],
		[ 1, "$dir/taken is already there\n" ],
		'new path there'
	);
	symlink( "$dir/taken", "$dir/link" );
	is( $move->( "$dir/link", "$dir/other" )->{output}, "$dir/link is a symlink\n", 'symlink' );
	is_deeply(
		[ @{ $move->( "$dir/gone", "$dir/other" ) }{qw(exit output)} ],
		[ 0, "$dir/gone is not there, nothing to move\n" ],
		'nothing to move'
	);
}

done_testing;
