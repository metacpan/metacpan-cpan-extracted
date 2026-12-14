#!/usr/bin/env perl

# Proofs for the logical reductions in lib/CGI/Lingua.pm.  Each subtest names
# its major premise (an invariant), gives one minor premise (input) from each
# partition that the gate tells apart, and checks the conclusion.

use strict;
use warnings;

use JSON::PP ();
use Readonly;
use Test::Most;
use Test::Mockingbird;

use CGI::Lingua;

Readonly my %CFG => (
	public_ip => '8.8.8.8',
	absent => 0,
	present => 1,
);

# A cache that records the keys it is asked about
{
	package Recording::Cache;

	sub new { return bless { store => {}, got => [], set => [] }, shift }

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

	sub remove { my ($self, $key) = @_; return delete $self->{store}{$key} }
}

# Run a block and return the warnings it raised
sub warnings_from(&)
{
	my $code = shift;
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, $_[0] };
	$code->();
	return \@warnings;
}

sub messages
{
	my ($log) = @_;
	return join("\n", map { $_->{message} } @{$log});
}

# An object whose only source of countries is IP::Country answering $answer
sub country_from_local_db
{
	my ($answer) = @_;

	my @log;
	my $l = CGI::Lingua->new(supported => ['en'], geo_providers => [], logger => \@log);
	$l->{_have_mmdb} = $l->{_have_geoip} = $l->{_have_geoipfree} = $CFG{absent};
	$l->{_have_ipcountry} = $CFG{present};
	$l->{_ipcountry} = bless {}, 'Fake::IPCountry';
	no warnings 'once';
	local *Fake::IPCountry::inet_atocc = sub { return $answer };

	my $guard = mock_scoped('CGI::Lingua', '_resolve_country_via_whois', sub {});
	return ($l->country(), messages(\@log));
}

# Premise: every reader of _supported treats it as an array of language tags.
# Conclusion: new() and a copy must both check the list they are given.
subtest 'a copy checks its supported list as new() does' => sub {
	local %ENV = (HTTP_ACCEPT_LANGUAGE => 'en-gb');
	my @log;
	my $original = CGI::Lingua->new(supported => ['fr'], dont_use_ip => 1, logger => \@log);

	my $from_string = $original->new(supported => 'en');
	is_deeply($from_string->{_supported}, ['en'], 'a string becomes a list');
	is($from_string->language(), 'English', 'and can be negotiated against');

	my @given = ('en-uk', 'english', undef);
	@log = ();
	my $copy = $original->new(supported => \@given);
	is_deeply($copy->{_supported}, ['en-gb'], 'junk dropped, en-uk rewritten');
	is_deeply(\@given, ['en-uk', 'english', undef], 'caller array untouched');
	is(scalar(grep { $_->{level} =~ /^warn/ } @log), 3, 'one warning for each entry dropped or rewritten');

	is_deeply($original->new(debug => 0)->{_supported}, ['fr'], 'no list given: the original list is kept');
	is_deeply($original->{_supported}, ['fr'], 'the original is not changed');

	# The impossible states, stopped at the door
	throws_ok { $original->new(supported => {}) }
		qr/^List of supported languages must be an array ref/, 'wrong reference';
	throws_ok { $original->new(supported => 'english') }
		qr/^Supported languages must be the short code/, 'string too long';
	throws_ok { $original->new(supported => 'e') }
		qr/^Supported languages must be the short code/, 'string too short';
};

# Premise: what DESTROY writes, the next new() must read.
# Conclusion: both build the key from the checked list, so a rewritten entry
# cannot separate them.
subtest 'new() and DESTROY use one cache key' => sub {
	local %ENV = (REMOTE_ADDR => $CFG{public_ip}, HTTP_ACCEPT_LANGUAGE => 'en-gb');
	my $cache = Recording::Cache->new();
	my %args = (supported => ['en-uk'], cache => $cache, dont_use_ip => 1);

	warnings_from {
		my $first = CGI::Lingua->new(%args);
		$first->language();
	};
	my $second;
	warnings_from { $second = CGI::Lingua->new(%args) };

	my @written = grep { m{/} } @{$cache->{set}};
	is(scalar(@written), 1, 'DESTROY wrote one entry');
	is($cache->{got}[0], $written[0], 'new() had looked for that key');
	is($second->{_slanguage}, 'English', 'so the answer is restored');
};

# Premise: language() is a name or "Unknown", never undef.
# Partitions of a matched entry's base: it has a name; its first subtag has
# one (a script follows); or it has none.
subtest 'a variant of a language with no name is not a match' => sub {
	for my $case (
		['en-gb', 'English', 'United Kingdom', 'en-GB'],
		# The country's name depends on which database supplies it
		['sr-Latn-RS', 'Serbian', qr/Serbia\z/, 'sr-Latn-RS'],
		['qq-gb', 'Unknown', undef, undef],
	) {
		my ($tag, $language, $sublanguage, $header) = @{$case};
		local %ENV = (HTTP_ACCEPT_LANGUAGE => $tag);
		my $l = CGI::Lingua->new(supported => [$tag], dont_use_ip => 1);

		my $warnings = warnings_from {
			is($l->language(), $language, "$tag: language()");
			if(ref($sublanguage)) {
				like($l->sublanguage(), $sublanguage, "$tag: sublanguage()");
			} else {
				is($l->sublanguage(), $sublanguage, "$tag: sublanguage()");
			}
			is($l->content_language(), $header, "$tag: content_language()");
		};
		is_deeply($warnings, [], "$tag: no uninitialized values");
	}
};

# Premise: a country is two lower-case letters ($COUNTRY_RE), whether it was
# just looked up or read from the cache.
# Partitions: well formed; numeric; anything else, the boundary being one
# trailing newline, which "$" would let through and "\z" does not.
subtest 'country() accepts exactly what the cache would accept' => sub {
	local %ENV = (REMOTE_ADDR => $CFG{public_ip});

	my ($country) = country_from_local_db('GB');
	is($country, 'gb', 'two letters');

	my $log;
	($country, $log) = country_from_local_db("GB\n");
	is($country, undef, 'two letters and a newline');
	like($log, qr/^Discarding malformed country code 'gb\\x0a'$/m, 'reported, with the newline escaped');

	($country, $log) = country_from_local_db('42');
	is($country, undef, 'numeric');
	like($log, qr/^IP matches to a numeric country$/m, 'trapped by the first test, so never tested again');

	($country) = country_from_local_db('EU');
	is($country, undef, '"eu" from a local database is no answer');
};

# Premise: a token is stored with no outer white space.
# Conclusion: one trim after removing q= covers space in every position.
subtest '_sorted_tokens() needs one trim' => sub {
	my $l = CGI::Lingua->new(supported => ['en']);

	is_deeply($l->_sorted_tokens("\t fr ; q = 0.5 , en\t, ,"), [['en', 1], ['fr', 0.5]],
		'spaces and tabs around tags and q; empty tokens dropped');
};

# Premise: the debug message lists the supported languages.
# (An "//" after the array used to force it into scalar context.)
subtest 'the negotiation log names the supported languages' => sub {
	local %ENV = (HTTP_ACCEPT_LANGUAGE => 'fr');
	my $l = CGI::Lingua->new(supported => ['en', 'fr']);
	$l->language();

	like(messages($l->{messages}), qr/languages supported: en, fr$/m, 'names, not a count');
};

# Premise: a name has one source, whether or not there is a cache.
subtest '_code2countryname() answers the same with and without a cache' => sub {
	local %ENV = ();
	my $cache = Recording::Cache->new();
	my $plain = CGI::Lingua->new(supported => ['en']);
	my $cached = CGI::Lingua->new(supported => ['en'], cache => $cache);

	for my $code ('gb', 'zz') {
		is($cached->_code2countryname($code), $plain->_code2countryname($code), $code);
	}
	is_deeply($cache->{set}, ['CGI::Lingua:code2countryname:gb'], 'only a name that exists is stored');
};

# Premise: a cache entry is written only for a lookup that missed.
subtest 'the official language of a country is cached once' => sub {
	local %ENV = ();
	my $cache = Recording::Cache->new();
	$cache->{store}{'CGI::Lingua:language_name:fr'} = 'French=fr';
	my $l = CGI::Lingua->new(supported => ['fr'], cache => $cache);
	my $guard = mock_scoped('CGI::Lingua', 'country', sub { 'fr' });

	$l->_find_language_from_ip(undef);
	is($l->{_slanguage}, 'French', 'taken from the cache');
	is_deeply($cache->{set}, [], 'and not written back');
};

done_testing();
