#!/usr/bin/env perl

use strict;
use warnings;
use ExtUtils::MakeMaker;
use ExtUtils::MM_Unix;	# parse_version() for META provides
use Getopt::Long;	# Technique inspired by IO::Lambda

my $online_tests;

# Test for broken smokers that don't set AUTOMATED_TESTING
if(my $reporter = $ENV{'PERL_CPAN_REPORTER_CONFIG'}) {
	if($reporter =~ /smoker/i) {
		warn 'AUTOMATED_TESTING added for you' if(!defined($ENV{'AUTOMATED_TESTING'}));
		$ENV{'AUTOMATED_TESTING'} = 1;
	}
}

if(defined($ENV{'GITHUB_ACTION'}) || defined($ENV{'CIRCLECI'}) || defined($ENV{'TRAVIS_PERL_VERSION'}) || defined($ENV{'APPVEYOR'})) {
	# Prevent downloading and installing stuff
	warn 'AUTOMATED_TESTING added for you' if(!defined($ENV{'AUTOMATED_TESTING'}));
	$ENV{'AUTOMATED_TESTING'} = 1;
	$ENV{'NO_NETWORK_TESTING'} = 1;
}

# Configuring never asks questions and never uses the network: on-line tests
# run with --online-tests, with a local geo database, or for the author
if($ENV{'AUTHOR_TESTING'}) {
	$online_tests = !($ENV{'NO_NETWORK_TESTING'} || $ENV{'AUTOMATED_TESTING'} || $ENV{'NONINTERACTIVE_TESTING'});
} else {
	Getopt::Long::GetOptions('online-tests!' => \$online_tests);
}

# --no-online-tests is final: a local database must not turn the tests back on
my $no_online_tests = (!$ENV{'AUTHOR_TESTING'}) && defined($online_tests) && !$online_tests;

if(my $local_db = local_geo_database()) {
	print "You have $local_db, so CGI::Lingua can work fast\n";
	# It also shouldn't need to do anything with the Internet,
	# so we can do all tests
	$online_tests = 1 unless($no_online_tests);
}
if(!$online_tests) {
	print "On-line tests are disabled; run perl Makefile.PL --online-tests to enable them\n";
}

my $test_requires = {
	'CGI::Info' => 1.14,	# t/language.t uses it directly; it is only recommended at run time
	'CHI' => 0,
	'Cwd' => 0,
	'English' => 0,
	'Errno' => 0,
	'File::Find' => 0,
	'File::Spec' => 0,
	'IO::Socket::INET' => 0,
	'POSIX' => 0,
	'Time::HiRes' => 0,
	'IPC::System::Simple' => 0,
	'IPC::Run3' => 0,
	'JSON::PP' => 2.27,	# tests write and read cache entries with it
	'File::Temp' => 0,
	'FindBin' => 0,
	# Needed so the country.is and ip-api.com code paths are tested at all;
	# they are optional at run time (see the web_lookups feature below)
	'HTTP::Response' => 0,	# canned answers for the time zone services
	'JSON::Parse' => 0,
	'LWP::Simple::WithCache' => 0.04,
	'Socket' => 0,	# t/function.t makes inet_pton fail, as on Windows before a socket is opened
	'Test::Compile' => 0,
	'Test::DescribeMe' => 0,
	'Test::Log::Abstraction' => 0,
	'Test::Memory::Cycle' => 0,
	'Test::Mockingbird' => 0.14,	# spy on inherited methods; unmock peels one layer
	'Test::More' => 0,
	'Test::Most' => 0,
	'Test::Needs' => 0,
	'Test::Permissions' => 0,	# permission-drop tests; they skip where chmod cannot revoke access
	'Test::NoWarnings' => 0,
	'Test::Requires' => 0,
	'Test::RequiresInternet' => 0,
	'Test::Returns' => 0,
	'Test::Which' => 0,
	'Test::Without::Module' => 0
};

if($online_tests) {
	open(my $enabled, '>', 't/online.enabled') || die "Can't touch t/online.enabled $!";
	close($enabled) || die "Can't touch t/online.enabled $!";
} else {
	unlink('t/online.enabled');
}

my $dist = {
	COMPRESS => 'gzip -9f',
	SUFFIX => 'gz'
};

if($^O eq 'darwin') {
	$dist->{'TAR'} = 'gtar';
}

WriteMakefile(
	NAME                => 'CGI::Lingua',
	AUTHOR              => q{Nigel Horne <njh@nigelhorne.com>},
	VERSION_FROM        => 'lib/CGI/Lingua.pm',
	ABSTRACT_FROM       => 'lib/CGI/Lingua.pm',
	LICENSE          => 'gpl_2',
	PL_FILES	=> {},
	CONFIGURE_REQUIRES => {
		'ExtUtils::MakeMaker' => 6.64,	# Minimum version for TEST_REQUIRES
		'Getopt::Long' => 0,
	}, TEST_REQUIRES => $test_requires,
	PREREQ_PM => {
		'Carp' => 0,
		'Class::Autouse' => 0,
		'DBD::SQLite' => 0,	# Locale::Object doesn't declare this prerequisite
		'HTTP::BrowserDetect' => 0,
		'I18N::AcceptLanguage' => 0,
		'JSON::MaybeXS' => '1.004',	# cache serialisation
		'Locale::Codes' => 3.59,	# Silence noisy warn messages in perl 5.28
		'Locale::Language' => 0,
		'Locale::Object' => 0.80,	# Fix for RT#131347
		'Locale::Object::Country' => 0.78,	# Fix for RT#79214
		'LWP::UserAgent::Throttled' => '0.04',	# throttle() takes a hash	# keeps time_zone() within a web service's request limit
		'Log::Abstraction' => 0.33,	# used by Object::Configure for logger conversion
		'Net::Whois::IANA' => 0,
		'Net::Whois::IP' => 0,
		'Object::Configure' => 0.25,	# 0.24 used autodie qw(:all) without requiring IPC::System::Simple
		'Params::Get' => 0.17,	# 0.15 fast-path: unblessed hashref arg returned directly (not stored under default key)
		'Readonly' => 0,
		'Scalar::Util' => 0,
	}, dist => $dist,
	clean => { FILES => 'CGI-Lingua-* t/online.enabled' },
	META_MERGE => {
		'meta-spec' => { version => 2 },
		provides => {
			'CGI::Lingua' => {
				file => 'lib/CGI/Lingua.pm',
				version => ExtUtils::MM_Unix->parse_version('lib/CGI/Lingua.pm'),
			},
		},
		keywords => [ qw(i18n l10n language Accept-Language locale country geolocation CGI) ],
		optional_features => {
			local_geo_databases => {
				description => 'Look up the country from a local database (fastest, no network): a MaxMind GeoIP2 or GeoLite2 .mmdb (read by IP::Geolocation::MMDB or MaxMind::DB::Reader; a City database also gives time zones), IP::Country, Geo::IP (needs a GeoIP.dat) or Geo::IPfree',
				prereqs => { runtime => { recommends => { 'IP::Geolocation::MMDB' => 0, 'MaxMind::DB::Reader' => 0, 'IP::Country' => 0, 'Geo::IP' => 0, 'Geo::IPfree' => 0 } } },
			},
			baidu_subnet_detection => {
				description => 'Detect Baidu crawler IPs that misreport as EU (RT-86809); not available on Windows due to Socket6 build dependency',
				prereqs => { runtime => { recommends => { 'Net::Subnet' => 0 } } },
			},
			precise_ip_validation => {
				description => 'More rigorous IPv6 private-range detection via Data::Validate::IP; not available on Windows because NetAddr::IP (its dep) fails to build there',
				prereqs => { runtime => { recommends => { 'Data::Validate::IP' => 0.25, 'NetAddr::IP' => 0 } } },
			},
			web_lookups => {
				description => 'Look up the country and time zone over the web when no local geo database answers (see geo_providers and timezone_providers); JSON::Parse is needed, LWP::Simple::WithCache for the country, and LWP::Protocol::https for HTTPS services',
				prereqs => { runtime => { recommends => { 'JSON::Parse' => 0, 'LWP::Simple::WithCache' => 0.04, 'LWP::Protocol::https' => 0 } } },
			},
			local_time_zone => {
				description => 'Detect local time zone via DateTime::TimeZone::Local for time_zone() when running non-CGI (CLI); not available on all Windows Perl builds',
				prereqs => { runtime => { recommends => { 'DateTime::TimeZone' => 0 } } },
			},
			lang_parameter => {
				description => 'Let a lang= query parameter choose the language, through the info argument to new()',
				prereqs => { runtime => { recommends => { 'CGI::Info' => 1.14 } } },	# 1.14: lang() via AUTOLOAD
			},
		}, resources => {
			homepage => 'https://metacpan.org/pod/CGI::Lingua',
			repository => {
				type => 'git',
				url => 'https://github.com/nigelhorne/CGI-Lingua.git',
				web => 'https://github.com/nigelhorne/CGI-Lingua',
			}, bugtracker => {
				web => 'https://rt.cpan.org/Public/Dist/Display.html?Name=CGI-Lingua',
				# web => 'https://github.com/nigelhorne/CGI-Lingua/issues',
				mailto => 'bug-CGI-Lingua@rt.cpan.org'
			}
		},
	},
	MIN_PERL_VERSION	=> '5.026'	# Object::Configure and Log::Abstraction need it
);

# Return a description of the first local geo database that CGI::Lingua
# can use, or undef.  Keep the file lists in step with @GEOIP2_MMDB and
# @GEOIP_DAT in lib/CGI/Lingua.pm (the module is not loaded here, because
# its prerequisites may not be installed yet).
sub local_geo_database
{
	my @dirs = ((($^O eq 'MSWin32') ? ('c:/GeoIP') : ()), '/var/lib/GeoIP', '/usr/share/GeoIP', '/usr/local/share/GeoIP');

	foreach my $reader ('IP::Geolocation::MMDB', 'MaxMind::DB::Reader') {
		next unless(have_module($reader));
		foreach my $dir (@dirs) {
			foreach my $db (qw(GeoIP2-City GeoLite2-City GeoIP2-Country GeoLite2-Country)) {
				my $file = "$dir/$db.mmdb";
				if((-f $file) && (-r $file)) {
					return "$reader version " . $reader->VERSION . " and $file";
				}
			}
		}
	}
	if(have_module('IP::Country')) {
		return 'IP::Country version ' . IP::Country->VERSION . ' installed';
	}
	if(have_module('Geo::IP')) {
		my @dat = ((($^O eq 'MSWin32') ? ('c:/GeoIP/GeoIP.dat') : ()), '/usr/share/GeoIP/GeoIP.dat', '/usr/local/share/GeoIP/GeoIP.dat');
		foreach my $file (@dat) {
			if((-f $file) && (-r $file)) {
				return 'Geo::IP version ' . Geo::IP->VERSION . " and $file";
			}
		}
		print "Warning: Can't find your GeoIP.dat file for Geo::IP, disabling that module\n";
	}
	if(have_module('Geo::IPfree')) {
		return 'Geo::IPfree version ' . Geo::IPfree->VERSION . ' installed';
	}
	return;
}

sub have_module
{
	my $module = shift;

	(my $file = "$module.pm") =~ s{::}{/}g;
	return eval { require $file; 1 } ? 1 : 0;
}
