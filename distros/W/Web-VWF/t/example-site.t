#!/usr/bin/env perl

# Renders the example site from the command line, as CLAUDE.md describes.  It
# runs from a copy in a temporary directory: root_dir in the environment wins
# over every cache directory, so running it in place would leave Berkeley DB
# files in example/.

use strict;
use warnings;

use Test::Most;

use File::Spec;
use File::Copy ();
use File::Path ();
use File::Temp qw(tempdir);
use FindBin qw($Bin);

BEGIN {
	plan skip_all => 'needs File::Copy::Recursive' unless(eval { require File::Copy::Recursive; 1 });
}

my $root = File::Spec->catdir($Bin, File::Spec->updir());
my $site = File::Spec->catdir(tempdir(CLEANUP => 1), 'example');
File::Copy::Recursive::dircopy(File::Spec->catdir($root, 'example'), $site) or plan skip_all => "Cannot copy the example: $!";

# The example's configuration, as XML text, without its comments.
#
# A test that edits the configuration reads the file, changes it and writes it
# back, and every such edit moves the comments that come after it.
# Config::Abstraction hands the XML to XML::Simple, and when XML::SAX has only
# its pure-Perl parser (XML::SAX::PurePerl, as on the CPAN Testers OpenBSD
# smoker that reported 0.005.0) that parser fails with "End of data seen while
# looking for close comment marker" for some offsets of a comment, though the
# file is valid XML and XML::LibXML and xmllint accept it.  Whether a test hit
# it then depended on the length of a temporary directory name.  Leaving the
# comments out stops the tests depending on that, and they are not what the
# tests look at.  This is a bug in XML::SAX::PurePerl, not in the configuration.
sub conf_without_comments
{
	my $conf = shift;

	open(my $in, '<', $conf) or die "$conf: $!";
	my $xml = do { local $/; <$in> };
	close($in);
	$xml =~ s/<!--.*?-->//gs;
	return $xml;
}

sub render
{
	my @args = @_;

	local $ENV{'CONFIG_DIR'} = File::Spec->catdir($site, 'conf');
	local $ENV{'root_dir'} = $site;
	local $ENV{'LANG'} = 'en_GB.UTF-8';
	delete @ENV{qw(REMOTE_ADDR REQUEST_METHOD QUERY_STRING)};

	my $lib = File::Spec->catdir($root, 'lib');
	my $script = File::Spec->catfile($site, 'cgi-bin', 'page.fcgi');

	open(my $fh, '-|', $^X, "-I$lib", $script, @args) or return '';
	local $/;
	my $output = <$fh>;
	close($fh);

	return $output // '';
}

like(render('page=index'), qr/^Status: 200 OK/m, 'page=index is 200');
my $meta_data = render('page=meta_data');
like($meta_data, qr/^Status: 200 OK/m, 'page=meta_data is 200');
# The access log is read through a handle that must not take <data> for its rows
unlike($meta_data, qr/Where did the data come from/, 'page=meta_data reads the access log');
like(render('page=states'), qr/^Status: 200 OK/m, 'page=states is 200');
like(render('page=states'), qr{<td>NY</td><td>N\.Y\.</td><td>New York</td>}, 'page=states lists New York');
is(scalar(() = render('page=states') =~ /<tr><td>/g), 50, 'page=states lists all 50 states');
like(render(), qr/^Status: 300 Multiple Choices/m, 'no page is 300');
like(render(), qr{page=states - Displays information about the U\.S\. states}, 'the 300 describes each page');
like(render('page=nosuch'), qr/^Status: 404 Not Found/m, 'an unknown page is 404');

# A page that reads a flat file with Web::VWF::Display::table
my $planets = render('page=planets');
like($planets, qr{<td>3</td><td>Earth</td><td>Terrestrial</td>}, 'page=planets lists Earth');
is(scalar(() = $planets =~ /<tr><td>/g), 8, 'page=planets lists all 8 planets');
like(render('page=table'), qr/^Status: 404 Not Found/m, 'the table helper is not a page');

# A <directory> in the configuration is where a page's module is loaded from:
# move the states page out of example/lib and name where it went
{
	my $moved = File::Spec->catdir(tempdir(CLEANUP => 1), 'pages');
	my $from = File::Spec->catfile($site, 'lib', 'Web', 'VWF', 'Display', 'states.pm');
	File::Path::make_path($moved);
	File::Copy::move($from, File::Spec->catfile($moved, 'states.pm')) or die "Cannot move $from: $!";

	like(render('page=states'), qr/^Status: 404 Not Found/m, 'states is 404 when its module is not where it is looked for');

	my $conf = File::Spec->catfile($site, 'conf', 'default');
	my $xml = conf_without_comments($conf);
	$xml =~ s{(<name>states</name>)}{$1<directory>$moved</directory>} or die 'no states page in the configuration';
	open(my $out, '>', $conf) or die "$conf: $!";
	print $out $xml;
	close($out);

	like(render('page=states'), qr/^Status: 200 OK/m, 'a page with its own <directory> loads from there');
}

# The same for a data module: move Web::VWF::Data::states out of example/data and
# name where it went in its <driver>.  A fresh copy of the site, as the one
# above has had its states page moved already.
{
	my $site2 = File::Spec->catdir(tempdir(CLEANUP => 1), 'example');
	File::Copy::Recursive::dircopy(File::Spec->catdir($root, 'example'), $site2) or die "Cannot copy the example: $!";
	$site = $site2;

	my $moved = File::Spec->catdir(tempdir(CLEANUP => 1), 'data-modules');
	my $from = File::Spec->catfile($site, 'data', 'states.pm');
	File::Path::make_path($moved);
	File::Copy::move($from, File::Spec->catfile($moved, 'states.pm')) or die "Cannot move $from: $!";

	unlike(render('page=states'), qr/<td>NY<\/td>/, 'states has no data when its module is not where it is looked for');

	my $conf = File::Spec->catfile($site, 'conf', 'default');
	my $xml = conf_without_comments($conf);
	$xml =~ s{(<name>states</name>)(\s*<description>List)}{$1<directory>$moved</directory>$2} or die 'no states driver in the configuration';
	open(my $out, '>', $conf) or die "$conf: $!";
	print $out $xml;
	close($out);

	like(render('page=states'), qr{<td>NY</td><td>N\.Y\.</td><td>New York</td>}, 'a driver with its own <directory> loads from there');
}

# The 0.003 way of declaring a driver, <databases><database>, is not read any
# more: say so, and keep serving.  A fresh copy of the site again.
{
	my $site3 = File::Spec->catdir(tempdir(CLEANUP => 1), 'example');
	File::Copy::Recursive::dircopy(File::Spec->catdir($root, 'example'), $site3) or die "Cannot copy the example: $!";
	$site = $site3;

	my $conf = File::Spec->catfile($site, 'conf', 'default');
	my $xml = conf_without_comments($conf);
	$xml =~ s{(</databases>)}{<database><name>states</name></database>$1} or die 'no <databases> in the configuration';
	open(my $out, '>', $conf) or die "$conf: $!";
	print $out $xml;
	close($out);

	my $output = render('page=index');
	like($output, qr/^Status: 200 OK/m, 'the old <databases><database> does not stop the site');
	like($output, qr/<databases><database> is no longer read: declare each driver as <data><driver>/, 'but it is reported');
	like(render('page=states'), qr/<td>NY<\/td>/, 'the drivers <data> declares are still loaded');
}

# A site that has only just been set up: no access log yet, and no data files.
# The log goes somewhere of its own, so that nothing has written it before.  The
# command line always says "Status: 200 OK" in its debug output, so the failures
# are looked for by what they say.
{
	my $dir = tempdir(CLEANUP => 1);
	$site = File::Spec->catdir($dir, 'example');
	File::Copy::Recursive::dircopy(File::Spec->catdir($root, 'example'), $site) or die "Cannot copy the example: $!";
	File::Path::remove_tree(File::Spec->catdir($site, 'databases'));
	my $log = File::Spec->catfile($dir, 'new.log');

	my $conf = File::Spec->catfile($site, 'conf', 'default');
	open(my $out, '>', $conf) or die "$conf: $!";
	print $out '<?xml version="1.0"?><config>',
		"<vwflog>$log</vwflog>",
		'<display><page><name>index</name></page><page><name>meta_data</name></page></display>',
		'<memory_cache><driver>Null</driver></memory_cache>',
		'<disc_cache><driver>Null</driver></disc_cache>',
		'</config>';
	close($out);

	my $first = render('page=meta_data');
	unlike($first, qr/Can't find a file|Software error|Access Denied/, 'meta_data works as the first request ever');
	like($first, qr{<h2>Server Metrics</h2>}, 'and renders its page');
	like($first, qr/No requests logged yet/, 'saying that nothing is logged');

	# One header, however many requests have been made
	render('page=meta_data');
	open(my $in, '<', $log) or die "$log: $!";
	my @lines = <$in>;
	close($in);
	is(scalar(grep { /\A"domain_name"/ } @lines), 1, 'the log has one header');
	is(scalar(@lines), 3, 'and a line for each request');

	my $index = render('page=index');
	unlike($index, qr/Missing 'index' handle|Software error|Access Denied/, 'page=index works without a database');
	like($index, qr{<title>VWF example site</title>}, 'and renders its page');

	# A databases directory with no index.csv in it
	mkdir(File::Spec->catdir($site, 'databases')) or die "mkdir: $!";
	$index = render('page=index');
	unlike($index, qr/Software error|Access Denied|Can't find a file called 'index'/, 'page=index works without index.csv');
	like($index, qr{<title>VWF example site</title>}, 'and renders its page');
}

# config_directory set at run time is where a request's configuration is found:
# move the site's configuration somewhere that nothing else would look
{
	my $dir = tempdir(CLEANUP => 1);
	$site = File::Spec->catdir($dir, 'example');
	File::Copy::Recursive::dircopy(File::Spec->catdir($root, 'example'), $site) or die "Cannot copy the example: $!";
	File::Path::remove_tree(File::Spec->catdir($site, 'conf'));
	my $elsewhere = File::Spec->catdir($dir, 'elsewhere');
	mkdir($elsewhere) or die "mkdir: $!";

	my $conf = File::Spec->catfile($elsewhere, 'default');
	open(my $out, '>', $conf) or die "$conf: $!";
	print $out '<?xml version="1.0"?><config>',
		'<vwflog>', File::Spec->catfile($dir, 'vwf.log'), '</vwflog>',
		'<display><page><name>index</name><description>Found elsewhere</description></page></display>',
		'<memory_cache><driver>Null</driver></memory_cache>',
		'<disc_cache><driver>Null</driver></disc_cache>',
		'</config>';
	close($out);

	local $ENV{'Web__VWF__config_directory'} = $elsewhere;
	local $ENV{'HOME'} = $dir;	# no ~/lib/conf to mix in
	local $ENV{'root_dir'} = $site;
	local $ENV{'CACHEDIR'} = File::Spec->catdir($dir, 'cache');
	local $ENV{'LANG'} = 'en_GB.UTF-8';
	delete local @ENV{qw(CONFIG_DIR DOCUMENT_ROOT REMOTE_ADDR REQUEST_METHOD QUERY_STRING)};

	my $run = sub {
		open(my $fh, '-|', $^X, '-I' . File::Spec->catdir($root, 'lib'),
			File::Spec->catfile($site, 'cgi-bin', 'page.fcgi'), @_) or die "page.fcgi: $!";
		local $/;
		return <$fh> // '';
	};

	like($run->(), qr/page=index - Found elsewhere/, 'the framework reads config_directory');
	my $index = $run->('page=index');
	like($index, qr{<title>VWF example site</title>}, 'and a page is rendered with it');
	unlike($index, qr/Configuration error|Software error|Access Denied/, 'without errors');
}

# config_file and config, as a page script gives them to new(), are part of the
# configuration a request is served with.  Without a page, the 300 response
# shows the pages' descriptions, which is how to see what was read.
{
	my $dir = tempdir(CLEANUP => 1);
	$site = File::Spec->catdir($dir, 'example');
	File::Copy::Recursive::dircopy(File::Spec->catdir($root, 'example'), $site) or die "Cannot copy the example: $!";

	my $extra = File::Spec->catfile($site, 'conf', 'extra');
	open(my $out, '>', $extra) or die "$extra: $!";
	print $out '<?xml version="1.0"?><config><display><page><name>index</name>',
		'<description>From config_file</description></page></display></config>';
	close($out);

	my $script = File::Spec->catfile($site, 'cgi-bin', 'page.fcgi');
	my $with = sub {
		my $arguments = shift;

		open(my $fh, '>', $script) or die "$script: $!";
		print $fh "use strict;\nuse warnings;\nuse Web::VWF;\nWeb::VWF->new($arguments)->run();\n";
		close($fh);
		return render();
	};

	like($with->("{ config_file => 'extra' }"), qr/page=index - From config_file/, 'config_file is read');
	like($with->("{ config_file => 'extra', config => { display => { page => { name => 'index', description => 'From config' } } } }"),
		qr/page=index - From config\r?$/m, 'config beats the files');
}

# A client over the rate limit, when the CAPTCHA page refuses to be built (here
# because of its Referer), is still answered.  The count is put into a cache that
# the script shares, so that no request has to go as far as the network checks.
SKIP: {
	skip 'needs CHI', 8 unless(eval { require CHI; 1 });

	my $dir = tempdir(CLEANUP => 1);
	$site = File::Spec->catdir($dir, 'example');
	File::Copy::Recursive::dircopy(File::Spec->catdir($root, 'example'), $site) or die "Cannot copy the example: $!";
	my $cachedir = File::Spec->catdir($dir, 'cache');

	my $conf = File::Spec->catfile($site, 'conf', 'default');
	open(my $out, '>', $conf) or die "$conf: $!";
	print $out '<?xml version="1.0"?><config>',
		'<vwflog>', File::Spec->catfile($dir, 'vwf.log'), '</vwflog>',
		'<display><page><name>index</name></page></display>',
		"<memory_cache><driver>File</driver><root_dir>$cachedir</root_dir></memory_cache>",
		'<disc_cache><driver>Null</driver></disc_cache>',
		'<recaptcha><enabled>1</enabled><site_key>site</site_key><secret_key>secret</secret_key></recaptcha>',
		'<security><rate_limiting><max_requests>10</max_requests><max_requests_hard>20</max_requests_hard></rate_limiting></security>',
		'</config>';
	close($out);

	my $ip = '203.0.113.5';
	my $cache = CHI->new(driver => 'File', root_dir => $cachedir, namespace => 'rate_limit');
	my $script = File::Spec->catfile($site, 'cgi-bin', 'page.fcgi');

	local $ENV{'CONFIG_DIR'} = File::Spec->catdir($site, 'conf');
	local $ENV{'root_dir'} = $site;
	local $ENV{'CACHEDIR'} = $cachedir;	# or root_dir decides where the caches are
	local $ENV{'REMOTE_ADDR'} = $ip;
	local $ENV{'GATEWAY_INTERFACE'} = 'CGI/1.1';
	local $ENV{'SERVER_PROTOCOL'} = 'HTTP/1.1';
	local $ENV{'REQUEST_METHOD'} = 'GET';
	local $ENV{'QUERY_STRING'} = 'page=index';
	local $ENV{'SCRIPT_NAME'} = '/cgi-bin/page.fcgi';
	local $ENV{'SCRIPT_FILENAME'} = $script;
	local $ENV{'HTTP_REFERER'} = 'not a URI';

	foreach my $count (10, 20) {
		$cache->set("page:rate_limit:$ip", { count => $count, expires => time() + 30 });

		open(my $fh, '-|', $^X, '-I' . File::Spec->catdir($root, 'lib'), $script) or die "$script: $!";
		my $output = do { local $/; <$fh> } // '';
		close($fh);

		like($output, qr/^Status: 429/m, "$count requests: 429");
		like($output, qr/^Retry-After: (?:[12]?\d|30)\r?$/m, 'with what is left of the window');
		like($output, qr/Too many requests/, 'and a body');
		# or a client that keeps on never gets from the soft limit to the hard one
		is($cache->get("page:rate_limit:$ip")->{'count'}, $count + 1, 'and the request is counted');
	}
}

# The CAPTCHA page itself, for a client over each limit, and the contact form
# through the real CGI handling.  GEOIP_COUNTRY_CODE saves a network lookup.
{
	my $dir = tempdir(CLEANUP => 1);
	$site = File::Spec->catdir($dir, 'example');
	File::Copy::Recursive::dircopy(File::Spec->catdir($root, 'example'), $site) or die "Cannot copy the example: $!";
	my $cachedir = File::Spec->catdir($dir, 'cache');
	my $script = File::Spec->catfile($site, 'cgi-bin', 'page.fcgi');

	my $conf = File::Spec->catfile($site, 'conf', 'default');
	open(my $out, '>', $conf) or die "$conf: $!";
	print $out '<?xml version="1.0"?><config>',
		'<vwflog>', File::Spec->catfile($dir, 'vwf.log'), '</vwflog>',
		'<display><page><name>index</name></page></display>',
		"<memory_cache><driver>File</driver><root_dir>$cachedir</root_dir></memory_cache>",
		'<disc_cache><driver>Null</driver></disc_cache>',
		'<throttle><file>', File::Spec->catfile($dir, 'throttle'), '</file><max_items>3</max_items></throttle>',
		'<recaptcha><enabled>1</enabled><site_key>site</site_key><secret_key>secret</secret_key></recaptcha>',
		'<security><csrf><secret>example-site-test</secret></csrf>',
		'<rate_limiting><max_requests>10</max_requests><max_requests_hard>20</max_requests_hard></rate_limiting></security>',
		'</config>';
	close($out);

	local $ENV{'CONFIG_DIR'} = File::Spec->catdir($site, 'conf');
	local $ENV{'root_dir'} = $site;
	local $ENV{'CACHEDIR'} = $cachedir;
	local $ENV{'GATEWAY_INTERFACE'} = 'CGI/1.1';
	local $ENV{'SERVER_PROTOCOL'} = 'HTTP/1.1';
	local $ENV{'SCRIPT_NAME'} = '/cgi-bin/page.fcgi';
	local $ENV{'GEOIP_COUNTRY_CODE'} = 'GB';
	local $ENV{'SCRIPT_FILENAME'} = $script;	# or the databases are not found
	delete local @ENV{qw(HTTP_REFERER HTTP_USER_AGENT)};

	my $request = sub {
		my (%env) = @_;
		my $body = delete $env{'body'};
		local @ENV{keys %env} = values %env;
		my $in = File::Spec->catfile($dir, 'body');
		open(my $post, '>', $in) or die "$in: $!";
		print $post $body // '';
		close($post);
		open(my $stdin, '<&', \*STDIN) or die "dup: $!";
		open(STDIN, '<', $in) or die "$in: $!";
		open(my $fh, '-|', $^X, '-I' . File::Spec->catdir($root, 'lib'), $script) or die "$script: $!";
		my $output = do { local $/; <$fh> } // '';
		close($fh);
		open(STDIN, '<&', $stdin) or die "dup: $!";
		return $output;
	};

	require CHI;
	my $cache = CHI->new(driver => 'File', root_dir => $cachedir, namespace => 'rate_limit');
	foreach my $case ([10, '203.0.113.20', 'soft'], [20, '203.0.113.21', 'hard']) {
		my ($count, $ip, $limit) = @{$case};
		$cache->set("page:rate_limit:$ip", { count => $count, expires => time() + 30 });
		my $output = $request->(REMOTE_ADDR => $ip, REQUEST_METHOD => 'GET', QUERY_STRING => 'page=index');
		like($output, qr/captcha-form/, "over the $limit limit: the CAPTCHA");
		if($limit eq 'hard') {
			like($output, qr/^Status: 429/m, 'with a 429');
		}
	}

	# The page's throttle and Web::VWF::Allow's count separately, so a client
	# has all of max_items
	my $ip = '203.0.113.30';
	my $home = $request->(REMOTE_ADDR => $ip, REQUEST_METHOD => 'GET', QUERY_STRING => 'page=index');
	like($home, qr/^Status: 200 OK/m, 'the first request is not throttled');
	my ($token) = $home =~ /name="csrf_token" value="([^"]+)"/;
	ok($token, 'the contact form has a token');
	like($home, qr/^Set-Cookie: csrf_token=\Q$token\E;/m, 'which matches the cookie');

	my $post = sub {
		my ($address, $field, $cookie) = @_;
		my $body = "page=index&person=nobody&csrf_token=$field";
		return $request->(REMOTE_ADDR => $address, REQUEST_METHOD => 'POST', QUERY_STRING => '',
			CONTENT_TYPE => 'application/x-www-form-urlencoded', CONTENT_LENGTH => length($body),
			HTTP_COOKIE => "csrf_token=$cookie", body => $body);
	};

	like($post->('203.0.113.31', $token, 'other'), qr/Please use the contact form/, 'a token without its cookie is refused');
	# Accepted: the next thing is to look the name up, and there is no such person
	my $accepted = $post->('203.0.113.32', $token, $token);
	unlike($accepted, qr/Please use the contact form/, 'the form with its cookie is accepted');
	like($accepted, qr/I don&#39;t know who that is/, 'and the visitor is told the name is unknown');

	open(my $in, '<', File::Spec->catfile($dir, 'vwf.log')) or die "vwf.log: $!";
	my $log = do { local $/; <$in> };
	close($in);
	unlike($log, qr/\Q$token\E/, 'the token is not in the access log');
}

done_testing();
