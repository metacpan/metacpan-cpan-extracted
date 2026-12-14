#!/usr/bin/env perl

# t/transition.t -- enforce the "=head1 STATE DIAGRAM" of CGI::Lingua.
#
# Every documented transition is walked, and transitions that are not in the
# diagram are attempted.  Should the code and the diagram come to
# disagree, mark it "# TODO: FSM Discrepancy - ..." and put the assertion of
# what the diagram says in a TODO block, until one side is fixed.
#
# The states are private fields (_slanguage, _country, _have_*, _locale,
# _timezone), so this is a white-box test.
#
# The test is hermetic: the geo modules are fakes defined below, the web and
# Whois look-ups are mocked, and elapsed time comes from
# Test::Mockingbird::TimeTravel.

use strict;
use warnings;

use Test::Mockingbird::TimeTravel ();

# TimeTravel only controls its own now(), so point time() at it.  This must be
# in place before CGI::Lingua and CHI are compiled.
BEGIN { *CORE::GLOBAL::time = \&Test::Mockingbird::TimeTravel::now; }

use CHI;
use File::Temp ();
use HTTP::Response ();
use JSON::PP ();
use LWP::UserAgent::Throttled ();	# loaded before it is mocked
use Readonly;
use Test::Mockingbird;
use Test::Most;

BEGIN { use_ok('CGI::Lingua') }

Readonly my %CONFIG => (
	ip           => '8.8.8.8',
	other_ip     => '4.4.4.4',
	private_ip   => '192.168.1.1',
	loopback_ip  => '127.0.0.1',
	bad_ip       => 'not-an-ip',
	eu_ip        => '93.184.216.34',
	supported    => ['en', 'fr'],
	start        => '2026-01-01T00:00:00Z',
	country_ttl  => 3600,
	state_days   => 30,	# CHI's "1 month"
	retry_after  => 120,
	huge_retry   => 999_999,
	backoff_max  => 3600,
	tz_provider  => { url => 'http://tz.test/{ip}', field => 'timezone' },
	tz_json      => '{"timezone":"Europe/London"}',
	zone         => 'Europe/Paris',
	junk_codes   => ['??', 'xyz', '', '1', "fr\n", 'EU'],
	shaped_ips   => ['bad', '999.999.999.999'],	# not addresses, but look like them
	unshaped_ips => ['not-an-ip', "8.8.8.8\n", '8.8.8.8 '],
	restorable   => {
		_slanguage               => 'French',
		_rlanguage               => 'French',
		_sublanguage             => 'France',
		_slanguage_code_alpha2   => 'fr',
		_sublanguage_code_alpha2 => 'fr',
		_sublanguage_code        => 'fr',
		_country                 => 'fr',
	},
);

# State names, as the diagram spells them
Readonly my %STATE => (
	not_checked => 'LANGUAGE NOT CHECKED',
	matched     => 'MATCHED',
	unmatched   => 'UNMATCHED',
	no_country  => 'COUNTRY NOT KNOWN',
	country     => 'COUNTRY KNOWN',
	unknown     => -1,
	present     => 1,
	absent      => 0,
);

Readonly my @SENTINELS => qw(_have_mmdb _have_ipcountry _have_geoip _have_geoipfree);

Readonly my %MODULE_FILE => (
	_have_mmdb      => ['IP/Geolocation/MMDB.pm', 'MaxMind/DB/Reader.pm'],
	_have_ipcountry => ['IP/Country/Fast.pm'],
	_have_geoip     => ['Geo/IP.pm'],
	_have_geoipfree => ['Geo/IPfree.pm'],
);

# What the fake sources answer
our %ANSWER;
our $MMDB_BROKEN;

# -- Fake geo modules ----------------------------------------------------------
# %INC says they are loaded, so require() succeeds and the real ones (which may
# not be installed) are never read.

BEGIN {
	$INC{$_} = __FILE__ for(
		'IP/Geolocation/MMDB.pm', 'IP/Country/Fast.pm', 'Geo/IP.pm', 'Geo/IPfree.pm',
	);
}

{
	package IP::Geolocation::MMDB;
	sub new { die "corrupt\n" if $main::MMDB_BROKEN; return bless {}, shift }
	sub record_for_address { return $main::ANSWER{mmdb} }

	package IP::Country::Fast;
	sub new { return bless {}, shift }
	sub inet_atocc { return $main::ANSWER{ipcountry} }

	package Geo::IP;
	sub open { return bless {}, shift }	## no critic (ProhibitBuiltinHomonyms)
	sub country_code_by_addr { return $main::ANSWER{geoip} }
	sub time_zone { return $main::ANSWER{geoip_tz} }

	package Geo::IPfree;
	sub new { return bless {}, shift }
	sub LookUp { return ($main::ANSWER{geoipfree}) }

	package Local::Language;
	sub new { my ($class, %args) = @_; return bless {%args}, $class }
	sub name { return $_[0]{name} }
	sub code_alpha2 { return $_[0]{code} }

	package Local::Country;
	sub new { my ($class, %args) = @_; return bless {%args}, $class }
	sub name { return $_[0]{name} }
	sub languages_official { return $_[0]{language} }

	package Local::Info;
	sub new { my ($class, $lang) = @_; return bless { lang => $lang }, $class }
	sub lang { return $_[0]{lang} }

	# Records every call made to it, and holds nothing
	package Local::Cache;
	sub new { return bless { calls => [] }, shift }
	sub get { push @{$_[0]{calls}}, "get $_[1]"; return }
	sub set { push @{$_[0]{calls}}, "set $_[1]"; return }
	sub remove { push @{$_[0]{calls}}, "remove $_[1]"; return }

	package Local::Spy;
	sub new { return bless { warnings => [] }, shift }
	sub warn { push @{$_[0]{warnings}}, $_[1]; return }	## no critic (ProhibitBuiltinHomonyms)
	sub error { return }
	sub info { return }
	sub notice { return }
	sub debug { return }
	sub trace { return }
}

# -- Host isolation ------------------------------------------------------------

my $tmp = File::Temp::tempdir(CLEANUP => 1);
my $mmdb_file = _write_file('fake.mmdb', 'x');
my $geoip_file = _write_file('GeoIP.dat', 'x');

no warnings 'once';
local @CGI::Lingua::GEOIP2_MMDB = ();
local @CGI::Lingua::GEOIP_DAT = ();
local $CGI::Lingua::ZONE_FILE = "$tmp/no-such-zone";
local %CGI::Lingua::BACKOFF_UNTIL;
use warnings 'once';

local %ENV = ();

# Anything warned that no spy caught (for example from new() or DESTROY)
my @stray;
local $SIG{__WARN__} = sub { push @stray, $_[0] };

# Country look-ups made by the web source, and time_zone() requests
my ($web_calls, $tz_calls) = (0, 0);
our $tz_response = sub { HTTP::Response->new(404) };

Test::Mockingbird::mock('CGI::Lingua', '_resolve_country_via_web', sub {
	my $self = shift;
	$web_calls++;
	$self->{_country} = $ANSWER{web} if defined $ANSWER{web};
	return;
});
Test::Mockingbird::mock('CGI::Lingua', '_resolve_country_via_whois', sub { return });
Test::Mockingbird::mock('LWP::UserAgent::Throttled', 'send_request', sub {
	$tz_calls++;
	return $tz_response->();
});

# Locale::Object's database is not always installed: answer for two countries
my %COUNTRIES = (
	fr => Local::Country->new(name => 'France',
		language => Local::Language->new(name => 'French', code => 'fr')),
	de => Local::Country->new(name => 'Germany',
		language => Local::Language->new(name => 'German', code => 'de')),
	gb => Local::Country->new(name => 'United Kingdom',
		language => Local::Language->new(name => 'English', code => 'en')),
);
Test::Mockingbird::mock('CGI::Lingua', '_code2country', sub {
	my (undef, $code) = @_;
	return $COUNTRIES{lc($code // '')};
});

# -- Helpers -------------------------------------------------------------------

sub _write_file {
	my ($name, $content) = @_;
	my $path = "$tmp/$name";
	open(my $fh, '>', $path) or die "$path: $!";
	print {$fh} $content;
	close($fh) or die "$path: $!";
	return $path;
}

sub _cache { return CHI->new(driver => 'Memory', datastore => {}) }

# A new object whose warnings are collected.  Object::Configure replaces any
# logger given to new(), so the spy is put in afterwards.
sub _obj {
	my (%args) = @_;
	my $l = CGI::Lingua->new(supported => [ @{$CONFIG{supported}} ], %args);
	$l->{logger} = Local::Spy->new();
	return $l;
}

sub _warned { return join("\n", @{$_[0]{logger}{warnings}}) }

sub _language_state {
	my $l = shift;
	return $STATE{not_checked} unless defined $l->{_slanguage};
	return ($l->{_slanguage} eq 'Unknown') ? $STATE{unmatched} : $STATE{matched};
}

sub _country_state { return $_[0]{_country} ? $STATE{country} : $STATE{no_country} }

sub _sentinels { my $l = shift; return { map { $_ => $l->{$_} } @SENTINELS } }

sub _all { my $value = shift; return { map { $_ => $value } @SENTINELS } }

# Run $code as on a host where the given modules are not installed
sub _without {
	my ($files, $code) = @_;
	my %hidden = map { $_ => 1 } @{$files};
	local %INC = %INC;
	delete @INC{keys %hidden};
	local @INC = (sub { die "hidden by the test\n" if $hidden{$_[1]}; return }, @INC);
	return $code->();
}

# The keys under which whole objects are saved (not the look-up entries)
sub _state_keys { return grep { !/^CGI::Lingua:/ } $_[0]->get_keys() }

sub _saved {
	my $cache = shift;
	my ($key) = _state_keys($cache);
	return defined($key) ? JSON::PP::decode_json($cache->get($key)) : undef;
}

sub _request {
	return (REMOTE_ADDR => $CONFIG{ip}, HTTP_ACCEPT_LANGUAGE => 'fr', @_);
}

sub _diagram {
	open(my $fh, '<', $INC{'CGI/Lingua.pm'}) or die "$INC{'CGI/Lingua.pm'}: $!";
	my $source = do { local $/; <$fh> };
	close($fh);
	my ($diagram) = $source =~ /^=head1 STATE DIAGRAM\n(.*?)^=head1 /ms;
	return $diagram // '';
}

# Every method that takes Part 1 out of LANGUAGE NOT CHECKED
my %TRIGGER = (
	language                => sub { $_[0]->language() },
	preferred_language      => sub { $_[0]->preferred_language() },
	name                    => sub { $_[0]->name() },
	sublanguage             => sub { $_[0]->sublanguage() },
	language_code_alpha2    => sub { $_[0]->language_code_alpha2() },
	code_alpha2             => sub { $_[0]->code_alpha2() },
	sublanguage_code_alpha2 => sub { $_[0]->sublanguage_code_alpha2() },
	sublanguage_code        => sub { $_[0]->sublanguage_code() },
	requested_language      => sub { $_[0]->requested_language() },
	script                  => sub { $_[0]->script() },
	is_rtl                  => sub { $_[0]->is_rtl() },
	text_direction          => sub { $_[0]->text_direction() },
	content_language        => sub { $_[0]->content_language() },
	language_headers        => sub { $_[0]->language_headers() },
	plural_category         => sub { $_[0]->plural_category(1) },
	translation_file        => sub { $_[0]->translation_file($tmp) },
);

# -- The diagram itself --------------------------------------------------------

subtest 'Diagram: every state this test enforces is still documented' => sub {
	my $diagram = _diagram();
	for my $name (
		'LANGUAGE NOT CHECKED', 'MATCHED', 'UNMATCHED', 'COUNTRY NOT KNOWN',
		'COUNTRY KNOWN', 'UNKNOWN', 'PRESENT', 'ABSENT', 'NOT KNOWN', 'KNOWN',
		'ALIVE', 'DESTROYED',
	) {
		like($diagram, qr/\b\Q$name\E\b/, "state '$name'");
	}
	like($diagram, qr/Part \Q$_\E:/, "Part $_") for(1 .. 5);
};

subtest 'Diagram: the Part 1 method list names every trigger' => sub {
	my ($list) = _diagram() =~ /Part 1: the language \(used by (.*?)\)\n\n/s;
	ok($list, 'found the list') or return;

	my @listed = $list =~ /([a-z_0-9]+)\(\)/g;
	for my $method (@listed) {
		ok($TRIGGER{$method}, "listed method $method() is exercised by this test");
	}
	my %listed = map { $_ => 1 } @listed;
	is_deeply([ grep { !$listed{$_} } sort keys %TRIGGER ], [], 'no unlisted triggers');
};

# -- Part 1: the language ------------------------------------------------------

subtest 'State: (none) -> Trigger: new() -> State: LANGUAGE NOT CHECKED' => sub {
	local %ENV = _request();
	my $l = _obj();
	is(_language_state($l), $STATE{not_checked}, 'new() does not negotiate');
	ok(!defined $l->{_country}, 'nor look up the country');
};

subtest 'State: LANGUAGE NOT CHECKED -> Trigger: any language method -> State: MATCHED' => sub {
	local %ENV = _request();
	for my $method (sort keys %TRIGGER) {
		my $l = _obj();
		$TRIGGER{$method}->($l);
		is(_language_state($l), $STATE{matched}, "$method()");
		is($l->{_slanguage_code_alpha2}, 'fr', "$method() sets the code");
	}
};

subtest 'State: LANGUAGE NOT CHECKED -> Trigger: match from lang, header or locale -> State: MATCHED' => sub {
	my @inputs = (
		['lang parameter beats the header', { HTTP_ACCEPT_LANGUAGE => 'en' }, { info => Local::Info->new('fr') }],
		['HTTP_ACCEPT_LANGUAGE', { HTTP_ACCEPT_LANGUAGE => 'fr' }, {}],
		['LANG', { LANG => 'fr_FR.UTF-8' }, {}],
	);
	for my $case (@inputs) {
		my ($what, $env, $args) = @{$case};
		local %ENV = %{$env};
		my $l = _obj(%{$args});
		is($l->language(), 'French', $what);
		is(_language_state($l), $STATE{matched}, "$what: state");
	}
};

subtest 'State: LANGUAGE NOT CHECKED -> Trigger: no match, dont_use_ip -> State: UNMATCHED' => sub {
	local %ENV = _request(HTTP_ACCEPT_LANGUAGE => 'de', GEOIP_COUNTRY_CODE => 'FR');
	my $l = _obj(dont_use_ip => 1);
	is($l->language(), 'Unknown', q{language() is 'Unknown'});
	is(_language_state($l), $STATE{unmatched}, 'state');
	ok(!defined $l->language_code_alpha2(), 'no code');
	is(_country_state($l), $STATE{no_country}, 'country() was not called');
};

subtest 'State: LANGUAGE NOT CHECKED -> Trigger: no match, country language supported -> State: MATCHED' => sub {
	local %ENV = (REMOTE_ADDR => $CONFIG{ip}, GEOIP_COUNTRY_CODE => 'FR');
	my $l = _obj();
	is($l->language(), 'French', q{the country's official language});
	is(_language_state($l), $STATE{matched}, 'state');
	is(_country_state($l), $STATE{country}, 'side effect: Part 2 moved too');
};

subtest 'State: LANGUAGE NOT CHECKED -> Trigger: no match, country language unsupported -> State: UNMATCHED' => sub {
	local %ENV = (REMOTE_ADDR => $CONFIG{ip}, GEOIP_COUNTRY_CODE => 'DE');
	my $l = _obj();
	is($l->language(), 'Unknown', q{language() is 'Unknown'});
	is(_language_state($l), $STATE{unmatched}, 'state');
	ok(!defined $l->language_code_alpha2(), 'no code');
	is(_country_state($l), $STATE{country}, 'side effect: Part 2 moved too');
};

subtest 'State: LANGUAGE NOT CHECKED -> Trigger: unsupported header, country language supported -> State: MATCHED' => sub {
	local %ENV = _request(HTTP_ACCEPT_LANGUAGE => 'de-DE,de;q=0.9', GEOIP_COUNTRY_CODE => 'FR');
	is(_obj()->language(), 'French', 'a weighted header falls back to the country');

	local $ENV{HTTP_ACCEPT_LANGUAGE} = 'de';
	my $l = _obj();
	$l->language();
	is($l->language(), 'French', q{a lone unsupported tag still tries the country});
	is(_language_state($l), $STATE{matched}, 'state');
	is($l->requested_language(), 'German', 'what was asked for is kept');
};

subtest 'State: MATCHED / UNMATCHED -> Trigger: %ENV changes, methods repeated -> State: unchanged (final)' => sub {
	my %cases = (
		$STATE{matched}   => ['fr', 'French', 'en'],
		$STATE{unmatched} => ['de', 'Unknown', 'fr'],
	);
	for my $state (sort keys %cases) {
		my ($first, $answer, $second) = @{$cases{$state}};
		local %ENV = (HTTP_ACCEPT_LANGUAGE => $first);
		my $l = _obj();
		$l->language();
		my @before = @{$l}{qw(_slanguage _rlanguage _slanguage_code_alpha2)};

		$ENV{HTTP_ACCEPT_LANGUAGE} = $second;
		$TRIGGER{$_}->($l) for sort keys %TRIGGER;

		is($l->language(), $answer, "$state: same answer");
		is(_language_state($l), $state, "$state: same state");
		is_deeply([ @{$l}{qw(_slanguage _rlanguage _slanguage_code_alpha2)} ], \@before,
			"$state: fields untouched");
	}
};

subtest 'State: LANGUAGE NOT CHECKED -> Trigger: rejected or tag-only calls -> State: unchanged' => sub {
	local %ENV = _request();
	my %calls = (
		'script($tag)'           => sub { $_[0]->script('ar') },
		'is_rtl($tag)'           => sub { $_[0]->is_rtl('ar') },
		'text_direction($tag)'   => sub { $_[0]->text_direction('ar') },
		'translation_file(undef)' => sub { $_[0]->translation_file(undef) },
		'translation_file(..)'   => sub { $_[0]->translation_file('../x') },
		'language_headers(content_language)' => sub { $_[0]->language_headers(content_language => 'fr') },
		'lookup()'               => sub { $_[0]->lookup() },
		'country()'              => sub { $_[0]->country() },
	);
	for my $what (sort keys %calls) {
		my $l = _obj();
		$calls{$what}->($l);
		is(_language_state($l), $STATE{not_checked}, $what);
	}

	my $l = _obj();
	throws_ok { $l->plural_category(undef) } qr/plural_category: \$n must be defined/,
		'plural_category(undef) is trapped';
	is(_language_state($l), $STATE{not_checked}, 'and moves nothing');
};

subtest 'State: LANGUAGE NOT CHECKED -> Trigger: lookup_chain() then %ENV changes -> State: the request already read' => sub {
	local %ENV = (HTTP_ACCEPT_LANGUAGE => 'fr');
	my $l = _obj();
	$l->lookup_chain();
	is(_language_state($l), $STATE{not_checked}, 'lookup_chain() does not move the state');

	$ENV{HTTP_ACCEPT_LANGUAGE} = 'en';
	is($l->language(), 'French', 'the request is read once');
};

subtest 'State: LANGUAGE NOT CHECKED -> Trigger: LC_ALL or LC_MESSAGES -> State: MATCHED' => sub {
	for my $case (
		['LC_ALL beats LANG', { LC_ALL => 'fr_FR.UTF-8', LANG => 'de_DE' }],
		['LC_MESSAGES beats LANG', { LC_MESSAGES => 'fr_FR', LANG => 'de_DE' }],
	) {
		my ($what, $env) = @{$case};
		local %ENV = %{$env};
		my $l = _obj();
		is($l->language(), 'French', $what);
		is(_language_state($l), $STATE{matched}, "$what: state");
	}
};

subtest 'State: LANGUAGE NOT CHECKED -> Trigger: LC_ALL=C, LANG supported -> State: UNMATCHED' => sub {
	local %ENV = (LC_ALL => 'C', LANG => 'fr_FR.UTF-8');
	my $l = _obj();
	is($l->language(), 'Unknown', 'the first variable set decides');
	is(_language_state($l), $STATE{unmatched}, 'state');
	ok(_diagram() =~ /\bLC_ALL\b/, 'the diagram names the trigger');
};

subtest 'State: LANGUAGE NOT CHECKED -> Trigger: every tag refused or malformed -> State: UNMATCHED or MATCHED by country' => sub {
	for my $header ('fr;q=0', 'fr;q=2', 'fr;q=x', 'fr;Q=0.000') {
		local %ENV = _request(HTTP_ACCEPT_LANGUAGE => $header, GEOIP_COUNTRY_CODE => 'FR');
		my $l = _obj(dont_use_ip => 1);
		$l->language();
		is(_language_state($l), $STATE{unmatched}, "'$header', dont_use_ip");

		$l = _obj();
		$l->language();
		is(_language_state($l), $STATE{matched}, "'$header', by country");
		is(_country_state($l), $STATE{country}, "'$header': Part 2 moved");
	}
};

subtest 'State: LANGUAGE NOT CHECKED -> Trigger: hostile header -> State: ignored, country decides' => sub {
	local %ENV = _request(HTTP_ACCEPT_LANGUAGE => "de\r\nX: y", GEOIP_COUNTRY_CODE => 'FR');
	my $l = _obj();
	is($l->language(), 'French', q{the country's language});
	is($l->requested_language() =~ /[\r\n]/ ? 1 : 0, 0, 'the header is not kept');
	like(_warned($l), qr/HTTP_ACCEPT_LANGUAGE contains invalid characters/, 'warned');
};

subtest 'State: MATCHED / UNMATCHED -> Trigger: accessors given arguments -> State: unchanged' => sub {
	for my $case (['fr', $STATE{matched}, 'French'], ['de', $STATE{unmatched}, 'Unknown']) {
		my ($header, $state, $answer) = @{$case};
		local %ENV = (HTTP_ACCEPT_LANGUAGE => $header);
		my $l = _obj();
		$l->language();
		$l->$_('German') for(qw(language name sublanguage language_code_alpha2 requested_language));
		is($l->language(), $answer, "$state: an argument cannot set the language");
		is(_language_state($l), $state, "$state: same state");
	}
};

# -- Part 2: the country -------------------------------------------------------

subtest 'State: COUNTRY NOT KNOWN -> Trigger: country() with no answer -> State: COUNTRY NOT KNOWN' => sub {
	my @cases = (
		['REMOTE_ADDR missing', undef, undef],
		['REMOTE_ADDR invalid', $CONFIG{bad_ip}, qr/isn't a valid IP address/],
		['private address', $CONFIG{private_ip}, undef],
		['loopback address', $CONFIG{loopback_ip}, undef],
		['no source answers', $CONFIG{ip}, undef],
	);
	for my $case (@cases) {
		my ($what, $ip, $warning) = @{$case};
		local %ANSWER = ();
		local %ENV = defined($ip) ? (REMOTE_ADDR => $ip) : ();
		my $cache = _cache();
		my $l = _obj(cache => $cache);
		is($l->country(), undef, "$what: undef");
		is(_country_state($l), $STATE{no_country}, "$what: state");
		like(_warned($l), $warning, "$what: warned") if $warning;
		is_deeply([ grep { /country:/ } $cache->get_keys() ], [], "$what: nothing cached");
		$l->{_cache} = undef;	# keep DESTROY out of it

		# Not remembered: the same object tries again
		$ENV{REMOTE_ADDR} = $CONFIG{ip};
		$ANSWER{web} = 'fr';
		is($l->country(), 'fr', "$what: the next call tries again");
		is(_country_state($l), $STATE{country}, "$what: then KNOWN");
	}
};

subtest 'State: COUNTRY NOT KNOWN -> Trigger: a source gives a code -> State: COUNTRY KNOWN' => sub {
	local %ANSWER = (web => 'fr');
	local %ENV = (REMOTE_ADDR => $CONFIG{ip});
	my $cache = _cache();
	my $l = _obj(cache => $cache);

	is_deeply(_sentinels($l), _all($STATE{unknown}), 'no module probed yet');
	is($l->country(), 'fr', 'answer');
	is(_country_state($l), $STATE{country}, 'state');
	ok(!(grep { $_ == $STATE{unknown} } values %{_sentinels($l)}), 'side effect: sentinels set');
	is($cache->get("CGI::Lingua:country:$CONFIG{ip}"), 'fr', 'side effect: cached');
};

subtest 'State: COUNTRY NOT KNOWN -> Trigger: GEOIP_COUNTRY_CODE or CF header -> State: COUNTRY KNOWN' => sub {
	for my $header (qw(GEOIP_COUNTRY_CODE HTTP_CF_IPCOUNTRY)) {
		local %ENV = (REMOTE_ADDR => $CONFIG{ip}, $header => 'FR');
		my $cache = _cache();
		my $l = _obj(cache => $cache);
		is($l->country(), 'fr', "$header: answer");
		is(_country_state($l), $STATE{country}, "$header: state");
		is_deeply(_sentinels($l), _all($STATE{unknown}), "$header: no module needed");

			ok(!defined $cache->get("CGI::Lingua:country:$CONFIG{ip}"), "$header: nothing stored");
	}
};

subtest q{State: COUNTRY NOT KNOWN -> Trigger: a source says 'eu' -> State: COUNTRY KNOWN ('Unknown')} => sub {
	local %ANSWER = (web => 'eu');
	local %ENV = (REMOTE_ADDR => $CONFIG{eu_ip});
	my $l = _obj();
	is($l->country(), 'Unknown', q{'Unknown' for an EU address});
	is(_country_state($l), $STATE{country}, 'state');

	$ANSWER{web} = 'fr';
	is($l->country(), 'Unknown', 'and it is remembered');
};

subtest 'State: COUNTRY KNOWN -> Trigger: any further call -> State: COUNTRY KNOWN (same value)' => sub {
	local %ANSWER = (web => 'fr');
	local %ENV = (REMOTE_ADDR => $CONFIG{ip});
	my $l = _obj();
	$l->country();
	my $calls = $web_calls;

	$ANSWER{web} = 'de';
	%ENV = (REMOTE_ADDR => $CONFIG{bad_ip}, GEOIP_COUNTRY_CODE => 'DE');
	is($l->country(), 'fr', 'new inputs are ignored');
	is($l->country('de'), 'fr', 'an argument cannot set the country');
	is($web_calls, $calls, 'no source asked again');
};

subtest 'State: COUNTRY NOT KNOWN -> Trigger: a source gives an invalid code -> State: COUNTRY NOT KNOWN' => sub {
	for my $code (@{$CONFIG{junk_codes}}) {
		(my $shown = $code) =~ s/\n/\\n/;
		for my $env ({}, { GEOIP_COUNTRY_CODE => $code, HTTP_CF_IPCOUNTRY => $code }) {
			local %ANSWER = (ipcountry => $code);
			local %ENV = (REMOTE_ADDR => $CONFIG{ip}, %{$env});
			# 'EU' in a header is a well-formed code: the eu subtest has it
			next if(($code eq 'EU') && %{$env});
			my $cache = _cache();
			my $l = _obj(cache => $cache);
			is($l->country(), undef, "'$shown': undef");
			is(_country_state($l), $STATE{no_country}, "'$shown': state");
			ok(!defined $cache->get("CGI::Lingua:country:$CONFIG{ip}"), "'$shown': not cached");
			$l->{_cache} = undef;
		}
	}
};

subtest 'State: COUNTRY NOT KNOWN -> Trigger: hostile cache entry -> State: discarded, looked up again' => sub {
	local %ANSWER = (web => 'fr');
	local %ENV = (REMOTE_ADDR => $CONFIG{ip});
	my $cache = _cache();
	my $key = "CGI::Lingua:country:$CONFIG{ip}";
	$cache->set($key, '<script>', 'never');
	my $l = _obj(cache => $cache);
	is($l->country(), 'fr', 'not COUNTRY KNOWN with the bad value');
	is($cache->get($key), 'fr', 'the entry is replaced');
	like(_warned($l), qr/Discarding malformed cache entry/, 'warned');
};

subtest q{State: COUNTRY KNOWN ('Unknown') -> Trigger: DESTROY then new() -> State: COUNTRY KNOWN ('Unknown')} => sub {
	local %ANSWER = (web => 'eu');
	local %ENV = (REMOTE_ADDR => $CONFIG{eu_ip});
	my $cache = _cache();
	{ _obj(cache => $cache)->country() }

	my $calls = $web_calls;
	my $l = _obj(cache => $cache);
	is(_country_state($l), $STATE{country}, 'restored');
	is($l->country(), 'Unknown', 'the same answer');
	is($web_calls, $calls, 'no source asked');
	is(_warned($l), '', 'the sentinel is not taken for a bad entry');
};

# -- Part 3: each geo source ---------------------------------------------------

subtest 'State: UNKNOWN -> Trigger: first use, module loads -> State: PRESENT' => sub {
	local %ANSWER = ();
	local %ENV = (REMOTE_ADDR => $CONFIG{ip});
	local @CGI::Lingua::GEOIP2_MMDB = ($mmdb_file);
	local @CGI::Lingua::GEOIP_DAT = ($geoip_file);
	my $l = _obj();
	$l->country();
	is_deeply(_sentinels($l), _all($STATE{present}), 'all four sources');

	# There is no way back: the files going away changes nothing
	local @CGI::Lingua::GEOIP2_MMDB = ();
	local @CGI::Lingua::GEOIP_DAT = ();
	_without([ map { @{$_} } values %MODULE_FILE ], sub { $l->country() });
	is_deeply(_sentinels($l), _all($STATE{present}), 'PRESENT is final');
};

subtest 'State: UNKNOWN -> Trigger: first use, module missing -> State: ABSENT' => sub {
	local %ANSWER = ();
	local %ENV = (REMOTE_ADDR => $CONFIG{ip});
	local @CGI::Lingua::GEOIP2_MMDB = ($mmdb_file);
	local @CGI::Lingua::GEOIP_DAT = ($geoip_file);
	my $l = _obj();
	_without([ map { @{$_} } values %MODULE_FILE ], sub { $l->country() });
	is_deeply(_sentinels($l), _all($STATE{absent}), 'all four sources');

	$l->country();	# the modules can be loaded again now
	is_deeply(_sentinels($l), _all($STATE{absent}), 'ABSENT is final');
};

subtest 'State: UNKNOWN -> Trigger: first use, database missing or broken -> State: ABSENT' => sub {
	local %ANSWER = ();
	local %ENV = (REMOTE_ADDR => $CONFIG{ip});
	my $l = _obj();
	$l->country();
	is($l->{_have_mmdb}, $STATE{absent}, 'no .mmdb file');
	is($l->{_have_geoip}, $STATE{absent}, 'no GeoIP.dat');

	local @CGI::Lingua::GEOIP2_MMDB = ($mmdb_file);
	local @CGI::Lingua::GEOIP_DAT = ($geoip_file);
	$l->country();
	is($l->{_have_mmdb}, $STATE{absent}, 'ABSENT stays when a .mmdb appears');
	is($l->{_have_geoip}, $STATE{absent}, 'ABSENT stays when a GeoIP.dat appears');

	local $MMDB_BROKEN = 1;
	my $broken = _obj();
	_without(['MaxMind/DB/Reader.pm'], sub { $broken->country() });
	is($broken->{_have_mmdb}, $STATE{absent}, 'unreadable database');
	like(_warned($broken), qr/Can't open \Q$mmdb_file\E/, 'warned');
};

subtest 'State: UNKNOWN -> Trigger: country cache hit or header -> State: UNKNOWN' => sub {
	local %ENV = (REMOTE_ADDR => $CONFIG{ip});
	my $cache = _cache();
	$cache->set("CGI::Lingua:country:$CONFIG{ip}", 'fr', 'never');
	my $l = _obj(cache => $cache);
	is($l->country(), 'fr', 'from the cache');
	is_deeply(_sentinels($l), _all($STATE{unknown}), 'no source was used');
};

subtest 'State: UNKNOWN -> Trigger: an earlier source answers -> State: UNKNOWN (never used)' => sub {
	local %ANSWER = (ipcountry => 'FR');
	local %ENV = (REMOTE_ADDR => $CONFIG{ip});
	my $l = _obj();
	is($l->country(), 'fr', 'answered by IP::Country');
	is_deeply(_sentinels($l), {
		_have_mmdb => $STATE{absent},
		_have_ipcountry => $STATE{present},
		_have_geoip => $STATE{unknown},
		_have_geoipfree => $STATE{unknown},
	}, 'the later sources are not probed');
};

subtest 'State: UNKNOWN -> Trigger: one module missing -> State: that source alone ABSENT' => sub {
	local %ANSWER = ();
	local %ENV = (REMOTE_ADDR => $CONFIG{ip});
	local @CGI::Lingua::GEOIP2_MMDB = ($mmdb_file);
	local @CGI::Lingua::GEOIP_DAT = ($geoip_file);
	for my $missing (@SENTINELS) {
		my $l = _obj();
		_without($MODULE_FILE{$missing}, sub { $l->country() });
		is_deeply(_sentinels($l), { %{_all($STATE{present})}, $missing => $STATE{absent} }, $missing);
	}
};

# -- Part 4: locale() and time_zone() ------------------------------------------

subtest 'State: locale NOT KNOWN -> Trigger: locale() finds nothing -> State: NOT KNOWN' => sub {
	local %ANSWER = ();
	local %ENV = (REMOTE_ADDR => $CONFIG{ip});
	my $l = _obj();
	is($l->locale(), undef, 'undef');
	ok(!$l->{_locale}, 'not remembered');

	$ENV{HTTP_USER_AGENT} = 'Mozilla/5.0 (X11; U; Linux; fr-FR)';
	is($l->locale()->name(), 'France', 'the next call tries again');
};

subtest 'State: locale NOT KNOWN -> Trigger: locale() finds a value -> State: KNOWN' => sub {
	local %ENV = (REMOTE_ADDR => $CONFIG{ip}, GEOIP_COUNTRY_CODE => 'FR');
	my $l = _obj();
	my $locale = $l->locale();
	is($locale->name(), 'France', 'found');

	%ENV = (HTTP_USER_AGENT => 'Mozilla/5.0 (X11; de-DE)');
	is($l->locale(), $locale, 'remembered: the same object');
};

subtest 'State: time zone NOT KNOWN -> Trigger: time_zone() finds nothing -> State: NOT KNOWN (warns)' => sub {
	eval { require JSON::Parse; 1 } or plan(skip_all => 'JSON::Parse not installed');
	local %ENV = (REMOTE_ADDR => $CONFIG{ip});
	my $l = _obj(timezone_providers => [ $CONFIG{tz_provider} ]);
	local $tz_response = sub { HTTP::Response->new(404) };
	is($l->time_zone(), undef, 'undef');
	ok(!defined $l->{_timezone}, 'not remembered');
	like(_warned($l), qr/Couldn't determine the timezone/, 'warned');

	$tz_response = sub { HTTP::Response->new(200, 'OK', [], $CONFIG{tz_json}) };
	is($l->time_zone(), 'Europe/London', 'the next call tries again');
};

subtest 'State: time zone NOT KNOWN -> Trigger: local zone file or nothing -> State: KNOWN or NOT KNOWN' => sub {
	local %ENV = ();
	my $l = _obj();
	_without(['DateTime/TimeZone/Local.pm'], sub {
		is($l->time_zone(), undef, 'no zone file, no DateTime::TimeZone');
	});
	ok(!defined $l->{_timezone}, 'NOT KNOWN');
	like(_warned($l), qr/Couldn't determine the timezone/, 'warned');

	local $CGI::Lingua::ZONE_FILE = _write_file('timezone', "$CONFIG{zone}\n");
	is($l->time_zone(), $CONFIG{zone}, 'then found');

	_write_file('timezone', "Europe/Rome\n");
	is($l->time_zone(), $CONFIG{zone}, 'KNOWN is remembered');
};

subtest 'State: time zone NOT KNOWN -> Trigger: hostile value -> State: NOT KNOWN' => sub {
	local %ANSWER = (mmdb => { location => { time_zone => 'Europe/London<script>' } });
	local %ENV = (REMOTE_ADDR => $CONFIG{ip});
	local @CGI::Lingua::GEOIP2_MMDB = ($mmdb_file);
	my $l = _obj(timezone_providers => []);
	is($l->time_zone(), undef, 'undef');
	ok(!defined $l->{_timezone}, 'the value is not kept');
	like(_warned($l), qr/Discarding malformed timezone/, 'warned');
};

# -- Temporal triggers ---------------------------------------------------------

subtest 'State: country cache entry live -> Trigger: 1 hour passes -> State: expired, looked up again' => sub {
	Test::Mockingbird::TimeTravel::freeze_time($CONFIG{start});
	local %ANSWER = (web => 'fr');
	local %ENV = (REMOTE_ADDR => $CONFIG{ip});
	my $cache = _cache();
	my $first = CGI::Lingua->new(supported => [ @{$CONFIG{supported}} ], cache => $cache);
	is($first->country(), 'fr', 'looked up and cached');
	$ANSWER{web} = 'de';

	Test::Mockingbird::TimeTravel::advance_time($CONFIG{country_ttl} - 1);
	my $live = _obj(cache => $cache);
	$live->{_country} = undef;	# ignore the saved object state
	is($live->country(), 'fr', 'one second before expiry: cached value');

	Test::Mockingbird::TimeTravel::advance_time(2);
	my $expired = _obj(cache => $cache);
	$expired->{_country} = undef;
	is($expired->country(), 'de', 'after expiry: looked up again');

	Test::Mockingbird::TimeTravel::advance_time(365 => 'days');
	is($first->country(), 'fr', 'COUNTRY KNOWN inside an object never expires');

	$_->{_cache} = undef for($first, $live, $expired);
	Test::Mockingbird::TimeTravel::restore_all();
};

subtest 'State: ALIVE restored from cache -> Trigger: 1 month passes -> State: ALIVE, NOT CHECKED' => sub {
	Test::Mockingbird::TimeTravel::freeze_time($CONFIG{start});
	local %ENV = _request();
	my $cache = _cache();
	{
		my $l = _obj(cache => $cache, dont_use_ip => 1);
		$l->language();
	}

	Test::Mockingbird::TimeTravel::advance_time($CONFIG{state_days} - 1 => 'days');
	is(_language_state(_obj(cache => $cache)), $STATE{matched}, 'restored within the month');

	Test::Mockingbird::TimeTravel::advance_time(2 => 'days');
	is(_language_state(_obj(cache => $cache)), $STATE{not_checked}, 'expired: starts again');
	Test::Mockingbird::TimeTravel::restore_all();
};

subtest 'State: time zone service backing off -> Trigger: Retry-After passes -> State: asked again' => sub {
	eval { require JSON::Parse; 1 } or plan(skip_all => 'JSON::Parse not installed');
	local %ENV = (REMOTE_ADDR => $CONFIG{ip});

	for my $case (
		['Retry-After is honoured', $CONFIG{retry_after}, $CONFIG{retry_after}],
		['a huge Retry-After is capped', $CONFIG{huge_retry}, $CONFIG{backoff_max}],
	) {
		my ($what, $sent, $wait) = @{$case};
		Test::Mockingbird::TimeTravel::freeze_time($CONFIG{start});
		local %CGI::Lingua::BACKOFF_UNTIL;
		my $cache = _cache();
		my $l = _obj(cache => $cache, timezone_providers => [ $CONFIG{tz_provider} ]);
		local $tz_response = sub { HTTP::Response->new(429, 'Slow down', ['Retry-After' => $sent]) };
		is($l->time_zone(), undef, "$what: refused");
		like(_warned($l), qr/rate limit reached; not asking it for $wait seconds/, "$what: warned");

		$tz_response = sub { HTTP::Response->new(200, 'OK', [], $CONFIG{tz_json}) };
		my $calls = $tz_calls;
		Test::Mockingbird::TimeTravel::advance_time($wait - 1);
		%CGI::Lingua::BACKOFF_UNTIL = ();	# as in a new process: only the cache knows
		is($l->time_zone(), undef, "$what: still backing off");
		is($tz_calls, $calls, "$what: not asked");

		Test::Mockingbird::TimeTravel::advance_time(2);
		is($l->time_zone(), 'Europe/London', "$what: asked again afterwards");
		is($tz_calls, $calls + 1, "$what: once");
		$l->{_cache} = undef;
		Test::Mockingbird::TimeTravel::restore_all();
	}
};

subtest 'State: time zone cache entry live -> Trigger: 1 hour passes -> State: expired, asked again' => sub {
	eval { require JSON::Parse; 1 } or plan(skip_all => 'JSON::Parse not installed');
	Test::Mockingbird::TimeTravel::freeze_time($CONFIG{start});
	local %ENV = (REMOTE_ADDR => $CONFIG{ip});
	local $tz_response = sub { HTTP::Response->new(200, 'OK', [], $CONFIG{tz_json}) };
	my $cache = _cache();
	my %args = (cache => $cache, timezone_providers => [ $CONFIG{tz_provider} ]);
	my $calls = $tz_calls;

	_obj(%args)->time_zone();
	Test::Mockingbird::TimeTravel::advance_time($CONFIG{country_ttl} - 1);
	_obj(%args)->time_zone();
	is($tz_calls, $calls + 1, 'within the hour: cached');

	Test::Mockingbird::TimeTravel::advance_time(2);
	_obj(%args)->time_zone();
	is($tz_calls, $calls + 2, 'after the hour: asked again');
	Test::Mockingbird::TimeTravel::restore_all();
};

subtest 'State: time zone KNOWN -> Trigger: the cache TTL passes, inputs change -> State: KNOWN (same value)' => sub {
	Test::Mockingbird::TimeTravel::freeze_time($CONFIG{start});
	local %ANSWER = (mmdb => { location => { time_zone => 'Europe/London' } });
	local %ENV = (REMOTE_ADDR => $CONFIG{ip});
	local @CGI::Lingua::GEOIP2_MMDB = ($mmdb_file);
	my $l = _obj(cache => _cache(), timezone_providers => []);
	is($l->time_zone(), 'Europe/London', 'NOT KNOWN -> KNOWN');

	$ANSWER{mmdb} = { location => { time_zone => 'Europe/Rome' } };
	$ENV{REMOTE_ADDR} = $CONFIG{other_ip};
	Test::Mockingbird::TimeTravel::advance_time(365 => 'days');
	is($l->time_zone(), 'Europe/London', 'KNOWN inside an object never expires');
	$l->{_cache} = undef;
	Test::Mockingbird::TimeTravel::restore_all();
};

# -- Part 5: the life of the object --------------------------------------------

subtest 'State: (none) -> Trigger: bad arguments -> State: (no object, croak)' => sub {
	my @cases = (
		['no arguments', qr/Usage: |You must give a list of supported languages/, sub { CGI::Lingua->new() }],
		['no supported list', qr/You must give a list of supported languages/, sub { CGI::Lingua->new(dont_use_ip => 1, logger => []) }],
		['supported is a hash', qr/List of supported languages must be an array ref/, sub { CGI::Lingua->new(supported => {}) }],
		['supported is a word', qr/Supported languages must be the short code/, sub { CGI::Lingua->new(supported => 'english') }],
		['info without lang()', qr/info must be an object with a lang\(\) method/, sub { CGI::Lingua->new(supported => 'en', info => {}) }],
		['logger without methods', qr/Logger must be a blessed object/, sub { CGI::Lingua->new(supported => 'en', logger => bless({}, 'Local::Nothing')) }],
		['::new() misuse', qr/use ->new\(\) not ::new\(\)/, sub { CGI::Lingua::new(undef, supported => 'en') }],
		['from_env() without a hash', qr/from_env: env must be a hash reference/, sub { CGI::Lingua->from_env('x', supported => 'en') }],
		['bad ip_api_key', qr/ip_api_key contains invalid characters/, sub { CGI::Lingua->new(supported => 'en', ip_api_key => 'a b') }],
	);
	for my $case (@cases) {
		my ($what, $message, $code) = @{$case};
		my $object;
		throws_ok { $object = $code->() } $message, $what;
		ok(!defined $object, "$what: no object");
	}
};

subtest 'State: (none) -> Trigger: a method without new() -> State: (trapped)' => sub {
	for my $method (qw(language country time_zone)) {
		throws_ok { CGI::Lingua->$method() } qr/Can't use string/, "CGI::Lingua->$method()";
	}
};

subtest 'State: ALIVE -> Trigger: bad arguments to $obj->new() -> State: ALIVE, uncorrupted' => sub {
	local %ENV = _request();
	my $l = _obj();
	$l->language();
	my %before = %{$l};
	throws_ok { $l->new(ip_api_key => 'a b') } qr/ip_api_key contains invalid characters/, 'trapped';
	is_deeply({ %{$l} }, \%before, 'the original is untouched');
};

subtest 'State: (none) -> Trigger: new() with no cache entry or no REMOTE_ADDR -> State: ALIVE' => sub {
	for my $case (['no cache entry', { _request() }], ['no REMOTE_ADDR', { HTTP_ACCEPT_LANGUAGE => 'fr' }]) {
		my ($what, $env) = @{$case};
		local %ENV = %{$env};
		my $l = _obj(cache => _cache());
		isa_ok($l, 'CGI::Lingua', $what);
		is(_language_state($l), $STATE{not_checked}, "$what: Part 1 empty");
		is(_country_state($l), $STATE{no_country}, "$what: Part 2 empty");
		is_deeply(_sentinels($l), _all($STATE{unknown}), "$what: Part 3 unknown");
		$l->{_cache} = undef;
	}
};

subtest 'State: ALIVE -> Trigger: DESTROY with cache and REMOTE_ADDR -> State: DESTROYED (saved as JSON)' => sub {
	local %ENV = _request(GEOIP_COUNTRY_CODE => 'FR');
	my $cache = _cache();
	{
		my $l = _obj(cache => $cache);
		$l->language();
		$l->country();
		is(scalar(_state_keys($cache)), 0, 'nothing saved while ALIVE');
	}
	my $saved = _saved($cache);
	is($saved->{_slanguage}, 'French', 'language saved');
	is($saved->{_country}, 'fr', 'country saved');

};

subtest 'State: ALIVE -> Trigger: DESTROY with a partial entry -> State: DESTROYED (missing answers added)' => sub {
	local %ENV = _request(GEOIP_COUNTRY_CODE => 'FR');
	my $cache = _cache();

	{ _obj(cache => $cache)->country() }
	my $saved = _saved($cache);
	is($saved->{_country}, 'fr', 'the first object saves the country');
	ok(!defined $saved->{_slanguage}, 'and no language');

	{
		my $l = _obj(cache => $cache);
		is(_country_state($l), $STATE{country}, 'the next one starts with it');
		$l->language();
	}
	$saved = _saved($cache);
	is($saved->{_slanguage}, 'French', 'and adds the language');
	is($saved->{_slanguage_code_alpha2}, 'fr', 'with its code');
	is($saved->{_country}, 'fr', 'keeping the country');
};

subtest 'State: ALIVE -> Trigger: DESTROY with other answers cached -> State: DESTROYED (entry kept)' => sub {
	local %ENV = _request(GEOIP_COUNTRY_CODE => 'FR');
	my $cache = _cache();
	{ _obj(cache => $cache)->language() }
	my ($key) = _state_keys($cache);
	my $entry = JSON::PP::encode_json({ _slanguage => 'English', _country => 'de' });

	{
		my $l = _obj(cache => $cache);	# French, from the first object
		$cache->set($key, $entry, 'never');
	}
	is($cache->get($key), $entry, 'what is there wins, and is not rewritten');
};

subtest 'State: ALIVE -> Trigger: DESTROY with an unusable entry -> State: DESTROYED (entry replaced)' => sub {
	local %ENV = _request();
	my $cache = _cache();
	{ _obj(cache => $cache)->language() }
	my ($key) = _state_keys($cache);

	for my $junk ('not JSON', JSON::PP::encode_json({ _country => '<script>' }), JSON::PP::encode_json([])) {
		{
			my $l = _obj(cache => $cache);
			$l->language();
			$cache->set($key, $junk, 'never');	# poisoned after new() read it
		}
		my $saved = _saved($cache);
		is($saved->{_slanguage}, 'French', "replaced: $junk");
		ok(!defined $saved->{_country}, "nothing kept from: $junk");
	}

	# An entry of nulls, as 0.88 wrote for an unused object
	$cache->set($key, JSON::PP::encode_json({ map { $_ => undef } keys %{$CONFIG{restorable}} }), 'never');
	{ _obj(cache => $cache)->language() }
	is(_saved($cache)->{_slanguage}, 'French', 'an empty entry is filled');
};

subtest 'State: ALIVE -> Trigger: DESTROY without cache or usable REMOTE_ADDR -> State: DESTROYED (nothing saved)' => sub {
	for my $case (['no REMOTE_ADDR', {}], ['invalid REMOTE_ADDR', { REMOTE_ADDR => $CONFIG{bad_ip} }]) {
		my ($what, $env) = @{$case};
		local %ENV = (HTTP_ACCEPT_LANGUAGE => 'fr', %{$env});
		my $cache = _cache();
		{
			my $l = _obj(cache => $cache);
			$l->language();
		}
		is(scalar(_state_keys($cache)), 0, $what);
	}

	local %ENV = _request();
	lives_ok { my $l = _obj(); $l->language() } 'no cache';
};

subtest 'State: ALIVE (nothing worked out) -> Trigger: DESTROY -> State: cache slot left free' => sub {
	local %ENV = _request();
	my $cache = _cache();
	{ my $unused = _obj(cache => $cache) }
	is(scalar(_state_keys($cache)), 0, 'an unused object saves nothing');
	{
		my $l = _obj(cache => $cache);
		is($l->language(), 'French', 'the next object works out its own answer');
	}
	is((_saved($cache) || {})->{_slanguage}, 'French', 'the answers are saved');
};

subtest 'State: (none) -> Trigger: new() finds a valid cache entry -> State: ALIVE, answers restored' => sub {
	local %ENV = _request();
	my $cache = _cache();
	{ _obj(cache => $cache)->language() }	# creates the entry, giving its key
	my ($key) = _state_keys($cache);
	$cache->set($key, JSON::PP::encode_json($CONFIG{restorable}), 'never');

	my $l = _obj(cache => $cache);
	is(_language_state($l), $STATE{matched}, 'Part 1 restored');
	is(_country_state($l), $STATE{country}, 'Part 2 restored');
	is_deeply(_sentinels($l), _all($STATE{unknown}), 'Part 3 reset to UNKNOWN');

	my @restored = grep { defined $l->{$_} } sort keys %{$CONFIG{restorable}};
	is_deeply(\@restored, [ sort keys %{$CONFIG{restorable}} ], 'every saved answer');

	my %number = (six => 6, seven => 7);
	my ($word) = _diagram() =~ /\(the (\w+) answer/;
	is($number{$word // ''}, scalar(@restored), 'the diagram counts them correctly');
};

subtest 'State: (none) -> Trigger: valid cache entry and a lang parameter -> State: ALIVE, only the country restored' => sub {
	local %ENV = _request();
	my $cache = _cache();
	my %args = (cache => $cache, info => Local::Info->new('fr'));
	{ _obj(%args)->language() }
	my ($key) = _state_keys($cache);
	$cache->set($key, JSON::PP::encode_json($CONFIG{restorable}), 'never');

	my $l = _obj(%args);
	is(_country_state($l), $STATE{country}, 'the country is restored');
	is(_language_state($l), $STATE{not_checked}, 'the language is negotiated again');
	is($l->language(), 'French', 'from the lang parameter');
};

subtest 'State: (none) -> Trigger: new() finds a malformed cache entry -> State: ALIVE, entry removed' => sub {
	local %ENV = _request();
	my $cache = _cache();
	{ _obj(cache => $cache)->language() }
	my ($key) = _state_keys($cache);
	$cache->set($key, JSON::PP::encode_json({ %{$CONFIG{restorable}}, _slanguage => '<script>' }), 'never');

	my @log;
	my $l = CGI::Lingua->new(supported => [ @{$CONFIG{supported}} ], cache => $cache, logger => \@log);
	ok((grep { $_->{message} =~ /Discarding malformed cache entry/ } @log), 'warned');
	ok(!$cache->get($key), 'removed');
	is(_language_state($l), $STATE{not_checked}, 'no part of the bad entry is used');
	is(_country_state($l), $STATE{no_country}, 'not even the good fields');
	is($l->language(), 'French', 'answers are worked out again');
};

subtest 'State: ALIVE -> Trigger: $obj->new() -> State: ALIVE copy with the same states' => sub {
	local %ENV = _request(GEOIP_COUNTRY_CODE => 'FR');
	my $l = _obj();
	my $empty = $l->new(debug => 0);
	is(_language_state($empty), $STATE{not_checked}, 'copy of NOT CHECKED');
	$empty->language();
	is(_language_state($l), $STATE{not_checked}, 'moving the copy does not move the original');

	$l->language();
	$l->country();
	my $copy = $l->new(supported => ['en']);
	is(_language_state($copy), $STATE{matched}, 'Part 1 kept');
	is($copy->language(), 'French', 'same answer');
	is(_country_state($copy), $STATE{country}, 'Part 2 kept');
	is_deeply(_sentinels($copy), _sentinels($l), 'Part 3 kept');

	my $fresh = $l->from_env({}, supported => 'en');
	is(_language_state($fresh), $STATE{not_checked}, 'from_env() on an object is a new one, not a copy');
	my $same;
	lives_ok { $same = $l->new() } 'a copy needs no arguments';
	is_deeply({ %{$same} }, { %{$l} }, 'and keeps everything');
};

subtest 'State: (none) -> Trigger: new() with private state keys -> State: LANGUAGE NOT CHECKED' => sub {
	local %ENV = _request();
	my $l = _obj(_slanguage => 'German', _country => 'de', _timezone => 'x', _have_geoip => 1);
	is($l->{_have_geoip}, $STATE{unknown}, 'sentinels cannot be forced');
	is(_language_state($l), $STATE{not_checked}, 'Part 1 cannot be forced');
	is(_country_state($l), $STATE{no_country}, 'Part 2 cannot be forced');
	ok(!defined $l->{_timezone}, 'Part 4 cannot be forced');

	my $copy = $l->new(_slanguage => 'German', _country => 'de');
	is(_language_state($copy), $STATE{not_checked}, 'nor through a copy');
	is(_country_state($copy), $STATE{no_country}, 'nor its country');
};

subtest 'State: (none) -> Trigger: new() after an UNMATCHED object -> State: ALIVE, UNMATCHED restored' => sub {
	local %ENV = _request(HTTP_ACCEPT_LANGUAGE => 'de');
	my $cache = _cache();
	{ _obj(cache => $cache, dont_use_ip => 1)->language() }
	my $l = _obj(cache => $cache, dont_use_ip => 1);
	is(_language_state($l), $STATE{unmatched}, 'restored');
	ok(!defined $l->{_slanguage_code_alpha2}, 'still no code');
};

subtest 'State: ALIVE -> Trigger: DESTROY called by hand, twice -> State: ALIVE, entry unchanged' => sub {
	local %ENV = _request();
	my $cache = _cache();
	my $l = _obj(cache => $cache);
	$l->language();
	$l->DESTROY();
	my ($key) = _state_keys($cache);
	my $entry = $cache->get($key);
	lives_ok { $l->DESTROY() } 'a second time';
	is($cache->get($key), $entry, 'the entry is not rewritten');
	is($l->language(), 'French', 'the object is not damaged');
};

subtest 'State: ALIVE -> Trigger: REMOTE_ADDR not an address -> State: cache not used' => sub {
	my $calls = sub {
		my $ip = shift;
		local %ENV = (REMOTE_ADDR => $ip, HTTP_ACCEPT_LANGUAGE => 'fr');
		my $cache = Local::Cache->new();
		{ _obj(cache => $cache)->language() }
		# code2language entries are not keyed by the address
		return [ grep { !/ CGI::Lingua:/ } @{$cache->{calls}} ];
	};

	is_deeply($calls->($_), [], 'no look-up or save for a malformed address') for(@{$CONFIG{unshaped_ips}});
	is_deeply($calls->($_), [], "'$_' does not use the cache") for(@{$CONFIG{shaped_ips}});
};

is_deeply(\@stray, [], 'no unexpected warnings') or diag(join(' | ', @stray));

Test::Mockingbird::restore_all();

done_testing();
