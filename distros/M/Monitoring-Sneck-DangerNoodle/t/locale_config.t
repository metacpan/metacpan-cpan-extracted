#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Test::More;
use JSON ();
use Monitoring::Sneck::DangerNoodle::ACL;
use Monitoring::Sneck::DangerNoodle::CMDB;
use Monitoring::Sneck::DangerNoodle::Jobs;

my $C = 'Monitoring::Sneck::DangerNoodle::CMDB';
my $J = 'Monitoring::Sneck::DangerNoodle::Jobs';

# validating
my $validate = $C->can('validate_locale');
is_deeply(
	[
		$validate->(
			{
				default         => { LANG => 'en_US.UTF-8', LC_TIME => 'en_GB.UTF-8', LANGUAGE => 'en_US:en' },
				available       => [ 'en_US.UTF-8', 'en_GB.UTF-8', 'sr_RS@latin', 'zh_Hant_TW.UTF-8' ],
				remove          => ['fr_FR.UTF-8'],
				available_exact => JSON::false(),
				exclude_jails   => [ 'build', '*' ],
			}
		)
	],
	[],
	'valid'
);
is_deeply(
	[
		$validate->(
			{
				default         => { LC_ALL => 'C', LC_FOO => 'C', LANG => 'en US', LANGUAGE => 'en us' },
				available       => [ 'en_US.UTF-8', 'en_US.utf8', 'bad name' ],
				remove          => [ 'POSIX', 'en_US.UTF-8' ],
				available_exact => [],
				exclude_jails   => ['-x'],
				other           => 1,
			}
		)
	],
	[
		'unknown key "other", only default, available, remove, available_exact, and exclude_jails',
		'default LANG "en US" is not a locale name, such as en_US.UTF-8',
		'default LANGUAGE "en us" is not a list of languages, such as en_US:en',
		'default can not set LC_ALL, as it overrides the rest',
		'default "LC_FOO" is not LANG, LANGUAGE, or a LC_ category',
		'available lists en_US.utf8 twice',
		'available "bad name" is not a locale name, such as en_US.UTF-8',
		'remove can not remove POSIX, as libc always has it',
		'en_US.UTF-8 is in both available and remove',
		'available_exact is not true or false',
		'exclude_jails "-x" is not a jail name',
	],
	'errors, the same as the agent gives'
);
is_deeply(
	[ $validate->( { default => { LANG => 'de_DE.UTF-8' }, remove => ['de_DE.utf8'] } ) ],
	['remove lists de_DE.utf8, which default uses'],
	'removing what the default uses'
);
is_deeply(
	[ $validate->( { available_exact => JSON::true(), remove => ['de_DE.UTF-8'] } ) ],
	['remove can not be used with available_exact, which removes all not in available'],
	'exact and remove'
);
is_deeply(
	[ $validate->( { available_exact => 'yes' } ) ],
	['available_exact is not true or false'],
	'available_exact as a word, refused as the agent refuses it'
);
is_deeply( [ $validate->( { available_exact => 1 } ) ], [],                   'available_exact of 1' );
is_deeply( [ $validate->('x') ],                        ['it is not a hash'], 'not a hash' );
is( $C->can('locale_key')->('en_US.UTF-8@euro'), 'en_US.utf8@euro', 'locale_key' );
ok( $C->can('locale_builtin')->('C.utf8'),       'C.utf8 built in' );
ok( !$C->can('locale_builtin')->('en_US.UTF-8'), 'en_US not' );

# drift
my $drift = sub {
	my (%opts) = @_;
	return {
		map {
				  $_->{kind} . ' '
				. $_->{name} => $_->{status} . ' '
				. $_->{have}
				. ( defined( $_->{why} ) ? ' ' . $_->{why} : '' )
		} @{ $C->can('locale_drift')->(%opts) }
	};
}; ## end $drift = sub
my $host = {
	label   => '',
	have    => { vars => { LANG => 'en_US.utf8', LC_TIME => 'C' } },
	locales => [ 'C', 'POSIX', 'en_US.UTF-8', 'fr_FR.UTF-8' ]
};
is_deeply(
	$drift->(
		locale => {
			default   => { LANG => 'en_US.UTF-8', LC_COLLATE => 'C' },
			available => [ 'en_US.UTF-8', 'de_DE.UTF-8', 'C.UTF-8' ],
			remove    => [ 'fr_FR.UTF-8', 'it_IT.UTF-8' ],
		},
		targets => [$host]
	),
	{
		'locale_default LANG'          => 'ok en_US.utf8',
		'locale_default LC_TIME'       => 'drift C set, but not wanted',
		'locale_default LC_COLLATE'    => 'drift not set not set',
		'locale_available en_US.UTF-8' => 'ok present',
		'locale_available de_DE.UTF-8' => 'drift absent not there',
		'locale_available C.UTF-8'     => 'ok present',
		'locale_available fr_FR.UTF-8' => 'drift present there',
		'locale_available it_IT.UTF-8' => 'ok absent',
	},
	'default exact, names folded, built in always there'
);
is_deeply(
	$drift->(
		locale  => { default => { LANG => 'en_US.UTF-8' }, available => [], available_exact => JSON::true() },
		targets => [
			$host,
			{
				label   => 'jail/www',
				have    => { vars => { LANG => 'en_US.UTF-8' } },
				locales => [ 'C', 'en_US.UTF-8' ]
			}
		]
	),
	{
		'locale_default LANG'              => 'ok en_US.utf8',
		'locale_default LC_TIME'           => 'drift C set, but not wanted',
		'locale_available others'          => 'drift fr_FR.UTF-8 not in available',
		'locale_default jail/www|LANG'     => 'ok en_US.UTF-8',
		'locale_available jail/www|others' => 'ok none',
	},
	'exact, the default kept, a jail'
);
is_deeply(
	$drift->(
		locale  => { default => { LANG => 'C.UTF-8' }, available => ['de_DE.UTF-8'] },
		targets => [ { label => '', have => undef, locales => undef } ]
	),
	{
		'locale_default LANG'          => 'unknown  no locale info in the inventory',
		'locale_available de_DE.UTF-8' => 'unknown  which locales are there is not in the inventory',
	},
	'nothing in the inventory'
);
is_deeply(
	$drift->(
		locale   => { available => ['de_DE.UTF-8'] },
		targets  => [ { label => '', have => { vars => {} }, locales => ['C'] } ],
		any_name => 1
	),
	{ 'locale_available de_DE.UTF-8' => 'ok present' },
	'musl takes any name'
);
my $many = $C->can('locale_drift')->(
	locale  => { available => [], available_exact => JSON::true() },
	targets =>
		[ { label => '', have => { vars => {} }, locales => [ map { 'l' . $_ . '_XX.UTF-8' } qw(a b c d e f g) ] } ]
);
like( $many->[0]{have}, qr/, and 2 more\z/, 'many others, the first named' );

# job details and permissions
my $jobs = $J->new( schema => {}, config => {} );
is_deeply( $jobs->validate_details( 'locale_config', { dry_run => 1 } ), { dry_run => JSON::true() }, 'details' );
ok( !eval { $jobs->validate_details( 'locale_config', { force => 1 } ); 1 }, 'no force' );
is( $J->can('job_permission')->( 'locale_config', {} ), 'job.create.locale_config', 'permission' );
ok( $Monitoring::Sneck::DangerNoodle::Jobs::MULTI_STEP_TYPES{locale_config}, 'a multi step type' );
my $ensure = $jobs->validate_details( 'ensure', { dry_run => 1 } );
is_deeply( [ @{ $ensure->{order} }[ 4, 5 ] ], [qw(packages locale)], 'ensure sets the locale up after packages' );
ok( exists( $Monitoring::Sneck::DangerNoodle::ACL::PERMISSIONS{'job.create.locale_config'} ), 'the permission exists' );

done_testing();
