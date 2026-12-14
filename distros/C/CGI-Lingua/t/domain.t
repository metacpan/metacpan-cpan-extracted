#!/usr/bin/env perl
# t/domain.t -- Domain tests for CGI::Lingua: equivalence partitioning and
# boundary value analysis of every input of the public API.
#
# Each subtest covers the domain of one input: a representative of every valid
# and invalid partition, and both sides of every boundary.  The domains are the
# ones listed under "=head4 Domains" in the POD.
#
# No network or local geo database is used: every look-up that gets as far as
# a geo source is answered by a mock.

use strict;
use warnings;

use File::Spec;
use File::Temp ();
use HTTP::Response ();
use LWP::UserAgent::Throttled ();	# loaded before it is mocked
use Readonly;
use Test::Mockingbird;
use Test::Most;

BEGIN { use_ok('CGI::Lingua') }

Readonly my %LIMIT => (
	supported_string_min => 2,
	supported_string_max => 5,
	subtag_max => 8,
	header_max => 256,
	locale_max => 256,
	agent_max => 512,
	vary_max => 1024,
	api_key_max => 128,
	field_part_max => 64,
	field_parts_max => 4,
	zone_max => 51,
	zone_file_max => 256,
	timeout_default => 10,
);

Readonly my %CFG => (
	public_ip => '8.8.8.8',
	mock_country => 'gb',
	code_in => 'GB',
);

# Text outside ASCII: none of it belongs in a language tag, code or number
Readonly my %TEXT => (
	umlaut => "\x{fc}\x{df}",
	emoji => "\x{1F600}\x{1F468}\x{200D}\x{1F469}",
	zalgo => "en\x{0301}\x{0316}\x{0300}\x{0327}",
	rtl_override => "\x{202E}ne",
	arabic_digits => "\x{661}\x{662}",
	fullwidth => "\x{FF27}\x{FF22}",
);

# Never let a test reach the network or a database on this host
my $HAS_LWP = eval { require LWP::Simple::WithCache; 1 } ? 1 : 0;
{
	no warnings 'once';
	@CGI::Lingua::GEOIP2_MMDB = ();
	@CGI::Lingua::GEOIP_DAT = ();
}
Test::Mockingbird::mock('CGI::Lingua', '_resolve_country_via_whois', sub { $_[0]->{_country} = $CFG{mock_country} });
{
	local $SIG{__WARN__} = sub { };	# get($) has a prototype; the mock does not
	Test::Mockingbird::mock('LWP::Simple::WithCache', 'get', sub { undef }) if($HAS_LWP);
	Test::Mockingbird::mock('LWP::UserAgent::Throttled', 'send_request', sub { HTTP::Response->new(404) });
}

# Any Perl warning that no subtest asked for is a failure
my @stray;
$SIG{__WARN__} = sub { push @stray, $_[0] };

{
	# An info object whose lang() returns what it was given
	package Local::Info;
	sub new { my ($class, $lang) = @_; return bless { lang => $lang }, $class }
	sub lang { return $_[0]->{lang} }
}
{
	# CGI::Info provides lang() through AUTOLOAD
	package Local::AutoInfo;
	our $AUTOLOAD;
	sub new { return bless {}, shift }
	sub AUTOLOAD { return $AUTOLOAD =~ /::lang\z/ ? 'fr' : undef }
	sub DESTROY { }
}

# -- Helpers -------------------------------------------------------------------

# An object that collects its messages and never looks outside this process.
# Returns the object and the message list.
sub _lingua {
	my %args = @_;
	my @log;
	$args{supported} = ['en', 'fr', 'de'] unless(exists($args{supported}));
	$args{dont_use_ip} //= 1;
	my $l = CGI::Lingua->new(logger => \@log, geo_providers => [], timezone_providers => [], %args);
	$l->{$_} = 0 for(qw(_have_mmdb _have_ipcountry _have_geoip _have_geoipfree));
	return ($l, \@log);
}

sub _warnings_in {
	my $log = shift;
	return map { $_->{message} } grep { $_->{level} eq 'warn' } @{$log};
}

sub _warned {
	my ($log, $re) = @_;
	return scalar(grep { $_ =~ $re } _warnings_in($log));
}

# %ENV holds bytes, as a web server would set it
sub _bytes {
	my $s = shift;
	utf8::encode($s) if(utf8::is_utf8($s));
	return $s;
}

# A short, printable name for a value, for test descriptions
sub _show {
	my $v = shift;
	return 'undef' unless(defined($v));
	return ref($v) . ' ref' if(ref($v));
	$v =~ s/([^\x20-\x7e])/sprintf('\\x{%x}', ord($1))/ge;
	return length($v) > 30 ? substr($v, 0, 27) . '... (' . length($v) . ' chars)' : "'$v'";
}

# The language chosen for an Accept-Language header
sub _language_for {
	my ($header, %args) = @_;
	local %ENV = (HTTP_ACCEPT_LANGUAGE => _bytes($header));
	my ($l, $log) = _lingua(%args);
	return ($l->language(), $log);
}

sub _write {
	my ($file, $content) = @_;
	open(my $fh, '>:raw', $file) or die "$file: $!";
	print {$fh} $content;
	close $fh or die "$file: $!";
}

# -- new(): supported ----------------------------------------------------------

subtest 'new: supported as a string, length boundaries' => sub {
	local %ENV = ();
	my $min = $LIMIT{supported_string_min};
	my $max = $LIMIT{supported_string_max};

	lives_ok { _lingua(supported => 'e' x $min) } "minimum length $min";
	lives_ok { _lingua(supported => 'en-gb') } "maximum length $max";
	for my $bad ('e' x ($min - 1), 'e' x ($max + 1)) {
		throws_ok { CGI::Lingua->new(supported => $bad) }
			qr/^Supported languages must be the short code at /, 'rejected: ' . _show($bad);
	}

	# Length is counted in characters, so six emoji are too long and two
	# umlauts are not; those that pass the length test are not language tags
	throws_ok { CGI::Lingua->new(supported => "\x{1F600}" x ($max + 1)) }
		qr/^Supported languages must be the short code at /, 'six emoji';
	for my $text ($TEXT{umlaut}, "\x{1F600}" x $max) {
		my ($l, $log) = _lingua(supported => $text);
		ok(_warned($log, qr/^Ignoring '[\x20-\x7e]+' in the supported list: not a language code$/),
			'dropped, and escaped in the warning: ' . _show($text));
	}
};

subtest 'new: supported missing or of the wrong type' => sub {
	local %ENV = ();
	for my $absent (undef, '', 0) {
		throws_ok { CGI::Lingua->new(supported => $absent, logger => []) }
			qr/^You must give a list of supported languages at /, 'absent: ' . _show($absent);
	}
	for my $ref ({ en => 1 }, \'en', sub { 'en' }) {
		throws_ok { CGI::Lingua->new(supported => $ref, logger => []) }
			qr/^List of supported languages must be an array ref at /, _show($ref);
	}
};

subtest 'new: supported list, size boundaries' => sub {
	local %ENV = (HTTP_ACCEPT_LANGUAGE => 'en');
	my ($empty) = _lingua(supported => []);
	is($empty->language(), 'Unknown', 'empty list');
	my ($one) = _lingua(supported => ['en']);
	is($one->language(), 'English', 'one entry');
	my ($many) = _lingua(supported => [(('fr') x 999), 'en']);
	is($many->language(), 'English', 'the last of a thousand entries');
};

subtest 'new: supported list, entry format' => sub {
	local %ENV = ();
	my $longest = 'a' x $LIMIT{subtag_max};

	# Primary tag of 2 or 3 letters; subtags of 2 to 8
	for my $good ('en', 'haw', 'en-gb', 'en_gb', 'EN-GB', 'es-419', 'zh-Hant', "en-$longest") {
		my (undef, $log) = _lingua(supported => [$good]);
		is_deeply([ _warnings_in($log) ], [], "accepted: $good");
	}
	for my $bad ('e', 'abcd', 'english', 'en-a', "en-${longest}a", 'en-', '-en', 'en gb', "en\n", '',
		undef, [], {}, $TEXT{umlaut}, $TEXT{emoji}, $TEXT{zalgo}, $TEXT{rtl_override}) {
		my ($l, $log) = _lingua(supported => [$bad]);
		ok(_warned($log, qr/^Ignoring '[\x20-\x7e]*' in the supported list: not a language code$/),
			'rejected: ' . _show($bad));
		is($l->language(), 'Unknown', 'and nothing is matched');
	}

	my @given = ('en-uk');
	my (undef, $log) = _lingua(supported => \@given);
	ok(_warned($log, qr/^Resetting country code to GB for en-uk$/), 'en-uk is changed');
	is_deeply(\@given, ['en-uk'], "the caller's array is not");
};

# -- new(): the other arguments ------------------------------------------------

subtest 'new: timeout domain' => sub {
	local %ENV = ();
	for my $good ('0.001', '.001', 1, 10, 99999, '99999.999') {
		my (undef, $log) = _lingua(timeout => $good);
		is_deeply([ _warnings_in($log) ], [], 'accepted: ' . _show($good));
	}
	for my $bad (0, '0.000', -1, '.0001', '1.0000', 100000, '1e3', ' 5', "5\n", '', 'ten', [],
		$TEXT{arabic_digits}, $TEXT{emoji}) {
		my (undef, $log) = _lingua(timeout => $bad);
		ok(_warned($log, qr/^Ignoring timeout '[\x20-\x7e]*': not a positive number of seconds; using $LIMIT{timeout_default}$/),
			'rejected: ' . _show($bad));
	}
};

subtest 'new: ip_api_key domain' => sub {
	local %ENV = ();
	my $max = $LIMIT{api_key_max};
	for my $good (undef, '', 'k', 'Az09_-', 'k' x $max) {
		lives_ok { _lingua(ip_api_key => $good) } 'accepted: ' . _show($good);
	}
	for my $bad ('k' x ($max + 1), 'a b', 'a&b', "k\n", [], $TEXT{umlaut}, $TEXT{emoji}, $TEXT{arabic_digits}) {
		throws_ok { _lingua(ip_api_key => $bad) }
			qr/^ip_api_key contains invalid characters at /, 'rejected: ' . _show($bad);
	}
};

subtest 'new: geo_providers and timezone_providers domain' => sub {
	local %ENV = ();
	my $part = 'f' x $LIMIT{field_part_max};
	my $url = 'https://example.com/{ip}';
	my $deepest = join('.', ('a') x $LIMIT{field_parts_max});

	for my $arg (qw(geo_providers timezone_providers)) {
		for my $good ([], 'country.is', ['country.is'],
			[{ url => $url, field => 'f' }],
			[{ url => $url, field => $part }],
			[{ url => $url, field => $deepest }],
			[{ url => 'http://[::1]:8080/?a={ip}', field => 'f' }]) {
			my (undef, $log) = _lingua($arg => $good);
			is_deeply([ _warnings_in($log) ], [], "$arg accepted");
		}
		for my $bad ('nowhere', '', undef, 42, $TEXT{emoji},
			{ url => $url },
			{ field => 'f' },
			{ url => 'ftp://example.com/{ip}', field => 'f' },
			{ url => 'https://example.com/', field => 'f' },
			{ url => 'https://{ip}/', field => 'f' },
			{ url => "https://$TEXT{umlaut}.example/{ip}", field => 'f' },
			{ url => $url, field => "${part}f" },
			{ url => $url, field => "$deepest.a" },
			{ url => $url, field => '' }) {
			my (undef, $log) = _lingua($arg => [$bad]);
			ok(_warned($log, qr/^Ignoring .+ in $arg: not a known provider or a \{ url, field \} hash$/),
				"$arg entry rejected: " . _show(ref($bad) ? join(' ', %{$bad}) : $bad));
		}
		throws_ok { _lingua($arg => {}) }
			qr/^$arg must be an array ref or a provider name at /, "$arg: not an array";
	}
};

subtest 'new: info, cache and logger partitions' => sub {
	local %ENV = ();
	my ($plain) = _lingua(info => Local::Info->new('de'));
	is($plain->language(), 'German', 'an object with lang()');
	my ($auto) = _lingua(info => Local::AutoInfo->new());
	is($auto->language(), 'French', 'an object with AUTOLOAD');

	for my $bad ('info', {}, bless({}, 'Local::Nothing')) {
		throws_ok { _lingua(info => $bad) }
			qr/^info must be an object with a lang\(\) method at /, 'info rejected: ' . _show($bad);
	}
	for my $bad ('cache', {}, bless({}, 'Local::Nothing'), $TEXT{emoji}) {
		my (undef, $log) = _lingua(cache => $bad);
		ok(_warned($log, qr/^Ignoring cache: it must be an object with get\(\) and set\(\) methods$/),
			'cache ignored: ' . _show($bad));
	}
	throws_ok { CGI::Lingua->new(supported => ['en'], logger => bless({}, 'Local::Nothing')) }
		qr/^Logger must be a blessed object with warn\/info\/error methods at /, 'logger without its methods';
};

subtest 'from_env: env partitions' => sub {
	local %ENV = (HTTP_ACCEPT_LANGUAGE => 'de');
	my $l = CGI::Lingua->from_env({ HTTP_ACCEPT_LANGUAGE => 'fr' }, supported => ['de', 'fr']);
	is($l->language(), 'French', 'a hash: %ENV is not read');
	$l = CGI::Lingua->from_env({}, supported => ['de'], dont_use_ip => 1);
	is($l->language(), 'Unknown', 'an empty hash');
	$l = CGI::Lingua->from_env({ HTTP_ACCEPT_LANGUAGE => ['fr'] }, supported => ['fr'], dont_use_ip => 1);
	is($l->language(), 'Unknown', 'a reference as a value is left out');

	for my $bad (undef, '', 'env', [], \'env', bless({}, 'Local::Nothing'), $TEXT{emoji}) {
		throws_ok { CGI::Lingua->from_env($bad, supported => ['en']) }
			qr/^from_env: env must be a hash reference at /, 'rejected: ' . _show($bad);
	}
};

# -- The request: language inputs ----------------------------------------------

subtest 'HTTP_ACCEPT_LANGUAGE: length and character domain' => sub {
	my $max = $LIMIT{header_max};
	my $invalid = qr/^HTTP_ACCEPT_LANGUAGE contains invalid characters; ignoring$/;
	my $at_max = 'fr,' . (' ' x ($max - 5)) . 'de';
	is(length($at_max), $max, 'fixture is at the boundary');

	my ($language, $log) = _language_for($at_max);
	is($language, 'French', 'maximum length');
	is_deeply([ _warnings_in($log) ], [], 'no warning');

	($language, $log) = _language_for("$at_max ");
	is($language, 'Unknown', 'one over the maximum');
	ok(_warned($log, $invalid), 'warned');

	($language, $log) = _language_for('fr');
	is($language, 'French', 'typical');
	($language, $log) = _language_for('');
	is($language, 'Unknown', 'empty');
	is_deeply([ _warnings_in($log) ], [], 'empty is absent, not invalid');

	for my $bad ("fr\n", "fr\r\nX: y", "fr\0", '<fr>', 'en_GB', @TEXT{qw(umlaut emoji zalgo rtl_override arabic_digits)}) {
		($language, $log) = _language_for($bad);
		is($language, 'Unknown', 'rejected: ' . _show($bad));
		ok(_warned($log, $invalid), 'warned');
	}
};

subtest 'HTTP_ACCEPT_LANGUAGE: q value boundaries' => sub {
	for my $good (qw(0.001 0.999 1 1. 1.0 1.000)) {
		is((_language_for("fr;q=$good"))[0], 'French', "q=$good is acceptable");
	}
	for my $bad (qw(0 0.0 0.000 0.0001 1.001 2 -0.1 1e0 x)) {
		is((_language_for("fr;q=$bad"))[0], 'Unknown', "q=$bad is not");
	}

	# Combinations: best against worst
	is((_language_for('de;q=0.001, fr;q=1'))[0], 'French', 'maximum beats minimum');
	is((_language_for('fr;q=0, de;q=0.001'))[0], 'German', 'refused loses to minimum');
};

subtest 'lang parameter: domain and precedence' => sub {
	my $max = $LIMIT{header_max};
	local %ENV = (HTTP_ACCEPT_LANGUAGE => 'de');
	my $invalid = qr/^lang parameter contains invalid characters; ignoring$/;
	my $at_max = 'fr,' . (' ' x ($max - 5)) . 'en';

	for my $case (['fr', 'French'], [$at_max, 'French'], [undef, 'German'], ['', 'German']) {
		my ($l, $log) = _lingua(info => Local::Info->new($case->[0]));
		is($l->language(), $case->[1], 'value ' . _show($case->[0]));
		is_deeply([ _warnings_in($log) ], [], 'no warning');
	}
	for my $bad ("$at_max ", "fr\n", ['fr'], @TEXT{qw(umlaut emoji zalgo rtl_override)}) {
		my ($l, $log) = _lingua(info => Local::Info->new($bad));
		is($l->language(), 'German', 'the header is used instead of ' . _show($bad));
		ok(_warned($log, $invalid), 'warned');
	}
};

subtest 'locale variables: domain' => sub {
	my $max = $LIMIT{locale_max};
	my $at_max = 'fr_FR.' . ('a' x ($max - 6));

	for my $var (qw(LC_ALL LC_MESSAGES LANG)) {
		for my $case (['fr', 'French'], ['fr_FR.UTF-8', 'French'], [$at_max, 'French'],
			['C', 'Unknown'], ['POSIX', 'Unknown']) {
			local %ENV = ($var => $case->[0]);
			my ($l, $log) = _lingua();
			is($l->language(), $case->[1], "$var=" . _show($case->[0]));
			is_deeply([ _warnings_in($log) ], [], 'no warning');
		}
		for my $bad ("${at_max}a", "fr\n", 'fr FR', @TEXT{qw(umlaut emoji zalgo rtl_override)}) {
			local %ENV = ($var => _bytes($bad));
			my ($l, $log) = _lingua();
			is($l->language(), 'Unknown', "$var rejected: " . _show($bad));
			ok(_warned($log, qr/^$var contains invalid characters; ignoring$/), 'warned');
		}
	}

	# The first that is set and not empty decides
	local %ENV = (LC_ALL => '', LC_MESSAGES => 'de_DE', LANG => 'fr_FR');
	my ($l) = _lingua();
	is($l->language(), 'German', 'an empty LC_ALL is passed over');
	local $ENV{LC_ALL} = 'C';
	($l) = _lingua();
	is($l->language(), 'Unknown', 'LC_ALL=C stops the search');
};

# -- The request: country inputs -----------------------------------------------

subtest 'GEOIP_COUNTRY_CODE and HTTP_CF_IPCOUNTRY domain' => sub {
	for my $var (qw(GEOIP_COUNTRY_CODE HTTP_CF_IPCOUNTRY)) {
		{
			local %ENV = ($var => $CFG{code_in});
			my ($l) = _lingua();
			is($l->country(), lc($CFG{code_in}), "$var: two capitals");
		}
		for my $bad ('G', 'GBR', 'gb', 'G1', "GB\n", ' GB', @TEXT{qw(umlaut emoji fullwidth arabic_digits)}) {
			local %ENV = ($var => _bytes($bad));
			my ($l, $log) = _lingua();
			is($l->country(), undef, "$var rejected: " . _show($bad));
			ok(_warned($log, qr/^$var contains an invalid country code; ignoring$/), 'warned');
		}
	}
	local %ENV = (HTTP_CF_IPCOUNTRY => 'XX');
	my ($l, $log) = _lingua();
	is($l->country(), undef, "Cloudflare's XX is no answer");
	is_deeply([ _warnings_in($log) ], [], 'and not an error');
};

subtest 'REMOTE_ADDR: range boundaries' => sub {
	my %partition = (
		answered => [
			qw(9.255.255.255 11.0.0.0 126.255.255.255 128.0.0.0 172.15.255.255 172.32.0.0
			192.167.255.255 192.169.0.0 8.8.8.8 ::ffff:8.8.8.8 2001:4860:4860::8888
			1:2:3:4:5:6:7:8)
		],
		local => [
			qw(10.0.0.0 10.255.255.255 127.0.0.0 127.255.255.255 172.16.0.0 172.31.255.255
			192.168.0.0 192.168.255.255 ::1 fc00::1 ::ffff:10.0.0.1)
		],
	);
	for my $ip (@{$partition{answered}}) {
		local %ENV = (REMOTE_ADDR => $ip);
		my ($l) = _lingua();
		is($l->country(), $CFG{mock_country}, "public: $ip");
	}
	for my $ip (@{$partition{local}}) {
		local %ENV = (REMOTE_ADDR => $ip);
		my ($l, $log) = _lingua();
		is($l->country(), undef, "private or loopback: $ip");
		is_deeply([ _warnings_in($log) ], [], 'no warning');
	}
};

subtest 'REMOTE_ADDR: malformed addresses' => sub {
	for my $bad ('256.1.1.1', '1.1.1.256', '1.2.3', '1.2.3.4.5', '999.999.999.999',
		'::ffff:999.999.999.999', '1:2:3:4:5:6:7:8:9', 'gggg::1', ':', 'localhost', '',
		' 8.8.8.8', '8.8.8.8 ', @TEXT{qw(umlaut emoji arabic_digits)}) {
		local %ENV = (REMOTE_ADDR => _bytes($bad));
		my ($l, $log) = _lingua();
		is($l->country(), undef, 'rejected: ' . _show($bad));
		ok(_warned($log, qr/ isn't a valid IP address$/), 'warned');
	}
	local %ENV = ();
	my ($l, $log) = _lingua();
	is($l->country(), undef, 'absent');
	is_deeply([ _warnings_in($log) ], [], 'absent is not an error');
};

subtest 'REMOTE_ADDR: a rejected value cannot forge a log line' => sub {
	local %ENV = (REMOTE_ADDR => "8.8.8.8\nforged line");
	for my $method (qw(country time_zone)) {
		my ($l, $log) = _lingua();
		is($l->$method(), undef, "$method rejects it");
		ok(!(grep { /\n/ } _warnings_in($log)), 'no newline in any warning');
	}
};

subtest 'HTTP_USER_AGENT: domain' => sub {
	my $max = $LIMIT{agent_max};
	my $invalid = qr/^HTTP_USER_AGENT contains invalid characters or exceeds length limit; ignoring$/;
	my $tag = ' (en-GB)';
	my $at_max = ('a' x ($max - length($tag))) . $tag;

	for my $good ('a', 'Mozilla/5.0 (X11; en-GB)', $at_max) {
		local %ENV = (HTTP_USER_AGENT => $good);
		my ($l, $log) = _lingua();
		lives_ok { $l->locale() } 'accepted: ' . _show($good);
		ok(!_warned($log, $invalid), 'no warning');
	}
	for my $bad ("a$at_max", '', "a\tb", @TEXT{qw(umlaut emoji zalgo rtl_override)}) {
		local %ENV = (HTTP_USER_AGENT => _bytes($bad));
		my ($l, $log) = _lingua();
		lives_ok { $l->locale() } 'no die: ' . _show($bad);
		ok(_warned($log, $invalid), 'warned');
	}
	local %ENV = (HTTP_USER_AGENT => "a\n");
	my ($l, $log) = _lingua();
	lives_ok { $l->locale() } 'no die: a trailing newline';
	ok(_warned($log, $invalid), 'a trailing newline is invalid');
};

# -- Methods with arguments ----------------------------------------------------

subtest 'lookup: header tags and default' => sub {
	{
		local %ENV = (HTTP_ACCEPT_LANGUAGE => 'en-GB, fr;q=0, *, english-language-please;q=0.5');
		my ($l) = _lingua(supported => ['fr', 'en']);
		is($l->lookup(), 'en', 'truncated to a supported entry');
		ok(!(grep { /^fr\b|\*/i } @{$l->lookup_chain()}), 'refused and wildcard tags are left out');
	}
	local %ENV = (HTTP_ACCEPT_LANGUAGE => 'ja');
	my ($l) = _lingua();
	is($l->lookup(), undef, 'no default');
	for my $default ('', '0', 'en', 'x' x 1024, @TEXT{qw(umlaut emoji zalgo rtl_override)}) {
		is($l->lookup($default), $default, 'default returned unchanged: ' . _show($default));
	}
};

subtest 'language_headers: content_language domain' => sub {
	local %ENV = (HTTP_ACCEPT_LANGUAGE => 'en');
	my $part = 'a' x $LIMIT{subtag_max};

	for my $good ('a', $part, "en-$part", 'en-GB', 'en, fr') {
		my ($l, $log) = _lingua();
		my %h = @{$l->language_headers(content_language => $good)};
		is($h{'Content-Language'}, $good, 'accepted: ' . _show($good));
		is_deeply([ _warnings_in($log) ], [], 'no warning');
	}
	for my $bad ('', "${part}a", "en-${part}a", 'en_GB', 'en,', "en\r\nSet-Cookie: x", ['en'],
		@TEXT{qw(umlaut emoji zalgo rtl_override)}) {
		my ($l, $log) = _lingua();
		my %h = @{$l->language_headers(content_language => $bad)};
		ok(!exists($h{'Content-Language'}), 'rejected: ' . _show($bad));
		ok(_warned($log, qr/^language_headers: ignoring an invalid content_language$/), 'warned');
	}
	my ($l) = _lingua();
	my %h = @{$l->language_headers(content_language => undef)};
	is($h{'Content-Language'}, 'en', 'undef means the negotiated language');
};

subtest 'language_headers: vary domain' => sub {
	local %ENV = ();
	my $max = $LIMIT{vary_max};

	for my $case (['', 'Accept-Language'], ['*', '*'], ['Cookie', 'Cookie, Accept-Language'],
		['accept-language', 'accept-language'], ['a' x $max, ('a' x $max) . ', Accept-Language']) {
		my ($l, $log) = _lingua();
		my %h = @{$l->language_headers(vary => $case->[0])};
		is($h{Vary}, $case->[1], 'accepted: ' . _show($case->[0]));
		is_deeply([ _warnings_in($log) ], [], 'no warning');
	}
	for my $bad ('a' x ($max + 1), "Cookie\r\nX: y", 'a;b', {}, @TEXT{qw(umlaut emoji zalgo rtl_override)}) {
		my ($l, $log) = _lingua();
		my %h = @{$l->language_headers(vary => $bad)};
		is($h{Vary}, 'Accept-Language', 'rejected: ' . _show($bad));
		ok(_warned($log, qr/^language_headers: ignoring an invalid vary value$/), 'warned');
	}
};

subtest 'script, is_rtl, text_direction: tag domain' => sub {
	local %ENV = ();
	my ($l) = _lingua();
	my $part = 'a' x $LIMIT{subtag_max};

	my %valid = (
		'ar' => 'Arab', 'haw' => 'Latn', 'AR-eg' => 'Arab', 'ar_EG' => 'Arab',
		'az' => 'Latn', 'az-IR' => 'Arab', 'sr-Latn-RS' => 'Latn', 'en-x-Arab' => 'Latn',
		"en-$part" => 'Latn',
	);
	for my $tag (sort keys %valid) {
		is($l->script($tag), $valid{$tag}, "script($tag)");
		is($l->is_rtl($tag), $valid{$tag} eq 'Arab' ? 1 : 0, "is_rtl($tag)");
		is($l->text_direction($tag), $valid{$tag} eq 'Arab' ? 'rtl' : 'ltr', "text_direction($tag)");
	}
	for my $bad ('', 'a', 'abcd', "en-${part}a", 'en-', "ar\n", '*', ['ar'],
		@TEXT{qw(umlaut emoji zalgo rtl_override)}) {
		is($l->script($bad), undef, 'not a tag: ' . _show($bad));
		is($l->is_rtl($bad), 0, 'is_rtl is 0');
		is($l->text_direction($bad), 'ltr', 'text_direction is ltr');
	}
};

subtest 'plural_category: $n boundaries for each rule family' => sub {
	my %cases = (
		en => { 0 => 'other', 1 => 'one', 2 => 'other' },
		fr => { 0 => 'one', 1 => 'one', 2 => 'other' },
		ja => { 0 => 'other', 1 => 'other', 2 => 'other' },
		ar => {
			0 => 'zero', 1 => 'one', 2 => 'two', 3 => 'few', 10 => 'few', 11 => 'many',
			99 => 'many', 100 => 'other', 102 => 'other', 103 => 'few', 111 => 'many',
		},
		ru => {
			0 => 'many', 1 => 'one', 2 => 'few', 4 => 'few', 5 => 'many', 11 => 'many',
			12 => 'many', 14 => 'many', 15 => 'many', 21 => 'one', 22 => 'few',
		},
		he => { 1 => 'one', 2 => 'two', 3 => 'other', 10 => 'many', 0 => 'other' },
		cy => { 0 => 'zero', 3 => 'few', 4 => 'other', 5 => 'other', 6 => 'many', 7 => 'other' },
		ga => { 2 => 'two', 3 => 'few', 6 => 'few', 7 => 'many', 10 => 'many', 11 => 'other' },
		lv => { 0 => 'zero', 1 => 'one', 10 => 'zero', 11 => 'zero', 19 => 'zero', 20 => 'zero', 21 => 'one' },
	);
	for my $code (sort keys %cases) {
		local %ENV = (HTTP_ACCEPT_LANGUAGE => $code);
		my ($l) = _lingua(supported => [$code]);
		for my $n (sort { $a <=> $b } keys %{$cases{$code}}) {
			is($l->plural_category($n), $cases{$code}{$n}, "$code: $n");
		}
	}

	local %ENV = (HTTP_ACCEPT_LANGUAGE => 'en');
	my ($l) = _lingua(supported => ['en']);
	is($l->plural_category(0.999), 'other', '0.999 is cut to 0');
	is($l->plural_category(1.999), 'one', '1.999 is cut to 1');
	is($l->plural_category('1'), 'one', 'a numeric string');
	is($l->plural_category(1_000_000_000), 'other', 'a large number');
};

subtest 'plural_category: invalid $n' => sub {
	local %ENV = (HTTP_ACCEPT_LANGUAGE => 'en');
	my ($l) = _lingua(supported => ['en']);
	throws_ok { $l->plural_category(undef) }
		qr/^plural_category: \$n must be defined at /, 'undef';
	throws_ok { $l->plural_category() }
		qr/^plural_category: \$n must be defined at /, 'no argument';

	my $category = qr/^(?:zero|one|two|few|many|other)$/;
	like($l->plural_category(-1), $category, 'below the minimum of 0: still a category');

	# Not numbers: outside the contract.  No die, but Perl warns
	for my $bad ('', 'many', @TEXT{qw(umlaut emoji arabic_digits)}) {
		local $SIG{__WARN__} = sub { push @stray, $_[0] unless($_[0] =~ /isn't numeric/) };
		like($l->plural_category($bad), $category, 'no die: ' . _show($bad));
	}

	local $ENV{HTTP_ACCEPT_LANGUAGE} = 'ja';
	my ($none) = _lingua(supported => ['en']);
	is($none->plural_category(1), 'other', 'no negotiated language');
};

subtest 'plural_category: Portuguese zero and one' => sub {
	# CLDR: "pt" (Brazil, and any other region) counts 0 as "one";
	# only European Portuguese, pt-PT, does not
	for my $case (['pt-br', 'one'], ['pt', 'one'], ['pt-pt', 'other']) {
		my ($tag, $zero) = @{$case};
		local %ENV = (HTTP_ACCEPT_LANGUAGE => $tag);
		my ($l) = _lingua(supported => [$tag]);
		is($l->language(), 'Portuguese', "$tag: negotiated");
		is($l->plural_category(0), $zero, "$tag: 0");
		is($l->plural_category(1), 'one', "$tag: 1");
		is($l->plural_category(2), 'other', "$tag: 2");
	}
};

subtest 'translation_file: $dir domain' => sub {
	my $tmp = File::Temp->newdir();
	my $dir = $tmp->dirname();
	_write(File::Spec->catfile($dir, 'en.json'), '{}');
	local %ENV = (HTTP_ACCEPT_LANGUAGE => 'en');
	my ($l, $log) = _lingua();

	is($l->translation_file($dir), "$dir/en.json", 'typical');
	is($l->translation_file(undef), undef, 'undef');
	is($l->translation_file("$dir/absent"), undef, 'no such directory');
	is($l->translation_file($dir . ('/x' x 4096)), undef, 'longer than any path');
	is_deeply([ _warnings_in($log) ], [], 'none of those is warned about');

	for my $bad ('', [], {}, "$dir/..", '..', 'a..b', "$dir\0") {
		@{$log} = ();
		is($l->translation_file($bad), undef, 'unsafe: ' . _show($bad));
		ok(_warned($log, qr/^translation_file: unsafe directory '[\x20-\x7e]*' rejected$/), 'warned');
	}

	# A directory name outside ASCII, encoded as the file system expects
	for my $name (@TEXT{qw(umlaut emoji zalgo rtl_override)}) {
		my $sub = "$dir/" . _bytes($name);
		SKIP: {
			skip 'the file system refuses the name', 1 unless(mkdir($sub));
			_write("$sub/en.json", '{}');
			is($l->translation_file($sub), "$sub/en.json", 'bytes unchanged: ' . _show($name));
		}
	}
};

subtest 'translation_file: $ext domain, with the language variants' => sub {
	my $tmp = File::Temp->newdir();
	my $dir = $tmp->dirname();
	_write("$dir/$_", '{}') for(qw(en.json en-gb.json en.p en.a-1));
	local %ENV = (HTTP_ACCEPT_LANGUAGE => 'en-gb');
	my ($l, $log) = _lingua(supported => ['en-gb']);

	is($l->translation_file($dir), "$dir/en-gb.json", 'the variant first');
	is($l->translation_file($dir, undef), "$dir/en-gb.json", 'undef means json');
	is($l->translation_file($dir, '.json'), "$dir/en-gb.json", 'one leading dot');
	is($l->translation_file($dir, 'p'), "$dir/en.p", 'one character, plain code');
	is($l->translation_file($dir, 'a-1'), "$dir/en.a-1", 'every class of character');
	is($l->translation_file($dir, 'x' x 4096), undef, 'longer than any file name');
	is_deeply([ _warnings_in($log) ], [], 'no warning');

	for my $bad ('', '.', '..json', 'js on', "json\n", 'a/b', 'a_b', ['json'],
		@TEXT{qw(umlaut emoji zalgo rtl_override)}) {
		@{$log} = ();
		is($l->translation_file($dir, $bad), undef, 'unsafe: ' . _show($bad));
		ok(_warned($log, qr/^translation_file: unsafe extension '[\x20-\x7e]*' rejected$/), 'warned');
	}
};

subtest 'time_zone: zone file domain' => sub {
	my $tmp = File::Temp->newdir();
	my $file = $tmp->dirname() . '/timezone';
	my $max = $LIMIT{zone_max};
	my $read = $LIMIT{zone_file_max};
	local $CGI::Lingua::ZONE_FILE = $file;
	local %ENV = ();

	# Make the fall-back fail too, so that only the file can answer
	my $has_dtz = eval { require DateTime::TimeZone::Local; 1 };
	Test::Mockingbird::mock('DateTime::TimeZone::Local', 'TimeZone', sub { die "no zone\n" }) if($has_dtz);

	for my $case (['U', 'U'], ['Z' x $max, 'Z' x $max], ['Etc/GMT+8', 'Etc/GMT+8'],
		[" \nUTC\n", 'UTC'], ['Europe/London extra', 'Europe/London'],
		[(' ' x ($read - 3)) . 'UTC', 'UTC']) {
		_write($file, $case->[0]);
		my ($l) = _lingua();
		is($l->time_zone(), $case->[1], 'zone from ' . _show($case->[0]));
	}
	for my $bad ('', ' ', 'Z' x ($max + 1), '1UTC', '/etc', '<x>', (' ' x $read) . 'UTC',
		@TEXT{qw(umlaut emoji zalgo rtl_override)}) {
		_write($file, _bytes($bad));
		my ($l, $log) = _lingua();
		is($l->time_zone(), undef, 'rejected: ' . _show($bad));
		ok(_warned($log, qr/^Couldn't determine the timezone$/), 'warned');
	}
	Test::Mockingbird::unmock('DateTime::TimeZone::Local', 'TimeZone') if($has_dtz);
};

# -- Interactions --------------------------------------------------------------

subtest 'combined boundaries' => sub {
	my $max = $LIMIT{header_max};
	my $header = 'fr;q=0.001,' . (' ' x ($max - 18)) . 'de;q=0';
	$header .= ' ' x ($max - length($header));
	local %ENV = (HTTP_ACCEPT_LANGUAGE => $header);

	my ($l) = _lingua(supported => 'fr', timeout => '0.001', ip_api_key => 'k' x $LIMIT{api_key_max});
	is($l->language(), 'French', 'longest header, smallest q, shortest list and timeout, longest key');
	($l) = _lingua(supported => [], timeout => 99999);
	is($l->language(), 'Unknown', 'longest header, empty list, largest timeout');
	is($l->language_code_alpha2(), undef, 'no code');
	is($l->sublanguage_code(), undef, 'no region');
	is($l->content_language(), undef, 'no tag');
};

subtest 'failures leave global state alone' => sub {
	local %ENV = (HTTP_ACCEPT_LANGUAGE => _bytes($TEXT{emoji}), REMOTE_ADDR => 'junk');
	my %before = %ENV;
	my ($l) = _lingua();
	local $_ = 'untouched';
	local $@ = "earlier error\n";
	local $! = 1;
	my $errno = $! + 0;

	$l->language();
	$l->country();
	$l->locale();
	$l->lookup_chain();
	$l->translation_file('..');
	$l->script($TEXT{emoji});

	is($@, "earlier error\n", '$@');
	is($! + 0, $errno, '$!');
	is($_, 'untouched', '$_');
	is_deeply(\%ENV, \%before, '%ENV');
};

is_deeply(\@stray, [], 'no unexpected Perl warnings');

Test::Mockingbird::restore_all();
done_testing();
