#!/usr/bin/env perl

# Path coverage: one subtest per routine (or per small family), and in it one
# case per path through the routine's control flow graph, including implicit
# "else" branches and early returns.  Paths are labelled "P1", "P2", ...
# Loops are taken zero, one and several times where the code allows it.
#
# Everything upstream is faked, so no network or geo database is used.
# Paths that need a module to be missing run in a child perl.

use strict;
use warnings;

use File::Spec;
use File::Temp ();
use JSON::PP ();
use Readonly;
use Test::Most;
use Test::Mockingbird;
use Test::Returns;

use CGI::Lingua;

Readonly my %CFG => (
	ip        => '8.8.8.8',
	baidu_ip  => '185.10.104.1',
	broken_ip => '45.128.139.41',
	private   => '10.0.0.1',
	absent    => 0,
	present   => 1,
	unknown   => -1,
	too_many  => 429,
	not_found => 404,
	few_fds   => 64,
);

my $HAS_PERMS = eval { require Test::Permissions; Test::Permissions->import(qw(:revoke :guard)); 1 };
my $HAS_LWP = eval { require LWP::Simple::WithCache; 1 };
my $HAS_JSON = eval { require JSON::Parse; 1 };
my $HAS_THROTTLED = eval { require LWP::UserAgent::Throttled; require HTTP::Response; 1 };
my $HAS_DB = eval {
	require Locale::Object::Country;
	Locale::Object::Country->new(code_alpha2 => 'gb')->name();
	1;
};

# ---------------------------------------------------------------------------
# Fixtures
# ---------------------------------------------------------------------------

{
	package Path::Logger;
	sub new { return bless { log => [] }, shift }
	for my $level (qw(trace debug info notice warn error)) {
		no strict 'refs';
		*{$level} = sub { push @{$_[0]{log}}, "$level: " . join('', grep { defined } @_[1 .. $#_]) };
	}
	sub said { my ($self, $re) = @_; return scalar grep { $_ =~ $re } @{$self->{log}} }

	package Path::Cache;
	sub new { my ($class, %store) = @_; return bless { store => {%store}, got => [], set => [], removed => [] }, $class }
	sub get { my ($self, $key) = @_; push @{$self->{got}}, $key; return $self->{store}{$key} }
	sub set { my ($self, $key, $value) = @_; push @{$self->{set}}, $key; return $self->{store}{$key} = $value }
	sub remove { my ($self, $key) = @_; push @{$self->{removed}}, $key; return delete $self->{store}{$key} }

	package Path::Info;
	sub new { my ($class, $code) = @_; return bless { code => $code }, $class }
	sub lang { return $_[0]{code}->() }

	# A Locale::Object::Country with a chosen official language
	package Path::Country;
	sub new { my ($class, %args) = @_; return bless {%args}, $class }
	sub name { return $_[0]{name} }
	sub code_alpha2 { return $_[0]{code} }
	sub languages_official { return @{$_[0]{official}} }

	# Stands for every local geo database
	package Path::Geo;
	sub new { my ($class, %args) = @_; return bless {%args}, $class }
	sub inet_atocc { return $_[0]{answer} }
	sub country_code_by_addr { return $_[0]{answer} }
	sub LookUp { return ($_[0]{answer}) }
	sub time_zone { return $_[0]{zone} }
	sub record_for_address { return ref($_[0]{record}) eq 'CODE' ? $_[0]{record}->() : $_[0]{record} }
}

# No test may reach the network
sub block_network
{
	Test::Mockingbird::mock('LWP::Simple::WithCache', 'get', sub { return }) if $HAS_LWP;
	Test::Mockingbird::mock('LWP::UserAgent::Throttled', 'send_request', sub { die "blocked\n" }) if $HAS_THROTTLED;
	Test::Mockingbird::mock('CGI::Lingua', '_resolve_country_via_whois', sub {});
	return;
}

# LWP::Simple's get() has a prototype, so mocking and restoring it warn
sub reset_mocks
{
	local $SIG{__WARN__} = sub {};
	Test::Mockingbird::restore_all();
	block_network();
	return;
}

{
	local $SIG{__WARN__} = sub {};
	block_network();
}

# An object with a spy logger and no local geo database
sub obj
{
	my (%args) = @_;
	my $l = CGI::Lingua->new(supported => ['en'], %args);
	my $spy = Path::Logger->new();
	$l->{logger} = $spy;
	@{$l}{qw(_have_mmdb _have_ipcountry _have_geoip _have_geoipfree)} = ($CFG{absent}) x 4;
	return ($l, $spy);
}

# Run a block and return the warnings it raised
sub warnings_from(&)
{
	my $code = shift;
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, $_[0] };
	$code->();
	return join('', @warnings);
}

# Kept now: subtests empty %ENV
my @COVER = grep { /^-MDevel::Cover\b/ } split(/\s+/, $ENV{HARNESS_PERL_SWITCHES} // '');

# Kept now too: without these Windows cannot start a child at all
my %SYSTEM = map { $_ => $ENV{$_} } grep { defined $ENV{$_} }
	qw(PATH PATHEXT SystemRoot SystemDrive ComSpec windir TEMP TMP);

# Run $script in a fresh perl, with coverage if the parent has it
sub child
{
	my ($script, @hidden) = @_;
	my $options = ref($hidden[0]) ? shift(@hidden) : {};

	my $fh = File::Temp->new(SUFFIX => '.pl');
	print {$fh} "use strict;\nuse warnings;\n$script";
	close($fh);

	my @switches = @COVER;
	push @switches, '-MTest::Without::Module=' . join(',', @hidden) if @hidden;

	local @ENV{keys %SYSTEM} = values %SYSTEM;
	local $ENV{PERL5LIB} = join($^O eq 'MSWin32' ? ';' : ':', grep { !ref } @INC);
	my $command = join(' ', map { qq{"$_"} } $^X, @switches, $fh->filename());
	$command = "ulimit -n $options->{ulimit}; $command" if $options->{ulimit};
	my $output = qx($command 2>&1);
	return $output || 'child printed nothing';
}

my $HAS_WITHOUT = eval { require Test::Without::Module; 1 };

# A new object for a request, with no network
sub for_request
{
	my (%args) = @_;
	return obj(dont_use_ip => 1, %args);
}

# ---------------------------------------------------------------------------
# Construction
# ---------------------------------------------------------------------------

subtest 'new(): called as a function' => sub {
	my $spy = Path::Logger->new();

	# P1: blessed logger that can error() is told, then croak
	throws_ok { CGI::Lingua::new(undef, supported => ['en'], logger => $spy) } qr/use ->new\(\) not ::new\(\)/, 'P1';
	ok($spy->said(qr/^error: .*not ::new/), 'P1: logged');
	# P2: any other logger: croak only
	throws_ok { CGI::Lingua::new(undef, logger => bless({}, 'Path::Nothing')) } qr/not ::new\(\)/, 'P2: an object';
	throws_ok { CGI::Lingua::new(undef, supported => ['en'], logger => []) } qr/not ::new\(\)/, 'P2';
	# P3: no arguments: Params::Get croaks first, so there is no fourth path
	throws_ok { CGI::Lingua::new(undef) } qr/Usage/, 'P3';
};

subtest 'new(): guards and early exits' => sub {
	local %ENV = ();

	# P4: a logger without the three methods
	throws_ok { CGI::Lingua->new(supported => ['en'], logger => bless({}, 'Path::Nothing')) }
		qr/^Logger must be a blessed object/, 'P4';
	{
		package Path::WarnOnly;
		sub warn { }
	}
	throws_ok { CGI::Lingua->new(supported => ['en'], logger => bless({}, 'Path::WarnOnly')) }
		qr/^Logger must be a blessed object/, 'P4: only some of the methods';
	{
		package Path::Auto;
		our $AUTOLOAD;
		sub AUTOLOAD { return }
		sub DESTROY { }
	}
	lives_ok { CGI::Lingua->new(supported => ['en'], info => bless({}, 'Path::Auto')) } 'lang() through AUTOLOAD';
	# P5: no list: the logger is told, then croak
	{
		my $spy = Path::Logger->new();
		my $guard = mock_scoped('Object::Configure', 'configure', sub { return { %{$_[1]}, logger => $spy } });
		throws_ok { CGI::Lingua->new(logger => $spy) } qr/^You must give a list/, 'P5';
		ok($spy->said(qr/^error: You must give/), 'P5: logged');
	}
	# P6: no list and no logger
	{
		my $guard = mock_scoped('Object::Configure', 'configure', sub { return { %{$_[1]}, logger => undef } });
		throws_ok { CGI::Lingua->new(logger => undef) } qr/^You must give a list/, 'P6';
	}
	reset_mocks();
	# P7: info without lang()
	throws_ok { CGI::Lingua->new(supported => ['en'], info => {}) } qr/^info must be an object/, 'P7';
	# P8: supported_languages stands in
	is_deeply(CGI::Lingua->new(supported_languages => ['fr'])->{_supported}, ['fr'], 'P8');
	# P9: an unusable cache is dropped and reported
	my @log;
	ok(!defined(CGI::Lingua->new(supported => ['en'], cache => {}, logger => \@log)->{_cache}), 'P9');
	returns_ok(CGI::Lingua->new(supported => 'en'), { type => 'object' }, 'P10: the plain path');
};

subtest '_check_supported(): type, length, and the loop over entries' => sub {
	throws_ok { CGI::Lingua::_check_supported({}, undef) } qr/must be an array ref/, 'P1: wrong reference';
	throws_ok { CGI::Lingua::_check_supported('e', undef) } qr/must be the short code/, 'P2: too short';
	throws_ok { CGI::Lingua::_check_supported('english', undef) } qr/must be the short code/, 'P3: too long';
	is_deeply(CGI::Lingua::_check_supported([], undef), [], 'P4: the loop runs no times');
	is_deeply(CGI::Lingua::_check_supported('en', undef), ['en'], 'P5: once, from a string');

	my $got;
	my $warnings = warnings_from { $got = CGI::Lingua::_check_supported(['fr', 'x y', 'en-uk', [], undef], undef) };
	is_deeply($got, ['fr', 'en-gb'], 'P6: several: kept, dropped, rewritten');
	like($warnings, qr/Ignoring 'x y'.*Resetting country code to GB/s, 'P6: both reported');
};

subtest '_notify(): logger or carp' => sub {
	my $spy = Path::Logger->new();

	CGI::Lingua::_notify($spy, 'to the logger');
	ok($spy->said(qr/^warn: to the logger/), 'P1');
	like(warnings_from { CGI::Lingua::_notify(undef, 'no logger') }, qr/no logger/, 'P2: none');
	like(warnings_from { CGI::Lingua::_notify('name', 'a string') }, qr/a string/, 'P3: not an object');
	like(warnings_from { CGI::Lingua::_notify(bless({}, 'Path::Mute'), 'mute') }, qr/mute/, 'P4: cannot warn');
};

subtest 'new() on an object: a copy, with each optional argument' => sub {
	local %ENV = ();
	my ($original, $spy) = obj();

	my $plain = $original->new(debug => 1);	# P1: nothing to check
	is_deeply($plain->{_supported}, ['en'], 'P1');

	my $copy = $original->new(
		supported => ['fr', ''],
		geo_providers => ['nobody'],
		timezone_providers => ['nobody'],
		timeout => 'soon',
	);
	is_deeply($copy->{_supported}, ['fr'], 'P2: supported is checked');
	is_deeply($copy->{_geo_providers}, [], 'P3: geo_providers is checked');
	is_deeply($copy->{_timezone_providers}, [], 'P4: timezone_providers is checked');
	is($copy->{timeout}, 10, 'P5: timeout is checked');
	is(scalar(grep { /^warn: Ignoring/ } @{$spy->{log}}), 4, "the original's logger is told of each");

	# P6: the copy's own logger is preferred
	my $mine = Path::Logger->new();
	$original->new(timeout => 'x', logger => $mine);
	ok($mine->said(qr/Ignoring timeout/), 'P6');

	throws_ok { $original->new(ip_api_key => 'a b') } qr/ip_api_key contains/, 'P7: a bad key';

	# P8: whose logger hears of it: the copy's, or with none at all, carp
	my %bad = (supported => [''], geo_providers => ['x'], timezone_providers => ['x'], timeout => 'x');
	my $heard = Path::Logger->new();
	$original->new(%bad, logger => $heard);
	is(scalar(grep { /^warn: Ignoring/ } @{$heard->{log}}), 4, 'P8: the given logger');
	$original->{logger} = undef;
	my $warned = warnings_from { $original->new(%bad) };
	is(scalar(() = $warned =~ /^Ignoring/mg), 4, 'P9: no logger');
};

subtest 'new() on an object: its logger is treated as new() treats one' => sub {
	local %ENV = (GEOIP_COUNTRY_CODE => 'bad');
	my ($original) = obj(geo_providers => []);

	# P1: a raw form is built into a logger, and hears what follows
	my (@log, %args);
	%args = (logger => \@log, timeout => 'x');
	my $copy = $original->new(\%args);
	isa_ok($copy->{logger}, 'Log::Abstraction', 'P1');
	ok((grep { $_->{message} =~ /Ignoring timeout/ } @log), 'P1: told of the other arguments');
	lives_ok { $copy->country() } 'P1: can be used';
	is(ref($args{logger}), 'ARRAY', "P1: the caller's hash is left alone");

	# P2: a good object is kept as it is
	my $spy = Path::Logger->new();
	is($original->new(logger => $spy)->{logger}, $spy, 'P2');
	# P3: an object that cannot log is refused
	throws_ok { $original->new(logger => bless({}, 'Path::Nothing')) } qr/^Logger must be a blessed object/, 'P3';
};

subtest '_check_logger()' => sub {
	lives_ok { CGI::Lingua::_check_logger($_) } 'not an object' for (undef, [], 'file');
	lives_ok { CGI::Lingua::_check_logger(Path::Logger->new()) } 'all three methods';
	throws_ok { CGI::Lingua::_check_logger(bless({}, 'Path::Nothing')) } qr/^Logger must be/, 'none';
};

subtest 'from_env()' => sub {
	throws_ok { CGI::Lingua->from_env([]) } qr/^from_env: env must be a hash reference/, 'P1';
	my $l = CGI::Lingua->from_env({ HTTP_ACCEPT_LANGUAGE => 'fr', REMOTE_ADDR => {}, OTHER => 1 }, supported => ['fr']);
	is_deeply($l->_env(), { HTTP_ACCEPT_LANGUAGE => 'fr' }, 'P2: only request strings are copied');
	my $copy = $l->from_env({}, supported => ['en']);
	is_deeply($copy->_env(), {}, 'P3: on an object: a fresh object, empty loop');
	local %ENV = (REMOTE_ADDR => $CFG{ip});
	my ($plain) = obj();
	is($plain->_env(), \%ENV, '_env(): no copy, so %ENV');
};

subtest '_check_providers(): every kind of entry' => sub {
	my %known = (n => { url => 'u', field => 'f' });
	my $run = sub { return CGI::Lingua::_check_providers('arg', $_[0], \%known, ['n'], Path::Logger->new()) };

	is(scalar(@{$run->(undef)}), 1, 'P1: the default');
	is(scalar(@{$run->('n')}), 1, 'P2: one name');
	throws_ok { $run->({}) } qr/^arg must be an array ref/, 'P3: another reference';
	is_deeply($run->([]), [], 'P4: empty loop');
	is_deeply(
		[ map { $_->{name} } @{$run->([
			'n',	# P5: a known name
			{ url => 'https://h/{ip}', field => 'a' },	# P6: a good hash
			{},	# P7: no url
			{ url => [], field => 'a' },	# P8: url a reference
			{ url => 'h', field => 'a' },	# P9: url of the wrong shape
			{ url => 'https://h/{ip}' },	# P10: no field
			{ url => 'https://h/{ip}', field => [] },	# P11: field a reference
			{ url => 'https://h/{ip}', field => 'a b' },	# P12: bad field
			[],	# P13: another reference
			undef,	# P14
			'other',	# P15: unknown name
		])} ],
		[ 'n', 'h' ], 'P5 to P15');
	is(scalar(@{CGI::Lingua::_check_geo_providers(undef, undef)}), 1, 'geo default');
	is(scalar(@{CGI::Lingua::_check_timezone_providers(undef, undef)}), 1, 'time zone default');
};

subtest '_check_ip_api_key() and _check_timeout()' => sub {
	lives_ok { CGI::Lingua::_check_ip_api_key(undef) } 'key P1: none';
	lives_ok { CGI::Lingua::_check_ip_api_key('') } 'key P2: empty';
	lives_ok { CGI::Lingua::_check_ip_api_key('abc') } 'key P3: good';
	throws_ok { CGI::Lingua::_check_ip_api_key([]) } qr/invalid characters/, 'key P4: reference';
	throws_ok { CGI::Lingua::_check_ip_api_key('a b') } qr/invalid characters/, 'key P5: bad';

	is(CGI::Lingua::_check_timeout(undef), 10, 'timeout P1: default');
	is(CGI::Lingua::_check_timeout('3'), 3, 'timeout P2: good');
	my $spy = Path::Logger->new();
	is(CGI::Lingua::_check_timeout($_, $spy), 10, 'timeout P3 to P5') for ([], 'x', 0);
};

subtest '_untaint_ip() and _build_cache_key()' => sub {
	local %ENV = ();
	is(CGI::Lingua::_untaint_ip(undef), undef, 'ip P1: undef');
	is(CGI::Lingua::_untaint_ip([]), undef, 'ip P2: reference');
	is(CGI::Lingua::_untaint_ip('x'), undef, 'ip P3: wrong shape');
	is(CGI::Lingua::_untaint_ip('::1'), '::1', 'ip P4');

	my $key = sub { return CGI::Lingua::_build_cache_key($_[0], { supported => $_[1] }, 'CGI::Lingua', $_[2], $_[3] || {}) };
	is($key->('x', ['en']), undef, 'key P1: no address, no key');
	is($key->($CFG{ip}, ['en', 'fr']), "$CFG{ip}/en/fr", 'key P2: no language');
	is($key->($CFG{ip}, 'en'), "$CFG{ip}/en", 'key P3: supported is a string');
	is($key->($CFG{ip}, [undef, [], 'x y']), "$CFG{ip}/", 'key P4: nothing usable');
	is($key->($CFG{ip}, ['en'], Path::Info->new(sub { 'de' })), "$CFG{ip}/de/en", 'key P5: lang=');
	is($key->($CFG{ip}, ['en'], undef, { HTTP_ACCEPT_LANGUAGE => 'it, es' }), "$CFG{ip}/it,es/en", 'key P6: header');
	is($key->($CFG{ip}, ['en'], undef, { HTTP_ACCEPT_LANGUAGE => '  ' }), "$CFG{ip}/en", 'key P7: only spaces');
};

subtest '_info_lang() and _cache_call()' => sub {
	my ($l, $spy) = obj();
	my $info = sub { return Path::Info->new($_[0]) };

	is(CGI::Lingua::_info_lang(undef), undef, 'info P1: none');
	is(CGI::Lingua::_info_lang($info->(sub { die "no\n" })), undef, 'info P2: dies');
	is(CGI::Lingua::_info_lang($info->(sub { undef })), undef, 'info P3: undef');
	is(CGI::Lingua::_info_lang($info->(sub { '' })), undef, 'info P4: empty');
	is(CGI::Lingua::_info_lang($info->(sub { 'fr' })), 'fr', 'info P5: good');
	is(CGI::Lingua::_info_lang($info->(sub { [] }), $l), undef, 'info P6: reference, reported');
	is(CGI::Lingua::_info_lang($info->(sub { '<' })), undef, 'info P7: bad, nobody to tell');
	is($spy->said(qr/lang parameter contains invalid/), 1, 'one report');

	my $cache = Path::Cache->new(k => 'v');
	is($l->_cache_call($cache, 'get', 'k'), 'v', 'cache P1: it works');
	is($l->_cache_call($cache, 'nothing'), undef, 'cache P2: dies; the object warns');
	ok($spy->said(qr/^warn: Cache nothing failed/), 'cache P2: reported');

	my $params = Path::Logger->new();
	CGI::Lingua::_cache_call({ logger => $params }, $cache, 'nothing');
	ok($params->said(qr/Cache nothing failed/), 'cache P3: new() has only its arguments');
	like(warnings_from { CGI::Lingua::_cache_call('CGI::Lingua', $cache, 'nothing') },
		qr/Cache nothing failed/, 'cache P4: neither');
	{
		package Path::Quiet;
		use overload bool => sub { 0 }, q{""} => sub { '' }, fallback => 0;
	}
	Test::Mockingbird::mock('Path::Cache', 'get', sub { die bless {}, 'Path::Quiet' });
	$l->_cache_call($cache, 'get', 'k');
	ok($spy->said(qr/Cache get failed: unknown error/), 'cache P5: an error with no words');
	reset_mocks();
};

subtest '_cache_get_valid(), _thaw_state() and _malformed_fields()' => sub {
	my $cache = Path::Cache->new(good => 'en', bad => '<', ref => {});
	my ($l) = obj(cache => $cache);
	my $re = qr/^[a-z]+\z/;

	is($l->_cache_get_valid('none', $re), undef, 'valid P1: a miss');
	is($l->_cache_get_valid('good', $re), 'en', 'valid P2: good');
	is($l->_cache_get_valid('bad', $re), undef, 'valid P3: wrong shape');
	is($l->_cache_get_valid('ref', $re), undef, 'valid P4: a reference');
	is_deeply($cache->{removed}, ['bad', 'ref'], 'both removed');

	is(CGI::Lingua::_thaw_state(undef), undef, 'thaw P1');
	is(CGI::Lingua::_thaw_state('{'), undef, 'thaw P2: not JSON');
	is(CGI::Lingua::_thaw_state('[]'), undef, 'thaw P3: not an object');
	is_deeply(CGI::Lingua::_thaw_state('{}'), {}, 'thaw P4');
	is_deeply(
		[ CGI::Lingua::_malformed_fields({ _country => [], _slanguage => '<', _rlanguage => 'English' }) ],
		[ '_country', '_slanguage' ], 'malformed: reference, wrong shape, good and absent');
};

subtest 'new(): restoring from the cache' => sub {
	local %ENV = (REMOTE_ADDR => $CFG{ip});
	my $make = sub {
		my ($entry, %args) = @_;
		my $cache = Path::Cache->new();
		no warnings 'redefine';
		local *Path::Cache::get = sub { push @{$_[0]{got}}, $_[1]; return $entry };
		return (CGI::Lingua->new(supported => ['en'], cache => $cache, %args), $cache);
	};

	my ($l, $cache) = $make->(undef);
	ok(!defined($l->{_country}), 'P1: nothing saved');
	($l) = $make->('rubbish');
	ok(!defined($l->{_country}), 'P2: not JSON');
	{
		my @log;
		($l, $cache) = $make->('{"_country":"<"}', logger => \@log);
		is(scalar(@{$cache->{removed}}), 1, 'P3: malformed: removed');
	}
	($l) = $make->('{"_country":"gb","_slanguage":"French"}');
	is($l->{_slanguage}, 'French', 'P4: restored');
	($l) = $make->('{"_country":"gb","_slanguage":"French"}', info => Path::Info->new(sub { 'de' }));
	ok(!defined($l->{_slanguage}) && ($l->{_country} eq 'gb'), 'P5: lang= discards the language only');
	{
		local $ENV{REMOTE_ADDR} = 'nonsense';
		($l, $cache) = $make->('{"_country":"gb"}');
		is(scalar(@{$cache->{got}}), 0, 'P6: no key, no look-up');
	}
	delete $l->{_cache};
};

subtest '_find_language(): a cache entry holding only some of the fields' => sub {
	# Only a foreign write can make these: DESTROY saves the language fields
	# together
	local %ENV = (REMOTE_ADDR => $CFG{ip}, HTTP_ACCEPT_LANGUAGE => 'en-gb');
	for my $entry ('{"_sublanguage":"Kept"}', '{"_slanguage":"Kept","_sublanguage":"Kept"}') {
		my $cache = Path::Cache->new();
		no warnings 'redefine';
		local *Path::Cache::get = sub { return ($_[1] =~ /^\Q$CFG{ip}\E/) ? $entry : undef };
		my $l = CGI::Lingua->new(supported => ['en-gb'], cache => $cache, dont_use_ip => 1);
		my $requested;
		my $warnings = warnings_from { $requested = $l->requested_language() };
		delete $l->{_cache};

		is($l->language(), 'English', "$entry: language()");
		like($requested, qr/^English \(/, "$entry: requested_language()");
		unlike($l->sublanguage(), qr/Kept/, "$entry: nothing left over");
		is($warnings, '', "$entry: quietly");
	}
};

subtest 'DESTROY: every exit' => sub {
	local %ENV = (REMOTE_ADDR => $CFG{ip});
	lives_ok { CGI::Lingua->DESTROY() } 'P1: not an object';
	{
		local %ENV = ();
		my ($l) = obj(cache => Path::Cache->new());
		lives_ok { $l->DESTROY() } 'P2: no REMOTE_ADDR';
	}
	my ($l) = obj();
	lives_ok { $l->DESTROY() } 'P3: no cache';

	my $cache = Path::Cache->new();
	($l) = obj(cache => $cache);
	{
		local $ENV{REMOTE_ADDR} = 'nonsense';
		$l->DESTROY();
	}
	$l->DESTROY();
	is(scalar(@{$cache->{set}}), 0, 'P4: no key; P5: nothing to add');

	$l->{_country} = 'gb';
	$l->DESTROY();
	is(scalar(@{$cache->{set}}), 1, 'P6: added');
	$l->DESTROY();
	is(scalar(@{$cache->{set}}), 1, 'P7: already there');
	$cache->{store}{ $cache->{set}[0] } = '{"_country":"<"}';
	$l->DESTROY();
	is(scalar(@{$cache->{set}}), 2, 'P8: a malformed entry is replaced');
	delete $l->{_cache};

	# P9: at global destruction nothing is done
	my $out = child(<<'CHILD');
use CGI::Lingua;
$ENV{REMOTE_ADDR} = '8.8.8.8';
{ package C; sub get {} sub set { print "SET\n" } sub remove {} }
our $l = CGI::Lingua->new(supported => ['en'], cache => bless({}, 'C'));
$l->{_country} = 'gb';
$l->{self} = $l;
print "END\n";
CHILD
	like($out, qr/^END$/m, 'P9: the child ran');
	unlike($out, qr/^SET$/m, 'P9: nothing saved');
};

subtest 'DESTROY: the bytes new() decoded are not decoded again' => sub {
	local %ENV = (REMOTE_ADDR => $CFG{ip}, HTTP_CF_IPCOUNTRY => 'GB');
	my $key = CGI::Lingua::_build_cache_key($CFG{ip}, { supported => ['en'] }, 'CGI::Lingua');
	my $run = sub {
		my ($change) = @_;
		my $cache = Path::Cache->new($key => '{"_country":"gb"}');
		my $l = CGI::Lingua->new(supported => ['en'], cache => $cache);
		$l->language();
		$change->($cache) if $change;
		my $spy = Test::Mockingbird::spy('CGI::Lingua', '_thaw_state');
		$l->DESTROY();
		my @calls = $spy->();
		reset_mocks();
		delete $l->{_cache};
		return (scalar(@calls), $cache->{store}{$key});
	};

	my ($decodes, $entry) = $run->();
	is($decodes, 0, 'P1: unchanged: not decoded');
	ok(($entry =~ /_slanguage/) && ($entry =~ /_country/), 'P1: and still added to');
	($decodes, $entry) = $run->(sub { $_[0]{store}{$key} = 'junk' });
	is($decodes, 1, 'P2: changed: decoded');
	like($entry, qr/_slanguage/, 'P2: and replaced');
	($decodes) = $run->(sub { delete $_[0]{store}{$key} });
	is($decodes, 1, 'P3: gone');
};

# ---------------------------------------------------------------------------
# The accessors and what they derive
# ---------------------------------------------------------------------------

subtest 'Accessors: negotiate on first use, or answer from memory' => sub {
	local %ENV = (HTTP_ACCEPT_LANGUAGE => 'en-gb');
	for my $method (qw(language preferred_language name sublanguage language_code_alpha2
		code_alpha2 sublanguage_code_alpha2 sublanguage_code requested_language)) {
		my ($l) = for_request(supported => ['en-gb']);
		my $first = $l->$method();	# P1: not yet negotiated
		returns_ok($first, { type => 'string' }, "$method P1");
		is($l->$method(), $first, "$method P2: remembered");
	}
	my ($l) = for_request();
	$l->{_slanguage} = 'English';
	$l->{_sublanguage_code_alpha2} = 'gb';
	is($l->sublanguage_code(), 'gb', 'sublanguage_code P3: only the two letter field');
};

subtest 'lookup_chain() and lookup()' => sub {
	my $chain = sub {
		local %ENV = defined($_[0]) ? (HTTP_ACCEPT_LANGUAGE => $_[0]) : ();
		my ($l) = for_request();
		return $l->lookup_chain();
	};

	is_deeply($chain->(undef), [], 'P1: no preference');
	is_deeply($chain->('fr;q=0'), [], 'P2: everything refused');
	is_deeply($chain->('en, *;q=0, fr;q=0'), ['en'], 'P3: a refusal that is not a tag');
	is_deeply($chain->('*'), [], 'P4: not a language range');
	is_deeply($chain->('en'), ['en'], 'P5: inner loop once');
	is_deeply($chain->('zh-Hant-CN-x-ab'), ['zh-Hant-CN-x-ab', 'zh-Hant-CN', 'zh-Hant', 'zh'], 'P6: a lone letter goes too');
	is_deeply($chain->('en-gb, en'), ['en-GB', 'en'], 'P7: no repeats');
	is_deeply($chain->('en, fr-CA, fr-CA;q=0'), ['en', 'fr'], 'P8: refused is not offered');

	local %ENV = (HTTP_ACCEPT_LANGUAGE => 'fr-CA');
	my ($l) = for_request(supported => ['en_GB', 'fr', 'FR']);
	is($l->lookup('en'), 'fr', 'lookup P1: found; the first spelling wins');
	($l) = for_request(supported => []);
	is($l->lookup('d'), 'd', 'lookup P2: empty list, default');
	is($l->lookup(), undef, 'lookup P3: no default');
};

subtest 'content_language() and language_headers()' => sub {
	my $with = sub {
		local %ENV = (HTTP_ACCEPT_LANGUAGE => $_[0]);
		my ($l, $spy) = for_request(supported => ['en-gb', 'en']);
		$l->language();
		return ($l, $spy);
	};
	is(($with->('fr'))[0]->content_language(), undef, 'P1: no language');
	is(($with->('en'))[0]->content_language(), 'en', 'P2: no region');
	is(($with->('en-gb'))[0]->content_language(), 'en-GB', 'P3: both');

	my ($l, $spy) = $with->('en');
	is_deeply($l->language_headers(), ['Content-Language' => 'en', Vary => 'Accept-Language'], 'headers P1: negotiated, no vary');
	is_deeply($l->language_headers(content_language => 'de', vary => '*'),
		['Content-Language' => 'de', Vary => '*'], 'headers P2: given; "*"');
	is_deeply($l->language_headers(content_language => [], vary => []), [Vary => 'Accept-Language'], 'headers P3: both refused');
	is_deeply($l->language_headers(content_language => '<', vary => '<'), [Vary => 'Accept-Language'], 'headers P4: wrong shape');
	is($spy->said(qr/language_headers: ignoring/), 4, 'each reported');
	($l) = $with->('fr');
	returns_ok($l->language_headers(vary => 'accept-language'), { type => 'arrayref' }, 'headers P5: nothing to name');
};

# ---------------------------------------------------------------------------
# Negotiation
# ---------------------------------------------------------------------------

subtest '_find_language(): each way out' => sub {
	my $run = sub {
		my ($header, $supported, %args) = @_;
		local %ENV = defined($header) ? (HTTP_ACCEPT_LANGUAGE => $header) : ();
		my ($l, $spy) = obj(supported => $supported, dont_use_ip => 1, %args);
		return ($l->language(), $l->requested_language(), $spy);
	};

	is_deeply([ ($run->(undef, ['en']))[0, 1] ], ['Unknown', 'Unknown'], 'P1: nothing asked for');
	is(($run->('fr;q=0', ['fr']))[0], 'Unknown', 'P2: all refused');
	is(($run->('en', ['en']))[0], 'English', 'P3: resolved');
	my (undef, undef, $spy) = $run->('de;q=1,it;q=0.5', ['en']);
	ok($spy->said(qr/^notice: .*couldn't honour/), 'P4: a weighted list we cannot honour');
	is_deeply([ ($run->('de', ['en']))[0, 1] ], ['Unknown', 'German'], 'P5: last chance, two letters');
	is(($run->('de-AT', ['en']))[1], 'Unknown', 'P6: last chance, no name');
	is(($run->('german', ['en']))[1], 'Unknown', 'P7: too long for last chance');
	(undef, undef, $spy) = $run->('en-uk', ['en-gb']);
	ok($spy->said(qr/^warn: Resetting country code/), 'P8: en-uk');

	(undef, undef, $spy) = $run->('fr-CA, *', ['de']);
	ok($spy->said(qr/Forcing fallback/), 'P11: "*" matches a language that was not named');

	# P9: a match that cannot be resolved falls through
	is(($run->('qq', ['qq']))[0], 'Unknown', 'P9');
	# P10: the IP country is consulted
	local %ENV = (HTTP_CF_IPCOUNTRY => 'FR');
	my ($l) = obj(supported => ['fr']);
	is($l->language(), $HAS_DB ? 'French' : 'Unknown', 'P10');
};

subtest '_acceptable_tags(), _canonical_tag() and _sorted_tokens()' => sub {
	is(CGI::Lingua::_acceptable_tags(''), undef, 'q P1: empty loop');
	is(CGI::Lingua::_acceptable_tags('a'), 'a', 'q P2: no q');
	is(CGI::Lingua::_acceptable_tags('a;q=x,b;q=0,c;q=1'), 'c;q=1', 'q P3 to P5: bad, zero, good');

	is(CGI::Lingua::_canonical_tag('EN'), 'en', 'tag P1: empty loop');
	is(CGI::Lingua::_canonical_tag('zh_hant_tw'), 'zh-Hant-TW', 'tag P2 and P3: script and region');
	is(CGI::Lingua::_canonical_tag('de-1901-x-aa'), 'de-1901-x-aa', 'tag P4: digits, and after a singleton');
	is(CGI::Lingua::_canonical_tag('es-419'), 'es-419', 'tag P5: three');
	is(CGI::Lingua::_canonical_tag('en-uk'), 'en-GB', 'tag P6: deprecated');

	my ($l) = obj();
	is_deeply($l->_sorted_tokens(''), [], 'sort P1: empty');
	is_deeply($l->_sorted_tokens(' ,a;q=.x,b;q=2,c;q=0,;q=1,d;q=0.5,e'), [['e', 1], ['d', 0.5]],
		'sort P2: blank, malformed, refused, no range, weighted, plain');
};

subtest '_parse_weight(): no weight, a good one, a bad one' => sub {
	my $parse = sub { return [ CGI::Lingua::_parse_weight($_[0]) ] };

	is_deeply($parse->(''), ['', 1], 'P1: empty: no range, no weight');
	is_deeply($parse->(' fr-CA '), ['fr-CA', 1], 'P2: no weight');
	is_deeply($parse->("fr ;\tQ = 0.5 "), ['fr', 0.5], 'P3: a weight, either case, spaced');
	is_deeply($parse->(';q=0'), ['', 0], 'P4: refused, no range');
	is_deeply($parse->("fr;q=$_"), ['fr', undef], "P5: q=$_ is malformed") for('', '2', '.5', '1.5', '0.1234', '1 x', '1;q=1');
};

subtest '_is_address(): IPv4, IPv6, neither' => sub {
	ok(CGI::Lingua::_is_address('8.8.8.8'), 'P1: IPv4');
	ok(CGI::Lingua::_is_address('::1'), 'P2: not IPv4, but IPv6');
	ok(!CGI::Lingua::_is_address('999.999.999.999'), 'P3: neither');
};

subtest 'Matching: strict, then pairs, then plain tokens' => sub {
	require I18N::AcceptLanguage;
	my $match = sub {
		my ($header, @supported) = @_;
		my ($l) = obj(supported => \@supported);
		return [ map { $_ // 'undef' } $l->_accept_language_match($header) ];
	};

	is_deeply($match->('en', 'en'), ['en', 'undef'], 'P1: strict');
	is_deeply($match->('fr-BE,de-DE;q=0.5', 'fr-ca'), ['fr', 'BE'], 'P2: pair scan');
	is_deeply($match->('de-AT,en', 'en'), ['en', 'undef'], 'P3: plain scan');
	is_deeply($match->('de', 'en'), ['undef', 'undef'], 'P4: nothing');

	my ($l) = obj(supported => ['zh', 'en']);
	my $i18n = I18N::AcceptLanguage->new(strict => 1);
	my $pair = sub { return [ map { $_ // 'undef' } $l->_scan_sublanguage_pairs($i18n, $l->_sorted_tokens($_[0])) ] };
	is_deeply($pair->(''), ['undef', 'undef'], 'pairs P1: empty loop');
	is_deeply($pair->('en'), ['undef', 'undef'], 'pairs P2: not a pair');
	is_deeply($pair->('zh-yue'), ['undef', 'undef'], 'pairs P3: three letters that are no region');
	is_deeply($pair->('fr-CA'), ['undef', 'undef'], 'pairs P4: base not supported');
	is_deeply($pair->('zh-TWN'), ['zh', 'TWN'], 'pairs P5: alpha-3 region');
	is($l->_scan_plain_tokens($i18n, []), undef, 'plain P1: empty loop');
	is($l->_scan_plain_tokens($i18n, [['en-gb'], ['fr'], ['en']]), 'en', 'plain P2 to P4: skip, miss, hit');
};

subtest '_resolve_match() and _resolve_base_match()' => sub {
	local %ENV = ();
	my $base = sub {
		my ($code, $asked, $header) = @_;
		my ($l) = obj();
		return ($l->_resolve_base_match($code, $asked, $header), $l->{_rlanguage});
	};

	is(($base->('qq', undef, 'qq'))[0], 0, 'base P1: no name');
	is(($base->('en', undef, 'en'))[1], 'English', 'base P2: no region');
	like(($base->('en', 'zz', 'en-zz'))[1], qr/Unknown: zz/, 'base P3: unknown two letter region');
	like(($base->('en', undef, 'en-029'))[1], qr/\(Caribbean\)/, 'base P4: an area');
	is(($base->('en', undef, 'en-qqq'))[1], 'English', 'base P5: three letters, no region');
	like(($base->('en', 'ca', 'en-FR'))[1], qr/\(/, 'base P6: already asked');
	like(($base->('en', 'ca', 'en-029'))[1], qr/\(Canada\)/, 'base P7: already asked, numeric header');
	SKIP: {
		skip 'Locale::Object database absent', 1 unless $HAS_DB;
		like(($base->('en', undef, 'en-gb'))[1], qr/\(United Kingdom\)/, 'base P8: a country');
	}

	my ($l) = obj(supported => ['zh-Hant']);
	is($l->_resolve_match('zh-Hant', undef, 'zh-Hant'), 0, 'match P1: a hyphen but no region');
	is($l->_resolve_match('qq', undef, 'qq'), 0, 'match P2: base');
};

subtest '_resolve_sublanguage_match(): where the region name comes from' => sub {
	local %ENV = ();
	my $run = sub {
		my ($tag, %args) = @_;
		my ($l, $spy) = obj(supported => [$tag], %args);
		my ($base, $region) = $tag =~ /(.+)-(.+)/;
		return ($l->_resolve_sublanguage_match($tag, $base, $region, $tag), $l, $spy);
	};

	is(($run->('qq-gb'))[0], 0, 'P1: the base has no name');
	is(($run->('es-419'))[1]{_sublanguage}, 'Latin America and the Caribbean', 'P2: an area');
	my ($rc, $l, $spy) = $run->('en-x1');
	is($l->{_sublanguage}, 'Unknown', 'P3: no such region');
	ok($spy->said(qr/Can't determine values/), 'P3: reported');

	($rc, $l) = $run->('en-gb', cache => Path::Cache->new('CGI::Lingua:variety:gb' => 'Cached=en'));
	is($l->{_sublanguage}, 'Cached', 'P4: from the cache');
	my $cache = Path::Cache->new();
	$run->('en-gb', cache => $cache);
	SKIP: {
		skip 'Locale::Object database absent', 1 unless $HAS_DB;
		ok($cache->{store}{'CGI::Lingua:variety:gb'}, 'P5: looked up and cached');
		($rc, $l) = $run->('en-zz');
		is($l->{_sublanguage}, 'Unknown', 'P6: not in the database');
	}
	($rc, $l) = $run->('es-419', cache => Path::Cache->new());
	is($l->{_sublanguage}, 'Latin America and the Caribbean', 'an area is never cached');


	# P8 to P10: the database fails, or is not there
	my $out = child(<<'CHILD');
use CGI::Lingua;
require Locale::Object::DB;
require Locale::Object::Country;
my $why;
{
	no warnings 'redefine';
	*Locale::Object::DB::new = sub { die "$why\n" };
	*Locale::Object::Country::new = sub { die "$why\n" };
}
$SIG{__WARN__} = sub { print "WARN: $_[0]" };
for my $case ('disc trouble', 'The database was not in here', 'never asked') {
	$why = $case;
	my $l = CGI::Lingua->new(supported => ['en-gb'], logger => sub {});
	$l->{logger} = undef;
	$l->_resolve_sublanguage_match('en-gb', 'en', 'gb', 'en-gb');
	print "GOT $case: $l->{_sublanguage}\n";
	$l->_code2country('fr');
}
CHILD
	like($out, qr/^GOT disc trouble: United Kingdom$/m, 'P8: a passing failure: the fallback');
	like($out, qr/^GOT The database was not in here: United Kingdom$/m, 'P9: the database is missing');
	like($out, qr/^GOT never asked: United Kingdom$/m, 'P10: and is not asked again');

	# The same failure, met first by _code2country()
	$out = child(<<'CHILD');
use CGI::Lingua;
require Locale::Object::Country;
{
	no warnings 'redefine';
	*Locale::Object::Country::new = sub { die "The database was not in here\n" };
}
$SIG{__WARN__} = sub { print "WARN: $_[0]" };
my $l = CGI::Lingua->new(supported => ['en'], logger => sub {});
$l->{logger} = undef;
print 'GOT ', ($l->_code2country('fr') // 'undef'), ' ', ($l->_code2country('de') // 'undef'), "\n";
CHILD
	like($out, qr/^GOT undef undef$/m, '_code2country(): no database, asked once');
};

subtest '_find_language_from_ip(): where the country comes from, and what follows' => sub {
	my $run = sub {
		my (%case) = @_;
		local %ENV = %{ $case{env} || {} };
		my ($l, $spy) = obj(supported => $case{supported} || ['fr'], ($case{cache} ? (cache => $case{cache}) : ()));
		# As _find_language() leaves it before calling
		$l->{_slanguage} = 'Unknown';
		@{$l}{ keys %{ $case{state} } } = values %{ $case{state} } if $case{state};
		my $guard = mock_scoped('CGI::Lingua', 'country', sub { $case{country} });
		my $official = exists($case{official}) ? $case{official} : [ Path::Country->new(name => 'French', code => 'fr') ];
		my $guard2 = mock_scoped('CGI::Lingua', '_code2country',
			sub { defined($official) ? Path::Country->new(official => $official) : undef });
		$l->_find_language_from_ip($case{header});
		return ($l, $spy);
	};

	my ($l, $spy) = $run->();
	is($l->{_slanguage}, 'Unknown', 'P1: no country and no locale');
	($l) = $run->(env => { HTTP_ACCEPT_LANGUAGE => 'fr-FR' });
	is($l->{_slanguage}, 'Unknown', "P2: a header's region is not a country");
	($l) = $run->(env => { LANG => 'fr_FR' });
	is($l->{_slanguage}, 'French', 'P3: the territory of a locale');
	($l) = $run->(env => { LANG => 'fr' });
	is($l->{_slanguage}, 'French', 'P4: two letters');
	($l) = $run->(country => 'fr', official => undef);
	is($l->{_slanguage}, 'Unknown', 'P5: unknown country');
	($l) = $run->(country => 'fr', official => []);
	is($l->{_slanguage}, 'Unknown', 'P6: no official language');
	($l) = $run->(country => 'fr', official => [ Path::Country->new(name => '', code => 'fr') ]);
	is($l->{_slanguage}, 'Unknown', 'P7: a language with no name');

	my $cache = Path::Cache->new('CGI::Lingua:language_name:fr' => 'French=fr');
	($l) = $run->(country => 'fr', cache => $cache);
	is($l->{_slanguage}, 'French', 'P8: from the cache');
	$cache = Path::Cache->new();
	$run->(country => 'fr', cache => $cache);
	is($cache->{store}{'CGI::Lingua:language_name:fr'}, 'French=fr', 'P9: and into it');
	($l) = $run->(country => 'fr', state => { _rlanguage => 'German', _slanguage => 'German' });
	is($l->{_slanguage}, 'German', 'P10: a language already chosen is kept');
	($l) = $run->(country => 'fr', header => 'fr-x');
	is($l->{_slanguage}, 'French', 'P11: a header: the name is looked up');
	{
		my ($bare) = obj(supported => ['de']);
		my $guard = mock_scoped('CGI::Lingua', 'country', sub { });
		lives_ok { $bare->_find_language_from_ip() } 'nothing chosen yet';
	}
	($l) = $run->(country => 'fr', supported => ['de']);
	is($l->{_slanguage}, 'Unknown', 'P12: the official language is not supported');

	# A language name that language2code() does not know
	my %odd = (country => 'fr', official => [ Path::Country->new(name => 'Klingonish', code => undef) ]);
	($l, $spy) = $run->(%odd);
	ok($spy->said(qr/Can't determine code from IP \(none\)/), 'P13: no header, no code');
	($l, $spy) = $run->(%odd, header => 'French', env => { REMOTE_ADDR => $CFG{ip} });
	is($l->{_slanguage}, 'Klingonish', 'P14: the header names a language');
	($l, $spy) = $run->(%odd, header => 'Klingonish');
	ok($spy->said(qr/Can't determine code from IP/), 'P15: the header is the same name');
	($l, $spy) = $run->(%odd, header => 'zz');
	ok($spy->said(qr/Can't determine code from IP/), 'P16: nor does the header help');
	$odd{official} = [ Path::Country->new(name => 'French (Odd)', code => undef) ];
	($l) = $run->(%odd);
	is($l->{_slanguage}, 'French (Odd)', 'P17: the part before the bracket');
};

subtest '_get_closest()' => sub {
	my ($l) = obj(supported => ['en-gb', 'fr']);
	$l->{_rlanguage} = 'X';
	$l->_get_closest('de', 'de');
	ok(!defined($l->{_slanguage}), 'P1: not supported');
	$l->_get_closest('en', 'en');
	is($l->{_slanguage}, 'X', 'P2: the base of a variant');
	($l) = obj(supported => []);
	$l->_get_closest('en', 'en');
	ok(!defined($l->{_slanguage}), 'P3: empty list');
};

# ---------------------------------------------------------------------------
# The request's language and locale
# ---------------------------------------------------------------------------

subtest '_what_language(): every source and exit' => sub {
	my $run = sub {
		my ($env, %args) = @_;
		local %ENV = %{$env};
		my ($l, $spy) = obj(%args);
		my $got = $l->_what_language();
		return ($got, $l, $spy);
	};

	my ($got, $l) = $run->({ HTTP_ACCEPT_LANGUAGE => 'fr' });
	is($got, 'fr', 'P1: header');
	is($l->_what_language(), 'fr', 'P2: remembered');
	is(($run->({}, info => Path::Info->new(sub { 'de' })))[0], 'de', 'P3: lang=');
	is(($run->({ LANG => 'it' }, info => Path::Info->new(sub { undef })))[0], 'it', 'P4: lang= absent, locale');
	my $spy;
	($got, $l, $spy) = $run->({ HTTP_ACCEPT_LANGUAGE => '<', LANG => 'es' });
	is($got, 'es', 'P5: a bad header is skipped');
	($got, $l, $spy) = $run->({ LANG => '<' });
	ok(!defined($got) && $spy->said(qr/LANG contains invalid/), 'P6: a bad locale');
	is(($run->({ LANG => 'C' }))[0], undef, 'P7: no language in it');
	is(($run->({ LC_ALL => '' }))[0], undef, 'P8: the loop finds nothing');

	# The class call, as new() makes it
	local %ENV = ();
	my $class = sub { return CGI::Lingua->_what_language($_[0]) };
	is($class->({ HTTP_ACCEPT_LANGUAGE => 'fr' }), 'fr', 'class P1');
	is($class->({ HTTP_ACCEPT_LANGUAGE => '<' }), undef, 'class P2');
	is($class->({ LANG => 'pt_BR.UTF-8' }), 'pt-BR', 'class P3');
	is($class->({ LANG => '<' }), undef, 'class P4');
	is(CGI::Lingua->_what_language(), undef, 'class P5: %ENV by default');
};

subtest '_locale_tag() and _locale_script()' => sub {
	is(CGI::Lingua::_locale_tag(undef), undef, 'P1');
	is(CGI::Lingua::_locale_tag('C'), undef, 'P2');
	is(CGI::Lingua::_locale_tag('de'), 'de', 'P3: no territory');
	is(CGI::Lingua::_locale_tag('de_AT@euro'), 'de-AT', 'P4');

	my $script = sub {
		local %ENV = %{ $_[0] };
		my ($l) = obj();
		return $l->_locale_script('sr');
	};
	is($script->({}), undef, 'script P1: no locale');
	is($script->({ LANG => 'sr_RS' }), undef, 'script P2: no modifier');
	is($script->({ LANG => 'sr_RS@odd' }), undef, 'script P3: an unknown modifier');
	is($script->({ LC_ALL => '', LANG => 'sr_RS@latin' }), 'Latn', 'script P4');
};

subtest 'script(), is_rtl() and text_direction()' => sub {
	my $of = sub {
		my ($env, $supported, $state) = @_;
		local %ENV = %{$env};
		my ($l) = obj(supported => $supported, dont_use_ip => 1);
		$l->language();
		@{$l}{ keys %{$state} } = values %{$state} if $state;
		return $l->script();
	};

	is($of->({}, ['en']), undef, 'P1: no language');
	is($of->({ HTTP_ACCEPT_LANGUAGE => 'sr-Latn' }, ['sr']), 'Latn', 'P2: what was asked for');
	is($of->({ LANG => 'sr_RS@latin' }, ['sr']), 'Latn', 'P3: the locale modifier');
	is($of->({ LANG => 'sr_RS' }, ['sr']), 'Cyrl', 'P4: a locale without one');
	is($of->({ HTTP_CF_IPCOUNTRY => 'TW' }, ['zh'], { _slanguage_code_alpha2 => 'zh', _country => 'tw' }),
		'Hant', 'P5: from the country');
	is($of->({}, ['zh'], { _slanguage_code_alpha2 => 'zh', _sublanguage_code_alpha2 => 'tw' }), 'Hant', 'P6: from the region');
	is($of->({}, ['zh'], { _slanguage_code_alpha2 => 'zh', _country => 'Unknown' }), 'Hans', 'P7: an unusable country');
	is($of->({}, ['zh'], { _slanguage_code_alpha2 => 'zh' }), 'Hans', 'P8: no region at all');

	my ($l) = obj();
	is($l->script('ar'), 'Arab', 'a tag');
	is_deeply([ $l->is_rtl('ar'), $l->text_direction('ar') ], [1, 'rtl'], 'rtl');
	is_deeply([ $l->is_rtl([]), $l->text_direction([]) ], [0, 'ltr'], 'no script');
	returns_ok($l->text_direction('en'), { type => 'string' }, 'ltr');

	is(CGI::Lingua::_tag_script([]), undef, 'tag P1');
	is(CGI::Lingua::_tag_script('!!'), undef, 'tag P1: not a tag');
	is(CGI::Lingua::_tag_script('abcd'), undef, 'tag P2: not a language');
	is(CGI::Lingua::_tag_script('en'), 'Latn', 'tag P3: no subtags, the default');
	is(CGI::Lingua::_tag_script('en-x-Arab'), 'Latn', 'tag P4: stops at a singleton');
	is(CGI::Lingua::_tag_script('pa-PK-GB'), 'Arab', 'tag P5: the first region counts');
	is(CGI::Lingua::_tag_script('en-GB'), 'Latn', 'tag P6: a region that changes nothing');
	is(CGI::Lingua::_tag_script('ru-1901'), 'Cyrl', 'tag P7: neither script nor region');
};

subtest 'plural_category()' => sub {
	my $of = sub {
		local %ENV = (HTTP_ACCEPT_LANGUAGE => $_[0]);
		my ($l) = for_request(supported => [ $_[0] ]);
		return $l->plural_category($_[1]);
	};
	throws_ok { $of->('en', undef) } qr/\$n must be defined/, 'P1';
	{
		local %ENV = ();
		my ($l) = for_request();
		is($l->plural_category(1), 'other', 'P2: no language');
	}
	is($of->('pt-pt', 0), 'other', 'P3: European Portuguese');
	is($of->('pt', 0), 'one', 'P4: Portuguese');
	is($of->('ru', 2), 'few', 'P5: a rule in the table');
	is($of->('zu', 1), 'one', 'P6: no rule: one');
	is($of->('zu', 2), 'other', 'P7: no rule: other');
};

subtest 'translation_file() and _printable()' => sub {
	my $dir = File::Temp->newdir();
	my $touch = sub {
		open(my $fh, '>', File::Spec->catfile($dir->dirname(), $_[0])) or die "$_[0]: $!";
		close($fh);
	};
	$touch->($_) for qw(en.json en-gb.po);
	local %ENV = (HTTP_ACCEPT_LANGUAGE => 'en-gb');
	my ($l) = for_request(supported => ['en-gb']);
	my $d = $dir->dirname();

	is($l->translation_file(undef), undef, 'P1: no directory');
	is($l->translation_file(''), undef, 'P2: unsafe directory');
	is($l->translation_file($d, '!'), undef, 'P3: unsafe extension');
	like($l->translation_file($d), qr/en\.json\z/, 'P4: second candidate, default extension');
	like($l->translation_file($d, '.po'), qr/en-gb\.po\z/, 'P5: first candidate');
	is($l->translation_file($d, 'yml'), undef, 'P6: neither');
	{
		local %ENV = (HTTP_ACCEPT_LANGUAGE => 'fr');
		my ($none) = for_request();
		is($none->translation_file($d), undef, 'P7: no language');
	}
	{
		local %ENV = (HTTP_ACCEPT_LANGUAGE => 'sr-Latn-RS');
		my ($odd) = for_request(supported => ['sr-Latn-RS']);
		is($odd->translation_file($d), undef, 'P8: a code that is not two or three letters');
	}
	$touch->('en.txt');
	{
		local %ENV = (HTTP_ACCEPT_LANGUAGE => 'en-x1');
		my ($x1) = for_request(supported => ['en-x1']);
		like($x1->translation_file($d, 'txt'), qr/en\.txt\z/, 'P9: a region that is not a code is skipped');
	}
	{
		local %ENV = (HTTP_ACCEPT_LANGUAGE => 'en');
		my ($en) = for_request();
		like($en->translation_file($d), qr/en\.json\z/, 'P10: no region');
	}

	is(CGI::Lingua::_printable(undef), 'undef', 'printable P1');
	is(CGI::Lingua::_printable([]), 'ARRAY reference', 'printable P2');
	is(CGI::Lingua::_printable("a\n"), 'a\x0a', 'printable P3');
};

subtest 'Files that are there but cannot be read' => sub {
	plan(skip_all => 'Test::Permissions not installed') unless $HAS_PERMS;

	my $dir = File::Temp->newdir();
	my $file = File::Spec->catfile($dir->dirname(), 'en.json');
	open(my $fh, '>', $file) or die "$file: $!";
	print {$fh} "UTC\n";
	close($fh);

	local %ENV = (HTTP_ACCEPT_LANGUAGE => 'en');
	my ($l) = for_request();
	$l->language();
	SKIP: {
		skip_unless_can_revoke('read', 2, $dir->dirname());
		with_revoked(read => $file, sub {
			is($l->translation_file($dir->dirname()), undef, 'translation_file: passed over');
			local $CGI::Lingua::ZONE_FILE = $file;
			is($l->_read_zone_file(), undef, 'zone file: not read');
		});
	}
};

# ---------------------------------------------------------------------------
# country()
# ---------------------------------------------------------------------------

subtest 'country(): headers and the address' => sub {
	my $of = sub {
		local %ENV = %{ $_[0] };
		my ($l, $spy) = obj(geo_providers => []);
		return ($l->country(), $spy);
	};

	is(($of->({ GEOIP_COUNTRY_CODE => 'GB' }))[0], 'gb', 'P1: mod_geoip');
	is(($of->({ GEOIP_COUNTRY_CODE => 'x', HTTP_CF_IPCOUNTRY => 'FR' }))[0], 'fr', 'P2: bad, then Cloudflare');
	is(($of->({ HTTP_CF_IPCOUNTRY => 'XX' }))[0], undef, 'P3: XX; P4: no address');
	is(($of->({ HTTP_CF_IPCOUNTRY => 'x' }))[0], undef, 'P5: bad Cloudflare');
	is(($of->({ REMOTE_ADDR => 'x' }))[0], undef, 'P6: not an address');
	is(($of->({ REMOTE_ADDR => '999.1.1.1' }))[0], undef, 'P7: not IPv4 nor IPv6');
	is(($of->({ REMOTE_ADDR => '::ffff:999.1.1.1' }))[0], undef, 'P8: mapped, out of range');
	is(($of->({ REMOTE_ADDR => $CFG{private} }))[0], undef, 'P9: private');
	is(($of->({ REMOTE_ADDR => '::1' }))[0], undef, 'P10: loopback');
	is(($of->({ REMOTE_ADDR => '::ffff:10.0.0.1' }))[0], undef, 'P11: mapped, private');
	is(($of->({ REMOTE_ADDR => '2001:db8::1' }))[0], undef, 'P12: public IPv6, nothing knows it');

	local %ENV = (HTTP_CF_IPCOUNTRY => 'FR');
	my ($l) = obj();
	$l->country();
	is($l->country(), 'fr', 'P13: remembered');
};

subtest 'country(): the cache' => sub {
	local %ENV = (REMOTE_ADDR => $CFG{ip});
	my $of = sub {
		my ($value) = @_;
		my $cache = Path::Cache->new(defined($value) ? ("CGI::Lingua:country:$CFG{ip}" => $value) : ());
		my ($l) = obj(geo_providers => [], cache => $cache);
		@{$l}{qw(_have_ipcountry _ipcountry)} = ($CFG{present}, Path::Geo->new(answer => 'DE'));
		delete $l->{_country};
		my $got = $l->country();
		delete $l->{_cache};
		return ($got, $cache);
	};

	my ($got, $cache) = $of->('fr');
	is($got, 'fr', 'P1: a good entry');
	for my $case (['42', 'P2: numeric'], ['<', 'P3: wrong shape'], [{}, 'P4: a reference']) {
		($got, $cache) = $of->($case->[0]);
		ok(($got eq 'de') && @{$cache->{removed}}, $case->[1]);
	}
	($got, $cache) = $of->(undef);
	is($cache->{store}{"CGI::Lingua:country:$CFG{ip}"}, 'de', 'P5: a miss is filled');
};

subtest 'country(): each local database, in order' => sub {
	local %ENV = (REMOTE_ADDR => $CFG{ip});
	my $of = sub {
		my (%have) = @_;
		local $ENV{REMOTE_ADDR} = delete($have{ip}) // $CFG{ip};
		my ($l, $spy) = obj(geo_providers => []);
		if(exists($have{mmdb})) {
			@{$l}{qw(_have_mmdb _mmdb)} = ($CFG{present}, Path::Geo->new(record => $have{mmdb}));
		}
		for my $source (qw(ipcountry geoip geoipfree)) {
			@{$l}{ "_have_$source", "_$source" } = ($CFG{present}, Path::Geo->new(answer => $have{$source}))
				if exists($have{$source});
		}
		return ($l->country(), $spy);
	};

	is(($of->(mmdb => { country => { iso_code => 'GB' } }))[0], 'gb', 'mmdb P1: answers');
	for my $case ([{}, 'no country'], [{ country => 'GB' }, 'not a hash'], [{ country => {} }, 'no code'],
		[{ country => { iso_code => [] } }, 'a reference'], [{ country => { iso_code => 'G1' } }, 'wrong shape']) {
		is(($of->(mmdb => $case->[0], ipcountry => 'FR'))[0], 'fr', "mmdb: $case->[1]");
	}
	is(($of->(ipcountry => 'FR'))[0], 'fr', 'ipcountry P1');
	is(($of->(ipcountry => undef, geoip => 'IT'))[0], 'it', 'ipcountry P2: unknown IPv4');
	is(($of->(ipcountry => undef, geoip => 'IT', ip => '2001:db8::1'))[0], 'it', 'ipcountry P3: unknown IPv6');
	is(($of->(geoip => undef, geoipfree => 'ES'))[0], 'es', 'geoip silent, geoipfree answers');
	is(($of->(geoipfree => undef))[0], undef, 'geoipfree silent');
	is(($of->(geoipfree => 'ES', ip => $CFG{broken_ip}))[0], undef, 'geoipfree is not asked for its broken entry');
	is(($of->(ipcountry => 'EU'))[0], undef, '"eu" is no answer');
	is(($of->(ipcountry => '0'))[0], undef, 'nor is "0"');
	{
		local @CGI::Lingua::GEOIP_DAT = ();
		my ($l) = obj(geo_providers => []);
		$l->{_have_geoip} = $CFG{unknown};
		$l->country();
		is($l->{_have_geoip}, $CFG{absent}, 'geoip is loaded on first use');
	}
};

subtest 'country(): loading IP::Country and Geo::IPfree' => sub {
	local %ENV = (REMOTE_ADDR => $CFG{ip});
	my $load = sub {
		my ($module, $file, $present) = @_;
		delete local $INC{$file};
		local @INC = (sub {
			return unless $_[1] eq $file;
			die "hidden\n" unless $present;
			my $source = "package $module; 1;";
			open(my $fh, '<', \$source) or die;
			return $fh;
		}, @INC);
		no strict 'refs';
		no warnings 'redefine';
		local *{"${module}::new"} = sub { return Path::Geo->new(answer => 'GB') };
		my ($l) = obj(geo_providers => []);
		my $key = ($module eq 'Geo::IPfree') ? 'geoipfree' : 'ipcountry';
		$l->{"_have_$key"} = $CFG{unknown};
		my $got = $l->country();
		return ($got, $l->{"_have_$key"});
	};

	for my $case (['IP::Country::Fast', 'IP/Country/Fast.pm'], ['Geo::IPfree', 'Geo/IPfree.pm']) {
		my ($module, $file) = @{$case};
		is_deeply([ $load->($module, $file, 1) ], ['gb', $CFG{present}], "$module present");
		is_deeply([ $load->($module, $file, 0) ], [undef, $CFG{absent}], "$module absent");
	}
};

subtest 'country(): normalising what was found' => sub {
	local %ENV = (REMOTE_ADDR => $CFG{ip});
	my $of = sub {
		my ($answer, %args) = @_;
		local $ENV{REMOTE_ADDR} = delete($args{ip}) // $CFG{ip};
		my ($l) = obj(geo_providers => [], %args);
		my $guard = mock_scoped('CGI::Lingua', '_resolve_country_via_whois', sub { $_[0]{_country} = $answer });
		my $got = $l->country();
		delete $l->{_cache};
		return $got;
	};

	is($of->(undef), undef, 'P1: nothing');
	is($of->('42'), undef, 'P2: numeric');
	is($of->('HK'), 'cn', 'P3: Hong Kong');
	is($of->('EU'), 'Unknown', 'P4: Europe');
	is($of->('EU', ip => $CFG{baidu_ip}), 'cn', 'P5: Europe, Baidu');
	is($of->('a1'), undef, 'P6: malformed');
	my $cache = Path::Cache->new();
	is($of->('NL', cache => $cache), 'nl', 'P7: good, cached');
	is($of->('NL'), 'nl', 'P8: good, no cache');
	reset_mocks();
};

subtest '_resolve_country_via_web(): the loop over providers' => sub {
	plan(skip_all => 'LWP::Simple::WithCache or JSON::Parse not installed') unless($HAS_LWP && $HAS_JSON);

	my $ask = sub {
		my ($providers, @bodies) = @_;
		my ($l, $spy) = obj(geo_providers => $providers);
		Test::Mockingbird::mock('LWP::Simple::WithCache', 'get', sub {
			my $body = shift @bodies;
			return ref($body) ? $body->() : $body;
		});
		$l->_resolve_country_via_web($CFG{ip});
		return ($l->{_country}, $spy);
	};
	local $SIG{__WARN__} = sub {};
	my @two = ('country.is', { url => 'https://two.example/{ip}', field => 'c' });

	is(($ask->([]))[0], undef, 'P1: no providers');
	is(($ask->(['country.is'], '{"country":"GB"}'))[0], 'GB', 'P2: answered');
	my ($got, $spy) = $ask->(['country.is'], sub { die "timeout\n" });
	ok(!defined($got) && $spy->said(qr/lookup failed: timeout/), 'P3: dies');
	is(($ask->(['country.is'], undef))[0], undef, 'P4: nothing');
	($got, $spy) = $ask->(['country.is'], '{');
	ok($spy->said(qr/unparseable JSON/), 'P5: not JSON');
	is(($ask->(['country.is'], '{}'))[0], undef, 'P6: no field');
	is(($ask->(\@two, '{"country":"XX"}', '{"c":"FR"}'))[0], 'FR', 'P7: XX, so the next');
	($got, $spy) = $ask->(\@two, '{"country":"42"}', '{"c":{}}');
	ok($spy->said(qr/numeric country/) && $spy->said(qr/Discarding malformed/), 'P8 and P9: number, object');
	($got, $spy) = $ask->(['country.is'], '{"country":"GBR"}');
	ok($spy->said(qr/Discarding malformed/), 'P10: wrong length');
	($got, $spy) = $ask->(['country.is'], '{"country":""}');
	ok(!defined($got) && !$spy->said(qr/^warn/), 'P11: empty, silently');
	{
		delete local $INC{'JSON/Parse.pm'};
		local @INC = (sub { die "hidden\n" if $_[1] eq 'JSON/Parse.pm'; return }, @INC);
		is(($ask->(['country.is'], '{"country":"GB"}'))[0], undef, 'P12: no JSON reader');
	}
	reset_mocks();
};

subtest '_resolve_country_via_whois(): Whois IP, then IANA' => sub {
	require Net::Whois::IP;
	require Net::Whois::IANA;
	Test::Mockingbird::unmock('CGI::Lingua', '_resolve_country_via_whois');

	my $ask = sub {
		my ($whois, $iana) = @_;
		my ($l) = obj();
		Test::Mockingbird::mock('Net::Whois::IP', 'whoisip_query', sub { return ref($whois) eq 'CODE' ? $whois->() : $whois });
		Test::Mockingbird::mock('Net::Whois::IANA', 'new', sub { return bless {}, 'Net::Whois::IANA' });
		Test::Mockingbird::mock('Net::Whois::IANA', 'whois_query', sub { die "down\n" if($iana && ($iana eq 'die')) });
		Test::Mockingbird::mock('Net::Whois::IANA', 'country', sub { return $iana });
		$l->_resolve_country_via_whois($CFG{ip});
		return $l->{_country};
	};

	is($ask->({ Country => 'GB' }), 'GB', 'P1: Country');
	is($ask->({ country => 'FR' }), 'FR', 'P2: country');
	is($ask->({ Country => 'US' }), 'US', 'P3: US');
	is($ask->({ Country => 'US', StateProv => 'CA' }), 'US', 'P4: a state');
	is($ask->({ Country => 'US', StateProv => 'PR' }), 'pr', 'P5: Puerto Rico');
	is($ask->({ Country => 'EU' }, 'DE'), 'DE', 'P6: EU, then IANA');
	is($ask->({}, 'DE'), 'DE', 'P7: no field');
	is($ask->({ Country => '' }, 'DE'), 'DE', 'P8: empty');
	is($ask->({ Country => 'bad' }, 'DE'), 'DE', 'P9: malformed');
	is($ask->(undef, 'DE'), 'DE', 'P10: no answer');
	is($ask->([], 'DE'), 'DE', 'P11: not a hash');
	is($ask->(sub { die "down\n" }, 'DE'), 'DE', 'P12: dies');
	is($ask->(sub { warn "timeout\n" }, 'DE'), 'DE', 'P13: a warning is a failure');
	is($ask->(undef, undef), undef, 'P14: IANA has nothing');
	is($ask->(undef, 'bad'), undef, 'P15: IANA is malformed');
	is($ask->(undef, 'die'), undef, 'P16: IANA dies');
	reset_mocks();
};

subtest '_clean_country_code(), _in_baidu_subnet() and _handle_eu_country()' => sub {
	is(CGI::Lingua::_clean_country_code(undef), undef, 'clean P1');
	is(CGI::Lingua::_clean_country_code("GB # x\r"), 'GB', 'clean P2');
	is(CGI::Lingua::_clean_country_code('GBR'), undef, 'clean P3');

	ok(!CGI::Lingua::_in_baidu_subnet(undef), 'baidu P1: undef');
	ok(!CGI::Lingua::_in_baidu_subnet('x'), 'baidu P2: not an address');
	ok(!CGI::Lingua::_in_baidu_subnet('185.10.104.300'), 'baidu P3: octet too big');
	ok(CGI::Lingua::_in_baidu_subnet($CFG{baidu_ip}), 'baidu P4: inside');
	ok(!CGI::Lingua::_in_baidu_subnet($CFG{ip}), 'baidu P5: outside');

	# P1 and P2 of _handle_eu_country() with Net::Subnet hidden
	delete local $INC{'Net/Subnet.pm'};
	local @INC = (sub { die "hidden\n" if $_[1] eq 'Net/Subnet.pm'; return }, @INC);
	my ($l) = obj();
	$l->_handle_eu_country($CFG{baidu_ip});
	is($l->{_country}, 'cn', 'eu: fallback, inside');
	$l->_handle_eu_country($CFG{ip});
	is($l->{_country}, 'Unknown', 'eu: fallback, outside');
};

# ---------------------------------------------------------------------------
# Loading the databases
# ---------------------------------------------------------------------------

subtest '_load_geoip(): file, module, open' => sub {
	my $dat = File::Temp->new();
	my $load = sub {
		my (%case) = @_;
		local @CGI::Lingua::GEOIP_DAT = @{ $case{files} };
		delete local $INC{'Geo/IP.pm'};
		local @INC = (sub {
			return unless $_[1] eq 'Geo/IP.pm';
			die "hidden\n" if $case{hidden};
			my $source = '1;';
			open(my $fh, '<', \$source) or die;
			return $fh;
		}, @INC);
		no warnings qw(redefine once);
		local *Geo::IP::open = $case{open} || sub {};
		my ($l, $spy) = obj();
		$l->_load_geoip();
		return ($l->{_have_geoip}, $spy);
	};
	my @file = ($dat->filename());

	is(($load->(files => []))[0], $CFG{absent}, 'P1: no files to try');
	is(($load->(files => ['/no/such/file']))[0], $CFG{absent}, 'P2: none readable');
	is(($load->(files => \@file, hidden => 1))[0], $CFG{absent}, 'P3: no module');
	is(($load->(files => \@file, open => sub { bless {}, 'Path::Geo' }))[0], $CFG{present}, 'P4: opened');
	my ($got, $spy) = $load->(files => \@file);
	ok(($got == $CFG{absent}) && $spy->said(qr/Can't open .* with Geo::IP/), 'P5: open gives nothing');
	is(($load->(files => \@file, open => sub { die "corrupt\n" }))[0], $CFG{absent}, 'P6: open dies');
};

subtest '_load_mmdb() and _mmdb_record()' => sub {
	my $db = File::Temp->new(SUFFIX => '.mmdb');
	my $load = sub {
		my (%case) = @_;
		local @CGI::Lingua::GEOIP2_MMDB = @{ $case{files} };
		my %file = ('IP/Geolocation/MMDB.pm' => 'IP::Geolocation::MMDB', 'MaxMind/DB/Reader.pm' => 'MaxMind::DB::Reader');
		delete local @INC{ keys %file };
		local @INC = (sub {
			return unless $file{ $_[1] };
			die "hidden\n" unless $case{readers}{ $file{ $_[1] } };
			my $source = '1;';
			open(my $fh, '<', \$source) or die;
			return $fh;
		}, @INC);
		no warnings qw(redefine once);
		local *IP::Geolocation::MMDB::new = $case{readers}{'IP::Geolocation::MMDB'} || sub {};
		local *MaxMind::DB::Reader::new = $case{readers}{'MaxMind::DB::Reader'} || sub {};
		my ($l, $spy) = obj();
		$l->_load_mmdb();
		return ($l->{_have_mmdb}, $spy);
	};
	my @file = ($db->filename());
	my $good = sub { bless {}, 'Path::Geo' };
	my $bad = sub { die "corrupt\n" };

	is(($load->(files => []))[0], $CFG{absent}, 'P1: no file');
	is(($load->(files => [ File::Spec->tmpdir() ]))[0], $CFG{absent}, 'P1: a directory is not one');
	my ($got, $spy) = $load->(files => \@file, readers => {});
	ok(($got == $CFG{absent}) && !$spy->said(qr/^warn/), 'P2: no reader, silently');
	is(($load->(files => \@file, readers => { 'IP::Geolocation::MMDB' => $good }))[0], $CFG{present}, 'P3: the first opens');
	is(($load->(files => \@file, readers => { 'IP::Geolocation::MMDB' => $bad, 'MaxMind::DB::Reader' => $good }))[0],
		$CFG{present}, 'P4: the second opens');
	($got, $spy) = $load->(files => \@file, readers => { 'MaxMind::DB::Reader' => $bad });
	ok(($got == $CFG{absent}) && $spy->said(qr/Can't open/), 'P5: none can');

	my ($l) = obj();
	is($l->_mmdb_record($CFG{ip}), undef, 'record P1: no database');
	{
		local @CGI::Lingua::GEOIP2_MMDB = ();
		$l->{_have_mmdb} = $CFG{unknown};
		is($l->_mmdb_record($CFG{ip}), undef, 'record P2: loaded on first use');
	}
	@{$l}{qw(_have_mmdb _mmdb)} = ($CFG{present}, Path::Geo->new(record => {}));
	is_deeply($l->_mmdb_record($CFG{ip}), {}, 'record P3: found');
	$l->{_mmdb} = Path::Geo->new(record => 'x');
	is($l->_mmdb_record($CFG{ip}), undef, 'record P4: not a hash');
	$l->{_mmdb} = Path::Geo->new(record => sub { die "IPv6\n" });
	is($l->_mmdb_record($CFG{ip}), undef, 'record P5: dies');
};

# ---------------------------------------------------------------------------
# locale() and time_zone()
# ---------------------------------------------------------------------------

subtest 'locale(): four sources in turn' => sub {
	my $of = sub {
		my (%case) = @_;
		local %ENV = %{ $case{env} || {} };
		my ($l, $spy) = obj();
		my $guard = mock_scoped('CGI::Lingua', 'country', sub { $case{country} });
		my $guard2 = mock_scoped('CGI::Lingua', '_code2country', $case{lookup} || sub { "object $_[1]" });
		return ($l->locale(), $spy, $l);
	};
	my $only = sub { my $want = shift; return sub { return (lc($_[1]) eq $want) ? "object $want" : undef } };

	is(($of->(env => { HTTP_USER_AGENT => 'x (a; en-GB)' }))[0], 'object GB', 'P1: the tag in the User-Agent');
	my (undef, $spy) = $of->(env => { HTTP_USER_AGENT => "bad\n" });
	ok($spy->said(qr/HTTP_USER_AGENT contains invalid/), 'P2: a bad User-Agent');
	is(($of->(env => { HTTP_USER_AGENT => 'plain' }, country => 'fr'))[0], 'object fr', 'P3: no brackets; the IP');
	is(($of->())[0], undef, 'P4: nothing at all');
	is(($of->(country => 'fr', lookup => sub { warn "odd\n" }))[0], undef, 'P5: the look-up warns');
	is(($of->(country => 'fr', lookup => sub { undef }))[0], undef, 'P6: an unknown country');
	is(($of->(country => 'fr', env => { GEOIP_COUNTRY_CODE => 'DE' }, lookup => $only->('de')))[0],
		'object de', 'P7: mod_geoip after all');
	is(($of->(env => { GEOIP_COUNTRY_CODE => 'x' }))[0], undef, 'P8: a bad code');
	is(($of->(env => { GEOIP_COUNTRY_CODE => 'DE' }, lookup => sub { undef }))[0], undef, 'P9: nor known');

	SKIP: {
		skip 'HTTP::BrowserDetect not installed', 5 unless eval { require HTTP::BrowserDetect; 1 };
		my $browser = sub {
			my ($answer, $new, $lookup) = @_;
			Test::Mockingbird::mock('HTTP::BrowserDetect', 'new', $new || sub { bless {}, 'HTTP::BrowserDetect' });
			Test::Mockingbird::mock('HTTP::BrowserDetect', 'country', sub { $answer });
			my ($got) = $of->(env => { HTTP_USER_AGENT => 'x (y; qq-ZZ; z)' }, lookup => $lookup || $only->('it'));
			reset_mocks();
			return $got;
		};
		is($browser->('IT'), 'object it', 'browser P1: named');
		is($browser->(undef), undef, 'browser P2: no country');
		is($browser->('xyz'), undef, 'browser P3: not a code');
		is($browser->('fr'), undef, 'browser P4: not known');
		is($browser->('IT', sub { return }), undef, 'browser P5: no object');
	}

	{
		delete local $INC{'HTTP/BrowserDetect.pm'};
		local @INC = (sub { die "hidden\n" if $_[1] eq 'HTTP/BrowserDetect.pm'; return }, @INC);
		is(($of->(env => { HTTP_USER_AGENT => 'x (y; qq-ZZ; z)' }, lookup => sub { undef }))[0], undef,
			'no HTTP::BrowserDetect');
	}

	local %ENV = (HTTP_USER_AGENT => '(en-GB)');
	my ($l) = obj();
	my $guard = mock_scoped('CGI::Lingua', '_code2country', sub { 'found' });
	$l->locale();
	is($l->locale(), 'found', 'P10: remembered');
};

subtest 'time_zone(): with an address' => sub {
	my $of = sub {
		my (%case) = @_;
		local %ENV = (REMOTE_ADDR => $case{ip} // $CFG{ip});
		my ($l, $spy) = obj(timezone_providers => []);
		@{$l}{qw(_have_mmdb _mmdb)} = ($CFG{present}, Path::Geo->new(record => $case{mmdb})) if exists($case{mmdb});
		@{$l}{qw(_have_geoip _geoip)} = ($CFG{present}, Path::Geo->new(zone => $case{geoip})) if exists($case{geoip});
		$l->{_have_geoip} = $CFG{unknown} if $case{load};
		local @CGI::Lingua::GEOIP_DAT = ();
		return ($l->time_zone(), $spy, $l);
	};

	my (undef, $spy) = $of->(ip => 'x');
	ok($spy->said(qr/isn't a valid IP/), 'P1: not an address');
	is(($of->(mmdb => { location => { time_zone => 'UTC' } }))[0], 'UTC', 'P2: mmdb');
	is(($of->(mmdb => { location => 'x' }, geoip => 'UTC'))[0], 'UTC', 'P3: no location, Geo::IP');
	is(($of->(load => 1))[0], undef, 'P4: Geo::IP loaded on first use, absent');
	is(($of->(geoip => undef))[0], undef, 'P5: nothing knows');
	(undef, $spy) = $of->(mmdb => { location => { time_zone => {} } });
	ok($spy->said(qr/Discarding malformed timezone/), 'P6: a reference');
	is(($of->(geoip => '<'))[0], undef, 'P7: wrong shape');
	my (undef, undef, $l) = $of->(geoip => 'UTC');
	is($l->time_zone(), 'UTC', 'P8: remembered');
};

subtest 'time_zone(): on this machine' => sub {
	local %ENV = ();
	my $file = File::Temp->new();
	print {$file} "Europe/Paris\n";
	close($file);
	{
		local $CGI::Lingua::ZONE_FILE = $file->filename();
		my ($l) = obj();
		is($l->time_zone(), 'Europe/Paris', 'P1: the zone file');
	}
	local $CGI::Lingua::ZONE_FILE = File::Spec->catfile(File::Spec->tmpdir(), "path-no-zone-$$");
	SKIP: {
		skip 'DateTime::TimeZone::Local not installed', 2 unless eval { require DateTime::TimeZone::Local; 1 };
		Test::Mockingbird::mock('DateTime::TimeZone::Local', 'TimeZone', sub { bless {}, 'Path::Zone' });
		no warnings 'once';
		local *Path::Zone::name = sub { 'Asia/Tokyo' };
		my ($l) = obj();
		is($l->time_zone(), 'Asia/Tokyo', 'P2: DateTime');
		Test::Mockingbird::mock('DateTime::TimeZone::Local', 'TimeZone', sub { die "none\n" });
		my ($m, $spy) = obj();
		ok(!defined($m->time_zone()) && $spy->said(qr/DateTime::TimeZone::Local failed/), 'P3: it fails');
		reset_mocks();
	}
};

subtest '_read_zone_file()' => sub {
	my ($l, $spy) = obj();
	my $dir = File::Temp->newdir();
	my $of = sub {
		local $CGI::Lingua::ZONE_FILE = File::Spec->catfile($dir->dirname(), 'zone');
		open(my $fh, '>', $CGI::Lingua::ZONE_FILE) or die "zone: $!";
		print {$fh} $_[0];
		close($fh);
		return $l->_read_zone_file();
	};
	{
		local $CGI::Lingua::ZONE_FILE = $dir->dirname();
		is($l->_read_zone_file(), undef, 'P1: not a regular file');
	}
	is($of->(''), undef, 'P2: empty');
	is($of->("\n\n"), undef, 'P3: blank');
	is($of->('<'), undef, 'P4: not a zone');
	is($of->('UTC'), 'UTC', 'P5');

	# P6: open() fails although the file tests passed.  The child runs with
	# few file descriptors and uses them all up
	SKIP: {
		skip 'needs a POSIX shell', 1 if($^O eq 'MSWin32');
		my $out = child(<<"CHILD", { ulimit => $CFG{few_fds} });
use CGI::Lingua;
my \$l = CGI::Lingua->new(supported => ['en']);
\$CGI::Lingua::ZONE_FILE = '@{[ $dir->dirname() ]}/zone';
my \@held;
while(open(my \$fh, '<', \$CGI::Lingua::ZONE_FILE)) { push \@held, \$fh }
my \$got = \$l->_read_zone_file();
\@held = ();
print 'GOT ', (\$got // 'undef'), "\\n";
CHILD
		like($out, qr/^GOT undef$/m, 'P6');
	}
};

subtest '_resolve_time_zone_via_web(): the loop over providers' => sub {
	plan(skip_all => 'LWP::UserAgent::Throttled or JSON::Parse not installed') unless($HAS_THROTTLED && $HAS_JSON);
	local %CGI::Lingua::BACKOFF_UNTIL;

	my $reply = sub { my ($code, $body, %header) = @_; return HTTP::Response->new($code, 'x', [%header], $body) };
	my $ask = sub {
		my (%case) = @_;
		%CGI::Lingua::BACKOFF_UNTIL = %{ $case{backoff} || {} };
		my ($l, $spy) = obj(timezone_providers => ['ip-api.com'], %{ $case{args} || {} });
		delete $l->{_timezone};
		my @replies = @{ $case{replies} || [] };
		Test::Mockingbird::mock('LWP::UserAgent::Throttled', 'get', $case{get} || sub { shift @replies });
		$l->_resolve_time_zone_via_web($CFG{ip});
		return ($l->{_timezone}, $spy);
	};
	my @two = (timezone_providers => ['ip-api.com', { url => 'https://two.example/{ip}', field => 'a.b' }]);

	is(($ask->(args => { timezone_providers => [] }))[0], undef, 'P1: no providers');
	is(($ask->(args => { cache => Path::Cache->new("CGI::Lingua:timezone:$CFG{ip}" => 'UTC') }))[0], 'UTC', 'P2: cached');
	my $cache = Path::Cache->new();
	is(($ask->(args => { cache => $cache }, replies => [ $reply->(200, '{"timezone":"UTC"}') ]))[0], 'UTC', 'P3: asked');
	is($cache->{store}{"CGI::Lingua:timezone:$CFG{ip}"}, 'UTC', 'P3: and saved');
	is(($ask->(backoff => { 'ip-api.com' => time() + 60 }))[0], undef, 'P4: backing off');

	my ($got, $spy) = $ask->(get => sub { die "key=SECRET\n" }, args => { ip_api_key => 'SECRET' });
	ok($spy->said(qr/lookup failed: key=\*\*\*/), 'P5: dies; the key is hidden');
	($got, $spy) = $ask->(get => sub { return });
	ok($spy->said(qr/lookup failed: no response/), 'P6: nothing');

	($got, $spy) = $ask->(replies => [ $reply->($CFG{too_many}, '', 'Retry-After' => 5) ]);
	ok($spy->said(qr/not asking it for 5 seconds/), 'P7: 429, Retry-After');
	($got, $spy) = $ask->(replies => [ $reply->($CFG{too_many}, '') ]);
	ok($spy->said(qr/not asking it for 60 seconds/), 'P8: 429, no header');
	($got, $spy) = $ask->(replies => [ $reply->(200, '{"timezone":"UTC"}', 'X-Rl' => 0, 'X-Ttl' => 7) ]);
	ok(($got eq 'UTC') && $spy->said(qr/for 7 seconds/), 'P9: the last allowed request');
	is(($ask->(replies => [ $reply->(200, '{"timezone":"UTC"}', 'X-Rl' => 3) ]))[0], 'UTC', 'P10: some left');

	# A back-off saved by another process
	my $key = 'CGI::Lingua:backoff:ip-api.com';
	my @utc = ($reply->(200, '{"timezone":"UTC"}'));
	for my $case ([ 30, undef, 'P17: still to wait' ], [ -30, 'UTC', 'P18: over' ], [ 86_400, 'UTC', 'P19: too far ahead' ]) {
		my ($wait, $want, $name) = @{$case};
		($got) = $ask->(args => { cache => Path::Cache->new($key => time() + $wait) }, replies => [ @utc ]);
		is($got, $want, $name);
	}
	($got) = $ask->(args => { cache => Path::Cache->new($key => time() - 30) },
		backoff => { 'ip-api.com' => time() + 30 });
	is($got, undef, "P20: this process's later time wins");
	$cache = Path::Cache->new();
	$ask->(args => { cache => $cache }, replies => [ $reply->($CFG{too_many}, '') ]);
	ok($cache->{store}{$key}, 'P21: a back-off is shared through the cache');
	for my $case ([ 'soon', 60 ], [ 999_999, 3600 ], [ 0, 1 ]) {
		($got, $spy) = $ask->(replies => [ $reply->($CFG{too_many}, '', 'Retry-After' => $case->[0]) ]);
		ok($spy->said(qr/for $case->[1] seconds/), "Retry-After $case->[0]");
	}

	($got, $spy) = $ask->(replies => [ $reply->($CFG{not_found}, '') ]);
	ok(!$spy->said(qr/^warn/), 'P11: 404 is quiet');
	($got, $spy) = $ask->(replies => [ $reply->(500, '') ]);
	ok($spy->said(qr/lookup failed: 500/), 'P12: another failure');
	($got, $spy) = $ask->(replies => [ $reply->(200, '{') ]);
	ok($spy->said(qr/unparseable JSON/), 'P13: not JSON');
	($got, $spy) = $ask->(args => {@two}, replies => [ $reply->(200, '{}'), $reply->(200, '{"a":{"b":"<"}}') ]);
	ok(!defined($got) && $spy->said(qr/Discarding malformed timezone/), 'P14: no zone; P15: a bad one');
	($got, $spy) = $ask->(args => {@two}, replies => [ $reply->(200, '{"timezone":{}}'), $reply->(200, '{"a":{"b":"UTC"}}') ]);
	is($got, 'UTC', 'P16: an object, then the next provider');
	reset_mocks();
};

subtest 'time_zone web look-up: modules that are missing' => sub {
	plan(skip_all => 'Test::Without::Module not installed') unless $HAS_WITHOUT;

	my $script = <<'CHILD';
use CGI::Lingua;
$SIG{__WARN__} = sub { print "WARN: $_[0]" };
my $l = CGI::Lingua->new(supported => ['en'], logger => sub {});
$l->{logger} = undef;
$l->_resolve_time_zone_via_web('8.8.8.8');
print "DONE\n";
CHILD
	like(child($script, 'LWP::UserAgent::Throttled'), qr/Throttled is absent.*^DONE$/ms, 'no user agent');
	SKIP: {
		skip 'LWP::UserAgent::Throttled not installed', 1 unless $HAS_THROTTLED;
		like(child($script, 'JSON::Parse'), qr/JSON::Parse is absent.*^DONE$/ms, 'no JSON reader');
	}
};

subtest 'country(): without Data::Validate::IP' => sub {
	plan(skip_all => 'Test::Without::Module not installed') unless $HAS_WITHOUT;

	my $out = child(<<'CHILD', 'Data::Validate::IP');
use CGI::Lingua;
for my $ip ('10.0.0.1', '::1', '169.254.0.1', 'fe80::1', 'fd00::1', '172.20.0.1', '192.168.0.1') {
	$ENV{REMOTE_ADDR} = $ip;
	my $l = CGI::Lingua->new(supported => ['en'], geo_providers => []);
	print "$ip ", $l->country() // 'undef', "\n";
}
print CGI::Lingua::_is_ipv4(undef) ? 1 : 0, CGI::Lingua::_is_ipv6(undef) ? 1 : 0,
	CGI::Lingua::_is_private_ip(undef) ? 1 : 0, CGI::Lingua::_is_loopback_ip(undef) ? 1 : 0, "\n";
CHILD
	like($out, qr/^\Q$_\E undef$/m, "$_: not looked up") for('10.0.0.1', '::1', '169.254.0.1', 'fe80::1', 'fd00::1');
	like($out, qr/^0000$/m, 'each helper refuses undef');
};

subtest 'The pure-Perl address helpers' => sub {
	ok(!CGI::Lingua::_is_ipv4('1.2.3'), 'ipv4 P1: wrong shape');
	ok(!CGI::Lingua::_is_ipv4('1.2.3.400'), 'ipv4 P2: too big');
	ok(!CGI::Lingua::_is_ipv4('1.2.3.04'), 'ipv4 P3: leading zero');
	ok(CGI::Lingua::_is_ipv4('1.2.3.4'), 'ipv4 P4');

	ok(!CGI::Lingua::_is_ipv6('x'), 'ipv6 P1: no colon');
	ok(CGI::Lingua::_is_ipv6('::1.2.3.4'), 'ipv6 P2: trailing quad');
	ok(!CGI::Lingua::_is_ipv6('::1.2.3.400'), 'ipv6 P3: bad quad');
	ok(!CGI::Lingua::_is_ipv6('::g'), 'ipv6 P4: bad character');
	ok(!CGI::Lingua::_is_ipv6('1::2::3'), 'ipv6 P5: "::" twice');
	ok(!CGI::Lingua::_is_ipv6('12345::'), 'ipv6 P6: group too long');
	ok(CGI::Lingua::_is_ipv6('::'), 'ipv6 P7: no groups');
	ok(CGI::Lingua::_is_ipv6('1:2:3:4:5:6:7:8'), 'ipv6 P8: eight');

	is_deeply([ map { CGI::Lingua::_is_private_ip($_) ? 1 : 0 }
			qw(10.0.0.1 172.16.0.1 172.32.0.1 192.168.0.1 192.0.0.1 169.254.0.1 169.0.0.1 8.8.8.8 fe80::1 fd00::1 2001::1) ],
		[ 1, 1, 0, 1, 0, 1, 0, 0, 1, 1, 0 ], 'private: every rule, both ways');
	ok(!CGI::Lingua::_is_private_ip('172.15.0.1'), 'private: just below 172.16/12');
	is_deeply([ map { CGI::Lingua::_is_loopback_ip($_) ? 1 : 0 } qw(::1 127.0.0.1 8.8.8.8) ], [1, 1, 0], 'loopback');
};

# ---------------------------------------------------------------------------
# Names, logging
# ---------------------------------------------------------------------------

subtest '_code2language(), _region_name(), _code2country(), _code2countryname()' => sub {
	local %ENV = ();
	my ($l) = obj();
	is($l->_code2language(undef), undef, 'language P1: no code');
	is($l->_code2language('fr'), 'French', 'language P2: no cache');
	$l->{_country} = 'gb';
	is($l->_code2language('fr'), 'French', 'language P3: with a country to mention');

	my $cache = Path::Cache->new();
	my ($c) = obj(cache => $cache);
	is($c->_code2language('fr'), 'French', 'language P4: computed and stored');
	is($c->_code2language('fr'), 'French', 'language P5: from the cache');
	is($c->_code2language('qq'), undef, 'language P6: unknown, not stored');
	is(scalar(@{$cache->{set}}), 1, 'one store');

	is($l->_region_name(undef), undef, 'region P1');
	is($l->_region_name('419'), 'Latin America and the Caribbean', 'region P2: an area');
	is($l->_region_name('qqq'), undef, 'region P3: an unknown alpha-3');
	like($l->_region_name('fra'), qr/France/, 'region P4: alpha-3');
	like($l->_region_name('fr'), qr/France/, 'region P5: two letters');

	is($l->_country_short_name(undef), undef, 'short P1');
	is($l->_country_short_name('GB'), 'United Kingdom', 'short P2: overridden');
	like($l->_country_short_name('fr'), qr/France/, 'short P3');

	is($l->_code2country(''), undef, 'country P1');
	SKIP: {
		skip 'Locale::Object database absent', 2 unless $HAS_DB;
		ok($l->_code2country('gb'), 'country P2: found, with a country to mention');
		is($c->_code2country('qq'), undef, 'country P3: not found');
	}

	is($l->_code2countryname(undef), undef, 'name P1');
	ok($l->_code2countryname('fr'), 'name P2: no cache');
	$cache = Path::Cache->new();
	($c) = obj(cache => $cache);
	my $name = $c->_code2countryname('fr');
	is($c->_code2countryname('fr'), $name, 'name P3 and P4: stored, then read');
	is($c->_code2countryname('qq'), undef, 'name P5: unknown');
};

subtest '_log(), _warn() and _warn_filter()' => sub {
	lives_ok { CGI::Lingua->_log('debug', 'x') } 'log P1: a class call';
	my ($l, $spy) = obj();
	$l->_log('debug');
	$l->_log('debug', undef);
	$l->_log('debug', '');
	ok(!@{$spy->{log}}, 'log P2 and P3: nothing to say');
	$l->$_('m') for qw(_debug _info _notice _trace);
	is_deeply($spy->{log}, [ map { "$_: m" } qw(debug info notice trace) ], 'log P4: each level');
	$l->{logger} = undef;
	$l->_log('debug', 'kept');
	is($l->{messages}[-1]{message}, 'kept', 'log P5: no logger');

	like(warnings_from { $l->_warn({ warning => 'loud' }) }, qr/loud/, 'warn P1: carp');
	$l->{logger} = $spy;
	$l->_warn({ warning => 'to the logger' });
	ok($spy->said(qr/to the logger/), 'warn P2');

	my $previous = '';
	{
		local $SIG{__WARN__} = sub { $previous .= $_[0] };
		local $SIG{__WARN__} = CGI::Lingua::_warn_filter(qr/drop/);
		warn "drop me\n";
		warn "keep me\n";
	}
	is($previous, "keep me\n", 'filter P1 and P2: with an earlier handler');

	my $out = child(<<'CHILD');
use CGI::Lingua;
$SIG{__WARN__} = CGI::Lingua::_warn_filter(qr/drop/);
warn "keep me\n";
CHILD
	like($out, qr/^keep me$/m, 'filter P3: without one');
};

{
	local $SIG{__WARN__} = sub {};
	Test::Mockingbird::restore_all();
}
done_testing();
