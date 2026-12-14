#!/usr/bin/env perl

# Logic tests: each subtest is named for the rule it proves.
#
# Sources of the rules: =head1 FORMAL SPECIFICATION and =head1 STATE DIAGRAM
# in lib/CGI/Lingua.pm, and the "Major premise" comments above each routine.
#
# Method: where a gate depends on several conditions, every combination is
# generated and compared with an oracle, which states the rule independently
# of the code (often in its De Morgan form).  The number of cases is asserted
# too, so a table cannot shrink unnoticed.  Where the code and the
# specification disagree, the specification is asserted in a TODO block
# marked "Z Discrepancy".
#
# No network is used: web providers are [], Whois is mocked, and the local
# geo databases are replaced by a fake.

use strict;
use warnings;

use File::Spec;
use File::Temp ();
use JSON::PP ();
use Readonly;
use Test::Most;
use Test::Mockingbird;

use CGI::Lingua;

Readonly my %CFG => (
	public_ip   => '8.8.8.8',
	mapped_ip   => '::ffff:8.8.8.8',
	private_ip  => '10.1.2.3',
	loopback_ip => '127.0.0.1',
	bad_ip      => 'nonsense',
	absent      => 0,
	present     => 1,
	plural_max  => 200,
	backoff_max => 3600,
	backoff_def => 60,
	timeout_def => 10,
);

Readonly my @LOCALE_VARS => qw(LC_ALL LC_MESSAGES LANG);

# ---------------------------------------------------------------------------
# Fixtures
# ---------------------------------------------------------------------------

# A cache that records what it is asked
{
	package Logic::Cache;

	sub new { return bless { store => {}, got => [], set => [], removed => [] }, shift }

	sub get
	{
		my ($self, $key) = @_;
		push @{$self->{got}}, $key;
		return $self->{store}{$key};
	}

	sub set
	{
		my ($self, $key, $value) = @_;
		push @{$self->{set}}, $key;
		return $self->{store}{$key} = $value;
	}

	sub remove
	{
		my ($self, $key) = @_;
		push @{$self->{removed}}, $key;
		return delete $self->{store}{$key};
	}
}

# An info object whose lang() gives a fixed answer
{
	package Logic::Info;

	sub new { my ($class, $lang) = @_; return bless { lang => $lang }, $class }
	sub lang { return $_[0]->{lang} }
}

Test::Mockingbird::mock('CGI::Lingua', '_resolve_country_via_whois', sub {});

sub cross
{
	my @rows = ([]);
	for my $column (@_) {
		@rows = map { my $row = $_; map { [ @{$row}, $_ ] } @{$column} } @rows;
	}
	return @rows;
}

# One assertion for a whole table: the list of wrong rows must be empty
sub table_ok
{
	my ($wrong, $seen, $expected, $name) = @_;

	local $Test::Builder::Level = $Test::Builder::Level + 1;
	is($seen, $expected, "$name: every combination generated");
	is_deeply($wrong, [], "$name: each agrees with the oracle");
	return;
}

sub row_text
{
	return join(', ', map { !defined($_) ? 'undef' : ref($_) ? ref($_) : "'$_'" } @_);
}

# An object that never touches the network; warnings go to its logger
sub quiet
{
	my (%args) = @_;
	my @log;
	return CGI::Lingua->new(supported => ['en'], geo_providers => [], timezone_providers => [], logger => \@log, %args);
}

# Replace every local geo database by one that always answers $answer
sub fake_geo
{
	my ($l, $answer) = @_;

	$l->{_have_mmdb} = $l->{_have_geoip} = $l->{_have_geoipfree} = $CFG{absent};
	$l->{_have_ipcountry} = $CFG{present};
	$l->{_ipcountry} = bless { answer => $answer }, 'Logic::Geo';
	return $l;
}

sub Logic::Geo::inet_atocc { return $_[0]->{answer} }

# The state invariants of the Z schema "Lingua" that hold in the code.
# Returns the numbers of those that are broken.
#	1: slanguage is a name => code2 is the base of a supported tag
#	2: slanguage = Unknown => code2 and subcode2 are undefined
#	3: subcode2 defined => code2 defined
#	5: slanguage undefined <=> rlanguage undefined
sub broken_invariants
{
	my ($l) = @_;

	my ($s, $r, $code, $sub) = @{$l}{qw(_slanguage _rlanguage _slanguage_code_alpha2 _sublanguage_code_alpha2)};
	my @broken;

	if(defined($s) && ($s ne 'Unknown')) {
		push @broken, 1 unless(defined($code) && grep { /^\Q$code\E(?:[-_]|\z)/i } @{$l->{_supported}});
	}
	push @broken, 2 if(defined($s) && ($s eq 'Unknown') && (defined($code) || defined($sub)));
	push @broken, 3 if(defined($sub) && !defined($code));
	push @broken, 5 if(defined($s) xor defined($r));
	return @broken;
}

Readonly my @SUPPORTED_SETS => (
	['en'], ['en-gb'], ['en-us', 'fr'], ['en', 'en-gb'], ['es-419'], ['es-ar', 'es'],
	['en-029'], ['zh'], ['pt', 'pt-br'], ['qq-gb'], ['sr-Latn-RS'], ['en_gb'],
);

Readonly my @HEADERS => (
	undef, 'en', 'en-gb', 'en-zz', 'en-029', 'es-419', 'es-ARG', 'es-mx', 'fr-CA', 'zh-Hant',
	'zz', 'qq-gb', 'en;q=0', 'de', 'de-DE,de;q=0.9,en;q=0.5', '*', 'en-uk', 'pt-PT', 'x',
	'sr-Latn-RS', 'EN-gb', 'en_GB', 'zh-yue', 'i-klingon', 'fr, en',
);

# ---------------------------------------------------------------------------
# State invariants
# ---------------------------------------------------------------------------

subtest 'Invariant: it holds before, during and after negotiation' => sub {
	my (@wrong, $seen);

	for my $row (cross([@SUPPORTED_SETS], [@HEADERS])) {
		my ($supported, $header) = @{$row};
		local %ENV = defined($header) ? (HTTP_ACCEPT_LANGUAGE => $header) : ();
		my $l = quiet(supported => $supported, dont_use_ip => 1);
		my $where = "@{$supported} <- " . row_text($header);
		$seen++;

		# Before: nothing is defined, so every implication holds vacuously
		push @wrong, "$where: before (@{[ broken_invariants($l) ]})" if(broken_invariants($l) || defined($l->{_slanguage}));

		my $first = $l->language();
		push @wrong, "$where: after (@{[ broken_invariants($l) ]})" if(broken_invariants($l));

		# During: no other accessor may disturb the state
		$l->$_() for qw(sublanguage sublanguage_code requested_language content_language script);
		push @wrong, "$where: accessors (@{[ broken_invariants($l) ]})" if(broken_invariants($l));

		# A copy carries the state with it
		my $copy = $l->new(debug => 0);
		push @wrong, "$where: copy (@{[ broken_invariants($copy) ]})" if(broken_invariants($copy));

		# Finality: the answer does not follow the environment
		local $ENV{HTTP_ACCEPT_LANGUAGE} = 'fr';
		push @wrong, "$where: answer changed" unless($l->language() eq $first);
	}
	table_ok(\@wrong, $seen, @SUPPORTED_SETS * @HEADERS, 'supported x header');
};

subtest 'Invariant: it holds when the IP country decides' => sub {
	my @countries = qw(US GB FR DE CN NO JP AQ ZZ);
	my @headers = (undef, 'de', 'de-DE', 'zz', 'es,it;q=0.5', 'de-CH', 'en-zz');
	my @supported = (['en'], ['fr'], ['de'], ['en', 'fr'], ['zh'], ['en-gb']);
	my (@wrong, $seen);

	for my $row (cross(\@supported, \@countries, \@headers)) {
		my ($supported, $cc, $header) = @{$row};
		local %ENV = (HTTP_CF_IPCOUNTRY => $cc);
		local $ENV{HTTP_ACCEPT_LANGUAGE} = $header if(defined($header));
		my $l = quiet(supported => $supported);
		$l->language();
		$seen++;
		push @wrong, "@{$supported} $cc " . row_text($header) . ": @{[ broken_invariants($l) ]}" if(broken_invariants($l));
	}
	table_ok(\@wrong, $seen, @supported * @countries * @headers, 'supported x country x header');
};

subtest 'Invariant: a sublanguage implies a region code, of any kind' => sub {
	local %ENV = (HTTP_ACCEPT_LANGUAGE => 'es-419');
	my $l = quiet(supported => ['es-419'], dont_use_ip => 1);

	ok(defined($l->sublanguage()), 'there is a sublanguage');
	is($l->sublanguage_code(), '419', 'and a region code');
	ok(!defined($l->sublanguage_code_alpha2()), 'which need not have two letters');
};

subtest 'Rule: no match and a supported official language => that language' => sub {
	# t = undef and not dont_use_ip and official(country) in supported
	#	=> slanguage = name(official(country))
	# official() comes from Locale::Object, whose database some systems lack
	plan(skip_all => 'Locale::Object database absent') unless(eval {
		require Locale::Object::Country;
		Locale::Object::Country->new(code_alpha2 => 'us')->languages_official();
		1;
	});
	my %got;
	for my $header ('de-DE', 'de') {
		local %ENV = (HTTP_CF_IPCOUNTRY => 'US', HTTP_ACCEPT_LANGUAGE => $header);
		$got{$header} = quiet()->language();
	}
	is($got{'de-DE'}, 'English', 'a regional header: the country decides');

	is($got{de}, 'English', 'a bare header: the country decides');
};

# ---------------------------------------------------------------------------
# Constructor guards (contradiction trapping)
# ---------------------------------------------------------------------------

subtest 'Contradiction: impossible constructor states croak before anything else happens' => sub {
	local %ENV = (REMOTE_ADDR => $CFG{public_ip});
	my $cache = Logic::Cache->new();
	my @cases = (
		['no list', qr/^You must give a list of supported languages/, cache => $cache],
		['hash as list', qr/^List of supported languages must be an array ref/, supported => {}, cache => $cache],
		['code as list', qr/^List of supported languages must be an array ref/, supported => sub {}, cache => $cache],
		['1 character', qr/^Supported languages must be the short code/, supported => 'e', cache => $cache],
		['6 characters', qr/^Supported languages must be the short code/, supported => 'en-gbx', cache => $cache],
		['info string', qr/^info must be an object with a lang\(\) method/, supported => ['en'], info => 'x', cache => $cache],
		['bad api key', qr/^ip_api_key contains invalid characters/, supported => ['en'], ip_api_key => 'a b', cache => $cache],
		['bad providers', qr/^geo_providers must be an array ref or a provider name/, supported => ['en'], geo_providers => {}, cache => $cache],
		['bad tz providers', qr/^timezone_providers must be an array ref or a provider name/, supported => ['en'], timezone_providers => \1, cache => $cache],
	);

	for my $case (@cases) {
		my ($name, $re, %args) = @{$case};
		throws_ok { CGI::Lingua->new(%args, logger => []) } $re, $name;
	}
	# Fail fast: no guard lets the constructor reach the cache
	is_deeply($cache->{got}, [], 'the cache was never read');

	throws_ok { CGI::Lingua->from_env('REMOTE_ADDR', supported => ['en']) }
		qr/^from_env: env must be a hash reference/, 'from_env() without a hash';
	throws_ok { CGI::Lingua::new(undef, supported => ['en']) }
		qr/use ->new\(\) not ::new\(\)/, '::new() with arguments';
	throws_ok { quiet()->plural_category(undef) }
		qr/^plural_category: \$n must be defined/, 'plural of nothing';
};

subtest 'De Morgan: a logger is refused <=> blessed and not (warn and info and error)' => sub {
	local %ENV = ();
	my (@wrong, $seen);

	for my $row (cross([0, 1], [0, 1], [0, 1])) {
		my %has;
		@has{qw(warn info error)} = @{$row};
		my $class = 'Logic::Logger' . join('', @{$row});
		{
			no strict 'refs';
			*{"${class}::$_"} = sub {} for grep { $has{$_} } keys %has;
		}
		my $logger = bless {}, $class;
		$seen++;

		# not (w and i and e)  ==  (not w) or (not i) or (not e)
		my $refused = !$has{warn} || !$has{info} || !$has{error};
		my $error = eval { CGI::Lingua->new(supported => ['en'], logger => $logger); 1 } ? '' : $@;
		my $croaked = ($error =~ /^Logger must be a blessed object/) ? 1 : 0;
		push @wrong, "@{$row}: $error" unless($croaked == ($refused ? 1 : 0));
	}
	table_ok(\@wrong, $seen, 8, 'warn x info x error');
};

subtest 'De Morgan: info is refused <=> defined and not (blessed and (lang or AUTOLOAD))' => sub {
	{
		package Logic::OnlyAutoload;
		our $AUTOLOAD;
		sub AUTOLOAD { return }
		package Logic::Neither;
		sub other { return }
	}
	local %ENV = ();
	my @cases = (
		# value, accepted
		[undef, 1],
		['text', 0],
		[{}, 0],
		[bless({}, 'Logic::Neither'), 0],
		[Logic::Info->new(undef), 1],
		[bless({}, 'Logic::OnlyAutoload'), 1],
	);

	for my $case (@cases) {
		my ($info, $accepted) = @{$case};
		if($accepted) {
			lives_ok { quiet(info => $info) } row_text($info) . ': accepted';
		} else {
			throws_ok { quiet(info => $info) } qr/^info must be an object/, row_text($info) . ': refused';
		}
	}
};

subtest 'De Morgan: a cache is dropped <=> defined and not (blessed and get and set)' => sub {
	local %ENV = ();
	my (@wrong, $seen);

	for my $row (cross([0, 1], [0, 1])) {
		my ($get, $set) = @{$row};
		my $class = "Logic::Partial$get$set";
		{
			no strict 'refs';
			@{"${class}::ISA"} = ();
			*{"${class}::get"} = sub {} if($get);
			*{"${class}::set"} = sub {} if($set);
		}
		my @log;
		my $l = CGI::Lingua->new(supported => ['en'], cache => bless({}, $class), logger => \@log);
		my $dropped = !defined($l->{_cache});
		my $warned = grep { $_->{message} =~ /^Ignoring cache/ } @log;
		$seen++;
		push @wrong, "get=$get set=$set" unless(($dropped == (!$get || !$set)) && (!!$warned == !!$dropped));
	}
	table_ok(\@wrong, $seen, 4, 'get x set');

	lives_and { ok(!defined(quiet(cache => {})->{_cache})) } 'unblessed: dropped';
	lives_and { ok(!defined(quiet()->{_cache})) } 'none given: nothing to drop';
};

subtest 'Syllogism: supported is "supported or supported_languages"' => sub {
	local %ENV = ();
	my (@wrong, $seen);

	for my $row (cross([undef, '', 'en'], [undef, 'fr'])) {
		my ($main, $alias) = @{$row};
		my %args;
		$args{supported} = $main if(defined($main));
		$args{supported_languages} = $alias if(defined($alias));
		my $want = $main || $alias;	# "||", so '' counts as absent
		my $got = eval { CGI::Lingua->new(%args, logger => [])->{_supported} };
		$seen++;
		my $ok = defined($want) ? ($got && ($got->[0] eq $want)) : ($@ =~ /must give a list/);
		push @wrong, row_text($main, $alias) unless($ok);
	}
	table_ok(\@wrong, $seen, 6, 'supported x supported_languages');
};

subtest 'De Morgan: an entry is dropped <=> undefined or a reference or not a tag' => sub {
	local %ENV = ();
	my @entries = (
		# value, kept as
		['en', 'en'], ['haw', 'haw'], ['en-gb', 'en-gb'], ['en_gb', 'en_gb'], ['es-419', 'es-419'],
		['zh-Hant', 'zh-Hant'], ['en-uk', 'en-gb'], ['EN-UK', 'en-gb'],
		[undef, undef], [[], undef], [{}, undef], ['', undef], ['e', undef], ['english', undef],
		['en-', undef], ['en-g', undef], ["en\n", undef], ['en gb', undef],
	);

	for my $case (@entries) {
		my ($entry, $kept) = @{$case};
		is_deeply(quiet(supported => [$entry])->{_supported}, defined($kept) ? [$kept] : [], row_text($entry));
	}
};

subtest 'Syllogism: every web request has a positive time limit' => sub {
	local %ENV = ();
	my @cases = (
		[undef, $CFG{timeout_def}], [1, 1], ['2.5', 2.5], ['.5', 0.5], [99999, 99999],
		[0, $CFG{timeout_def}], ['0.000', $CFG{timeout_def}], [-1, $CFG{timeout_def}],
		['1e3', $CFG{timeout_def}], [100000, $CFG{timeout_def}], ['', $CFG{timeout_def}],
		[[], $CFG{timeout_def}], ["5\n", $CFG{timeout_def}],
	);

	for my $case (@cases) {
		my ($given, $want) = @{$case};
		is(quiet(timeout => $given)->{timeout}, $want, row_text($given));
	}
};

subtest 'Rule: a provider is used <=> a known name, or a good url and a good field' => sub {
	local %ENV = ();
	my @urls = (undef, 'https://h.example/{ip}', 'ftp://h.example/{ip}', 'https://h.example/x', 'https://{ip}/');
	my @fields = (undef, 'country', 'a.b.c.d', 'a.b.c.d.e', 'bad field');
	my (@wrong, $seen);

	for my $row (cross(\@urls, \@fields)) {
		my ($url, $field) = @{$row};
		my $got = quiet(geo_providers => [ { url => $url, field => $field } ])->{_geo_providers};
		my $good_url = defined($url) && ($url eq 'https://h.example/{ip}');
		my $good_field = defined($field) && (($field eq 'country') || ($field eq 'a.b.c.d'));
		$seen++;
		push @wrong, row_text($url, $field) unless(@{$got} == (($good_url && $good_field) ? 1 : 0));
	}
	table_ok(\@wrong, $seen, @urls * @fields, 'url x field');

	is(scalar(@{quiet(geo_providers => 'country.is')->{_geo_providers}}), 1, 'a known name');
	is(scalar(@{quiet(geo_providers => ['nobody', undef])->{_geo_providers}}), 0, 'unknown names');
};

# ---------------------------------------------------------------------------
# Where the request's language comes from
# ---------------------------------------------------------------------------

subtest 'Truth table: lang param, else header, else the first set locale variable' => sub {
	my @langs = (undef, 'de', 'de"x');
	my @headers = (undef, 'it', "it\r\nx");
	# For each locale variable: unset, empty, no language, good, malformed
	my %good = (LC_ALL => 'fr_FR.UTF-8', LC_MESSAGES => 'es_ES', LANG => 'nl_NL@euro');
	my @states = qw(unset empty c good bad);
	my %value = (empty => '', c => 'C', bad => 'x y');
	my %chain = (
		LC_ALL => ['fr-FR', 'fr'], LC_MESSAGES => ['es-ES', 'es'], LANG => ['nl-NL', 'nl'],
	);
	my (@wrong, $seen);

	my %base = map { ($_ // 'none') => quiet((defined($_) ? (info => Logic::Info->new($_)) : ()), dont_use_ip => 1) } @langs;

	for my $row (cross(\@langs, \@headers, \@states, \@states, \@states)) {
		my ($lang, $header, @locale) = @{$row};
		local %ENV = ();
		local $ENV{HTTP_ACCEPT_LANGUAGE} = $header if(defined($header));
		my %env;
		for my $i (0 .. $#LOCALE_VARS) {
			next if($locale[$i] eq 'unset');
			$env{$LOCALE_VARS[$i]} = ($locale[$i] eq 'good') ? $good{$LOCALE_VARS[$i]} : $value{$locale[$i]};
		}
		local @ENV{keys %env} = values %env;

		# Oracle
		my $want = [];
		if(defined($lang) && ($lang eq 'de')) {
			$want = ['de'];
		} elsif(defined($header) && ($header eq 'it')) {
			$want = ['it'];
		} else {
			# "unset" and "empty" do not decide; anything else does
			my ($decider) = grep { ($locale[$_] ne 'unset') && ($locale[$_] ne 'empty') } 0 .. $#LOCALE_VARS;
			if(defined($decider) && ($locale[$decider] eq 'good')) {
				$want = $chain{$LOCALE_VARS[$decider]};
			}
		}

		# A copy, so nothing is remembered from the previous row
		my $got = $base{$lang // 'none'}->new(debug => 0)->lookup_chain();
		$seen++;
		push @wrong, row_text($lang, $header, @locale) . " => @{$got}" unless("@{$got}" eq "@{$want}");
	}
	table_ok(\@wrong, $seen, @langs * @headers * @states ** @LOCALE_VARS, 'lang x header x locale');
};

subtest 'Rule: a tag is offered <=> q is absent, or well formed and above zero' => sub {
	my @cases = (
		# q, acceptable
		[undef, 1], ['1', 1], ['1.0', 1], ['1.000', 1], ['0.5', 1], ['0.001', 1],
		['0', 0], ['0.', 0], ['0.000', 0], ['1.001', 0], ['2', 0], ['-1', 0],
		['0.0001', 0], ['1e3', 0], ['abc', 0], ['', 0],
	);

	for my $case (@cases) {
		my ($q, $ok) = @{$case};
		local %ENV = (HTTP_ACCEPT_LANGUAGE => defined($q) ? "fr;q=$q" : 'fr');
		my $l = quiet(supported => ['fr'], dont_use_ip => 1);
		is($l->language(), $ok ? 'French' : 'Unknown', 'q=' . row_text($q));
	}
};

# ---------------------------------------------------------------------------
# country()
# ---------------------------------------------------------------------------

subtest 'Truth table: GEOIP, else Cloudflare, else a public REMOTE_ADDR' => sub {
	my @geoip = (undef, 'GB', 'gb');
	my @cf = (undef, 'FR', 'XX', 'F1');
	my @addresses = (undef, @CFG{qw(bad_ip private_ip loopback_ip mapped_ip public_ip)});
	my (@wrong, $seen);

	for my $row (cross(\@geoip, \@cf, \@addresses)) {
		my ($geoip, $cf, $addr) = @{$row};
		local %ENV = ();
		local $ENV{GEOIP_COUNTRY_CODE} = $geoip if(defined($geoip));
		local $ENV{HTTP_CF_IPCOUNTRY} = $cf if(defined($cf));
		local $ENV{REMOTE_ADDR} = $addr if(defined($addr));

		my @log;
		my $l = fake_geo(quiet(logger => \@log), 'DE');
		my $got = $l->country();

		# Oracle
		my $geoip_good = defined($geoip) && ($geoip eq 'GB');
		my $cf_good = defined($cf) && ($cf eq 'FR');
		my $public = defined($addr) && (($addr eq $CFG{public_ip}) || ($addr eq $CFG{mapped_ip}));
		my $want = $geoip_good ? 'gb' : $cf_good ? 'fr' : $public ? 'de' : undef;

		# A warning is reached only if nothing above it has answered
		my $want_geoip_warning = defined($geoip) && !$geoip_good;
		my $want_cf_warning = !$geoip_good && defined($cf) && ($cf eq 'F1');
		my $geoip_warning = grep { $_->{message} =~ /^GEOIP_COUNTRY_CODE contains/ } @log;
		my $cf_warning = grep { $_->{message} =~ /^HTTP_CF_IPCOUNTRY contains/ } @log;

		# country' = result, and an undefined result is not remembered
		my $state_ok = defined($got) ? ($l->{_country} eq $got) : !defined($l->{_country});

		$seen++;
		push @wrong, row_text($geoip, $cf, $addr) . ' => ' . row_text($got)
			unless((row_text($got) eq row_text($want))
				&& (!!$geoip_warning == !!$want_geoip_warning)
				&& (!!$cf_warning == !!$want_cf_warning)
				&& $state_ok);
	}
	table_ok(\@wrong, $seen, @geoip * @cf * @addresses, 'GEOIP x CF x REMOTE_ADDR');
};

subtest 'State: a known country never changes; an unknown one is asked again' => sub {
	local %ENV = (REMOTE_ADDR => $CFG{private_ip});
	my $l = fake_geo(quiet(), 'DE');

	is($l->country(), undef, 'not known');
	local $ENV{REMOTE_ADDR} = $CFG{public_ip};
	is($l->country(), 'de', 'asked again');
	local $ENV{HTTP_CF_IPCOUNTRY} = 'FR';
	is($l->country(), 'de', 'now final');
};

subtest 'Rule: norm(answer) is two lower case letters, "Unknown", or nothing' => sub {
	local %ENV = (REMOTE_ADDR => $CFG{public_ip});
	my @cases = (
		['GB', 'gb'], ['gb', 'gb'], ['HK', 'cn'], ['hk', 'cn'], ['EU', undef],
		['', undef], ['0', undef], ['42', undef], ['G', undef], ['GBR', undef], ["GB\n", undef],
	);

	for my $case (@cases) {
		my ($answer, $want) = @{$case};
		is(fake_geo(quiet(), $answer)->country(), $want, row_text($answer));
	}
};

subtest 'Boundary: not looked up <=> private or loopback' => sub {
	my @cases = (
		['9.255.255.255', 1], ['10.0.0.0', 0], ['10.255.255.255', 0], ['11.0.0.0', 1],
		['172.15.255.255', 1], ['172.16.0.0', 0], ['172.31.255.255', 0], ['172.32.0.0', 1],
		['192.167.255.255', 1], ['192.168.0.0', 0], ['192.169.0.0', 1],
		['127.0.0.1', 0], ['127.255.0.1', 0], ['128.0.0.1', 1],
		['::1', 0], ['fc00::1', 0], ['fd12::1', 0], ['2001:db8::1', 1],
	);

	for my $case (@cases) {
		my ($ip, $looked_up) = @{$case};
		local %ENV = (REMOTE_ADDR => $ip);
		is(defined(fake_geo(quiet(), 'DE')->country()) ? 1 : 0, $looked_up, $ip);
	}
};

subtest 'Z Discrepancy: the pure-Perl address tests agree with Data::Validate::IP' => sub {
	plan(skip_all => 'Data::Validate::IP not installed') unless(eval { require Data::Validate::IP; 1 });

	my @addresses = qw(
		8.8.8.8 10.0.0.1 172.16.0.1 172.32.0.1 192.168.1.1 127.0.0.1 100.64.0.1
		::1 fc00::1 fd12::1 2001:db8::1
	);
	for my $ip (@addresses) {
		is_deeply(
			[ !!CGI::Lingua::_is_private_ip($ip), !!CGI::Lingua::_is_loopback_ip($ip) ],
			[ !!Data::Validate::IP::is_private_ip($ip), !!Data::Validate::IP::is_loopback_ip($ip) ],
			$ip);
	}

	# TODO: Z Discrepancy - link-local is "private" to the fallback but not
	# to Data::Validate::IP, so country() differs between platforms
	local $TODO = 'Z Discrepancy: link-local addresses';
	for my $ip ('169.254.1.1', 'fe80::1') {
		is(!!CGI::Lingua::_is_private_ip($ip), !!Data::Validate::IP::is_private_ip($ip), $ip);
	}
};

subtest 'Rule: "::" stands for one or more groups; eight groups in all' => sub {
	for my $groups (6 .. 9) {
		my $plain = join(':', (1) x $groups);
		is(!!CGI::Lingua::_is_ipv6($plain), !!($groups == 8), "$groups groups");
		my $short = '1::' . join(':', (1) x ($groups - 1));
		is(!!CGI::Lingua::_is_ipv6($short), !!($groups < 8), "$groups groups and '::'");
	}
	ok(!CGI::Lingua::_is_ipv6('1::1::1'), '"::" twice');
};

# ---------------------------------------------------------------------------
# The cache
# ---------------------------------------------------------------------------

subtest 'Truth table: restored <=> cache, a valid address and a wholly well formed entry' => sub {
	my %entry = (
		missing => undef,
		text    => 'not json',
		list    => '[1]',
		good    => JSON::PP::encode_json({ _country => 'gb', _logger => 'x' }),
		bad     => JSON::PP::encode_json({ _country => 'gb', _slanguage => '<script>' }),
	);
	my @addresses = (undef, @CFG{qw(bad_ip public_ip)});
	my (@wrong, $seen);

	for my $row (cross([0, 1], \@addresses, [sort keys %entry])) {
		my ($with_cache, $addr, $kind) = @{$row};
		local %ENV = defined($addr) ? (REMOTE_ADDR => $addr) : ();

		my $cache = Logic::Cache->new();
		# Answer every key with this row's entry
		no warnings 'redefine';
		local *Logic::Cache::get = sub { push @{$_[0]{got}}, $_[1]; return $entry{$kind} };

		my $l = quiet($with_cache ? (cache => $cache) : ());
		my $usable = $with_cache && defined($addr) && ($addr eq $CFG{public_ip});
		my $restored = defined($l->{_country});
		my $removed = @{$cache->{removed}};
		$seen++;

		push @wrong, row_text($with_cache, $addr, $kind)
			unless(($restored == ($usable && ($kind eq 'good')))
				&& (!!$removed == !!($usable && ($kind eq 'bad')))
				&& (!!@{$cache->{got}} == !!$usable)
				&& !defined($l->{_slanguage}));
		# Stop DESTROY writing: the row has been judged
		delete $l->{_cache};
	}
	table_ok(\@wrong, $seen, 2 * @addresses * keys(%entry), 'cache x address x entry');
};

subtest 'Truth table: DESTROY writes <=> it adds a group the entry lacks' => sub {
	local %ENV = (REMOTE_ADDR => $CFG{public_ip});
	my (@wrong, $seen);

	for my $row (cross([0, 1], [0, 1], [0, 1], [0, 1])) {
		my ($old_lang, $old_country, $new_lang, $new_country) = @{$row};
		my $cache = Logic::Cache->new();
		my $l = quiet(cache => $cache);
		my $key = $cache->{got}[0];

		my %old;
		@old{qw(_slanguage _slanguage_code_alpha2)} = ('French', 'fr') if($old_lang);
		$old{_country} = 'fr' if($old_country);
		$cache->{store}{$key} = JSON::PP::encode_json(\%old) if(%old);

		@{$l}{qw(_slanguage _slanguage_code_alpha2)} = ('English', 'en') if($new_lang);
		$l->{_country} = 'gb' if($new_country);
		undef $l;

		# (new and not old) for either group
		my $writes = (!$old_lang && $new_lang) || (!$old_country && $new_country);
		my $state = $cache->{store}{$key} ? JSON::PP::decode_json($cache->{store}{$key}) : {};

		# What was there wins; a group is taken whole
		my $want_code = $old_lang ? 'fr' : ($new_lang && $writes) ? 'en' : undef;
		my $want_country = $old_country ? 'fr' : ($new_country && $writes) ? 'gb' : undef;

		$seen++;
		push @wrong, "@{$row}"
			unless((@{$cache->{set}} == ($writes ? 1 : 0))
				&& (row_text($state->{_slanguage_code_alpha2}) eq row_text($want_code))
				&& (row_text($state->{_country}) eq row_text($want_country)));
	}
	table_ok(\@wrong, $seen, 16, 'old language x old country x new language x new country');
};

subtest 'Invariant: a restored entry obeys it' => sub {
	# Each field is well formed, but together they contradict invariant 2
	local %ENV = (REMOTE_ADDR => $CFG{public_ip});
	my $cache = Logic::Cache->new();
	no warnings 'redefine';
	local *Logic::Cache::get = sub {
		return JSON::PP::encode_json({ _slanguage => 'Unknown', _rlanguage => 'Unknown', _slanguage_code_alpha2 => 'en' });
	};
	my $l = quiet(cache => $cache, dont_use_ip => 1);

	is($l->language(), 'Unknown', 'the entry is refused and the answer worked out');
	is_deeply([ broken_invariants($l) ], [], 'invariants hold');
	delete $l->{_cache};
};

subtest 'Boundary: 0 < wait <= maximum, whatever is stored' => sub {
	local %ENV = ();
	my $now = time();

	for my $case (
		[-1, 0], [0, 0], [30, 30], [$CFG{backoff_max}, $CFG{backoff_max}],
		[$CFG{backoff_max} + 60, 0],
	) {
		my ($offset, $want) = @{$case};
		local %CGI::Lingua::BACKOFF_UNTIL = ('h' => $now + $offset);
		my $got = quiet()->_backoff_remaining('h');
		# A second may pass between time() here and in the module
		ok(($got <= $want) && ($got >= ($want ? $want - 2 : 0)), "until now+$offset: $got");
	}
};

subtest 'Boundary: a back-off lasts from 1 second to the maximum' => sub {
	local %ENV = ();
	for my $case (
		[undef, $CFG{backoff_def}], ['soon', $CFG{backoff_def}], ['0', 1], ['1', 1],
		[$CFG{backoff_max}, $CFG{backoff_max}], [$CFG{backoff_max} + 1, $CFG{backoff_max}],
	) {
		my ($header, $want) = @{$case};
		local %CGI::Lingua::BACKOFF_UNTIL = ();
		my @log;
		quiet(logger => \@log)->_back_off('svc', 'h', $header);
		ok((grep { $_->{message} =~ /not asking it for $want seconds\z/ } @log), row_text($header) . " => $want");
	}
};

# ---------------------------------------------------------------------------
# Answers derived from the negotiation
# ---------------------------------------------------------------------------

subtest 'Equivalence: is_rtl <=> script in RTL <=> text_direction is rtl' => sub {
	my %rtl = map { $_ => 1 } qw(Adlm Arab Hebr Mand Nkoo Rohg Samr Syrc Thaa Yezi);
	my @cases = (
		# tag, script: a named script, else language and region, else language
		['en', 'Latn'], ['ar', 'Arab'], ['he', 'Hebr'], ['dv', 'Thaa'], ['nqo', 'Nkoo'], ['syr', 'Syrc'],
		['ar-Latn', 'Latn'], ['en-Arab', 'Arab'], ['az', 'Latn'], ['az-IR', 'Arab'], ['az-Latn-IR', 'Latn'],
		['ku', 'Arab'], ['ku-TR', 'Latn'], ['ku-Arab-TR', 'Arab'], ['pa-PK', 'Arab'], ['pa-IN', 'Guru'],
		['ar-x-Latn', 'Arab'], ['zz', 'Latn'], ['', undef], ['1', undef],
	);
	local %ENV = ();
	my $l = quiet(dont_use_ip => 1);

	for my $case (@cases) {
		my ($tag, $script) = @{$case};
		my $want = ($script && $rtl{$script}) ? 1 : 0;
		is_deeply(
			[ $l->script($tag), $l->is_rtl($tag), $l->text_direction($tag) ],
			[ $script, $want, $want ? 'rtl' : 'ltr' ],
			row_text($tag));
	}
};

subtest 'Syllogism: a region is named only with a language' => sub {
	for my $case (
		['en-gb', 'en-GB'], ['en', 'en'], ['es-419', 'es-419'], ['fr', undef],
	) {
		my ($header, $want) = @{$case};
		local %ENV = (HTTP_ACCEPT_LANGUAGE => $header);
		my $l = quiet(supported => ['en-gb', 'en', 'es-419'], dont_use_ip => 1);
		is($l->content_language(), $want, $header);
	}
};

subtest 'Rule: Accept-Language is added <=> Vary names neither it nor "*"' => sub {
	local %ENV = ();
	my $l = quiet(dont_use_ip => 1);
	my @vary = ('', 'Cookie', '*', 'accept-language', 'Cookie, ACCEPT-LANGUAGE', 'Cookie,*', 'Accept');

	for my $vary (@vary) {
		my %headers = @{$l->language_headers(vary => $vary)};
		my @given = grep { length } split(/[\s,]+/, $vary);
		# not (star or named)  ==  (not star) and (not named), for every field
		my $add = !(grep { ($_ eq '*') || (lc($_) eq 'accept-language') } @given);
		is($headers{Vary}, join(', ', @given, $add ? 'Accept-Language' : ()), row_text($vary));
	}
};

subtest 'Truth table: plural_category() against the CLDR rules' => sub {
	# Ranges are written as negations where the module uses "or"
	my $teen = sub { my $h = $_[0] % 100; return $h >= 10 && $h < 20 };
	my $east = sub {
		my ($n) = @_;
		my ($u, $h) = ($n % 10, $n % 100);
		return 'one' if($u == 1 && $h != 11);
		return 'few' if($u >= 2 && $u <= 4 && !($h >= 10 && $h < 20));
		return 'many';
	};
	my %oracle = (
		en => sub { $_[0] == 1 ? 'one' : 'other' },
		fr => sub { $_[0] < 2 ? 'one' : 'other' },
		ja => sub { 'other' },
		ru => $east,
		uk => $east,
		pl => sub {
			my ($n) = @_;
			return 'one' if($n == 1);
			return ($n % 10 >= 2 && $n % 10 <= 4 && !($n % 100 >= 10 && $n % 100 < 20)) ? 'few' : 'many';
		},
		cs => sub { $_[0] == 1 ? 'one' : ($_[0] >= 2 && $_[0] <= 4) ? 'few' : 'other' },
		ar => sub {
			my ($n) = @_;
			return (qw(zero one two))[$n] if($n <= 2);
			my $h = $n % 100;
			return ($h >= 3 && $h <= 10) ? 'few' : ($h >= 11) ? 'many' : 'other';
		},
		he => sub { $_[0] == 1 ? 'one' : $_[0] == 2 ? 'two' : ($_[0] && !($_[0] % 10)) ? 'many' : 'other' },
		ro => sub { $_[0] == 1 ? 'one' : (!$_[0] || ($_[0] % 100 >= 1 && $_[0] % 100 <= 19)) ? 'few' : 'other' },
		lv => sub { (!($_[0] % 10) || ($_[0] % 100 >= 11 && $_[0] % 100 <= 19)) ? 'zero' : ($_[0] % 10 == 1) ? 'one' : 'other' },
		lt => sub {
			my ($n) = @_;
			return 'other' if($teen->($n) || !($n % 10));
			return ($n % 10 == 1) ? 'one' : 'few';
		},
		sl => sub { my $h = $_[0] % 100; $h == 1 ? 'one' : $h == 2 ? 'two' : ($h == 3 || $h == 4) ? 'few' : 'other' },
		cy => sub { my %c = (0 => 'zero', 1 => 'one', 2 => 'two', 3 => 'few', 6 => 'many'); $c{$_[0]} // 'other' },
		ga => sub { my ($n) = @_; $n == 1 ? 'one' : $n == 2 ? 'two' : ($n >= 3 && $n <= 6) ? 'few' : ($n >= 7 && $n <= 10) ? 'many' : 'other' },
		mt => sub {
			my ($n) = @_;
			my $h = $n % 100;
			return 'one' if($n == 1);
			return 'two' if($n == 2);
			return (!$n || ($h >= 3 && $h <= 10)) ? 'few' : ($h >= 11 && $h <= 19) ? 'many' : 'other';
		},
	);

	for my $code (sort keys %oracle) {
		local %ENV = (HTTP_ACCEPT_LANGUAGE => $code);
		my $l = quiet(supported => [$code], dont_use_ip => 1);
		my @wrong = grep { $l->plural_category($_) ne $oracle{$code}->($_) } 0 .. $CFG{plural_max};
		is_deeply(\@wrong, [], "$code: 0 to $CFG{plural_max}");
	}
};

subtest 'Truth table: the Portuguese rule depends on the region' => sub {
	for my $case (['pt', 'one'], ['pt-br', 'one'], ['pt-pt', 'other']) {
		my ($tag, $zero) = @{$case};
		local %ENV = (HTTP_ACCEPT_LANGUAGE => $tag);
		is(quiet(supported => [$tag], dont_use_ip => 1)->plural_category(0), $zero, "$tag: 0");
	}
	local %ENV = (HTTP_ACCEPT_LANGUAGE => 'zz');
	is(quiet(dont_use_ip => 1)->plural_category(1), 'other', 'no language: always "other"');
};

subtest 'Truth table: translation_file() takes the region file, else the base file' => sub {
	my (@wrong, $seen);

	for my $row (cross([0, 1], [0, 1], [0, 1])) {
		my ($has_region, $region_file, $base_file) = @{$row};
		my $dir = File::Temp->newdir();
		for my $name (($region_file ? 'en-gb' : ()), ($base_file ? 'en' : ())) {
			open(my $fh, '>', File::Spec->catfile($dir->dirname(), "$name.json")) or die "$name: $!";
			close($fh);
		}
		local %ENV = (HTTP_ACCEPT_LANGUAGE => $has_region ? 'en-gb' : 'en');
		my $got = quiet(supported => ['en-gb', 'en'], dont_use_ip => 1)->translation_file($dir->dirname());
		my $want = ($has_region && $region_file) ? 'en-gb' : $base_file ? 'en' : undef;
		$seen++;
		my $name = defined($got) ? ($got =~ /([a-z\-]+)\.json\z/)[0] : undef;
		push @wrong, "@{$row} => " . row_text($got) unless(row_text($name) eq row_text($want));
	}
	table_ok(\@wrong, $seen, 8, 'region x region file x base file');
};

subtest 'Contradiction: an unsafe directory or extension is refused with a warning' => sub {
	local %ENV = (HTTP_ACCEPT_LANGUAGE => 'en');
	my $dir = File::Temp->newdir();
	my @log;
	my $l = quiet(logger => \@log, dont_use_ip => 1);

	for my $case (
		['', undef, 'directory'], [[], undef, 'directory'], ["a/..", undef, 'directory'], ["a\0", undef, 'directory'],
		[$dir->dirname(), '', 'extension'], [$dir->dirname(), 'j/s', 'extension'],
		[$dir->dirname(), "json\n", 'extension'], [$dir->dirname(), '..json', 'extension'],
	) {
		my ($d, $ext, $what) = @{$case};
		@log = ();
		is($l->translation_file($d, $ext), undef, row_text($d, $ext));
		ok((grep { $_->{message} =~ /^translation_file: unsafe $what/ } @log), "$what warning");
	}
	@log = ();
	is($l->translation_file(undef), undef, 'no directory: undef');
	is(scalar(grep { $_->{level} =~ /^warn/ } @log), 0, 'and no warning');
};

subtest 'Rule: the zone file answers <=> it is a regular file holding a zone name' => sub {
	local %ENV = ();
	my $dir = File::Temp->newdir();
	my @cases = (
		['Europe/London', 'Europe/London'], ["  UTC\nmore", 'UTC'], ['Etc/GMT+8', 'Etc/GMT+8'],
		['', undef], ["\n \n", undef], ['<script>', undef], ['A' x 60, undef],
	);
	my $l = quiet();
	my $n = 0;

	for my $case (@cases) {
		my ($content, $want) = @{$case};
		local $CGI::Lingua::ZONE_FILE = File::Spec->catfile($dir->dirname(), 'zone' . $n++);
		open(my $fh, '>', $CGI::Lingua::ZONE_FILE) or die "zone file: $!";
		print $fh $content;
		close($fh);
		is($l->_read_zone_file(), $want, row_text($content));
	}
	for my $case (['missing', File::Spec->catfile($dir->dirname(), 'none')], ['directory', $dir->dirname()]) {
		local $CGI::Lingua::ZONE_FILE = $case->[1];
		is($l->_read_zone_file(), undef, $case->[0]);
	}
};

Test::Mockingbird::restore_all();
done_testing();
