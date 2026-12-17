#!perl -w

use strict;
use warnings;

use Test::Most;

use Email::Abuse::Investigator;
use Email::Abuse::Investigator::Whois;

# The two network seams are stubbed for the whole file: no test makes a query.
local *Email::Abuse::Investigator::_reverse_dns = sub {
	my ($self, $ip) = @_;
	return 'host.example.com' if($ip eq '192.0.2.10');
	return;
};

local *Email::Abuse::Investigator::_whois_ip = sub {
	my ($self, $ip) = @_;
	return {
		'org'     => 'Example Hosting Ltd',
		'abuse'   => 'abuse@example.com',
		'country' => 'GB',
	} if($ip eq '192.0.2.10');
	return {};
};

my $whois = Email::Abuse::Investigator::Whois->new();

subtest 'it is a subclass of the investigator, so the seams are allowed' => sub {
	isa_ok($whois, 'Email::Abuse::Investigator::Whois');
	isa_ok($whois, 'Email::Abuse::Investigator');
};

subtest 'lookup_ip() gives the owner of an address' => sub {
	my $found = $whois->lookup_ip('192.0.2.10');

	is($found->{ip},      '192.0.2.10',       'the address that was asked about');
	is($found->{rdns},    'host.example.com', 'the reverse-DNS name');
	is($found->{org},     'Example Hosting Ltd', 'the owner');
	is($found->{abuse},   'abuse@example.com', 'the abuse contact');
	is($found->{country}, 'GB',               'the country');
};

subtest 'a lookup that finds nothing gives empty strings, not undef' => sub {
	my $found = $whois->lookup_ip('192.0.2.99');

	is($found->{ip},      '192.0.2.99', 'the address is still named');
	is($found->{rdns},    '',           'no reverse-DNS name');
	is($found->{org},     '',           'no owner');
	is($found->{abuse},   '',           'no contact');
	is($found->{country}, '',           'no country');

	foreach my $key (qw(ip rdns org abuse country)) {
		ok(defined($found->{$key}), "$key is defined");
	}
};

subtest 'lookup_ip() refuses an empty address' => sub {
	throws_ok { $whois->lookup_ip() } qr/needs an address/, 'nothing at all';
	throws_ok { $whois->lookup_ip('') } qr/needs an address/, 'an empty string';
};

subtest 'provider_for_host() finds the table entry' => sub {
	my $do = $whois->provider_for_host('digitalocean.com');

	isa_ok($do, 'HASH', 'the DigitalOcean entry');
	is($do->{email}, 'abuse@digitalocean.com', 'its abuse address');
	like($do->{form}, qr{digitalocean\.com/company/contact}, 'its web form');
	like($do->{note}, qr/web form/, 'and the advice to use the form');
};

subtest 'provider_for_host() strips subdomains' => sub {
	my $wix = $whois->provider_for_host('exitfed.wixsite.com');

	ok($wix, 'a hosted site finds its platform');
	is($wix->{email}, 'abuse@wix.com', 'with the platform contact');
};

subtest 'provider_for_host() says nothing about a host it does not know' => sub {
	is($whois->provider_for_host('no-such-provider.example'), undef, 'unknown host');
	throws_ok { $whois->provider_for_host('') } qr/needs a hostname/, 'an empty host';
};

subtest 'new() makes no network call' => sub {
	lives_ok { Email::Abuse::Investigator::Whois->new(timeout => 3) } 'it constructs';
};

done_testing();
