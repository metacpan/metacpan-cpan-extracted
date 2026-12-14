#!perl -Tw

use strict;
use warnings;
use Test::More tests => 56;
use Test::Needs 'CHI';
use Test::NoWarnings;

# Windows installations often lack the database that Locale::Object needs
my $HAS_DB = eval {
	require Locale::Object::DB;
	Locale::Object::DB->new()->lookup(table => 'country', result_column => 'name', search_column => 'code_alpha2', value => 'gb');
	1;
};

BEGIN {
	use_ok('CGI::Lingua');
}

USGB: {
	# Stop I18N::LangTags::Detect from detecting something
	delete $ENV{'LANGUAGE'};
	delete $ENV{'LC_ALL'};
	delete $ENV{'LC_MESSAGES'};
	delete $ENV{'LANG'};
	delete $ENV{'REMOTE_ADDR'};
	if($^O eq 'MSWin32') {
		$ENV{'IGNORE_WIN32_LOCALE'} = 1;
	}

	my $cache = CHI->new(driver => 'Memory', global => 1);
	$ENV{'HTTP_ACCEPT_LANGUAGE'} = 'en-GB,en-US;q=0.8,en;q=0.6';
	$ENV{'REMOTE_ADDR'} = '95.147.222.177';
	my $l = new_ok('CGI::Lingua' => [
		supported => ['en-gb', 'da', 'fr', 'nl', 'de', 'it', 'cy', 'pt', 'pl', 'ja'],
		cache => $cache
	]);
	ok(defined $l);
	ok($l->isa('CGI::Lingua'));
	SKIP: {
		skip 'Test requires Internet access', 2 unless(-e 't/online.enabled');
		ok($l->country() eq 'gb');
		SKIP: {
			skip 'Locale::Object database absent', 1 unless $HAS_DB;
			ok($l->locale()->code_alpha2() eq 'gb');
		}
	}
	ok(defined($l->requested_language()));
	cmp_ok($l->requested_language(), 'eq', 'English (United Kingdom)');
	ok($l->language() eq 'English');
	ok($l->sublanguage() eq 'United Kingdom');
	ok($l->sublanguage_code_alpha2() eq 'gb');

	$ENV{'HTTP_ACCEPT_LANGUAGE'} = 'en-GB';
	$l = new_ok('CGI::Lingua' => [
		supported => ['en-gb', 'da', 'fr', 'nl', 'de', 'it', 'cy', 'pt', 'pl', 'ja'],
		cache => $cache
	]);
	ok(defined $l);
	ok($l->isa('CGI::Lingua'));
	SKIP: {
		skip 'Test requires Internet access', 2 unless(-e 't/online.enabled');
		ok($l->country() eq 'gb');
		SKIP: {
			skip 'Locale::Object database absent', 1 unless $HAS_DB;
			ok($l->locale()->code_alpha2() eq 'gb');
		}
	}
	ok(defined($l->requested_language()));
	ok($l->requested_language() eq 'English (United Kingdom)');
	ok($l->language() eq 'English');
	ok($l->sublanguage() eq 'United Kingdom');

	$ENV{'HTTP_ACCEPT_LANGUAGE'} = 'en-US';
	$l = new_ok('CGI::Lingua' => [
		supported => ['en-us', 'da', 'fr', 'nl', 'de', 'it', 'cy', 'pt', 'pl', 'ja'],
		cache => $cache
	]);
	ok(defined $l);
	ok($l->isa('CGI::Lingua'));
	SKIP: {
		skip 'Test requires Internet access', 2 unless(-e 't/online.enabled');
		ok($l->country() eq 'gb');
		SKIP: {
			skip 'Locale::Object database absent', 1 unless $HAS_DB;
			ok($l->locale()->code_alpha2() eq 'gb');
		}
	}
	ok($l->sublanguage_code_alpha2() eq 'us');
	ok(defined($l->requested_language()));
	ok($l->requested_language() eq 'English (United States)');
	ok($l->name() eq 'English');
	ok($l->sublanguage() eq 'United States');

	$ENV{'HTTP_ACCEPT_LANGUAGE'} = 'en';
	$l = new_ok('CGI::Lingua' => [
		supported => ['en-gb', 'da', 'fr', 'nl', 'de', 'it', 'cy', 'pt', 'pl', 'ja'],
		cache => $cache
	]);
	ok(defined $l);
	ok($l->isa('CGI::Lingua'));
	SKIP: {
		skip 'Test requires Internet access', 2 unless(-e 't/online.enabled');
		ok($l->country() eq 'gb');
		SKIP: {
			skip 'Locale::Object database absent', 1 unless $HAS_DB;
			ok($l->locale()->code_alpha2() eq 'gb');
		}
	}
	ok(defined($l->requested_language()));
	ok($l->requested_language() eq 'English (United Kingdom)');
	ok($l->language() eq 'English');
	ok($l->sublanguage() eq 'United Kingdom');

	$l = new_ok('CGI::Lingua' => [
		supported => ['en', 'da', 'fr', 'nl', 'de', 'it', 'cy', 'pt', 'pl', 'ja'],
		cache => $cache
	]);
	SKIP: {
		skip 'Test requires Internet access', 2 unless(-e 't/online.enabled');
		ok($l->country() eq 'gb');
		SKIP: {
			skip 'Locale::Object database absent', 1 unless $HAS_DB;
			ok($l->locale()->code_alpha2() eq 'gb');
		}
	}
	ok(defined($l->requested_language()));
	cmp_ok($l->requested_language(), 'eq', 'English', 'Requested language is English');
	cmp_ok($l->language(), 'eq', 'English', 'Language is English');
	ok(!defined($l->sublanguage()));

	# We want US English, but only British English is served, return English
	# but with no sublanguage support
	$ENV{'HTTP_ACCEPT_LANGUAGE'} = 'en-us';
	undef $l;	# Try to force a DESTROY to test object caching
	$l = new_ok('CGI::Lingua' => [
		supported => ['en-gb'],
		cache => $cache
	]);
	ok(defined $l);
	isa_ok($l, 'CGI::Lingua');
	SKIP: {
		skip 'Test requires Internet access', 2 unless(-e 't/online.enabled');
		ok($l->country() eq 'gb');
		SKIP: {
			skip 'Locale::Object database absent', 1 unless $HAS_DB;
			ok($l->locale()->code_alpha2() eq 'gb');
		}
	}
	ok(defined($l->requested_language()));
	ok($l->requested_language() eq 'English (United States)');
	ok($l->preferred_language() eq 'English');
	ok(!defined($l->sublanguage()));
}
