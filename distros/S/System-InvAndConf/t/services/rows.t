#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use JSON ();
use System::InvAndConf::Services;

# The services as the rows of an inventory. How they are listed and their
# vars read is tested with the backends.

my $S = 'System::InvAndConf::Services';

my $services = [
	{ name => 'sshd',    enabled => 1, running => 1,     pid         => 812, description => undef },
	{ name => 'nginx',   enabled => 1, running => 0,     description => undef },
	{ name => 'telnetd', enabled => 0, running => undef, description => undef },
	{ name => 'netif',   enabled => 1, running => undef, description => undef },
	{
		name            => 'cron',
		enabled         => 0,
		default_enabled => 1,
		rcvar           => 'cron_enable',
		running         => 0,
		description     => undef
	},
];

# What vars_all returns, by service name, and what it was asked for.
my %vars = (
	sshd  => { sshd_enable => 'YES', sshd_flags => '-4' },
	nginx => {
		nginx_enable   => 'YES',
		nginx_api_key  => 'hunter2',
		NGINX_PASSWORD => 'x',
		nginx_list     => [ 'not', 'a', 'string' ],
		nginx_unset    => undef,
	},
	netif => undef,
);
my @vars_asked;
my $vars_readable = 1;
{
	no warnings qw(redefine once);
	*System::InvAndConf::Services::vars_all = sub {
		my ( $class, %opts ) = @_;
		push( @vars_asked, \%opts );
		return undef if !$vars_readable;
		return { map { $_ => $vars{$_} } @{ $opts{services} } };
	};
}

my $rows = $S->rows( $services, target => { jail => 'www' }, os => 'freebsd' );
is_deeply(
	[ map { $_->{name} } @{$rows} ],
	[ 'sshd', 'nginx', 'netif', 'cron' ],
	'only enabled, running, or enabled by default ones'
);
is_deeply(
	[ sort( keys( %{ $rows->[3] } ) ) ],
	[qw(default_enabled description enabled name pid rcvar running)],
	'each with the fields of a row'
);
is( $rows->[0]{pid},             812,           'the pid kept' );
is( $rows->[2]{running},         undef,         'not known stays undef' );
is( $rows->[3]{default_enabled}, 1,             'enabled by default' );
is( $rows->[3]{rcvar},           'cron_enable', 'rcvar passed through' );
is( $rows->[3]{enabled},         0,             'but disabled' );
is( scalar(@vars_asked),         1,             'vars read once' );
is_deeply( $vars_asked[0]{services}, [ 'sshd', 'nginx', 'netif', 'cron' ], 'for the services that are rows' );
is_deeply( $vars_asked[0]{target},   { jail => 'www' },                    'of the target given' );
is( $vars_asked[0]{os}, 'freebsd', 'with the other options' );
ok( !grep { exists( $vars_asked[0]{$_} ) } qw(vars vars_hide vars_config), 'but not its own' );
is_deeply( $rows->[0]{vars}, { sshd_enable => 'YES', sshd_flags => '-4' }, 'vars' );
ok( !exists( $rows->[0]{hidden_vars} ), 'nothing hidden, no hidden_vars' );
is_deeply( $rows->[1]{vars}, { nginx_enable => 'YES' }, 'hidden, unset, and non-string vars left out' );
is( $rows->[1]{hidden_vars}, 'NGINX_PASSWORD,nginx_api_key', 'hidden names, sorted' );
ok( !exists( $rows->[0]{any_vars} ), 'no config, no any_vars' );
ok( !exists( $rows->[2]{vars} ),     'vars that could not be read are absent' );
ok( !exists( $services->[0]{vars} ), 'the services given left as they were' );

# a services config, the vars set through any_var read and named
{
	no warnings qw(redefine once);
	my $config_given;
	local *System::InvAndConf::Services::vars_all = sub {
		my ( $class, %opts ) = @_;
		$config_given = $opts{config};
		return {
			sshd  => { sshd_enable  => 'YES', foo => 'bar', bar_token => 'x' },
			nginx => { nginx_enable => 'YES', foo => 'bar' },
		};
	};
	my $config = {
		any_var => { sshd => JSON::true(), nginx => JSON::false() },
		vars    => {
			sshd  => { foo => 'bar', bar_token => 'x', gone => 'y' },
			nginx => { foo => 'bar' }
		},
	};
	my $with = $S->rows( $services, vars_config => $config );
	is( $config_given,        $config, 'the config handed to vars_all' );
	is( $with->[0]{any_vars}, 'foo',   'any_vars, those set and not hidden' );
	ok( !exists( $with->[1]{any_vars} ), 'none without any_var' );
}

# other hide globs, and none
$rows = $S->rows( $services, vars_hide => ['NGINX_?NABLE'] );
is( $rows->[1]{hidden_vars}, 'nginx_enable', 'hide globs match the whole name, any case' );
is_deeply( $rows->[1]{vars}, { NGINX_PASSWORD => 'x', nginx_api_key => 'hunter2' }, 'the defaults are replaced' );
$rows = $S->rows( $services, vars_hide => [] );
ok( !exists( $rows->[1]{hidden_vars} ), 'no globs hides nothing' );
$rows = $S->rows( $services, vars_hide => '*enable' );
is( $rows->[0]{hidden_vars}, 'sshd_enable', 'one glob, not in an array' );

# vars off
@vars_asked = ();
$rows       = $S->rows( $services, vars => 0 );
ok( !exists( $rows->[0]{vars} ), 'vars off, none' );
is_deeply( \@vars_asked, [], 'and none read' );

# vars that can not be read at all
$vars_readable = 0;
is_deeply( [ grep { exists( $_->{vars} ) } @{ $S->rows($services) } ], [], 'no vars when they can not be read at all' );
$vars_readable = 1;

# nothing to list
@vars_asked = ();
is_deeply( $S->rows( [ { name => 'telnetd', enabled => 0 } ] ), [], 'none that are rows' );
is_deeply( \@vars_asked,                                        [], 'so no vars read' );

done_testing;
