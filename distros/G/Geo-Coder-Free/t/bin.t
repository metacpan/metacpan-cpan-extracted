#!perl -w

# t/bin.t - the programs the website is built from.
#
# bin/testcgibin drives cgi-bin/page.fcgi the way a web server would and prints
# the answer; bin/address_lookup prints its best answer for an address.  Both
# find their answers in an OpenAddresses database, and a real one is most of a
# gigabyte of downloads and hours of preparation, so these tests make their own:
# a small database holding exactly the addresses the scripts ask about, plus the
# small Web::VWF configuration the page needs.
#
# OPENADDR_HOME, CONFIG_DIR, root_dir and the rest of what the page reads from
# the environment are pointed at them, so every run - CI included - exercises
# the scripts end to end (page, geocoder, database, output) with no downloaded
# data and no dependence on what happens to be installed on the machine.
#
# The site runs on Web::VWF: cgi-bin/page.fcgi is a stub, and the pages are
# Web::VWF::Display::* modules in display/.  The query page answers with JSON,
# so what it prints is asserted: the coordinates for an address, for scanned
# text, and the empty object when it is given nothing to look up.  The index and
# meta_data pages render templates that are shipped here, so what those two pages
# print is asserted too: the heading, the form that starts a search, the title
# and description the configuration gives them, and the visitor types the status
# page counts.
#
# Web::VWF has several layers of access control and each is asked to refuse a
# client, made to be the only layer that could: a user agent it blacklists (and
# the same refusal asked with HEAD, which must send no body), an address no
# country can be found for, a country the site blocks, and a query that reads
# like an attack.  The refusal is checked in full - its body is the denial line
# and nothing else, so a blocked attacker learns nothing about the site - and the
# page's log is checked for the reason it recorded.  The same request from an
# ordinary client, which must be answered, is the control for all of them.
#
# Web::VWF does not check the CSRF token for the query page, so only the page that
# issues one (the landing page, which has a form) is asked to.

use strict;

use Test::Needs {
	'Test::Script' => 1.12, 'DBI' => 0, 'DBD::SQLite' => 0, 'Geo::Hash' => 0
};
use Test::Most;

use Cwd qw(abs_path);
use DBI;
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use Geo::Hash;
use Geo::Coder::Free::OpenAddresses;

my $stub = tempdir(CLEANUP => 1);
my $data_dir = File::Spec->catdir($stub, 'openaddresses');
my $conf_dir = File::Spec->catdir($stub, 'conf');
mkdir $data_dir or BAIL_OUT("Cannot create $data_dir: $!");
mkdir $conf_dir or BAIL_OUT("Cannot create $conf_dir: $!");

# ---------------------------------------------------------------------------
# The stub database
#
# One row per address the scripts look up.  The coordinates are the real
# positions of those places, so the assertions below are the values the live
# service produces, and a stub that answered with the wrong position would be
# caught rather than blessed.
# ---------------------------------------------------------------------------

my @lookups = (
	# bin/testcgibin 1, 3, 7 to 12 (3 leaves the country to the client)
	{ query => [ location => 'NASA TIROS RD GREENBELT MD US' ], lat => 38.9917, long => -76.8488 },
	# bin/testcgibin 2 (scantext)
	{ query => [ scantext => 'Washington DC USA' ], lat => 38.8951, long => -77.0100 },
	# bin/address_lookup
	{ query => [ location => 'Fairfield Road, Broadstairs, Kent, UK' ], lat => 51.3607, long => 1.4275 },
);

my $db_file = File::Spec->catfile($data_dir, 'openaddresses.sql');
my $dbh = DBI->connect("dbi:SQLite:dbname=$db_file", '', '', { RaiseError => 1, PrintError => 0 })
	or BAIL_OUT("Cannot create the stub OpenAddresses database $db_file: $DBI::errstr");
$dbh->do('CREATE TABLE openaddresses (md5 TEXT PRIMARY KEY, geohash TEXT)');

# Which keys the stub has to hold is the geocoder's business, not this file's:
# it rewrites a query into several look-up keys (with and without the country,
# upper and mixed case, and so on).  So ask it — point it at the still-empty
# database with a recorder standing in for the column look-up, and keep every
# key it asks for.
{
	my $recorder;
	no warnings 'once', 'redefine';
	*Geo::Coder::Free::DB::openaddresses::geohash = sub {
		my ($self, %param) = @_;
		push @{$recorder}, $param{'md5'};
		return;
	};

	my $geohash = Geo::Hash->new();
	my $insert = $dbh->prepare('INSERT INTO openaddresses (md5, geohash) VALUES (?, ?)');
	for my $lookup (@lookups) {
		my @keys;
		$recorder = \@keys;
		Geo::Coder::Free::OpenAddresses->new(openaddr => $data_dir)->geocode(@{$lookup->{'query'}});
		my %seen;
		$insert->execute($_, $geohash->encode($lookup->{'lat'}, $lookup->{'long'}))
			for grep { !$seen{$_}++ } @keys;
	}
	$insert->finish();
}

my $rows = $dbh->selectrow_array('SELECT COUNT(*) FROM openaddresses');
ok($rows > 0, "the stub database holds $rows keys for the addresses the scripts look up");

# ---------------------------------------------------------------------------
# The stub configuration
#
# Web::VWF reads CONFIG_DIR, and nothing else when it is set.  The stub names the
# stub database (an environment variable of the same name as a top-level key
# overrides that key, so OPENADDR_HOME is set below as well), says where the
# pages are, and gives the page a CSRF secret, which it otherwise warns about.
# The secret is a fixture value, not a deployment credential, and nothing here
# leaves the temporary directory.
#
# The index page renders its title and description from the configuration, so
# the stub is given ones of this test's choosing and the assertions read them
# back off the rendered page: a page that stopped using what it was configured
# with would fail here rather than quietly render the shipped defaults.
# ---------------------------------------------------------------------------

my $site_title = 'Free Geocoder (test)';
my $index_title = 'Stub Index Title';
my $index_description = 'A stub page description';

my $cache_dir = File::Spec->catdir($stub, 'cache');
mkdir $cache_dir or BAIL_OUT("Cannot create $cache_dir: $!");

my $log_dir = File::Spec->catdir($stub, 'log');
mkdir $log_dir or BAIL_OUT("Cannot create $log_dir: $!");
my $log_file = File::Spec->catfile($log_dir, 'vwf.log');

# The pages are in the checkout's display/, which Web::VWF finds relative to
# cgi-bin/.
my $display_dir = File::Spec->catdir(abs_path('cgi-bin'), File::Spec->updir(), 'display');

my $conf_file = File::Spec->catfile($conf_dir, 'default');
open(my $conf_fh, '>', $conf_file) or BAIL_OUT("Cannot write $conf_file: $!");
print $conf_fh "OPENADDR_HOME: $data_dir\n",
	"memory_cache: driver=Memory, global=1\n",
	"disc_cache: driver=File, root_dir=$cache_dir\n",
	"vwflog: $log_file\n",
	"display:\n",
	"  directory: $display_dir\n",
	"security:\n",
	"  csrf:\n",
	"    secret: ", ('a1' x 32), "\n",
	"SiteTitle: $site_title\n",
	"title: $index_title\n",
	"description: $index_description\n";
close $conf_fh;

# ---------------------------------------------------------------------------
# The stub VWF log
#
# The meta_data page counts the log the server keeps, one figure per visitor
# type.  The page is pointed at a log of this test's own making, so the figures
# it renders are the rows written below rather than whatever the machine's log
# happens to hold.  The rows carry the domain the page will be asked about
# (SERVER_NAME below), since the page counts only its own domain's entries, and
# follow the column order the server writes.  The file is written by
# write_log(), at the moment the assertions need it: a page records the visit it
# served, so the log the status page is asked to count is written after the
# landing page has been served, and its rows are exactly the ones the assertions
# name.
# ---------------------------------------------------------------------------

# The address most tests ask from: in the US.  The page is told the client's
# country (as a CDN does) wherever the test is not about placing the client.
my $us_ip = '108.44.193.70';

# The address the access-control test asks from: private, so no country can be
# looked up for it and the ACL refuses the client.  bin/testcgibin asks test 10
# from it.
my $unplaceable_ip = '10.0.0.1';

# The country the blocked-country test arrives from, passed the way a web server
# or CDN passes it to the page, and one of the countries the site blocks by
# default.
my $blocked_country = 'RU';

# The last log row matching a pattern, as the page wrote it, or undef when the
# page wrote none.  The reason a row carries is what tells which layer of the
# page's access control turned a client away; nothing written before these runs
# carries the one they look for, so the row is this request's.
sub _logged_row
{
	my ($pattern) = @_;

	open(my $log_fh, '<', $log_file) or return;

	my @rows = grep { /$pattern/ } <$log_fh>;
	close $log_fh;

	return $rows[-1];
}

# A root directory of its own for one test.  The page roots the file caches it
# keeps - the country it remembers for a visitor, the output it saves for a day
# - at root_dir, and looks for its templates there as well, so a fresh root is
# given a link to the templates this distribution ships.  Nothing written here
# outlives the run.
sub private_root
{
	my ($name) = @_;

	my $dir = File::Spec->catdir($stub, $name);
	make_path($dir);
	symlink(abs_path('templates'), File::Spec->catdir($dir, 'templates'))
		or BAIL_OUT("Cannot link the templates into $dir: $!");

	return $dir;
}

# Nothing but the one warning Web::VWF gives when the optional CGI::Alert (which
# mails errors to the webmaster) isn't installed, as on a bare CI image, may reach
# stderr.  Any other line is an error.
sub page_stderr_ok
{
	my ($name) = @_;

	script_stderr_unlike(qr/^(?![^\n]*CGI::Alert is not installed)[ \t]*\S/m, $name);

	return;
}

# Give the next request a root and file caches of its own.
sub fresh_site
{
	my ($name) = @_;

	my $cache = File::Spec->catdir($stub, "cache-$name");
	make_path($cache);
	$ENV{'CACHEDIR'} = $cache;
	$ENV{'root_dir'} = private_root($name);

	return;
}

# The end of the log, for the diagnosis when a row that should be there is not.
sub _log_tail
{
	open(my $log_fh, '<', $log_file) or return "\n\t$log_file cannot be read: $!\n";

	my @rows = <$log_fh>;
	close $log_fh;

	my @tail = @rows > 5 ? @rows[-5 .. -1] : @rows;

	return "\n\tlast rows of $log_file:\n\t" . join("\t", @tail) . "\n";
}

# The domain the pages are asked about, and the one the stub log is written for:
# Web::VWF takes it from SERVER_NAME, without the "www.".
my $domain_name = 'example.com';

# A log of the test's own making: two web visits, one mobile, three search
# engines and no robots.  What the status page makes of them is asserted below.
my %log_entries = (web => 2, mobile => 1, search => 3, robot => 0);

sub write_log
{
	open(my $log_fh, '>', $log_file) or BAIL_OUT("Cannot write $log_file: $!");
	print $log_fh join(',', map { qq("$_") } qw(domain_name time IP country type language http_code template args messages error duration_ms)), "\n";
	foreach my $type(sort keys %log_entries) {
		for my $entry(1 .. $log_entries{$type}) {
			print $log_fh join(',', qq("$domain_name"), qq("2026-01-01 00:00:0$entry"), '"127.0.0.1"', '"gb"',
				qq("$type"), '"English"', 200, '""', '""', '""', '""', 25), "\n";
		}
	}
	close $log_fh;
}

# The answers checked below must come from the stub, so the tests do not use
# anyone else's data: the same assertions then hold on a machine with an
# OpenStreetMap or WhosOnFirst download and on one with neither.  Nor may a
# setting in the developer's shell or home directory reach the page: Web::VWF
# reads CONFIG_DIR and nothing else when it is set, and the cache directory
# comes from the environment before the configuration.
delete @ENV{qw(OSM_HOME WHOSONFIRST_HOME DR5HN_HOME NO_CACHE CACHE_DIR CONFIG_FILE LANG LANGUAGE HTTP_ACCEPT_LANGUAGE)};
local $ENV{'OPENADDR_HOME'} = $data_dir;
local $ENV{'CONFIG_DIR'} = $conf_dir;
local $ENV{'CACHEDIR'} = $cache_dir;
local $ENV{'LC_ALL'} = 'C';

# Every run logs the visit it served, and every log it writes is written here,
# so the pages that count the log and the tests that read it back are looking at
# the same file - and no run writes an access log outside the temporary
# directory.
local $ENV{'LOGDIR'} = $log_dir;

# The server's temporary directory, and home, so that what the page keeps between
# requests is this run's rather than the machine's, and so that a configuration
# of the developer's in ~/lib/conf cannot reach it.
local $ENV{'TMPDIR'} = $stub;
local $ENV{'HOME'} = $stub;

Test::Script->import();

script_compiles('bin/testcgibin');
script_compiles('bin/address_lookup');

# A street address, found through the stub rather than an OSM download.  This
# needs no web framework, so it is asked whether or not the website's modules
# are installed.
if($ENV{'AUTHOR_TESTING'}) {
	script_runs(['bin/address_lookup', 'Fairfield Road,', 'Broadstairs,', ' Kent,', ' UK']);
	script_stdout_like(qr/51\.3/, 'address_lookup: the Broadstairs address prints the stub latitude');
	script_stderr_is('', 'address_lookup: no error output');

	# -d asks for debugging with a module that is only recommended; the program
	# answers either way.
	script_runs(['bin/address_lookup', '-d', 'Fairfield Road,', 'Broadstairs,', ' Kent,', ' UK']);
	script_stdout_like(qr/51\.3/, 'address_lookup -d: the address is still found');
}

# The rest runs the website, which needs Web::VWF (looked for, not loaded: loading
# it here would start its own machinery in the test).  It is an optional
# prerequisite (the "website" feature in Makefile.PL), so without it the
# website's tests are not run.
if(!$ENV{'AUTHOR_TESTING'}) {
	diag('Author tests not required for installation');
} elsif(!grep { -f File::Spec->catfile($_, 'Web', 'VWF.pm') } @INC) {
	diag('Web::VWF is not installed: the website is not tested');
} else {
	# Every page asked below is rooted in this run's own directory rather than in
	# the checkout: what the page saves as it runs then belongs to the run that
	# made it and is deleted with it, and a run leaves nothing behind for the
	# manifest to trip over.
	local $ENV{'root_dir'} = private_root('root');

	# Test 1 looks a US postal address up in the stub.
	script_runs(['bin/testcgibin', 1]);
	script_stdout_like(qr/"longitude":-76\.84/, 'test 1: the Greenbelt address prints the stub longitude');
	script_stdout_like(qr/"latitude":38\.99/, 'test 1: and the stub latitude');
	script_stdout_like(qr/^Status: 200 OK\r?$/m, 'test 1: with a 200');
	page_stderr_ok('test 1: no error output');

	# Test 2 scans free text for place names.
	script_runs(['bin/testcgibin', 2]);
	script_stdout_like(qr/"longitude":-77\.01/, 'test 2: the scanned text finds Washington DC in the stub');
	page_stderr_ok('test 2: no error output');

	# Test 3 leaves the country out of the address, and the page puts the
	# client's in.
	script_runs(['bin/testcgibin', 3]);
	script_stdout_like(qr/"longitude":-76\.84/, 'test 3: the address resolves without a country of its own');
	page_stderr_ok('test 3: no error output');

	# Test 4 gives the query page nothing to look up.
	script_runs(['bin/testcgibin', 4]);
	script_stdout_like(qr/^\{\}\s*\z/m, 'test 4: nothing to look up gives the empty object');
	script_stdout_unlike(qr/latitude/, 'test 4: and no position');
	page_stderr_ok('test 4: no error output');

	# The two remaining pages are rendered from templates this distribution
	# ships, so their output is the page and can be asserted as such.
	# Test 5 is the landing page: the title and description it was configured
	# with, and the form that sends a visitor to the query page.
	script_runs(['bin/testcgibin', 5]);
	script_stdout_like(qr/<title>\s*\Q$index_title\E\s*<\/title>/,
		"index: the page renders the title the configuration gives it ($index_title)");
	script_stdout_like(qr/<meta name="description" content="\Q$index_description\E"\s*\/>/,
		'index: and the description it was configured with');
	script_stdout_like(qr/<h1>Free Geo-Coding Website - alpha test<\/h1>/,
		'index: the landing page heading is rendered');
	script_stdout_like(qr/<form method="post" action="\/cgi-bin\/page\.fcgi\?page=query"/,
		'index: the search form posts to the query page');
	script_stdout_like(qr/<input name="q" type="search"/,
		'index: and carries the location field it searches for');
	# A page with a form is sent with a CSRF cookie, which Web::VWF signs with
	# the secret in the configuration.
	script_stdout_like(qr/^Set-Cookie: csrf_token=[0-9]+:[0-9a-f]+:[0-9a-f]+;/m,
		'index: the form comes with a CSRF token cookie');
	page_stderr_ok('index: no error output');

	# The landing page has just been served, and serving it recorded a visit in
	# the log.  Write the log now, whole, so that the status page counts the rows
	# named here and not that visit as well.
	write_log();

	# Test 6 is the server's status page: the site title it was configured with,
	# the domain it was asked about, and the visitor types it counted in the stub
	# log - two web, one mobile, three search engines and no robots.
	script_runs(['bin/testcgibin', 6]);
	script_stdout_like(qr/<title>\Q$site_title\E: Meta Data<\/title>/,
		"meta_data: the page renders the configured site title ($site_title)");
	script_stdout_like(qr/<h1>\Q$site_title\E: Meta Data<\/h1>/,
		'meta_data: and as its heading');
	script_stdout_like(qr/domain_name: \Q$domain_name\E<br>/,
		'meta_data: it reports the domain it was asked about');
	script_stdout_like(qr/<h2>Lingua<\/h2>/,
		'meta_data: the visitor\'s language is reported');
	script_stdout_like(qr/<script src="https:\/\/cdn\.canvasjs\.com\/canvasjs\.min\.js"><\/script>/,
		'meta_data: the chart of visitor types is rendered');
	script_stdout_like(
		qr/dataPoints: \[\s*\{y: 2, label: "web"\},\s*\{y: 1, label: "mobile"\},\s*\{y: 3, label: "search"\},\s*\{y: 0, label: "robot"\},/,
		'the chart holds the counts from the stub log: 2 web, 1 mobile, 3 search, 0 robots');
	page_stderr_ok('meta_data: no error output');

	# Tests 7 and 8 are the two answers the same client gets, and the only
	# difference between them is the user agent it sends: 7 sends one that
	# Web::VWF::Allow blacklists, 8 sends a browser's.  Neither asks anything the
	# site would refuse to answer.  Each is asked with a root and a cache of its
	# own: the page serves the output it has saved for a URL before it applies
	# its access control, so one request's answer left in a cache would stand in
	# for the refusal the next is being asked for.

	# Test 7 is the blacklisted client: a 403, the block page, and no answer.
	fresh_site('test7');
	script_runs(['bin/testcgibin', 7]);
	script_stdout_like(qr/^Status: 403 Forbidden$/m, 'blocked: the page answers 403');
	# The block page spells its own header Content-type, where a rendered page
	# sends Content-Type: asserting the block page's spelling is what tells the
	# two answers apart rather than a typo in the pattern.
	script_stdout_like(qr/^Content-type: text\/plain$/m,
		'blocked: and sends the plain-text block page, not the rendered page');
	script_stdout_like(qr/^Access Denied$/m, 'blocked: which says the client is denied');
	script_stdout_unlike(qr/-76\.84/, 'blocked: the answer is not given away');

	# The block page is written by the page itself, not rendered from a template:
	# a blocked attacker must receive no information about the site's structure.
	# The whole answer is therefore pinned here to those three headers and the one
	# denial line - nothing may be added to it - and the answer is then held to
	# naming no page, link, markup or site title.
	script_stdout_is("Status: 403 Forbidden\nContent-type: text/plain\nPragma: no-cache\n\nAccess Denied\n",
		'blocked: the answer is the denial line and no more');
	script_stdout_unlike(
		qr{/cgi-bin/|page=|<html|<title|href=|\Q$site_title\E|\b(?:index|query|meta_data)\b},
		'blocked: the block page names no page, link, markup or site title');

	# The refusal is recorded, so an operator can see who was turned away and
	# why.  The reason is one only this layer produces: a client refused by
	# CGI::ACL, or for its country, or by the SQL-injection check, is logged with
	# a different one, so the row below is the user-agent blacklist answering and
	# not something else in the stack.
	my $blocked = _logged_row(qr/ is blacklisted/);
	ok(defined($blocked), 'blocked: the denial is recorded in the log with its reason')
		or diag(_log_tail());
	like($blocked, qr/,403,/, 'blocked: the record carries the status the client was given')
		or diag("\n\t" . (defined($blocked) ? $blocked : 'no such row') . "\n");
	like($blocked, qr/"\Q$us_ip\E"/, 'blocked: and the address that was refused');

	# Test 9 is test 7's refusal asked with HEAD.  RFC 7231 section 4.3.2 says the
	# answer is what the headers would be and no body: the status and content type
	# must be sent, and nothing at all may follow the blank line that ends the
	# headers - not merely without the denial line, but without a body of any kind.
	fresh_site('test9');
	script_runs(['bin/testcgibin', 9]);
	script_stdout_is("Status: 403 Forbidden\nContent-type: text/plain\nPragma: no-cache\n\n",
		'blocked HEAD: the headers are sent and the response ends there');
	script_stdout_unlike(qr/Access Denied/,
		'blocked HEAD: the denial line a GET would carry is not sent as a body');

	# Test 8 is the same client allowed through: the position it asked for, and no
	# block page.
	fresh_site('test8');
	script_runs(['bin/testcgibin', 8]);
	script_stdout_like(qr/-76\.84/, 'allowed: the client is served the answer');
	script_stdout_unlike(qr/^Access Denied$/m, 'allowed: no block page is sent');
	script_stdout_unlike(qr/^Status: 403/m, 'allowed: and no 403');

	# Test 10 is CGI::ACL refusing an address: it cannot be placed in a country,
	# and the ACL denies what it cannot place.  Everything else about the request
	# is test 8's, so the address is the only thing the client can be refused for.
	# The reason the log records is the one only this layer writes, and the
	# country column beside it shows the address went unplaced.
	fresh_site('test10');
	script_runs(['bin/testcgibin', 10]);
	script_stdout_like(qr/^Status: 403 Forbidden$/m, 'ACL: the page refuses the client');
	script_stdout_like(qr/^Access Denied$/m, 'ACL: with the block page');
	script_stdout_unlike(qr/-76\.84/, 'ACL: and the address is not answered');

	my $acl_refusal = _logged_row(qr/Denied by CGI::ACL/);
	ok(defined($acl_refusal), 'ACL: the refusal is recorded against the layer that made it')
		or diag(_log_tail());
	like($acl_refusal, qr/"\Q$unplaceable_ip\E"/, 'ACL: against the address it was made for');
	like($acl_refusal, qr/,"unknown",/, 'ACL: and the address is recorded as one no country was found for');
	like($acl_refusal, qr/,403,/, 'ACL: with the status the client was given');

	# Test 11 is a blocked country.  It comes from the address the site trusts,
	# so the refusal is the country list's, and the country arrives the way a web
	# server or CDN passes it.
	fresh_site('test11');
	script_runs(['bin/testcgibin', 11]);
	script_stdout_like(qr/^Status: 403 Forbidden$/m, 'blocked country: the page refuses the client');
	script_stdout_like(qr/^Access Denied$/m, 'blocked country: with the block page');
	script_stdout_unlike(qr/-76\.84/, 'blocked country: and the address it trusts is not answered either');

	my $country_refusal = _logged_row(qr/"\Q$us_ip\E","\L$blocked_country\E",/);
	ok(defined($country_refusal), 'blocked country: the refusal is recorded against the country')
		or diag(_log_tail());
	like($country_refusal, qr/,403,/, 'blocked country: with the status the client was given');

	# Test 12 is a query that reads like an attack.  It asks test 8's question,
	# from test 8's address, with test 8's user agent, but its wording looks like a
	# SQL injection attempt, so the page adds the address to the blacklist it keeps
	# in the process and refuses it.  The reason the log records is the one only
	# that layer writes, and the 403 is the block page the other refusals get.
	fresh_site('test12');
	script_runs(['bin/testcgibin', 12]);
	script_stdout_like(qr/^Status: 403 Forbidden$/m, 'blacklisted IP: the page refuses the client');
	script_stdout_like(qr/^Access Denied$/m, 'blacklisted IP: with the block page');
	script_stdout_unlike(qr/-76\.84/, 'blacklisted IP: and the address is not answered');

	my $injection_refusal = _logged_row(qr/Blacklisted for attempting to break in/);
	ok(defined($injection_refusal), 'blacklisted IP: the refusal is recorded against the layer that made it')
		or diag(_log_tail());
	like($injection_refusal, qr/"\Q$us_ip\E"/, 'blacklisted IP: against the address it was made for');
	like($injection_refusal, qr/,403,/, 'blacklisted IP: with the status the client was given');
}

done_testing();
