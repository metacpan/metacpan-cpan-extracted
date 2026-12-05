#!/usr/bin/env perl

# Behaviour that depends on where the client is, or on the locale the server
# runs in.  No network is used: the countries come from IP::Country::Fast's
# built-in table, and are skipped when it is not installed.

use strict;
use warnings;

use Test::Most;

use Errno qw(ENOENT);
use File::Spec;
use File::Temp qw(tempdir);
use POSIX qw(locale_h);

use Web::VWF::Blacklist;
use Web::VWF::Mail;

# One long-standing public address in each country.  These cannot come from the
# RFC 5737 documentation ranges, which are in no country.
my %ADDRESS = (
	GB => '212.58.244.70',
	US => '8.8.8.8',
	FR => '212.27.48.10',
	DE => '194.25.2.129',
	CN => '114.114.114.114',
);

subtest 'countries' => sub {
	plan skip_all => 'needs IP::Country::Fast' unless(eval { require IP::Country::Fast; 1 });

	my $lookup = IP::Country::Fast->new();
	my %country = map { $_ => ($lookup->inet_atocc($ADDRESS{$_}) // 'unknown') } keys %ADDRESS;

	# Everything below would be meaningless if the table has moved an address
	subtest 'sanity: the GeoIP table still agrees' => sub {
		foreach my $code (sort keys %ADDRESS) {
			is($country{$code}, $code, "$ADDRESS{$code} is in $code")
				or BAIL_OUT("GeoIP drift: $ADDRESS{$code} is now $country{$code}, not $code");
		}
	};

	foreach my $code (sort keys %ADDRESS) {
		my $only = Web::VWF::Blacklist->new(countries => [lc($code)]);
		foreach my $other (sort keys %ADDRESS) {
			is($only->is_blocked($country{$other}), ($other eq $code) ? 1 : 0, "blocking $code: a client in $other");
		}
		# CGI::Lingua reports countries in lower case
		is($only->is_blocked(lc($country{$code})), 1, "blocking $code: lower case");
	}

	# China is in the default list, the others are not
	my $default = Web::VWF::Blacklist->new();
	is($default->is_blocked($country{'CN'}), 1, 'CN is blocked by default');
	foreach my $code (qw(GB US FR DE)) {
		is($default->is_blocked($country{$code}), 0, "$code is allowed by default");
	}

	# Two lists in use at once must not affect one another
	my $french = Web::VWF::Blacklist->new(countries => 'FR');
	my $german = Web::VWF::Blacklist->new(countries => { country => 'de' });
	is_deeply([map { $french->is_blocked($country{$_}) } qw(FR DE)], [1, 0], 'first instance');
	is_deeply([map { $german->is_blocked($country{$_}) } qw(FR DE)], [0, 1], 'second instance');
};

# The message sent when sendmail(1) cannot be run ends with the operating
# system's own words, which follow the locale
sub check_missing_sendmail
{
	my $missing = File::Spec->catfile(tempdir(CLEANUP => 1), 'no-such-sendmail');
	my $mail = Web::VWF::Mail->new(from => 'no-reply@example.com', sendmail => $missing);
	$mail->print("To: someone\@example.com\n\nBody\n");

	# From Perl's own $!, not POSIX::strerror, which may word it differently
	my $expected = do { local $! = ENOENT; "$!" };

	my @warnings;
	my $sent = do {
		# The failed exec also warns by itself; only the carp is wanted
		local $SIG{'__WARN__'} = sub { push @warnings, @_ };
		$mail->close();
	};
	is($sent, 0, 'close reports the failure');
	like(join('', @warnings), qr/\QCannot run $missing: $expected\E/, "with the system's message");
}

foreach my $locale (qw(en_US.UTF-8 de_DE.UTF-8 ja_JP.UTF-8)) {
	subtest "POSIX locale $locale" => sub {
		plan skip_all => 'a missing program is reported differently on Windows' if($^O eq 'MSWin32');

		my $previous = setlocale(LC_ALL);
		local $ENV{'LC_ALL'} = $locale;
		plan skip_all => "$locale is not available" unless(setlocale(LC_ALL, $locale));

		check_missing_sendmail();
		setlocale(LC_ALL, $previous);
	};
}

done_testing();
