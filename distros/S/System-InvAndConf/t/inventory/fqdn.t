#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Socket qw();
use Test::More;
use System::InvAndConf::Host::Inventory::Host;

no warnings 'redefine';

my $fqdn = \&System::InvAndConf::Host::Inventory::Host::fqdn;

# What the resolver answers, by name, and by address for reverse lookups.
my %forward = (
	www   => { canonname => 'WWW.Example.COM.',  addr => 'addr-1' },
	db    => { canonname => 'db.example.com',    addr => 'addr-2' },
	cache => { canonname => 'cache.example.com', addr => 'addr-3' },
	bare  => { canonname => undef,               addr => 'addr-4' },
);
my %reverse = ( 'addr-1' => 'www.example.com', 'addr-2' => 'other.example.org.' );
local *Socket::getaddrinfo = sub {
	my ( $name, $service, $hints ) = @_;
	# the canonical name must be asked for, else it is not given
	return ('no canonname')                if !( ( $hints->{flags} // 0 ) & Socket::AI_CANONNAME() );
	return ( '', { addr => 'addr-slow' } ) if $name eq 'slow' && sleep(30);
	return ('not found')                   if !defined( $forward{$name} );
	return ( '', $forward{$name} );
};
local *Socket::getnameinfo = sub {
	my ( $addr, $flags ) = @_;
	return ('no name') if !defined( $reverse{$addr} );
	return ( '', $reverse{$addr}, undef );
};

is_deeply( [ $fqdn->('www') ],   [ 'www.example.com',   1 ],     'lower cased, trailing dot dropped, reverse matches' );
is_deeply( [ $fqdn->('db') ],    [ 'db.example.com',    0 ],     'reverse gives another name' );
is_deeply( [ $fqdn->('cache') ], [ 'cache.example.com', undef ], 'no reverse name' );
is_deeply( [ $fqdn->('bare') ],  [ undef,               undef ], 'no canonical name' );
is_deeply( [ $fqdn->('missing') ], [ undef, undef ],             'not resolved' );
is_deeply( [ $fqdn->(undef) ],     [ undef, undef ],             'no hostname' );
{
	no warnings qw(once);
	local $System::InvAndConf::Host::Inventory::Host::FQDN_TIMEOUT = 1;
	my $started = time();
	is_deeply( [ $fqdn->('slow') ], [ undef, undef ], 'a resolver not answering' );
	ok( time() - $started < 5, 'is given up on' );
}

# added to what the backend gives
{
	local *System::InvAndConf::Host::Inventory::Host::backend = sub { return 'Test::HostBackend' };
	local *Test::HostBackend::collect                         = sub { return { os => 'linux', hostname => 'www' } };
	is_deeply(
		System::InvAndConf::Host::Inventory::Host->collect,
		{ os => 'linux', hostname => 'www', fqdn => 'www.example.com', fqdn_reverse_match => 1 },
		'collect adds them'
	);
}

done_testing;
