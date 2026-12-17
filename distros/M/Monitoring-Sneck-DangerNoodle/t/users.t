#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp   qw(tempdir);
use File::Slurp  qw(read_file);
use JSON         ();
use MIME::Base64 qw(encode_base64 decode_base64);
use Monitoring::Sneck::DangerNoodle::CMDB;
use Monitoring::Sneck::DangerNoodle::Secrets;
use Monitoring::Sneck::DangerNoodle::Inventory;
use Monitoring::Sneck::DangerNoodle::Jobs;
use Monitoring::Sneck::DangerNoodle::Templates;

my $C = 'Monitoring::Sneck::DangerNoodle::CMDB';

# A ed25519 public key line, its blob being its type and 32 bytes.
my $key_of = sub {
	return 'ssh-ed25519 ' . encode_base64( pack( 'N/a* N/a*', 'ssh-ed25519', $_[0] x 32 ), '' ) . ( $_[1] // '' );
};
my $key_one = $key_of->( 'a', ' jdoe@laptop' );
my $key_two = $key_of->('b');

# validating
my $validate = $C->can('validate_users');
is_deeply(
	[
		$validate->(
			{
				groups => { ops => { gid => 2000 } },
				users  => {
					jdoe => {
						uid                  => 2001,
						groups               => ['ops'],
						shell                => '/bin/sh',
						password_hash_secret => 'jdoe_password',
						ssh_keys             => [ 'from="192.0.2.0/24" ' . $key_one ],
						ssh_keys_exclusive   => JSON::true(),
					},
					olduser => { state => 'absent' },
				},
				jails => { www => { users => { web => { password_hash => '$6$salt$hash' } } } },
			}
		)
	],
	[],
	'fine'
);
foreach my $bad (
	[ [], qr/it is not a hash/ ],
	[ { people => {} },                                         qr/unknown key "people"/ ],
	[ { users  => { '-o' => {} } },                             qr/user name "-o" is not valid/ ],
	[ { users  => { jdoe => { state => 'gone' } } },            qr/state of user jdoe "gone"/ ],
	[ { users  => { jdoe => { uid => -1 } } },                  qr/uid of user jdoe is not a number/ ],
	[ { users  => { jdoe => { shell => 'sh' } } },              qr/shell of user jdoe is not a absolute path/ ],
	[ { users  => { jdoe => { expire => '2027-13-01' } } },     qr/expire of user jdoe is not YYYY-MM-DD/ ],
	[ { users  => { jdoe => { password_hash => 'hunter2' } } }, qr/not a crypt hash/ ],
	[
		{ users => { jdoe => { password_hash => '*', password_hash_secret => 'x' } } },
		qr/both password_hash and password_hash_secret/
	],
	[ { users => { jdoe => { password_hash_secret => '-x' } } },   qr/not a valid secret name/ ],
	[ { users => { jdoe => { ssh_keys    => ['hello there'] } } }, qr/ssh_keys of user jdoe line 1 is not a key/ ],
	[ { users => { jdoe => { create_home => 'yes' } } },           qr/create_home of user jdoe is not true or false/ ],
	[
		{ groups => { ops => { state => 'absent' } }, users => { jdoe => { group => 'ops' } } },
		qr/ops, is wanted absent/
	],
	[ { jails => { '-j' => {} } },               qr/jail name "-j" is not valid/ ],
	[ { jails => { www  => { people => {} } } }, qr/jail www has a unknown key "people"/ ],
	)
{
	like( join( ', ', $validate->( $bad->[0] ) ), $bad->[1], 'refused: ' . $bad->[1] );
} ## end foreach my $bad ( [ [], qr/it is not a hash/ ],...)

is_deeply(
	[
		$C->can('user_secret_names')->(
			{
				users => { a   => { password_hash_secret => 'one' }, b => { password_hash_secret => 'two' } },
				jails => { www => { users                => { c => { password_hash_secret => 'one' } } } }
			}
		)
	],
	[ 'one', 'two' ],
	'secret names, unique, host and jails'
);
is_deeply( [ $C->can('user_secret_names')->(undef) ], [], 'none' );

# fingerprints, as agents report them
like( $C->can('key_fingerprint')->($key_one), qr/\Assh-ed25519 SHA256:[A-Za-z0-9+\/]{43}\z/, 'fingerprint' );
is( $C->can('key_fingerprint')->('nope'), undef, 'not a key' );
SKIP: {
	my $keygen = grep { -x $_ . '/ssh-keygen' } split( /:/, $ENV{PATH} // '' );
	skip( 'no ssh-keygen', 1 ) if !$keygen;
	my $dir = tempdir( CLEANUP => 1 );
	system( 'ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-C', 'test', '-f', $dir . '/id' ) == 0
		or skip( 'ssh-keygen failed', 1 );
	my $line = read_file( $dir . '/id.pub' );
	chomp($line);
	my ($print) = `ssh-keygen -l -f $dir/id.pub` =~ /(SHA256:\S+)/;
	is( $C->can('key_fingerprint')->($line), 'ssh-ed25519 ' . $print, 'matches ssh-keygen' );
} ## end SKIP:

# drift
my %row = (
	name          => 'jdoe',
	uid           => 2001,
	primary_group => 'jdoe',
	groups        => 'ops,wheel',
	home          => '/home/jdoe',
	shell         => '/bin/bash',
	comment       => undef,
	login_class   => undef,
	expire        => undef,
	locked        => 0,
	password_set  => 1,
	ssh_keys      => $C->can('key_fingerprint')->($key_one),
);
my $drift = sub {
	my ( $target, %opts ) = @_;
	return $C->can('user_drift')->(
		target => $target,
		users  => $opts{users} // [ \%row, { name => 'nopass', uid => 2002, locked => 0, password_set => 0 } ],
		groups => [ { name => 'ops', gid => 2000 }, { name => 'old', gid => 2010 } ],
		known  => $opts{known} // 1,
	);
};
my $one = sub {
	my $item = $drift->(@_)->[-1];
	return [ $item->{status}, $item->{why} ];
};
is_deeply( $one->( { users => { jdoe => { uid => 2001, groups => ['ops'], ssh_keys => [$key_one] } } } ),
	[ 'ok', undef ], 'ok' );
is_deeply( $one->( { users => { jdoe => { shell => '/bin/sh' } } } ), [ 'drift', 'shell is /bin/bash' ], 'shell' );
is_deeply(
	$one->( { users => { jdoe => { groups => ['ops'], groups_exclusive => 1 } } } ),
	[ 'drift', 'also in wheel' ],
	'exclusive groups'
);
is_deeply( $one->( { users => { jdoe   => { groups => ['devs'] } } } ), [ 'drift', 'not in devs' ], 'missing a group' );
is_deeply( $one->( { users => { jdoe   => { expire => '2027-01-01' } } } ), [ 'drift', 'expire is never' ], 'expire' );
is_deeply( $one->( { users => { jdoe   => { state  => 'locked' } } } ),     [ 'drift', 'not locked' ], 'not locked' );
is_deeply( $one->( { users => { nopass => { state  => 'locked' } } } ),     [ 'ok', undef ], 'nothing to lock is ok' );
is_deeply(
	$one->( { users => { nopass => { password_hash_secret => 'pw' } } } ),
	[ 'drift', 'no password set' ],
	'no password'
);
is_deeply(
	$one->( { users => { jdoe => { ssh_keys => [ $key_one, $key_two ] } } } ),
	[ 'drift', '1 keys missing' ],
	'a key missing'
);
is_deeply(
	$one->( { users => { jdoe => { ssh_keys => [$key_two], ssh_keys_exclusive => 1 } } } ),
	[ 'drift', '1 keys missing, 1 keys not wanted' ],
	'exclusive keys'
);
is_deeply( $one->( { users => { gone => {} } } ), [ 'drift', 'missing' ], 'missing user' );
is_deeply( $one->( { users => { jdoe => { state => 'absent' } } } ), [ 'drift', 'present' ], 'unwanted user' );
is_deeply( $one->( { users => { gone => { state => 'absent' } } } ), [ 'ok',    undef ],     'absent and gone' );
is_deeply(
	$one->(
		{ users => { jdoe => { ssh_keys => [$key_one] } } },
		users => [ { %row, ssh_keys => undef, locked => undef } ]
	),
	[ 'unknown', 'locked not known, keys not known' ],
	'not known'
);
is_deeply(
	$one->( { users => { jdoe => {} } }, known => 0 ),
	[ 'unknown', 'no users in the inventory' ],
	'no inventory'
);
my $groups = $drift->( { groups => { ops => { gid => 2001 }, old => { state => 'absent' }, new => {} } } );
is_deeply(
	[ map { [ $_->{kind}, $_->{name}, $_->{status}, $_->{why} ] } @{$groups} ],
	[
		[ 'group', 'new', 'drift', 'missing' ],
		[ 'group', 'old', 'drift', 'present' ],
		[ 'group', 'ops', 'drift', 'gid is 2000' ]
	],
	'groups'
);

# handing out
{

	package Stub::System;
	sub new       { my ( $class, %values ) = @_; return bless {%values}, $class }
	sub full_name { return $_[0]{full_name} }
	sub vars      { return $_[0]{vars} }

	package Stub::Jobs;
	sub new       { return bless {}, $_[0] }
	sub instances { return [ { id => 1, full_name => 'www:web:web-01' } ] }
}
{
	no warnings qw(redefine once);
	my $users = {
		users => { jdoe => { password_hash_secret => 'jdoe_pw', shell => '/bin/sh' }, other => {} },
		jails => { www  => { users                => { web => { password_hash_secret => 'web_pw' } } } },
	};
	local *Monitoring::Sneck::DangerNoodle::CMDB::system_for = sub {
		return Stub::System->new( full_name => 'foo:web:web0', vars => { users => $users } );
	};
	my %asked;
	my %values = ( jdoe_pw => "\$6\$salt\$jdoe\n", web_pw => '$y$j9T$salt$web' );
	local *Monitoring::Sneck::DangerNoodle::Secrets::value_for = sub {
		my ( $self, $name, $instance ) = @_;
		$asked{$name} = $instance->{full_name};
		return $values{$name} // die("no secret named $name\n");
	};
	my $cmdb = $C->new( schema => {}, config => {}, jobs => Stub::Jobs->new );
	ok( $cmdb->uses_cmdb( { job_type => 'user_config' } ), 'user_config always uses the CMDB' );

	my $delivered = $cmdb->deliver( { job_type => 'user_config' }, { dry_run => 1 }, 1 );
	is(
		decode_base64( $delivered->{files}{'config.json'} ),
		JSON->new->canonical(1)->encode($users),
		'config.json as is, canonical, secret names and no hashes'
	);
	is_deeply(
		JSON->new->decode( decode_base64( $delivered->{files}{'user_passwords.json'} ) ),
		{ users => { jdoe => '$6$salt$jdoe' }, jails => { www => { web => '$y$j9T$salt$web' } } },
		'hashes apart, host and jails'
	);
	is_deeply( \%asked, { jdoe_pw => 'www:web:web-01', web_pw => 'www:web:web-01' }, 'scoped to the instance' );
	is( $delivered->{dry_run}, 1, 'details kept' );

	my $flagged = $cmdb->deliver( { job_type => 'user_config' }, { dry_run => 1, allow_remove => 1, force => 0 }, 1 );
	my $config  = JSON->new->decode( decode_base64( $flagged->{files}{'config.json'} ) );
	is_deeply(
		[ @{$config}{qw(allow_remove force)}, @{ $config->{jails}{www} }{qw(allow_remove force)} ],
		[ 1, 0, 1, 0 ],
		'flags in the config, and each jail\'s'
	);
	ok( !exists( $config->{dry_run} ), 'dry_run stays in the details' );
	ok( !exists( $users->{allow_remove} ) && !exists( $users->{jails}{www}{allow_remove} ), 'the var left as it was' );

	my $shown = $cmdb->deliver( { job_type => 'user_config' }, {}, 1, secrets => 0 );
	ok( !exists( $shown->{files}{'user_passwords.json'} ), 'left out when only shown' );

	$values{jdoe_pw} = 'hunter2';
	ok( !eval { $cmdb->deliver( { job_type => 'user_config' }, {}, 1 ); 1 }, 'a secret that is not a hash' );
	like( $EVAL_ERROR, qr/secret "jdoe_pw" for user jdoe is not a crypt hash/, 'saying why' );

	delete( $users->{users}{jdoe}{password_hash_secret} );
	delete( $users->{jails} );
	$delivered = $cmdb->deliver( { job_type => 'user_config' }, {}, 1 );
	ok( !exists( $delivered->{files}{'user_passwords.json'} ), 'no secrets, no passwords file' );
	is_deeply( [ $cmdb->user_secrets( { job_type => 'user_config' }, 1 ) ], [], 'no secrets named' );
	$users->{users}{jdoe}{password_hash_secret} = 'jdoe_pw';
	is_deeply( [ $cmdb->user_secrets( { job_type => 'user_config' }, 1 ) ], ['jdoe_pw'], 'secrets named' );
	is_deeply( [ $cmdb->user_secrets( { job_type => 'shell' },       1 ) ], [],          'only for user_config' );

	$users->{users}{jdoe}{state} = 'gone';
	ok( !eval { $cmdb->deliver( { job_type => 'user_config' }, {}, 1 ); 1 }, 'bad users refused at pickup' );
	like( $EVAL_ERROR, qr/users var that is not valid/, 'saying why' );
}

# inventory
my $clean = Monitoring::Sneck::DangerNoodle::Inventory->new( schema => {} )->normalize(
	{
		users => [
			{ %row, locked => JSON::false(), password_set => JSON::true(), groups => '' },
			{ name => 'nokeys', uid => '2002', ssh_keys => undef },
		],
		groups              => [ { name  => 'ops',      gid  => 2000, members => 'jdoe' } ],
		oslvm_users         => [ { oslvm => 'jail/www', name => 'www' }, { oslvm => 'jail/db', name => 'pg' } ],
		oslvm_groups        => [ { oslvm => 'jail/www', name => 'www' } ],
		skipped_oslvm_users => ['jail/db'],
	}
);
is( $clean->{users}[0]{key},      'users|jdoe',                           'users keyed by name' );
is( $clean->{users}[0]{groups},   '',                                     'no groups kept as empty' );
is( $clean->{users}[0]{ssh_keys}, $C->can('key_fingerprint')->($key_one), 'fingerprints kept as is, not lower cased' );
is( $clean->{users}[0]{locked},   0,                                      'bool' );
is( $clean->{users}[1]{ssh_keys}, undef,                                  'keys not known stay null' );
is( $clean->{users}[1]{uid},      2002,                                   'uid is a number' );
is( $clean->{groups}[0]{members}, 'jdoe',                                 'members' );
is_deeply( [ map { $_->{key} } @{ $clean->{oslvm_users} } ],  ['jail/www|users|www'],  'skipped jails dropped' );
is_deeply( [ map { $_->{key} } @{ $clean->{oslvm_groups} } ], ['jail/www|groups|www'], 'jail groups' );
is_deeply( Monitoring::Sneck::DangerNoodle::Inventory::scope('oslvm_users'), { oslvm => { '!=' => undef } }, 'scope' );

# jobs
my $jobs = Monitoring::Sneck::DangerNoodle::Jobs->new( schema => {}, config => {} );
is_deeply(
	JSON->new->canonical(1)
		->encode( $jobs->validate_details( 'user_config', { allow_remove => 1, remove_home => 0, dry_run => 1 } ) ),
	JSON->new->canonical(1)
		->encode( { allow_remove => JSON::true(), remove_home => JSON::false(), dry_run => JSON::true() } ),
	'flags as booleans'
);
ok( !eval { $jobs->validate_details( 'user_config', { users => {} } ); 1 }, 'nothing else taken' );
is( $jobs->validate_details( 'user_config', { allow_move_home => 1 } )->{allow_move_home},
	JSON::true(), 'allow_move_home taken' );
is_deeply( [ $validate->( { users => { jdoe => { home => '/home2/jdoe', move_home => JSON::true() } } } ) ],
	[], 'move_home taken' );
is( Monitoring::Sneck::DangerNoodle::Jobs::job_permission( 'user_config', {} ), 'job.create.user_config',
	'permission' );
is(
	Monitoring::Sneck::DangerNoodle::Jobs::job_permission( 'user_config', { allow_remove => 1 } ),
	'job.create.user_config.remove',
	'removing has its own'
);
like(
	Monitoring::Sneck::DangerNoodle::Templates::own_config_problem( 'user_config', 'templates' ),
	qr/can not be signed/,
	'templates can not sign it'
);

# secrets, checked by name
{
	no warnings qw(redefine once);
	my %rows = ( pw => { slugs => ['www'] } );

	package Stub::SecretRS;
	sub new { return bless {}, $_[0] }

	sub find {
		my ( $self, $where ) = @_;
		return $rows{ $where->{name} } && Stub::SecretRow->new( $rows{ $where->{name} } );
	}

	package Stub::SecretRow;
	sub new        { return bless { %{ $_[1] } }, $_[0] }
	sub get_column { return $_[0]{ $_[1] } // [] }

	package Stub::SecretSchema;
	sub new       { return bless {}, $_[0] }
	sub resultset { return Stub::SecretRS->new }

	package main;
	my $secrets = Monitoring::Sneck::DangerNoodle::Secrets->new( schema => Stub::SecretSchema->new, config => {} );
	ok(
		eval {
			$secrets->check_names( ['pw'],
				[ { slug => 'www', group => 'web', groups => [], instance => 'web-01' } ] );
			1;
		},
		'in scope'
	);
	ok(
		!eval {
			$secrets->check_names( ['pw'],
				[ { slug => 'db', group => 'db', groups => [], instance => 'db-01', full_name => 'db:db:db-01' } ]
			);
			1;
		},
		'out of scope'
	);
	like( $EVAL_ERROR, qr/secret "pw" may not be used on: db:db:db-01/, 'saying where' );
	ok( !eval { $secrets->check_names( ['nope'], [] ); 1 }, 'missing' );
	like( $EVAL_ERROR, qr/no secret named "nope"/, 'saying so' );
}

done_testing;
