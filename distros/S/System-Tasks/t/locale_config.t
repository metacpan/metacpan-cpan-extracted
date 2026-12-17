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
use System::Tasks::Type::locale_config;
use System::InvAndConf::Locale::Config;
use System::Tasks;

no warnings qw(redefine once);

my $C = 'System::Tasks::Type::locale_config';

my $error_of = sub {
	my ($code) = @_;
	return eval { $code->(); 1 } ? '' : $EVAL_ERROR;
};

# reading
is( $C->can('plan')->( details => {} )->{missing}, 1, 'no config' );
like( $error_of->( sub { $C->can('plan')->( details => { config => [] } ) } ), qr/config is not a hash/, 'bad JSON' );
# what the library's own check says, so its wording can change
my $bad_locale = { default => { LC_ALL => 'C' } };
is( $error_of->( sub { $C->can('plan')->( details => { config => $bad_locale } ) } ),
	'config is not valid, ' . join( ', ', System::InvAndConf::Locale::Config->check_config($bad_locale) ) . "\n",
	'checked' );
is( $C->can('plan')->( details => {} )->{missing}, 1,                                         'missing' );
is( $C->can('report')->( { missing => 1 } ),       "no locale config given, nothing to do\n", 'reported' );

# planning a FreeBSD host and its jails, with facts given
my $login_conf = "default:\\\n\t:charset=UTF-8:\\\n\t:lang=C.UTF-8:\n";
my $facts_of   = sub {
	my ($target) = @_;
	die("jail db is not readable\n") if ( $target->{jail} // '' ) eq 'db';
	my $root = $target->{root} // '';
	return {
		os          => 'freebsd',
		root        => 1,
		jail        => $target->{jail},
		target_root => $root,
		systemd     => 0,
		family      => undef,
		default     => { source => '/etc/login.conf', vars => { LANG => 'C.UTF-8' }, text => $login_conf },
		available   => [ 'C', 'C.UTF-8', 'POSIX', 'en_US.UTF-8' ],
		locale_gen  => undef,
		supported   => {},
		locales_all => 0,
		tools       => {},
	};
}; ## end $facts_of = sub
my @jails = (
	{ name => 'www',   path => '/jails/www' },
	{ name => 'build', path => '/jails/build' },
	{ name => 'db',    path => '/jails/db' },
	{ name => 'nopath' },
);
my $details = { config => { default => { LANG => 'en_US.UTF-8' }, exclude_jails => ['build'] } };
my $plan    = $C->can('plan')->( details => $details, os => 'freebsd', jails => \@jails, facts => $facts_of );
is( $plan->{error}, undef, 'planned' );
is_deeply(
	[ map { $_->{target} . '|' . $_->{name} } @{ $plan->{plan}{steps} } ],
	[ '|edit', '|cap_mkdb', 'jail/www|edit', 'jail/www|cap_mkdb' ],
	'the host then each jail, build excluded'
);
is( $plan->{plan}{steps}[2]{path}, '/jails/www/etc/login.conf', 'the jail file' );
is_deeply(
	[ map { $_->{target} . '|' . $_->{why} } @{ $plan->{plan}{skipped} } ],
	[ 'jail/db|jail db is not readable', 'jail/nopath|it has no path' ],
	'jails that can not be planned'
);
is( System::Tasks::plan_failed($plan), 1, 'fail the task' );
my $report = $C->can('report')->(
	$plan,
	[
		{ summary => 'x', state => 'ok' },
		{ summary => 'x', state => 'ok' },
		{ summary => 'x', state => 'failed' },
		{ summary => 'x', state => 'not_run' }
	]
);
like( $report, qr/^jail\/db: jail db: jail db is not readable$/m,      'a jail refusal reported' );
like( $report, qr/^did: set the default locale to LANG=en_US.UTF-8$/m, 'the host done' );
like( $report, qr/^jail\/www: failed, failed: set the default locale to LANG=en_US.UTF-8$/m, 'the jail failed' );
like( $report, qr/^new logins and services started from now on see the new default$/m,       'and when it is seen' );

$details = { config => { default => { LANG => 'en_US.UTF-8' }, exclude_jails => ['*'] }, dry_run => 1 };
$plan    = $C->can('plan')->( details => $details, os => 'freebsd', jails => \@jails, facts => $facts_of );
is(
	$C->can('report')->($plan),
	"dry run, nothing was changed\nwould set the default locale to LANG=en_US.UTF-8\nwould rebuild /etc/login.conf.db\n",
	'all jails excluded, dry run'
);

$plan = $C->can('plan')->(
	details => { config => { default => { LANG => 'C' } } },
	os      => 'linux',
	facts   => sub { die("locale changes need to run as root\n") }
);
is( $plan->{error},             'locale changes need to run as root',             'the host can not be planned' );
is( $C->can('report')->($plan), "not done, locale changes need to run as root\n", 'reported' );

# running, files written for real, a failed jail not stopping the host
{
	my $tmp = tempdir( CLEANUP => 1 );
	make_path( "$tmp/root/etc", "$tmp/root/jails/www/etc" );
	write_file( "$tmp/root/etc/locale.conf",          "LANG=C\n" );
	write_file( "$tmp/root/jails/www/etc/login.conf", $login_conf );
	local $System::InvAndConf::Util::ROOT = "$tmp/root";
	my $planned;
	local *System::Tasks::Type::locale_config::plan = sub { return $planned };
	my $run = sub {
		return System::Tasks->new( tmp_dir => "$tmp/tmp" )->run(
			task       => { id => 8, job_type => 'locale_config', job_details => {}, run_timeout => 60 },
			output_dir => "$tmp/out",
		);
	};
	my @steps = (
		{
			target   => 'jail/www',
			group    => 'locale:jail/www',
			name     => 'edit',
			kind     => 'default',
			path     => '/jails/www/etc/login.conf',
			root     => '/jails/www',
			relative => '/etc/login.conf',
			original => 'not what is there',
			content  => 'x',
			summary  => 'set the default locale in www'
		},
		{
			target  => 'jail/www',
			group   => 'locale:jail/www',
			name    => 'cap_mkdb',
			kind    => 'default',
			command => [ '/bin/sh', '-c', 'echo www rebuilt' ],
			env     => {},
			summary => 'rebuild www'
		},
		{
			target   => '',
			group    => 'locale:',
			name     => 'edit',
			kind     => 'default',
			path     => '/etc/locale.conf',
			original => "LANG=C\n",
			content  => "LANG=C.UTF-8\n",
			summary  => 'set the default locale to LANG=C.UTF-8'
		},
		{
			target  => '',
			group   => 'locale:',
			name    => 'env-update',
			kind    => 'default',
			command => [ '/bin/sh', '-c', 'echo host updated' ],
			env     => {},
			summary => 'update the host'
		},
	);
	$planned = { dry_run => 0, missing => 0, error => undef, plan => { skipped => [], steps => \@steps } };
	is( $run->()->{state},                      'failed',         'a failed step fails the task' );
	is( read_file("$tmp/root/etc/locale.conf"), "LANG=C.UTF-8\n", 'the host still written' );
	my $stdout = read_file("$tmp/out/stdout");
	like( $stdout, qr/^host updated$/m, 'and its command run' );
	unlike( $stdout, qr/^www rebuilt$/m, 'the jail\'s not' );
	like(
		read_file("$tmp/out/stderr"),
		# the jail's step is not done, the library's wording of why aside
		qr{^not done\b.*\blocale:jail/www\b.*: rebuild www$}m,
		'saying why'
	);
	like( $stdout, qr/^jail\/www: not done: rebuild www$/m, 'and reported' );
}

done_testing;
