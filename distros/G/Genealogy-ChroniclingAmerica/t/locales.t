#!/usr/bin/env perl

# Operating system error text reaches our warnings intact in any locale.
# There are no GeoIP tests since nothing here depends on the caller's country.

use strict;
use warnings;

use CHI;
use Errno qw(ENOENT);
use HTTP::Response;
use POSIX qw(locale_h);
use Test::Mockingbird;
use Test::Most;

use Genealogy::ChroniclingAmerica;

my $reason;	# What the fake server says went wrong
mock 'Local::FailingUA::get' => sub {
	return HTTP::Response->new(500, $reason);
};

my $original = setlocale(LC_ALL);

foreach my $locale('en_US.UTF-8', 'de_DE.UTF-8', 'ja_JP.UTF-8', 'zh_CN.UTF-8') {
	SKIP: {
		local $ENV{'LC_ALL'} = $locale;
		skip("$locale is not available", 1) unless(setlocale(LC_ALL, $locale));

		{
			use locale;	# Without this $! stays in the C locale
			local $! = ENOENT;
			$reason = "Can't connect ($!)";
		}

		my @warnings;
		local $SIG{__WARN__} = sub { push @warnings, @_ };
		my $ca = Genealogy::ChroniclingAmerica->new(
			firstname => 'John',
			lastname => 'Smith',
			state => 'Indiana',
			min_interval => 0,
			ua => bless({}, 'Local::FailingUA'),
			cache => CHI->new(driver => 'Null'),
		);
		subtest $locale => sub {
			is($ca->{'matches'}, 0, 'A failed search has no matches');
			like($warnings[0], qr/\Q$reason\E/, 'The reason is reported');
		};
	}
}

setlocale(LC_ALL, $original);
restore_all();

done_testing();
