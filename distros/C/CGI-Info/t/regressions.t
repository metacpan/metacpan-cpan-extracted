#!/usr/bin/env perl

# Regression tests for the pre-release blockers found by the 1.18 gap
# analysis, and for branches that no other test reached.

use strict;
use warnings;

use File::Temp qw(tempdir);
use Test::Most;
use Test::Mockingbird 0.08 qw(mock mock_scoped restore_all);

BEGIN { use_ok('CGI::Info') }

mock 'Log::Abstraction::_high_priority' => sub { };

# A minimal cache with the get()/set() interface of CHI
{
	package Local::Cache;

	sub new { return bless { data => {} }, shift }
	sub get { return $_[0]->{data}{$_[1]} }
	sub set { $_[0]->{data}{$_[1]} = $_[2]; return $_[2] }
}

# Environment for a CGI request, keeping HARNESS_ACTIVE (which lets these
# tests call protected methods) and the temporary-directory settings
sub cgi_env {
	my %extra = @_;

	my %env = map { $_ => $ENV{$_} } grep { defined $ENV{$_} } qw(HARNESS_ACTIVE PATH TMPDIR TEMP TMP SYSTEMROOT WINDIR HOME);
	return (%env, GATEWAY_INTERFACE => 'CGI/1.1', %extra);
}

# POST $body with the given CONTENT_TYPE and CONTENT_LENGTH, returning the
# object and what params() gave
sub post {
	my ($type, $body, $length, %args) = @_;

	CGI::Info->reset();
	local %ENV = cgi_env(
		REQUEST_METHOD => 'POST',
		CONTENT_TYPE => $type,
		CONTENT_LENGTH => $length // length($body),
	);
	open(my $fh, '<', \$body) or die "Can't open a string: $!";
	local *STDIN = $fh;

	my $info = CGI::Info->new(logger => sub { }, %args);
	my $params = $info->params();
	close $fh;

	return ($info, $params);
}

sub warned {
	my ($info, $re) = @_;

	return scalar grep { ($_->{level} eq 'warn') && ($_->{message} =~ $re) } @{$info->messages() // []};
}

subtest 'param(): a validator that dies does not disable the allow list' => sub {
	local %ENV = cgi_env(REQUEST_METHOD => 'GET', QUERY_STRING => 'a=1&evil=x');

	my $calls = 0;
	my $info = CGI::Info->new(
		logger => sub { },
		allow => { a => sub { die "boom\n" if(++$calls == 1); return 1 } },
	);

	throws_ok { $info->param('a') } qr/boom/, 'the exception reaches the caller';
	ok(!$info->{in_param}, 're-entrancy flag is not left set');
	ok($info->{allow}, 'allow list is still in place');

	is($info->param('a'), 1, 'the permitted parameter is returned on the next call');
	my $params = $info->params();
	ok(!exists($params->{evil}), 'a parameter outside the allow list is still dropped');
	is_deeply($params, { a => 1 }, 'params() is filtered by the allow list');
};

subtest 'param(): a validator may call param() on other fields' => sub {
	local %ENV = cgi_env(REQUEST_METHOD => 'GET', QUERY_STRING => 'a=1&b=2');

	my $info = CGI::Info->new(
		logger => sub { },
		allow => {
			a => sub { my (undef, undef, $i) = @_; return defined($i->param('b')) },
			b => qr/^\d+$/,
		},
	);
	is($info->param('a'), 1, 'nested param() works');
	ok($info->{allow} && !$info->{in_param}, 'state is restored afterwards');
};

subtest 'allow: a validator that calls params() does not recurse' => sub {
	local %ENV = cgi_env(REQUEST_METHOD => 'GET', QUERY_STRING => 'a=1&evil=2');

	my $seen;
	my $info = CGI::Info->new(
		logger => sub { },
		allow => { a => sub { my (undef, undef, $i) = @_; $seen = $i->params(); return 1 } },
	);

	# Before the fix this recursed until memory ran out, so guard with a
	# depth check rather than letting a regression take the test run down
	my $depth = 0;
	my $guard = mock_scoped 'CGI::Info::_trace' => sub { die "recursion\n" if(++$depth > 100) };

	my $params;
	lives_ok { $params = $info->params() } 'params() returns';
	is_deeply($params, { a => 1 }, 'the result is filtered by the allow list');
	is_deeply($seen, { a => 1, evil => 2 }, 'the validator saw the unfiltered request');
	is_deeply($info->params(), { a => 1 }, "the nested call's unfiltered result was not cached");
	ok($info->{allow} && !$info->{in_param}, 'state is restored afterwards');
};

subtest 'param() mutant guard: param() returning params() inside a validator terminates' => sub {
	# A mutant of param() that returns params() for a named field made the
	# validator below re-run validation without end (mutation run 47851487161)
	local %ENV = cgi_env(REQUEST_METHOD => 'GET', QUERY_STRING => 'flag=1&score=50');

	my $info = CGI::Info->new(logger => sub { }, allow => {
		flag => qr/^[01]$/,
		score => sub { my (undef, $v, $i) = @_; my $p = $i->params(); return $p->{flag} && $v <= 100 },
	});
	my $depth = 0;
	my $guard = mock_scoped 'CGI::Info::_trace' => sub { die "recursion\n" if(++$depth > 100) };
	lives_ok { is_deeply($info->params(), { flag => 1, score => 50 }, 'both accepted') } 'no runaway recursion';
};

subtest 'allow: a code reference that rejects a value sets status 422' => sub {
	local %ENV = cgi_env(REQUEST_METHOD => 'GET', QUERY_STRING => 'a=1&b=2');

	my $info = CGI::Info->new(logger => sub { }, allow => { a => sub { 0 }, b => undef });
	my $params = $info->params();
	ok(!exists($params->{a}), 'rejected value is dropped');
	is($params->{b}, 2, 'other parameters are kept');
	is($info->status(), 422, 'status is 422, as for a regex or a rule set');
};

subtest 'is_ai() implies is_robot() without a User-Agent' => sub {
	{
		local %ENV = cgi_env(IS_AI => 1);
		my $info = CGI::Info->new(logger => sub { });
		ok($info->is_ai(), 'IS_AI=1 makes is_ai() true');
		ok($info->is_robot(), '... and is_robot() true');
	}
	{
		local %ENV = cgi_env(IS_AI => 0);
		my $info = CGI::Info->new(logger => sub { });
		ok(!$info->is_ai(), 'IS_AI=0 makes is_ai() false');
		ok(!$info->is_robot(), '... and is_robot() false');
	}
	{
		local %ENV = cgi_env();
		ok(!CGI::Info->new(logger => sub { })->is_robot(), 'no UA and no IS_AI is not a robot');
	}
};

subtest 'AUTOLOAD works on a subclass called from outside it' => sub {
	{
		package Local::Info;
		our @ISA = ('CGI::Info');
	}
	local %ENV = cgi_env(REQUEST_METHOD => 'GET', QUERY_STRING => 'foo=bar');

	is(Local::Info->new(logger => sub { })->foo(), 'bar', 'subclass object delegates to param()');
	is(CGI::Info->new(logger => sub { })->foo(), 'bar', 'base class still delegates to param()');
};

subtest 'IS_MOBILE and IS_SEARCH_ENGINE overrides return 1 or 0' => sub {
	my $iphone = 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)';

	for my $case (['yes', 1], ['1', 1], ['0', 0], ['', 0]) {
		my ($value, $want) = @{$case};
		local %ENV = cgi_env(IS_MOBILE => $value, IS_SEARCH_ENGINE => $value,
			HTTP_USER_AGENT => $iphone, REMOTE_ADDR => '192.0.2.1');
		my $info = CGI::Info->new(logger => sub { });
		is($info->is_mobile(), $want, "IS_MOBILE='$value' gives $want");
		is($info->is_search_engine(), $want, "IS_SEARCH_ENGINE='$value' gives $want");
	}
	local %ENV = cgi_env(HTTP_USER_AGENT => $iphone, REMOTE_ADDR => '192.0.2.1');
	is(CGI::Info->new(logger => sub { })->is_mobile(), 1, 'without IS_MOBILE the User-Agent decides');
};

subtest 'character encoding is as documented' => sub {
	{
		local %ENV = cgi_env(REQUEST_METHOD => 'GET', QUERY_STRING => 'n=%C3%A9&bad=%E9');
		my $params = CGI::Info->new(logger => sub { })->params();
		is(length($params->{n}), 2, 'URL-encoded UTF-8 is returned as octets');
		ok(!utf8::is_utf8($params->{n}), '... without the UTF-8 flag');
		is($params->{bad}, "\xE9", 'invalid UTF-8 is passed through');
	}
	my ($info, $params) = post('application/json', qq({"n":"\xC3\xA9"}));
	is(length($params->{n}), 1, 'a JSON body is decoded to characters');
};

subtest 'a body shorter than CONTENT_LENGTH gives 400' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $multipart = "--xyz\r\nContent-Disposition: form-data; name=\"a\"\r\n\r\n1\r\n--xyz--\r\n";
	my @cases = (
		['application/x-www-form-urlencoded', 'a=1', qr/^POST failed: the body is shorter/],
		['application/json', '{"a":1}', qr/^JSON failed: the body is shorter/],
		['text/xml', '<a>1</a>', qr/^XML failed: the body is shorter/],
		['text/plain', 'a=1', qr/^POST failed: the body is shorter/],
		['multipart/form-data; boundary=xyz', $multipart, qr/^multipart failed: the body is shorter/],
	);
	foreach my $case (@cases) {
		my ($type, $body, $re) = @{$case};
		my ($info, $params) = post($type, $body, length($body) + 10, upload_dir => $dir);
		ok(!defined($params), "$type: no parameters");
		is($info->status(), 400, "$type: status 400");
		ok(warned($info, $re), "$type: warning logged");
	}

	# Nothing is kept from a truncated body: a later object reads STDIN again
	CGI::Info->reset();
	{
		local %ENV = cgi_env(REQUEST_METHOD => 'POST',
			CONTENT_TYPE => 'application/x-www-form-urlencoded', CONTENT_LENGTH => 20);
		my $short = 'a=1';
		open(my $fh, '<', \$short) or die;
		local *STDIN = $fh;
		ok(!defined(CGI::Info->new(logger => sub { })->params()), 'truncated body refused');
	}
	{
		local %ENV = cgi_env(REQUEST_METHOD => 'POST',
			CONTENT_TYPE => 'application/x-www-form-urlencoded', CONTENT_LENGTH => 3);
		my $full = 'b=2';
		open(my $fh, '<', \$full) or die;
		local *STDIN = $fh;
		is_deeply(CGI::Info->new(logger => sub { })->params(), { b => 2 },
			'the next object is not given the truncated body');
	}

	my ($info, $params) = post('application/x-www-form-urlencoded', 'a=1&b=2');
	is_deeply($params, { a => 1, b => 2 }, 'a complete body is still accepted');
	is($info->status(), 200, '... with status 200');
};

subtest 'a JSON body that is not an object gives 400, not an exception' => sub {
	foreach my $body ('{bad', '[1,2]', '"text"', 'null') {
		my ($info, $params);
		lives_ok { ($info, $params) = post('application/json', $body) } "'$body' doesn't die";
		ok(!defined($params), "'$body' gives no parameters");
		is($info->status(), 400, "'$body' gives status 400");
	}
};

subtest 'max_upload_size caps the body even when max_body_size is larger' => sub {
	my $body = 'a=' . ('x' x 98);

	my ($info, $params) = post('application/x-www-form-urlencoded', $body, undef,
		max_upload_size => 10, max_body_size => 1000);
	ok(!defined($params), 'no parameters');
	is($info->status(), 413, 'status 413');

	($info, $params) = post('application/x-www-form-urlencoded', $body, undef,
		max_upload_size => -1, max_body_size => 1000);
	is($params->{a}, 'x' x 98, 'accepted once max_upload_size is raised');
};

# Make HTTP::BrowserDetect unloadable, so that is_search_engine() falls back
# to looking up the client's address
sub search_engine_without_browserdetect {
	my ($remote, $hostname, %args) = @_;

	# Make "require HTTP::BrowserDetect" fail.  Don't use
	# "local $INC{...} = undef": perl before 5.32 treats that as
	# already loaded, so require succeeds and ->new dies on an empty package.
	local @INC = (sub { die "hidden by t/regressions.t\n" if($_[1] eq 'HTTP/BrowserDetect.pm'); return }, @INC);
	delete local $INC{'HTTP/BrowserDetect.pm'};
	my $guard = mock_scoped 'CGI::Info::_verified_hostname' => sub { return $hostname };
	local %ENV = cgi_env(HTTP_USER_AGENT => 'Some crawler/1.0', REMOTE_ADDR => $remote);

	my $info = CGI::Info->new(logger => sub { }, %args);
	return ($info->is_search_engine(), $info);
}

subtest 'is_search_engine(): address lookup when HTTP::BrowserDetect is unavailable' => sub {
	my @cases = (
		['66.249.66.1', 'crawl-66-249-66-1.googlebot.com', 1, 'Googlebot name'],
		['2001:4860:4801:10::1', 'crawl-2001-4860-4801-0010-0000-0000-0000-0001.googlebot.com', 1, 'Googlebot over IPv6'],
		['157.55.39.1', 'msnbot-157-55-39-1.search.msn.com', 1, 'Bingbot name'],
		['192.0.2.1', 'ab.crawl.amazonbot.amazon', 1, 'Amazonbot name'],
		['192.0.2.1', 'google.attacker.example', 0, 'a name merely containing "google"'],
		['192.0.2.1', 'googlebot.com.attacker.example', 0, 'a crawler domain that is not at the end'],
		['192.0.2.1', 'google-proxy-66-249-81-1.google.com', 0, "Google's user proxy"],
		['192.0.2.1', undef, 0, 'no verified name'],
		['47.235.1.1', undef, 1, 'Alibaba crawler network'],
		['not-an-ip', 'crawl.googlebot.com', 0, 'REMOTE_ADDR that is not an address'],
	);
	foreach my $case (@cases) {
		my ($remote, $hostname, $want, $name) = @{$case};
		my ($got) = search_engine_without_browserdetect($remote, $hostname);
		is($got, $want, $name);
	}

	my $cache = Local::Cache->new();
	search_engine_without_browserdetect('66.249.66.1', 'crawl-66-249-66-1.googlebot.com', cache => $cache);
	is($cache->get('66.249.66.1/Some crawler/1.0'), 'search', 'a match is cached');
};

subtest '_verified_hostname(): forward-confirmed reverse DNS' => sub {
	# Model DNS with tables.  An "address" is a string that getnameinfo()
	# turns back into either the numeric address or its PTR name.
	my (%ptr, %forward);
	my $guard_a = mock_scoped 'Socket::getaddrinfo' => sub {
		my ($host) = @_;
		if($host =~ /^[\d.]+$|:/) {
			return ('', { addr => "ADDR:$host" });
		}
		return ('Name or service not known') unless($forward{$host});
		return ('', map { { addr => "ADDR:$_" } } @{$forward{$host}});
	};
	my $guard_n = mock_scoped 'Socket::getnameinfo' => sub {
		my ($addr, $flags) = @_;
		my ($ip) = $addr =~ /^ADDR:(.+)$/;
		return ('', lc $ip) if($flags & Socket::NI_NUMERICHOST());
		return ('Name or service not known') unless(defined $ptr{lc $ip});
		return ('', $ptr{lc $ip});
	};

	my $info = CGI::Info->new(logger => sub { });

	%ptr = ('192.0.2.1' => 'crawl.googlebot.com');
	%forward = ('crawl.googlebot.com' => ['192.0.2.1']);
	is($info->_verified_hostname('192.0.2.1'), 'crawl.googlebot.com', 'name that resolves back is returned');

	%forward = ('crawl.googlebot.com' => ['192.0.2.99']);
	ok(!defined($info->_verified_hostname('192.0.2.1')), 'name that resolves elsewhere is refused');

	%forward = ();
	ok(!defined($info->_verified_hostname('192.0.2.1')), 'name that does not resolve is refused');

	%ptr = ();
	ok(!defined($info->_verified_hostname('192.0.2.1')), 'address without a name is refused');

	%ptr = ('192.0.2.1' => 'bad name;rm -rf');
	%forward = ('bad name;rm -rf' => ['192.0.2.1']);
	ok(!defined($info->_verified_hostname('192.0.2.1')), 'implausible host name is refused');

	%ptr = ('2001:db8::1' => 'crawl.googlebot.com');
	%forward = ('crawl.googlebot.com' => ['2001:DB8::1']);
	is($info->_verified_hostname('2001:DB8::1'), 'crawl.googlebot.com', 'IPv6 compared case-insensitively');

	ok(!defined($info->_verified_hostname(undef)), 'undef address');
};

subtest 'shared cache hits' => sub {
	my $agent = 'Mozilla/5.0 (X11; Linux x86_64; rv:120.0) Gecko/20100101 Firefox/120.0';
	my $remote = '192.0.2.7';
	my $key = "$remote/$agent";

	local %ENV = cgi_env(HTTP_USER_AGENT => $agent, REMOTE_ADDR => $remote);

	my $cache = Local::Cache->new();
	$cache->set($key, 'robot');
	ok(CGI::Info->new(logger => sub { }, cache => $cache)->is_robot(), "is_robot(): cached 'robot'");

	$cache->set($key, 'search');
	ok(CGI::Info->new(logger => sub { }, cache => $cache)->is_search_engine(), "is_search_engine(): cached 'search'");
	ok(!CGI::Info->new(logger => sub { }, cache => $cache)->is_robot(), "is_robot(): cached 'search' is not a robot");

	$cache->set($key, 'mobile');
	ok(CGI::Info->new(logger => sub { }, cache => $cache)->is_mobile(), "is_mobile(): cached 'mobile'");
};

subtest 'rootdir() without DOCUMENT_ROOT' => sub {
	local %ENV = cgi_env();

	{
		local $0 = '/nonexistent/site/cgi-bin/script.cgi';
		is(CGI::Info->rootdir(), '/nonexistent/site', 'the part before cgi-bin');
	}
	SKIP: {
		skip 'POSIX paths', 1 if($^O eq 'MSWin32');
		my $dir = tempdir(CLEANUP => 1);
		my $file = "$dir/script.pl";
		open(my $fh, '>', $file) or die "$file: $!";
		close $fh;
		local $0 = $file;
		is(CGI::Info->rootdir(), $dir, "an existing script's own directory");
	}
};

subtest 'clone path validates a new logger' => sub {
	local %ENV = cgi_env();
	my $info = CGI::Info->new(logger => sub { });

	throws_ok { $info->new(logger => {}) } qr/Logger must be an object/, 'unblessed logger refused';
	throws_ok { $info->new(logger => bless({}, 'Local::NoMethods')) } qr/Logger must be an object/,
		'logger without warn/info/error refused';
	throws_ok { $info->new(expect => ['a']) } qr/expect has been deprecated/, 'expect refused when cloning';
};

restore_all();

done_testing();
