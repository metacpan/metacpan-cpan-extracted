#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Path  qw(make_path);
use File::Temp  qw(tempdir);
use File::Slurp qw(read_file write_file);
use FindBin     qw($Bin);
use System::InvAndConf::UCI;

my $U = 'System::InvAndConf::UCI';

# words
is_deeply( $U->can('split_words')->("\toption hostname 'gw'"), [ 'option', 'hostname', 'gw' ], 'single quoted' );
is_deeply( $U->can('split_words')->(qq{\toption name "a \\"b\\""}), [ 'option', 'name', 'a "b"' ], 'double quoted' );
is_deeply( $U->can('split_words')->("\toption name 'it'\\''s here'"), [ 'option', 'name', "it's here" ],
	'quote escaped the shell way' );
is_deeply( $U->can('split_words')->("config interface lan"), [ 'config', 'interface', 'lan' ], 'bare words' );
is_deeply( $U->can('split_words')->("\toption x '' # note"), [ 'option', 'x', '' ], 'empty value, comment' );
is_deeply( $U->can('split_words')->("# all comment"), [], 'comment line' );
is( $U->can('split_words')->("\toption x 'open"), undef, 'unclosed quote' );

# a real /etc/config/system
my $system = $U->can('parse_uci')->( scalar( read_file( $Bin . '/data/openwrt-config-system' ) ) );
is( scalar( @{$system} ), 2, 'two sections' );
is_deeply(
	$system->[0],
	{
		type    => 'system',
		name    => undef,
		options => {
			hostname     => 'OpenWrt',
			timezone     => 'GMT0',
			zonename     => 'UTC',
			ttylogin     => '0',
			log_size     => '128',
			urandom_seed => '0',
		},
		lists => {},
	},
	'anonymous section'
);
is_deeply(
	$U->can('section')->( $system, 'ntp' ),
	{
		type    => 'timeserver',
		name    => 'ntp',
		options => { enabled => '1', enable_server => '0' },
		lists   => { server => [ map { $_ . '.openwrt.pool.ntp.org' } 0 .. 3 ] },
	},
	'named section with a list'
);
is( $U->can('section')->( $system, 'nope' ), undef, 'no such section' );
is_deeply( [ map { $_->{type} } @{ $U->can('sections_of_type')->( $system, 'system' ) } ], ['system'],
	'sections of a type' );
is_deeply(
	$U->can('parse_uci')->("option orphan '1'\nconfig a 'b'\n\toption x '1'\n\toption x '2'\n\tbogus line\n"),
	[ { type => 'a', name => 'b', options => { x => '2' }, lists => {} } ],
	'option before a section skipped, last value kept, bogus lines skipped'
);

# reading under a root
{
	my $root = tempdir( CLEANUP => 1 );
	local $System::InvAndConf::Util::ROOT = $root;
	is( $U->can('read_config')->('system'), undef, 'no file' );
	make_path( $root . '/etc/config' );
	write_file( $root . '/etc/config/system', "config system\n\toption hostname 'gw'\n" );
	is( $U->can('read_config')->('system')->[0]{options}{hostname}, 'gw', 'read under the root' );
	is( $U->can('read_config')->('../system'), undef, 'name with a slash refused' );
}

done_testing;
