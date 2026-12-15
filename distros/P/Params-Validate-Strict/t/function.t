#!/usr/bin/env perl

# White-box function tests for Params::Validate::Strict.
# Each private helper is exercised directly via its full package name.
# mock_scoped is used as a scope-guard (RAII): store the return value to keep
# the mock live, let it go out of scope to restore the original.
# Logger methods are mocked for the _error/_warn subtests.

use strict;
use warnings;

use Test::Most;
use Test::Mockingbird qw(mock_scoped);

use Params::Validate::Strict qw(validate_strict);

# ── Tiny in-process classes used by object/can/isa subtests ──────────────────
{
	package PVS::Test::Searcher;
	sub new   { bless {}, shift }
	sub search { 'found' }
	sub index  { 0 }
}
{
	package PVS::Test::Base;
	sub new { bless {}, shift }
}
{
	package PVS::Test::Child;
	our @ISA = ('PVS::Test::Base');
	sub new { bless {}, shift }
}

# Stub logger — stub methods must exist for mock_scoped to replace them.
{
	package MockLogger;
	sub new   { bless {}, shift }
	sub error { }
	sub warn  { }
}


# ── Test helpers ──────────────────────────────────────────────────────────────

# Run validate_strict with a pre-built $params hashref.
# Params::Get is an installed dependency and works correctly with named args,
# so we call validate_strict directly — no mocking of get_params needed.
sub _vs {
	my ($p) = @_;
	$p->{custom_types} //= {};
	return validate_strict(%$p);
}

# Same, but asserts that validate_strict croaks matching $pattern.
sub _vs_throws {
	my ($p, $pattern, $label) = @_;
	$p->{custom_types} //= {};
	throws_ok { validate_strict(%$p) } $pattern, $label;
}

# ══════════════════════════════════════════════════════════════════════════════
# _number_of_characters
# ══════════════════════════════════════════════════════════════════════════════

subtest '_number_of_characters: undef input returns undef' => sub {
	ok(
		!defined(Params::Validate::Strict::_number_of_characters(undef)),
		'returns undef for undef input'
	);
};

subtest '_number_of_characters: ASCII strings use core length()' => sub {
	is(Params::Validate::Strict::_number_of_characters(''),        0,   'empty string → 0');
	is(Params::Validate::Strict::_number_of_characters('hello'),   5,   '5-char ASCII word');
	is(Params::Validate::Strict::_number_of_characters('a' x 80), 80,  '80-char ASCII string');
};

subtest '_number_of_characters: non-ASCII counted with \X grapheme clusters' => sub {
	# élève — 5 grapheme clusters, 7 UTF-8 bytes
	my $eleve = "\x{00e9}l\x{00e8}ve";
	is(Params::Validate::Strict::_number_of_characters($eleve), 5,
		'élève: 5 grapheme clusters');

	SKIP: {
		skip 'emoji sequences are one grapheme cluster only from Perl 5.26', 2 if($] < 5.026);

		# ZWJ family emoji — 5 code points, 1 grapheme cluster under Unicode 9.0+
		# Perl 5.26+ ships Unicode 9.0 so \X correctly collapses this to 1.
		my $family = "\x{1F468}\x{200D}\x{1F469}\x{200D}\x{1F467}";
		is(Params::Validate::Strict::_number_of_characters($family), 1,
			'ZWJ family emoji: 1 grapheme cluster');

		# Skin-tone modifier — 2 code points, 1 grapheme cluster under Unicode 8.0+
		my $thumbs = "\x{1F44D}\x{1F3FD}";
		is(Params::Validate::Strict::_number_of_characters($thumbs), 1,
			'skin-tone thumbs-up: 1 grapheme cluster');
	}

	# 3 plain emoji — 3 grapheme clusters
	my $plain3 = "\x{1F600}\x{1F601}\x{1F602}";
	is(Params::Validate::Strict::_number_of_characters($plain3), 3,
		'3 plain emoji: 3 grapheme clusters');
};

# ══════════════════════════════════════════════════════════════════════════════
# _apply_nested_defaults
# ══════════════════════════════════════════════════════════════════════════════

subtest '_apply_nested_defaults: existing keys preserved, absent keys without default stay absent' => sub {
	my $r = Params::Validate::Strict::_apply_nested_defaults(
		{ a => 1 },
		{ a => { type => 'integer' }, b => { type => 'string' } }
	);
	is($r->{a}, 1,         'existing key preserved');
	ok(!exists($r->{b}),   'absent key without default stays absent');
};

subtest '_apply_nested_defaults: missing keys populated from defaults' => sub {
	my $r = Params::Validate::Strict::_apply_nested_defaults(
		{},
		{
			colour => { type => 'string',  optional => 1, default => 'blue' },
			count  => { type => 'integer', optional => 1, default => 0 },
		}
	);
	is($r->{colour}, 'blue', 'string default applied for absent key');
	is($r->{count},  0,      'integer zero default applied for absent key');
};

subtest '_apply_nested_defaults: caller value wins over default' => sub {
	my $r = Params::Validate::Strict::_apply_nested_defaults(
		{ colour => 'red' },
		{ colour => { type => 'string', optional => 1, default => 'blue' } }
	);
	is($r->{colour}, 'red', 'caller-supplied value not overwritten by default');
};

subtest '_apply_nested_defaults: recurses into nested hashref schemas' => sub {
	my $r = Params::Validate::Strict::_apply_nested_defaults(
		{ user => { name => 'Alice' } },
		{
			user => {
				type   => 'hashref',
				schema => {
					name => { type => 'string' },
					role => { type => 'string', optional => 1, default => 'viewer' },
				},
			},
		}
	);
	is($r->{user}{name}, 'Alice',  'nested existing key preserved');
	is($r->{user}{role}, 'viewer', 'nested missing key populated from default');
};

# ══════════════════════════════════════════════════════════════════════════════
# _error
# ══════════════════════════════════════════════════════════════════════════════

subtest '_error: croaks with message when no logger' => sub {
	throws_ok {
		Params::Validate::Strict::_error(undef, 'something went wrong')
	} qr/something went wrong/, 'croaks with the supplied message';
};

subtest '_error: calls logger->error then still croaks' => sub {
	my $logger = MockLogger->new;
	my @logged;
	# Use the class name so mock_scoped installs at the symbol-table level
	# where normal ->method dispatch will find it.
	my $m_err = mock_scoped('MockLogger', 'error',
		sub { push @logged, join('', @_[1 .. $#_]) });
	throws_ok {
		Params::Validate::Strict::_error($logger, 'db failure')
	} qr/db failure/, 'still croaks even with a logger present';
	is(scalar @logged, 1,             'logger->error called exactly once');
	like($logged[0],  qr/db failure/, 'logger receives the error message');
};

# ══════════════════════════════════════════════════════════════════════════════
# _warn
# ══════════════════════════════════════════════════════════════════════════════

subtest '_warn: carps to STDERR when no logger' => sub {
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	Params::Validate::Strict::_warn(undef, 'heads up');
	is(scalar @warnings, 1,           'exactly one warning emitted');
	like($warnings[0],  qr/heads up/, 'warning text contains the message');
};

subtest '_warn: delegates to logger->warn and does not carp' => sub {
	my $logger = MockLogger->new;
	my (@logged, @warnings);
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	# Use the class name so mock_scoped installs at the symbol-table level.
	my $m_warn = mock_scoped('MockLogger', 'warn',
		sub { push @logged, join('', @_[1 .. $#_]) });
	Params::Validate::Strict::_warn($logger, 'notice');
	is(scalar @logged,   1,        'logger->warn called once');
	is(scalar @warnings, 0,        'no carp emitted when logger present');
	like($logged[0], qr/notice/,   'logger receives the warning message');
};

# ══════════════════════════════════════════════════════════════════════════════
# _validate_mutually_exclusive
# ══════════════════════════════════════════════════════════════════════════════

subtest '_validate_mutually_exclusive: both absent → ok' => sub {
	lives_ok {
		Params::Validate::Strict::_validate_mutually_exclusive(
			{},
			{ params => ['file', 'content'] },
			undef, 'test'
		)
	} 'no error when both members absent';
};

subtest '_validate_mutually_exclusive: only one present → ok' => sub {
	lives_ok {
		Params::Validate::Strict::_validate_mutually_exclusive(
			{ file => 'foo.txt' },
			{ params => ['file', 'content'] },
			undef, 'test'
		)
	} 'no error when only one member present';
};

subtest '_validate_mutually_exclusive: both present → croaks' => sub {
	throws_ok {
		Params::Validate::Strict::_validate_mutually_exclusive(
			{ file => 'foo.txt', content => 'raw text' },
			{ params => ['file', 'content'] },
			undef, 'test'
		)
	} qr/Cannot specify both/, 'croaks when both mutually-exclusive params present';
};

subtest '_validate_mutually_exclusive: custom description used in error' => sub {
	throws_ok {
		Params::Validate::Strict::_validate_mutually_exclusive(
			{ file => 'x', content => 'y' },
			{ params => ['file', 'content'], description => 'file XOR content' },
			undef, 'test'
		)
	} qr/file XOR content/, 'relationship description propagated to error message';
};

# ══════════════════════════════════════════════════════════════════════════════
# _validate_required_group
# ══════════════════════════════════════════════════════════════════════════════

subtest '_validate_required_group: at least one present → ok' => sub {
	lives_ok {
		Params::Validate::Strict::_validate_required_group(
			{ id => 42 },
			{ params => ['id', 'name'] },
			undef, 'test'
		)
	} 'no error when one member of group is present';
};

subtest '_validate_required_group: all absent → croaks' => sub {
	throws_ok {
		Params::Validate::Strict::_validate_required_group(
			{},
			{ params => ['id', 'name'] },
			undef, 'test'
		)
	} qr/Must specify at least one of/, 'croaks when no member of group present';
};

# ══════════════════════════════════════════════════════════════════════════════
# _validate_conditional_requirement
# ══════════════════════════════════════════════════════════════════════════════

subtest '_validate_conditional_requirement: if param absent → ok' => sub {
	lives_ok {
		Params::Validate::Strict::_validate_conditional_requirement(
			{},
			{ if => 'async', then_required => 'callback' },
			undef, 'test'
		)
	} 'no error when the condition param is absent';
};

subtest '_validate_conditional_requirement: if param falsy → ok' => sub {
	lives_ok {
		Params::Validate::Strict::_validate_conditional_requirement(
			{ async => 0 },
			{ if => 'async', then_required => 'callback' },
			undef, 'test'
		)
	} 'no error when the condition param is present but falsy';
};

subtest '_validate_conditional_requirement: if truthy, then present → ok' => sub {
	lives_ok {
		Params::Validate::Strict::_validate_conditional_requirement(
			{ async => 1, callback => sub {} },
			{ if => 'async', then_required => 'callback' },
			undef, 'test'
		)
	} 'no error when condition met and required param present';
};

subtest '_validate_conditional_requirement: if truthy, then absent → croaks' => sub {
	throws_ok {
		Params::Validate::Strict::_validate_conditional_requirement(
			{ async => 1 },
			{ if => 'async', then_required => 'callback' },
			undef, 'test'
		)
	} qr/callback is required/, 'croaks when condition met but required param absent';
};

# ══════════════════════════════════════════════════════════════════════════════
# _validate_dependency
# ══════════════════════════════════════════════════════════════════════════════

subtest '_validate_dependency: dependent param absent → ok' => sub {
	lives_ok {
		Params::Validate::Strict::_validate_dependency(
			{},
			{ param => 'port', requires => 'host' },
			undef, 'test'
		)
	} 'no error when the dependent param is absent';
};

subtest '_validate_dependency: both present → ok' => sub {
	lives_ok {
		Params::Validate::Strict::_validate_dependency(
			{ port => 8080, host => 'localhost' },
			{ param => 'port', requires => 'host' },
			undef, 'test'
		)
	} 'no error when dependent param and its requirement are both present';
};

subtest '_validate_dependency: param present but requirement absent → croaks' => sub {
	throws_ok {
		Params::Validate::Strict::_validate_dependency(
			{ port => 8080 },
			{ param => 'port', requires => 'host' },
			undef, 'test'
		)
	} qr/port requires host/, 'croaks when dependency not satisfied';
};

# ══════════════════════════════════════════════════════════════════════════════
# _validate_value_constraint
# ══════════════════════════════════════════════════════════════════════════════

subtest '_validate_value_constraint: condition param absent → ok' => sub {
	lives_ok {
		Params::Validate::Strict::_validate_value_constraint(
			{},
			{ if => 'ssl', then => 'port', operator => '==', value => 443 },
			undef, 'test'
		)
	} 'no error when the if param is absent';
};

subtest '_validate_value_constraint: == satisfied → ok' => sub {
	lives_ok {
		Params::Validate::Strict::_validate_value_constraint(
			{ ssl => 1, port => 443 },
			{ if => 'ssl', then => 'port', operator => '==', value => 443 },
			undef, 'test'
		)
	} 'no error when == constraint is satisfied';
};

subtest '_validate_value_constraint: == violated → croaks' => sub {
	throws_ok {
		Params::Validate::Strict::_validate_value_constraint(
			{ ssl => 1, port => 80 },
			{ if => 'ssl', then => 'port', operator => '==', value => 443 },
			undef, 'test'
		)
	} qr/port must be == 443/, 'croaks when == constraint is violated';
};

subtest '_validate_value_constraint: all six operators' => sub {
	my $rel_base = { if => 'cond', then => 'val' };

	my @cases = (
		['==',  5,  5, 1, 'eq: equal passes'],
		['==',  5,  6, 0, 'eq: unequal fails'],
		['!=',  5,  6, 1, 'ne: unequal passes'],
		['!=',  5,  5, 0, 'ne: equal fails'],
		['<',   5,  3, 1, 'lt: less passes'],
		['<',   5,  5, 0, 'lt: equal fails'],
		['<=',  5,  5, 1, 'le: equal passes'],
		['<=',  5,  6, 0, 'le: greater fails'],
		['>',   5,  7, 1, 'gt: greater passes'],
		['>',   5,  5, 0, 'gt: equal fails'],
		['>=',  5,  5, 1, 'ge: equal passes'],
		['>=',  5,  4, 0, 'ge: less fails'],
	);

	for my $case (@cases) {
		my ($op, $limit, $actual, $ok, $label) = @{$case};
		my $rel = { %$rel_base, operator => $op, value => $limit };
		my $args = { cond => 1, val => $actual };
		if($ok) {
			lives_ok { Params::Validate::Strict::_validate_value_constraint($args, $rel, undef, 'test') } $label;
		} else {
			throws_ok { Params::Validate::Strict::_validate_value_constraint($args, $rel, undef, 'test') } qr/must be $op $limit/, $label;
		}
	}
};

# ══════════════════════════════════════════════════════════════════════════════
# _validate_value_conditional
# ══════════════════════════════════════════════════════════════════════════════

subtest '_validate_value_conditional: if param absent → ok' => sub {
	lives_ok {
		Params::Validate::Strict::_validate_value_conditional(
			{},
			{ if => 'mode', equals => 'secure', then_required => 'key' },
			undef, 'test'
		)
	} 'no error when the if param is absent';
};

subtest '_validate_value_conditional: if value does not match → ok' => sub {
	lives_ok {
		Params::Validate::Strict::_validate_value_conditional(
			{ mode => 'public' },
			{ if => 'mode', equals => 'secure', then_required => 'key' },
			undef, 'test'
		)
	} 'no error when if param value differs from equals';
};

subtest '_validate_value_conditional: value matches, then present → ok' => sub {
	lives_ok {
		Params::Validate::Strict::_validate_value_conditional(
			{ mode => 'secure', key => 's3cr3t' },
			{ if => 'mode', equals => 'secure', then_required => 'key' },
			undef, 'test'
		)
	} 'no error when condition is met and required param is present';
};

subtest '_validate_value_conditional: value matches, then absent → croaks' => sub {
	throws_ok {
		Params::Validate::Strict::_validate_value_conditional(
			{ mode => 'secure' },
			{ if => 'mode', equals => 'secure', then_required => 'key' },
			undef, 'test'
		)
	} qr/key is required/, 'croaks when conditional requirement is unmet';
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — setup and schema handling
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: undef schema → passthrough' => sub {
	my $r = _vs({ schema => undef, input => { x => 42 } });
	is($r->{x}, 42, 'input returned unchanged when schema is undef');
};

subtest 'validate_strict: non-hashref schema → croaks' => sub {
	_vs_throws(
		{ schema => 'oops', input => {} },
		qr/schema must be a hash reference/,
		'croaks when schema is not a hashref'
	);
};

subtest 'validate_strict: Data::Processor-style wrapped schema unwrapped' => sub {
	my $r = _vs({
		schema => {
			description => 'User record',
			members     => { name => { type => 'string' } },
		},
		input => { name => 'Bob' },
	});
	is($r->{name}, 'Bob', 'members-wrapped schema handled correctly');
};

subtest 'validate_strict: unknown parameter handler: die (default)' => sub {
	_vs_throws(
		{
			schema => { name => { type => 'string' } },
			input  => { name => 'Alice', extra => 'surprise' },
		},
		qr/Unknown parameter 'extra'/,
		'croaks on unknown parameter by default'
	);
};

subtest 'validate_strict: unknown parameter handler: warn' => sub {
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	lives_ok {
		_vs({
			schema                    => { name => { type => 'string' } },
			input                     => { name => 'Alice', extra => 'ok' },
			unknown_parameter_handler => 'warn',
		});
	} 'no croak on unknown parameter with warn handler';
	ok(scalar @warnings > 0,        'warning emitted for unknown param');
	like($warnings[0], qr/Unknown parameter 'extra'/, 'warning names the param');
};

subtest 'validate_strict: unknown parameter handler: ignore' => sub {
	lives_ok {
		_vs({
			schema                    => { name => { type => 'string' } },
			input                     => { name => 'Alice', extra => 'silenced' },
			unknown_parameter_handler => 'ignore',
		});
	} 'no error for unknown parameter when handler is ignore';
};

subtest 'validate_strict: required param missing → croaks' => sub {
	_vs_throws(
		{ schema => { name => { type => 'string' } }, input => {} },
		qr/Required parameter 'name' is missing/,
		'croaks when required parameter absent from input'
	);
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — type: string
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: type string — valid scalar' => sub {
	my $r = _vs({
		schema => { name => { type => 'string' } },
		input  => { name => 'Alice' },
	});
	is($r->{name}, 'Alice', 'string value returned unchanged');
};

subtest 'validate_strict: type string — ref value rejected' => sub {
	_vs_throws(
		{ schema => { name => { type => 'string' } }, input => { name => [] } },
		qr/must be a string/,
		'croaks when string param is a reference'
	);
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — type: integer
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: type integer — string coerced to int' => sub {
	my $r = _vs({
		schema => { age => { type => 'integer' } },
		input  => { age => '30' },
	});
	is($r->{age}, 30, 'string coerced to integer');
	ok($r->{age} == 30, 'coerced value compares numerically');
};

subtest 'validate_strict: type integer — float string rejected' => sub {
	_vs_throws(
		{ schema => { n => { type => 'integer' } }, input => { n => '3.14' } },
		qr/must be an integer/,
		'croaks for floating-point string'
	);
};

subtest 'validate_strict: type integer — alphabetic rejected' => sub {
	_vs_throws(
		{ schema => { n => { type => 'integer' } }, input => { n => 'foo' } },
		qr/must be an integer/,
		'croaks for non-numeric string'
	);
};

subtest 'validate_strict: type integer — scientific notation whole number accepted' => sub {
	# 1.38255823391608e+18 is a valid integer expressed in scientific notation.
	# The regex-based check (/^\d+$/) wrongly rejected it; the new check uses
	# looks_like_number + ($v == int($v)).  IEEE 754 rounding means the stored
	# integer may differ slightly from the exact decimal, so compare with ==.
	my $r = _vs({
		schema => { n => { type => 'integer' } },
		input  => { n => '1.38255823391608e+18' },
	});
	ok($r->{n} == 1.38255823391608e+18, 'scientific-notation integer coerced to its integer value');
	ok(!ref($r->{n}),                   'returned value is a plain scalar');
};

subtest 'validate_strict: type integer — Inf rejected' => sub {
	# int(Inf) == Inf in IEEE 754, so the naive check $v != int($v) passes for Inf.
	# The fix adds a ($v - $v) != 0 guard: Inf - Inf = NaN, and NaN != 0 is true.
	for my $val ('Inf', 'inf', '-Inf', '-inf') {
		_vs_throws(
			{ schema => { n => { type => 'integer' } }, input => { n => $val } },
			qr/must be an integer/,
			"\"$val\" rejected as integer"
		);
	}
};

subtest 'validate_strict: type integer — overflowing scientific notation (Inf) rejected' => sub {
	SKIP: {
		my $probe = "1e309" + 0;
		skip '"1e309" is a finite long double on this platform — overflow test does not apply', 1
			if ($probe - $probe) == 0;
		_vs_throws(
			{ schema => { n => { type => 'integer' } }, input => { n => '1e309' } },
			qr/must be an integer/,
			'"1e309" (overflows to Inf) rejected as integer'
		);
	}
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — type: number / float
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: type number — string coerced' => sub {
	my $r = _vs({
		schema => { price => { type => 'number' } },
		input  => { price => '9.99' },
	});
	ok($r->{price} == 9.99, 'string coerced to number');
};

subtest 'validate_strict: type float — synonym for number' => sub {
	my $r = _vs({
		schema => { pi => { type => 'float' } },
		input  => { pi => '3.14159' },
	});
	ok(abs($r->{pi} - 3.14159) < 1e-5, 'float coerced correctly');
};

subtest 'validate_strict: type number — non-numeric rejected' => sub {
	_vs_throws(
		{ schema => { x => { type => 'number' } }, input => { x => 'abc' } },
		qr/must be a number/,
		'croaks for non-numeric string'
	);
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — type: arrayref
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: type arrayref — valid' => sub {
	my $r = _vs({
		schema => { tags => { type => 'arrayref' } },
		input  => { tags => ['a', 'b', 'c'] },
	});
	is_deeply($r->{tags}, ['a', 'b', 'c'], 'arrayref returned unchanged');
};

subtest 'validate_strict: type arrayref — scalar rejected' => sub {
	_vs_throws(
		{ schema => { tags => { type => 'arrayref' } }, input => { tags => 'foo' } },
		qr/must be an arrayref/,
		'croaks when scalar supplied instead of arrayref'
	);
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — type: hashref
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: type hashref — valid' => sub {
	my $r = _vs({
		schema => { meta => { type => 'hashref' } },
		input  => { meta => { k => 'v' } },
	});
	is_deeply($r->{meta}, { k => 'v' }, 'hashref returned unchanged');
};

subtest 'validate_strict: type hashref — arrayref rejected' => sub {
	_vs_throws(
		{ schema => { meta => { type => 'hashref' } }, input => { meta => [] } },
		qr/must be an hashref/,
		'croaks when arrayref supplied instead of hashref'
	);
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — type: scalar
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: type scalar — plain string accepted' => sub {
	my $r = _vs({
		schema => { x => { type => 'scalar' } },
		input  => { x => 'hello' },
	});
	is($r->{x}, 'hello', 'plain string returned unchanged');
};

subtest 'validate_strict: type scalar — integer accepted' => sub {
	my $r = _vs({
		schema => { x => { type => 'scalar' } },
		input  => { x => 42 },
	});
	is($r->{x}, 42, 'integer returned unchanged');
};

subtest 'validate_strict: type scalar — zero accepted' => sub {
	my $r = _vs({
		schema => { x => { type => 'scalar' } },
		input  => { x => 0 },
	});
	is($r->{x}, 0, 'zero (falsy scalar) accepted and returned unchanged');
};

subtest 'validate_strict: type scalar — empty string accepted' => sub {
	my $r = _vs({
		schema => { x => { type => 'scalar' } },
		input  => { x => '' },
	});
	is($r->{x}, '', 'empty string accepted and returned unchanged');
};

subtest 'validate_strict: type scalar — undef skips validation, _error not called' => sub {
	my @error_calls;
	my $m_err = mock_scoped('Params::Validate::Strict', '_error',
		sub { push @error_calls, 1; die join('', @_[1 .. $#_]) . "\n" });
	lives_ok {
		_vs({
			schema => { x => { type => 'scalar', optional => 1 } },
			input  => { x => undef },
		});
	} 'undef value for optional scalar field does not croak';
	is(scalar @error_calls, 0, '_error not called when value is undef');
};

subtest 'validate_strict: type scalar — arrayref rejected, error names ARRAY type' => sub {
	my @errors;
	my $m_err = mock_scoped('Params::Validate::Strict', '_error',
		sub { push @errors, join('', @_[1 .. $#_]); die join('', @_[1 .. $#_]) . "\n" });
	throws_ok {
		_vs({ schema => { x => { type => 'scalar' } }, input => { x => [1, 2, 3] } });
	} qr/must be a scalar/, 'croaks when arrayref supplied';
	like($errors[0], qr/ARRAY/, 'error message identifies the ARRAY reference type');
};

subtest 'validate_strict: type scalar — hashref rejected, error names HASH type' => sub {
	my @errors;
	my $m_err = mock_scoped('Params::Validate::Strict', '_error',
		sub { push @errors, join('', @_[1 .. $#_]); die join('', @_[1 .. $#_]) . "\n" });
	throws_ok {
		_vs({ schema => { x => { type => 'scalar' } }, input => { x => { a => 1 } } });
	} qr/must be a scalar/, 'croaks when hashref supplied';
	like($errors[0], qr/HASH/, 'error message identifies the HASH reference type');
};

subtest 'validate_strict: type scalar — coderef rejected, error names CODE type' => sub {
	my @errors;
	my $m_err = mock_scoped('Params::Validate::Strict', '_error',
		sub { push @errors, join('', @_[1 .. $#_]); die join('', @_[1 .. $#_]) . "\n" });
	throws_ok {
		_vs({ schema => { x => { type => 'scalar' } }, input => { x => sub {} } });
	} qr/must be a scalar/, 'croaks when coderef supplied';
	like($errors[0], qr/CODE/, 'error message identifies the CODE reference type');
};

subtest 'validate_strict: type scalar — blessed object rejected, error names class' => sub {
	my $obj = PVS::Test::Searcher->new;
	my @errors;
	my $m_err = mock_scoped('Params::Validate::Strict', '_error',
		sub { push @errors, join('', @_[1 .. $#_]); die join('', @_[1 .. $#_]) . "\n" });
	throws_ok {
		_vs({ schema => { x => { type => 'scalar' } }, input => { x => $obj } });
	} qr/must be a scalar/, 'croaks when blessed object supplied';
	like($errors[0], qr/PVS::Test::Searcher/, 'error message identifies the object class');
};

subtest 'validate_strict: type scalar — error_msg overrides default message' => sub {
	my @errors;
	my $m_err = mock_scoped('Params::Validate::Strict', '_error',
		sub { push @errors, join('', @_[1 .. $#_]); die join('', @_[1 .. $#_]) . "\n" });
	throws_ok {
		_vs({ schema => { x => { type => 'scalar', error_msg => 'not a plain value' } },
		      input  => { x => [] } });
	} qr/not a plain value/, 'custom error_msg used when reference supplied';
	is($errors[0], 'not a plain value', '_error called with only the custom message, no reference type appended');
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — type: scalarref
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: type scalarref — reference to string accepted' => sub {
	my $s = 'hello';
	my $r = _vs({
		schema => { x => { type => 'scalarref' } },
		input  => { x => \$s },
	});
	is($r->{x}, \$s, 'scalar reference returned unchanged');
};

subtest 'validate_strict: type scalarref — reference to integer accepted' => sub {
	my $n = 42;
	my $r = _vs({
		schema => { x => { type => 'scalarref' } },
		input  => { x => \$n },
	});
	is($r->{x}, \$n, 'reference to integer returned unchanged');
};

subtest 'validate_strict: type scalarref — undef skips validation, _error not called' => sub {
	my @error_calls;
	my $m_err = mock_scoped('Params::Validate::Strict', '_error',
		sub { push @error_calls, 1; die join('', @_[1 .. $#_]) . "\n" });
	lives_ok {
		_vs({
			schema => { x => { type => 'scalarref', optional => 1 } },
			input  => { x => undef },
		});
	} 'undef value for optional scalarref field does not croak';
	is(scalar @error_calls, 0, '_error not called when value is undef');
};

subtest 'validate_strict: type scalarref — plain scalar rejected, error says "plain scalar"' => sub {
	my @errors;
	my $m_err = mock_scoped('Params::Validate::Strict', '_error',
		sub { push @errors, join('', @_[1 .. $#_]); die join('', @_[1 .. $#_]) . "\n" });
	throws_ok {
		_vs({ schema => { x => { type => 'scalarref' } }, input => { x => 'hello' } });
	} qr/must be a scalar reference/, 'croaks when plain scalar supplied';
	like($errors[0], qr/plain scalar/, 'error message identifies value as a plain scalar');
};

subtest 'validate_strict: type scalarref — arrayref rejected, error names ARRAY type' => sub {
	my @errors;
	my $m_err = mock_scoped('Params::Validate::Strict', '_error',
		sub { push @errors, join('', @_[1 .. $#_]); die join('', @_[1 .. $#_]) . "\n" });
	throws_ok {
		_vs({ schema => { x => { type => 'scalarref' } }, input => { x => [1, 2, 3] } });
	} qr/must be a scalar reference/, 'croaks when arrayref supplied';
	like($errors[0], qr/ARRAY/, 'error message identifies the ARRAY reference type');
};

subtest 'validate_strict: type scalarref — hashref rejected, error names HASH type' => sub {
	my @errors;
	my $m_err = mock_scoped('Params::Validate::Strict', '_error',
		sub { push @errors, join('', @_[1 .. $#_]); die join('', @_[1 .. $#_]) . "\n" });
	throws_ok {
		_vs({ schema => { x => { type => 'scalarref' } }, input => { x => { a => 1 } } });
	} qr/must be a scalar reference/, 'croaks when hashref supplied';
	like($errors[0], qr/HASH/, 'error message identifies the HASH reference type');
};

subtest 'validate_strict: type scalarref — coderef rejected, error names CODE type' => sub {
	my @errors;
	my $m_err = mock_scoped('Params::Validate::Strict', '_error',
		sub { push @errors, join('', @_[1 .. $#_]); die join('', @_[1 .. $#_]) . "\n" });
	throws_ok {
		_vs({ schema => { x => { type => 'scalarref' } }, input => { x => sub {} } });
	} qr/must be a scalar reference/, 'croaks when coderef supplied';
	like($errors[0], qr/CODE/, 'error message identifies the CODE reference type');
};

subtest 'validate_strict: type scalarref — blessed object rejected, error names class' => sub {
	my $obj = PVS::Test::Searcher->new;
	my @errors;
	my $m_err = mock_scoped('Params::Validate::Strict', '_error',
		sub { push @errors, join('', @_[1 .. $#_]); die join('', @_[1 .. $#_]) . "\n" });
	throws_ok {
		_vs({ schema => { x => { type => 'scalarref' } }, input => { x => $obj } });
	} qr/must be a scalar reference/, 'croaks when blessed object supplied';
	like($errors[0], qr/PVS::Test::Searcher/, 'error message identifies the object class');
};

subtest 'validate_strict: type scalarref — error_msg overrides default message' => sub {
	my @errors;
	my $m_err = mock_scoped('Params::Validate::Strict', '_error',
		sub { push @errors, join('', @_[1 .. $#_]); die join('', @_[1 .. $#_]) . "\n" });
	throws_ok {
		_vs({ schema => { x => { type => 'scalarref', error_msg => 'give me a ref!' } },
		      input  => { x => 'oops' } });
	} qr/give me a ref!/, 'custom error_msg used when plain scalar supplied';
	is($errors[0], 'give me a ref!', '_error called with only the custom message');
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — type: boolean
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: type boolean — truthy strings' => sub {
	for my $val (qw(1 true yes on)) {
		my $r = _vs({
			schema => { flag => { type => 'boolean' } },
			input  => { flag => $val },
		});
		ok($r->{flag}, "'$val' accepted as truthy boolean");
	}
};

subtest 'validate_strict: type boolean — falsy strings' => sub {
	for my $val (qw(0 false no off)) {
		my $r = _vs({
			schema => { flag => { type => 'boolean' } },
			input  => { flag => $val },
		});
		ok(!$r->{flag}, "'$val' accepted as falsy boolean");
	}
};

subtest 'validate_strict: type boolean — unrecognised value rejected' => sub {
	_vs_throws(
		{ schema => { flag => { type => 'boolean' } }, input => { flag => 'maybe' } },
		qr/must be a boolean/,
		'croaks for unrecognised boolean string'
	);
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — type: coderef
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: type coderef — valid' => sub {
	my $cb = sub { 1 };
	my $r  = _vs({
		schema => { handler => { type => 'coderef' } },
		input  => { handler => $cb },
	});
	is($r->{handler}, $cb, 'coderef returned unchanged');
};

subtest 'validate_strict: type coderef — scalar rejected' => sub {
	_vs_throws(
		{ schema => { handler => { type => 'coderef' } }, input => { handler => 'nope' } },
		qr/must be a coderef/,
		'croaks when scalar supplied instead of coderef'
	);
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — type: object
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: type object — blessed ref accepted' => sub {
	my $obj = PVS::Test::Searcher->new;
	my $r   = _vs({
		schema => { svc => { type => 'object' } },
		input  => { svc => $obj },
	});
	is($r->{svc}, $obj, 'blessed object returned unchanged');
};

subtest 'validate_strict: type object — unblessed hashref rejected' => sub {
	_vs_throws(
		{ schema => { svc => { type => 'object' } }, input => { svc => {} } },
		qr/must be an object/,
		'croaks when unblessed ref supplied'
	);
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — can
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: can (scalar) — object has method → ok' => sub {
	my $obj = PVS::Test::Searcher->new;
	lives_ok {
		_vs({
			schema => { svc => { type => 'object', can => 'search' } },
			input  => { svc => $obj },
		});
	} 'no error when object responds to the required method';
};

subtest 'validate_strict: can (scalar) — method absent → croaks' => sub {
	my $obj = PVS::Test::Searcher->new;	# has no 'delete' method
	_vs_throws(
		{ schema => { svc => { type => 'object', can => 'delete' } },
		  input  => { svc => $obj } },
		qr/must be an object that understands the delete method/,
		'croaks when required method is absent'
	);
};

subtest 'validate_strict: can (arrayref) — all methods present → ok' => sub {
	my $obj = PVS::Test::Searcher->new;	# has both search and index
	lives_ok {
		_vs({
			schema => { svc => { type => 'object', can => ['search', 'index'] } },
			input  => { svc => $obj },
		});
	} 'no error when object responds to all required methods';
};

subtest 'validate_strict: can — optional param absent → check skipped' => sub {
	lives_ok {
		_vs({
			schema => { svc => { type => 'object', can => 'search', optional => 1 } },
			input  => {},
		});
	} 'can check skipped for absent optional param';
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — isa
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: isa — correct class (via inheritance) → ok' => sub {
	my $obj = PVS::Test::Child->new;
	lives_ok {
		_vs({
			schema => { obj => { type => 'object', isa => 'PVS::Test::Base' } },
			input  => { obj => $obj },
		});
	} 'no error when isa check satisfied through inheritance';
};

subtest 'validate_strict: isa — wrong class → croaks' => sub {
	my $obj = PVS::Test::Searcher->new;
	_vs_throws(
		{ schema => { obj => { type => 'object', isa => 'PVS::Test::Base' } },
		  input  => { obj => $obj } },
		qr/must be a 'PVS::Test::Base' object/,
		'croaks when object fails isa check'
	);
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — min / max
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: min — string shorter than min → croaks' => sub {
	_vs_throws(
		{ schema => { s => { type => 'string', min => 5 } }, input => { s => 'hi' } },
		qr/too short/,
		'croaks when string length is below min'
	);
};

subtest 'validate_strict: min — string at min length → ok' => sub {
	my $r = _vs({
		schema => { s => { type => 'string', min => 3 } },
		input  => { s => 'hey' },
	});
	is($r->{s}, 'hey', 'string meeting min length accepted');
};

subtest 'validate_strict: max — string longer than max → croaks' => sub {
	_vs_throws(
		{ schema => { s => { type => 'string', max => 3 } }, input => { s => 'hello' } },
		qr/too long/,
		'croaks when string length exceeds max'
	);
};

subtest 'validate_strict: min — integer below min → croaks' => sub {
	_vs_throws(
		{ schema => { n => { type => 'integer', min => 10 } }, input => { n => 5 } },
		qr/must be at least 10/,
		'croaks when integer is below min'
	);
};

subtest 'validate_strict: max — integer above max → croaks' => sub {
	_vs_throws(
		{ schema => { n => { type => 'integer', max => 100 } }, input => { n => 200 } },
		qr/must be no more than 100/,
		'croaks when integer exceeds max'
	);
};

subtest 'validate_strict: min > max in schema → croaks on schema error' => sub {
	_vs_throws(
		{ schema => { n => { type => 'integer', min => 10, max => 5 } },
		  input  => { n => 7 } },
		qr/min must be <= max/,
		'croaks when schema itself has min > max'
	);
};

subtest 'validate_strict: min — arrayref shorter than min → croaks' => sub {
	_vs_throws(
		{ schema => { a => { type => 'arrayref', min => 3 } }, input => { a => [1] } },
		qr/must have at least /,
		'croaks when arrayref has fewer elements than min'
	);
};

subtest 'validate_strict: min > 0 — undef string croaks' => sub {
	_vs_throws(
		{ schema => { s => { type => 'string', min => 1 } }, input => { s => undef } },
		qr/undefined.*must be at least 1 character|must be at least 1 character/i,
		'undef string fails min => 1'
	);
};

subtest 'validate_strict: min => 0 — undef string passes' => sub {
	lives_ok {
		_vs({ schema => { s => { type => 'string', min => 0 } }, input => { s => undef } });
	} 'undef string passes min => 0';
};

subtest 'validate_strict: min > 0 — optional undef string passes' => sub {
	lives_ok {
		_vs({ schema => { s => { type => 'string', min => 1, optional => 1 } }, input => { s => undef } });
	} 'optional undef string passes min => 1 (undef means not provided)';
};

subtest 'validate_strict: min > 0 — undef integer croaks' => sub {
	_vs_throws(
		{ schema => { n => { type => 'integer', min => 1 } }, input => { n => undef } },
		qr/undefined.*must be at least 1|must be at least 1/i,
		'undef integer fails min => 1'
	);
};

subtest 'validate_strict: min > 0 — undef arrayref croaks' => sub {
	_vs_throws(
		{ schema => { a => { type => 'arrayref', min => 1 } }, input => { a => undef } },
		qr/undefined.*must have at least 1 member|must have at least 1 member/i,
		'undef arrayref fails min => 1'
	);
};

subtest 'validate_strict: min > 0 — undef hashref croaks' => sub {
	_vs_throws(
		{ schema => { h => { type => 'hashref', min => 1 } }, input => { h => undef } },
		qr/undefined.*must contain at least 1 keys|must contain at least 1 keys/i,
		'undef hashref fails min => 1'
	);
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — matches / nomatch
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: matches — pattern satisfied → ok' => sub {
	my $r = _vs({
		schema => { code => { type => 'string', matches => qr/^\d{4}$/ } },
		input  => { code => '1234' },
	});
	is($r->{code}, '1234', 'value satisfying matches pattern accepted');
};

subtest 'validate_strict: matches — pattern fails → croaks' => sub {
	_vs_throws(
		{ schema => { code => { type => 'string', matches => qr/^\d{4}$/ } },
		  input  => { code => 'abcd' } },
		qr/must match pattern/,
		'croaks when value does not satisfy matches pattern'
	);
};

subtest 'validate_strict: nomatch — value matches forbidden pattern → croaks' => sub {
	_vs_throws(
		{ schema => { s => { type => 'string', nomatch => qr/admin/ } },
		  input  => { s => 'admin_user' } },
		qr/must not match pattern/,
		'croaks when value matches the nomatch pattern'
	);
};

subtest 'validate_strict: nomatch — value does not match forbidden pattern → ok' => sub {
	my $r = _vs({
		schema => { s => { type => 'string', nomatch => qr/admin/ } },
		input  => { s => 'regular_user' },
	});
	is($r->{s}, 'regular_user', 'value not matching nomatch pattern accepted');
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — memberof / notmemberof / case_sensitive
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: memberof — valid member' => sub {
	my $r = _vs({
		schema => { status => { type => 'string', memberof => [qw(draft published)] } },
		input  => { status => 'draft' },
	});
	is($r->{status}, 'draft', 'memberof: valid member accepted');
};

subtest 'validate_strict: enum — valid member' => sub {
	my $r = _vs({
		schema => { status => { type => 'string', enum => [qw(draft published)] } },
		input  => { status => 'draft' },
	});
	is($r->{status}, 'draft', 'enum: valid member accepted');
};

subtest 'validate_strict: values — valid member' => sub {
	my $r = _vs({
		schema => { status => { type => 'string', values => [qw(draft published)] } },
		input  => { status => 'draft' },
	});
	is($r->{status}, 'draft', 'values: valid member accepted');
};

subtest 'validate_strict: memberof — not a member → croaks' => sub {
	_vs_throws(
		{ schema => { status => { type => 'string', memberof => [qw(draft published)] } },
		  input  => { status => 'deleted' } },
		qr/must be one of/,
		'croaks when value not in memberof list'
	);
};

subtest 'validate_strict: memberof — case_sensitive => 0 accepts any case' => sub {
	my $r = _vs({
		schema => { code => {
			type => 'string', memberof => ['ABC'], case_sensitive => 0
		} },
		input => { code => 'abc' },
	});
	is($r->{code}, 'abc', 'case-insensitive memberof accepted, original case preserved');
};

subtest 'validate_strict: memberof — numeric equality for integer type' => sub {
	my $r = _vs({
		schema => { level => { type => 'integer', memberof => [1, 2, 3] } },
		input  => { level => '2' },
	});
	is($r->{level}, 2, 'integer memberof uses numeric equality after coercion');
};

subtest 'validate_strict: notmemberof — blacklisted value → croaks' => sub {
	_vs_throws(
		{ schema => { user => { type => 'string', notmemberof => [qw(admin root)] } },
		  input  => { user => 'admin' } },
		qr/must not be one of/,
		'croaks when value is in the notmemberof blacklist'
	);
};

subtest 'validate_strict: notmemberof — value not on blacklist → ok' => sub {
	my $r = _vs({
		schema => { user => { type => 'string', notmemberof => [qw(admin root)] } },
		input  => { user => 'alice' },
	});
	is($r->{user}, 'alice', 'value not on notmemberof blacklist accepted');
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — element_type
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: element_type integer — all integers → ok' => sub {
	my $r = _vs({
		schema => { ids => { type => 'arrayref', element_type => 'integer' } },
		input  => { ids => [1, 2, 3] },
	});
	is_deeply($r->{ids}, [1, 2, 3], 'all-integer array accepted');
};

subtest 'validate_strict: element_type integer — non-integer element → croaks' => sub {
	_vs_throws(
		{ schema => { ids => { type => 'arrayref', element_type => 'integer' } },
		  input  => { ids => [1, 'two', 3] } },
		qr/can only contain integers/,
		'croaks when array contains a non-integer element'
	);
};

subtest 'validate_strict: element_type string — non-string element → croaks' => sub {
	_vs_throws(
		{ schema => { tags => { type => 'arrayref', element_type => 'string' } },
		  input  => { tags => ['ok', []] } },
		qr/can only contain strings/,
		'croaks when array contains a ref element'
	);
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — transform
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: transform applied before type validation' => sub {
	my $r = _vs({
		schema => { name => {
			type      => 'string',
			transform => sub { lc $_[0] },
		} },
		input => { name => 'ALICE' },
	});
	is($r->{name}, 'alice', 'transform lowercased the value before it was validated');
};

subtest 'validate_strict: transform result validated — bad result croaks' => sub {
	_vs_throws(
		{ schema => { n => {
			  type      => 'integer',
			  transform => sub { 'not_a_number' },	# makes it fail the integer check
		  } },
		  input => { n => 42 } },
		qr/must be an integer/,
		'croaks when transformed value fails type validation'
	);
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — optional / default
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: optional param absent → not in result' => sub {
	my $r = _vs({
		schema => {
			name    => { type => 'string' },
			surname => { type => 'string', optional => 1 },
		},
		input => { name => 'Alice' },
	});
	ok(!exists($r->{surname}), 'absent optional param not present in validated result');
};

subtest 'validate_strict: optional param present → validated and returned' => sub {
	my $r = _vs({
		schema => { role => { type => 'string', optional => 1 } },
		input  => { role => 'admin' },
	});
	is($r->{role}, 'admin', 'present optional param returned normally');
};

subtest 'validate_strict: default applied when optional param absent' => sub {
	my $r = _vs({
		schema => { role => { type => 'string', optional => 1, default => 'guest' } },
		input  => {},
	});
	is($r->{role}, 'guest', 'default value inserted for absent optional param');
};

subtest 'validate_strict: optional coderef evaluated with value and all args' => sub {
	my $r = _vs({
		schema => {
			payload  => { type => 'string', optional => 1 },
			required => {
				type     => 'string',
				optional => sub {
					my ($val, $args) = @_;
					return defined($args->{payload}) ? 1 : 0;
				},
			},
		},
		input => { payload => 'data' },	# makes 'required' optional
	});
	ok(!exists($r->{required}), 'coderef optional: param treated as optional when coderef returns true');
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — callback
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: callback returning true → ok' => sub {
	my $r = _vs({
		schema => { n => {
			type     => 'integer',
			callback => sub { $_[0] % 2 == 0 },	# must be even
		} },
		input => { n => 4 },
	});
	is($r->{n}, 4, 'value passing callback accepted');
};

subtest 'validate_strict: callback returning false → croaks' => sub {
	_vs_throws(
		{ schema => { n => {
			  type     => 'integer',
			  callback => sub { $_[0] % 2 == 0 },
		  } },
		  input => { n => 3 } },
		qr/failed custom validation/,
		'croaks when callback returns false'
	);
};

subtest 'validate_strict: callback receives value, all args, and schema' => sub {
	my (@cb_args);
	_vs({
		schema => { a => {
			type     => 'integer',
			callback => sub { @cb_args = @_; 1 },
		} },
		input => { a => 7 },
	});
	is($cb_args[0], 7,          'callback receives the parameter value as first arg');
	is(ref($cb_args[1]), 'HASH', 'callback receives all args hashref as second arg');
	is(ref($cb_args[2]), 'HASH', 'callback receives the schema hashref as third arg');
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — validate / validator
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: validate coderef returning undef → ok' => sub {
	lives_ok {
		_vs({
			schema => { pw => {
				type     => 'string',
				validate => sub { undef },
			} },
			input => { pw => 'secret' },
		});
	} 'no error when validate coderef returns undef';
};

subtest 'validate_strict: validate coderef returning error string → croaks' => sub {
	_vs_throws(
		{ schema => { pw => {
			  type     => 'string',
			  validate => sub { 'Too weak' },
		  } },
		  input => { pw => '123' } },
		qr/Too weak/,
		'croaks with message returned by validate coderef'
	);
};

subtest 'validate_strict: validator is a synonym of validate' => sub {
	lives_ok {
		_vs({
			schema => { x => {
				type      => 'string',
				validator => sub { undef },
			} },
			input => { x => 'ok' },
		});
	} '"validator" key accepted as synonym of "validate"';
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — cross_validation
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: cross_validation passes → ok' => sub {
	lives_ok {
		_vs({
			schema => {
				password => { type => 'string' },
				confirm  => { type => 'string' },
			},
			input => { password => 'abc', confirm => 'abc' },
			cross_validation => {
				match => sub { $_[0]{password} eq $_[0]{confirm} ? undef : 'No match' },
			},
		});
	} 'no error when cross_validation coderef returns undef';
};

subtest 'validate_strict: cross_validation returns error → croaks' => sub {
	_vs_throws(
		{
			schema => {
				password => { type => 'string' },
				confirm  => { type => 'string' },
			},
			input => { password => 'abc', confirm => 'xyz' },
			cross_validation => {
				match => sub { $_[0]{password} eq $_[0]{confirm} ? undef : 'Passwords do not match' },
			},
		},
		qr/Passwords do not match/,
		'croaks with message returned by failing cross_validation coderef'
	);
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — union type  (type => ['a', 'b'])
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: union type — first candidate matches' => sub {
	my $r = _vs({
		schema => { x => { type => ['string', 'arrayref'] } },
		input  => { x => 'hello' },
	});
	is($r->{x}, 'hello', 'string branch of union type accepted');
};

subtest 'validate_strict: union type — second candidate matches' => sub {
	my $r = _vs({
		schema => { x => { type => ['string', 'arrayref'] } },
		input  => { x => ['a', 'b'] },
	});
	is_deeply($r->{x}, ['a', 'b'], 'arrayref branch of union type accepted');
};

subtest 'validate_strict: union type — coercion from winning branch propagated' => sub {
	my $r = _vs({
		schema => { n => { type => ['integer', 'string'] } },
		input  => { n => '42' },
	});
	is($r->{n}, 42, 'integer coercion from winning branch returned to caller');
};

subtest 'validate_strict: union type — no branch matches → croaks' => sub {
	_vs_throws(
		{ schema => { x => { type => ['integer', 'arrayref'] } },
		  input  => { x => { k => 1 } } },
		qr/must be one of/,
		'croaks when no branch of the union type matches'
	);
};

subtest 'validate_strict: union type — empty list → croaks' => sub {
	_vs_throws(
		{ schema => { x => { type => [] } }, input => { x => 'foo' } },
		qr/union type list must not be empty/,
		'croaks for empty union type list'
	);
};

subtest 'validate_strict: union type — optional absent → no croak' => sub {
	lives_ok {
		_vs({
			schema => { x => { type => ['string', 'integer'], optional => 1 } },
			input  => {},
		});
	} 'absent optional union-type param does not croak';
};

subtest 'validate_strict: union type — shared constraints applied per branch' => sub {
	# min => 5 applies to both branches; a 2-char string fails, a non-arrayref
	# also fails, so the overall union fails → must be one of
	_vs_throws(
		{ schema => { x => { type => ['string', 'arrayref'], min => 5 } },
		  input  => { x => 'hi' } },
		qr/must be one of/,
		'union-level error when value fails all branches including shared constraint'
	);
};

subtest 'validate_strict: union type — pipe-separated string accepted' => sub {
	my $r = _vs({
		schema => { x => { type => 'string|arrayref' } },
		input  => { x => 'hello' },
	});
	is($r->{x}, 'hello', 'string branch of pipe union type accepted');
};

subtest 'validate_strict: union type — pipe-separated string, second branch' => sub {
	my $r = _vs({
		schema => { x => { type => 'string|arrayref' } },
		input  => { x => ['a', 'b'] },
	});
	is_deeply($r->{x}, ['a', 'b'], 'arrayref branch of pipe union type accepted');
};

subtest 'validate_strict: union type — pipe-separated string, no branch matches → croaks' => sub {
	_vs_throws(
		{ schema => { x => { type => 'string|arrayref' } }, input => { x => {} } },
		qr/must be one of/,
		'croaks when no branch of pipe union type matches'
	);
};

subtest 'validate_strict: union type — pipe-separated with whitespace around pipe' => sub {
	my $r = _vs({
		schema => { x => { type => 'integer | string' } },
		input  => { x => 42 },
	});
	is($r->{x}, 42, 'pipe union with spaces normalised correctly');
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — explicit array-of-rules  (rules as arrayref of hashes)
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: array-of-rules — matching branch accepted' => sub {
	my $r = _vs({
		schema => { id => [
			{ type => 'string',  min => 3 },
			{ type => 'integer', min => 1 },
		] },
		input => { id => 42 },
	});
	is($r->{id}, 42, 'integer branch matched and value accepted');
};

subtest 'validate_strict: array-of-rules — coercion from matching branch returned' => sub {
	my $r = _vs({
		schema => { n => [
			{ type => 'integer', min => 1 },
			{ type => 'string' },
		] },
		input => { n => '7' },
	});
	is($r->{n}, 7, 'integer coercion propagated from array-of-rules branch');
};

subtest 'validate_strict: array-of-rules — no branch matches → croaks' => sub {
	_vs_throws(
		{ schema => { x => [
			  { type => 'integer' },
			  { type => 'arrayref' },
		  ] },
		  input => { x => 'neither' } },
		qr/must be one of integer, arrayref|must be one of arrayref, integer/,
		'croaks listing types when no branch matches'
	);
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — positional arguments
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: positional args → returns arrayref in order' => sub {
	my $r = _vs({
		schema => {
			first  => { type => 'string',  position => 0 },
			second => { type => 'integer', position => 1 },
		},
		input => ['hello', '7'],
	});
	is(ref($r),  'ARRAY',  'positional mode returns an arrayref');
	is($r->[0], 'hello',  'first positional arg correct');
	is($r->[1],  7,        'second positional arg coerced to integer');
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — nested schemas
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: nested hashref schema validated recursively' => sub {
	my $r = _vs({
		schema => {
			user => {
				type   => 'hashref',
				schema => {
					name => { type => 'string' },
					age  => { type => 'integer', min => 0 },
				},
			},
		},
		input => { user => { name => 'Alice', age => '30' } },
	});
	is($r->{user}{name}, 'Alice', 'nested string field returned');
	is($r->{user}{age},  30,      'nested integer coerced');
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — relationships enforced end-to-end
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: mutually_exclusive relationship enforced' => sub {
	_vs_throws(
		{
			schema => {
				file    => { type => 'string', optional => 1 },
				content => { type => 'string', optional => 1 },
			},
			input => { file => 'x.txt', content => 'raw' },
			relationships => [
				{ type => 'mutually_exclusive', params => ['file', 'content'] }
			],
		},
		qr/Cannot specify both/,
		'mutually_exclusive relationship enforced via validate_strict'
	);
};

subtest 'validate_strict: dependency relationship enforced' => sub {
	_vs_throws(
		{
			schema => {
				port => { type => 'integer', optional => 1 },
				host => { type => 'string',  optional => 1 },
			},
			input => { port => 8080 },
			relationships => [
				{ type => 'dependency', param => 'port', requires => 'host' }
			],
		},
		qr/port requires host/,
		'dependency relationship enforced via validate_strict'
	);
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — type: stringref
#
# stringref is the only type that:
#   (a) validates the *reference kind* (must be SCALAR ref),
#   (b) *derefs* the value before any rule handler runs, and
#   (c) returns the plain string, not the ref.
# These tests drive all three invariants plus every rule combination.
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: type stringref — SCALAR ref accepted, returns dereferenced string' => sub {
	# The return value must be the plain string, not the original reference.
	my $s = 'hello';
	my $r = _vs({
		schema => { x => { type => 'stringref' } },
		input  => { x => \$s },
	});
	is($r->{x}, 'hello', 'dereferenced string returned');
	ok(!ref($r->{x}),    'returned value is a plain scalar, not a ref');
};

subtest 'validate_strict: type stringref — empty string ref accepted' => sub {
	my $s = '';
	my $r = _vs({
		schema => { x => { type => 'stringref' } },
		input  => { x => \$s },
	});
	is($r->{x}, '', 'empty string ref accepted and dereferenced correctly');
};

subtest 'validate_strict: type stringref — undef skips type check, _error not called' => sub {
	# undef is the universal "absent value" sentinel; the type guard must not fire.
	my @error_calls;
	my $m_err = mock_scoped('Params::Validate::Strict', '_error',
		sub { push @error_calls, 1; die join('', @_[1 .. $#_]) . "\n" });
	lives_ok {
		_vs({
			schema => { x => { type => 'stringref', optional => 1 } },
			input  => { x => undef },
		});
	} 'undef value for optional stringref does not croak';
	is(scalar @error_calls, 0, '_error not called when value is undef');
};

subtest 'validate_strict: type stringref — plain scalar rejected, error says "plain scalar"' => sub {
	my @errors;
	my $m_err = mock_scoped('Params::Validate::Strict', '_error',
		sub { push @errors, join('', @_[1 .. $#_]); die join('', @_[1 .. $#_]) . "\n" });
	throws_ok {
		_vs({ schema => { x => { type => 'stringref' } }, input => { x => 'oops' } });
	} qr/must be a string reference/, 'croaks when plain string supplied instead of ref';
	like($errors[0], qr/plain scalar/, 'error identifies "plain scalar" as what was passed');
};

subtest 'validate_strict: type stringref — plain integer rejected, error says "plain scalar"' => sub {
	my @errors;
	my $m_err = mock_scoped('Params::Validate::Strict', '_error',
		sub { push @errors, join('', @_[1 .. $#_]); die join('', @_[1 .. $#_]) . "\n" });
	throws_ok {
		_vs({ schema => { x => { type => 'stringref' } }, input => { x => 42 } });
	} qr/must be a string reference/, 'croaks when integer supplied instead of ref';
	like($errors[0], qr/plain scalar/, 'integer is a plain scalar — error text confirms this');
};

subtest 'validate_strict: type stringref — arrayref rejected, error names ARRAY type' => sub {
	my @errors;
	my $m_err = mock_scoped('Params::Validate::Strict', '_error',
		sub { push @errors, join('', @_[1 .. $#_]); die join('', @_[1 .. $#_]) . "\n" });
	throws_ok {
		_vs({ schema => { x => { type => 'stringref' } }, input => { x => [1, 2] } });
	} qr/must be a string reference/, 'croaks when arrayref supplied';
	like($errors[0], qr/ARRAY/, 'error names the ARRAY reference type');
};

subtest 'validate_strict: type stringref — hashref rejected, error names HASH type' => sub {
	my @errors;
	my $m_err = mock_scoped('Params::Validate::Strict', '_error',
		sub { push @errors, join('', @_[1 .. $#_]); die join('', @_[1 .. $#_]) . "\n" });
	throws_ok {
		_vs({ schema => { x => { type => 'stringref' } }, input => { x => { a => 1 } } });
	} qr/must be a string reference/, 'croaks when hashref supplied';
	like($errors[0], qr/HASH/, 'error names the HASH reference type');
};

subtest 'validate_strict: type stringref — coderef rejected, error names CODE type' => sub {
	my @errors;
	my $m_err = mock_scoped('Params::Validate::Strict', '_error',
		sub { push @errors, join('', @_[1 .. $#_]); die join('', @_[1 .. $#_]) . "\n" });
	throws_ok {
		_vs({ schema => { x => { type => 'stringref' } }, input => { x => sub {} } });
	} qr/must be a string reference/, 'croaks when coderef supplied';
	like($errors[0], qr/CODE/, 'error names the CODE reference type');
};

subtest 'validate_strict: type stringref — blessed object rejected, error names class' => sub {
	my $obj = PVS::Test::Searcher->new;
	my @errors;
	my $m_err = mock_scoped('Params::Validate::Strict', '_error',
		sub { push @errors, join('', @_[1 .. $#_]); die join('', @_[1 .. $#_]) . "\n" });
	throws_ok {
		_vs({ schema => { x => { type => 'stringref' } }, input => { x => $obj } });
	} qr/must be a string reference/, 'croaks when blessed object supplied';
	like($errors[0], qr/PVS::Test::Searcher/, 'error names the blessed class');
};

subtest 'validate_strict: type stringref — ref-of-ref (REF kind) rejected' => sub {
	# \$inner where $inner holds a reference has ref() = 'REF', not 'SCALAR'.
	# The type guard fires on the outer ref check, not an inner-ref check.
	my $inner = [];
	my @errors;
	my $m_err = mock_scoped('Params::Validate::Strict', '_error',
		sub { push @errors, join('', @_[1 .. $#_]); die join('', @_[1 .. $#_]) . "\n" });
	throws_ok {
		_vs({ schema => { x => { type => 'stringref' } }, input => { x => \$inner } });
	} qr/must be a string reference/, 'croaks when ref-of-ref supplied';
	like($errors[0], qr/REF/, 'error names the REF type, confirming the outer-ref check fired');
};

subtest 'validate_strict: type stringref — error_msg overrides default message' => sub {
	my @errors;
	my $m_err = mock_scoped('Params::Validate::Strict', '_error',
		sub { push @errors, join('', @_[1 .. $#_]); die join('', @_[1 .. $#_]) . "\n" });
	throws_ok {
		_vs({ schema => { x => { type => 'stringref', error_msg => 'need a string ref here' } },
		      input  => { x => 'bare string' } });
	} qr/need a string ref here/, 'custom error_msg used when type check fails';
	is($errors[0], 'need a string ref here', '_error called with only the custom message');
};

# ── stringref × min ──────────────────────────────────────────────────────────
# Because stringref derefs $value before the rule loop, min/max see the plain
# string and must apply character-length semantics, not numeric comparison.

subtest 'validate_strict: type stringref × min — dereferenced string shorter than min → croaks' => sub {
	my $s = 'hi';	# 2 chars
	_vs_throws(
		{ schema => { x => { type => 'stringref', min => 5 } }, input => { x => \$s } },
		qr/too short/,
		'croaks when dereferenced string length is below min'
	);
};

subtest 'validate_strict: type stringref × min — dereferenced string exactly at min → ok' => sub {
	my $s = 'hello';	# 5 chars
	my $r = _vs({
		schema => { x => { type => 'stringref', min => 5 } },
		input  => { x => \$s },
	});
	is($r->{x}, 'hello', 'string at exactly min length accepted');
};

subtest 'validate_strict: type stringref × min — negative min rejected as schema error' => sub {
	my $s = 'any';
	_vs_throws(
		{ schema => { x => { type => 'stringref', min => -1 } }, input => { x => \$s } },
		qr/meaningless minimum/,
		'negative min is a schema error for stringref'
	);
};

# ── stringref × max ──────────────────────────────────────────────────────────

subtest 'validate_strict: type stringref × max — dereferenced string longer than max → croaks' => sub {
	my $s = 'toolong';	# 7 chars
	_vs_throws(
		{ schema => { x => { type => 'stringref', max => 4 } }, input => { x => \$s } },
		qr/too long/,
		'croaks when dereferenced string length exceeds max'
	);
};

subtest 'validate_strict: type stringref × max — dereferenced string exactly at max → ok' => sub {
	my $s = 'four';	# 4 chars
	my $r = _vs({
		schema => { x => { type => 'stringref', max => 4 } },
		input  => { x => \$s },
	});
	is($r->{x}, 'four', 'string at exactly max length accepted');
};

# ── stringref × matches ───────────────────────────────────────────────────────

subtest 'validate_strict: type stringref × matches — pattern satisfied on dereffed string → ok' => sub {
	my $s = '1234';
	my $r = _vs({
		schema => { x => { type => 'stringref', matches => qr/^\d+$/ } },
		input  => { x => \$s },
	});
	is($r->{x}, '1234', 'matches applied to dereferenced string');
};

subtest 'validate_strict: type stringref × matches — pattern fails on dereffed string → croaks' => sub {
	my $s = 'abcd';
	_vs_throws(
		{ schema => { x => { type => 'stringref', matches => qr/^\d+$/ } }, input => { x => \$s } },
		qr/must match pattern/,
		'croaks when dereferenced string fails matches'
	);
};

# ── stringref × memberof ──────────────────────────────────────────────────────

subtest 'validate_strict: type stringref × memberof — valid member → ok' => sub {
	my $s = 'red';
	my $r = _vs({
		schema => { x => { type => 'stringref', memberof => [qw(red green blue)] } },
		input  => { x => \$s },
	});
	is($r->{x}, 'red', 'memberof passes on dereferenced value');
};

subtest 'validate_strict: type stringref × memberof — not a member → croaks' => sub {
	my $s = 'purple';
	_vs_throws(
		{ schema => { x => { type => 'stringref', memberof => [qw(red green blue)] } }, input => { x => \$s } },
		qr/must be one of/,
		'croaks when dereferenced string is not in memberof list'
	);
};

# ── stringref × transform ─────────────────────────────────────────────────────
# The deref happens BEFORE transform, so transform must receive a plain string.
# A transform that tries to deref its argument (${$_[0]}) would fail at runtime
# because $_[0] is already a string, not a reference.

subtest 'validate_strict: type stringref × transform — transform receives plain string, not ref' => sub {
	my $s = 'hello';
	my $r = _vs({
		schema => { x => {
			type      => 'stringref',
			transform => sub { uc($_[0]) },	# would die if $_[0] were a ref
		} },
		input => { x => \$s },
	});
	is($r->{x}, 'HELLO', 'transform receives the already-dereferenced plain string');
};

subtest 'validate_strict: type stringref × transform + min — transform result measured for min' => sub {
	# transform strips leading/trailing spaces; min applies to the trimmed result.
	my $s = '  hi  ';	# 6 chars raw, 2 chars trimmed
	_vs_throws(
		{
			schema => { x => {
				type      => 'stringref',
				transform => sub { my $v = $_[0]; $v =~ s/^\s+|\s+$//g; $v },
				min       => 5,
			} },
			input => { x => \$s },
		},
		qr/too short/,
		'min applied to the post-transform value'
	);
};

# ── stringref × optional / default ───────────────────────────────────────────

subtest 'validate_strict: type stringref × optional — absent param not in result' => sub {
	my $r = _vs({
		schema => { x => { type => 'stringref', optional => 1 } },
		input  => {},
	});
	ok(!exists($r->{x}), 'absent optional stringref param not in validated result');
};

subtest 'validate_strict: type stringref × default — default returned when param absent' => sub {
	my $r = _vs({
		schema => { x => { type => 'stringref', optional => 1, default => 'fallback' } },
		input  => {},
	});
	is($r->{x}, 'fallback', 'default value used for absent stringref param');
};

# ── stringref × callback ──────────────────────────────────────────────────────

subtest 'validate_strict: type stringref × callback — callback receives plain string' => sub {
	my $received;
	my $s = 'world';
	_vs({
		schema => { x => {
			type     => 'stringref',
			callback => sub { $received = $_[0]; 1 },
		} },
		input => { x => \$s },
	});
	is($received,      'world', 'callback received the dereferenced plain string');
	ok(!ref($received),         'callback argument is not a reference');
};

subtest 'validate_strict: type stringref × callback — failing callback croaks' => sub {
	my $s = 'bad';
	_vs_throws(
		{
			schema => { x => {
				type     => 'stringref',
				callback => sub { 0 },
			} },
			input => { x => \$s },
		},
		qr/failed custom validation/,
		'croaks when stringref callback returns false'
	);
};

# ── stringref × transform returning non-string ───────────────────────────────
# The early-deref block validates the SCALAR ref and derefs $value; transform
# then runs on the plain string.  If transform returns a reference, the
# stringref dispatch arm must catch it — the no-op stub that existed before
# was a confirmed bug.

subtest 'validate_strict: type stringref × transform returning hashref → croaks' => sub {
	my $s = 'hello';
	_vs_throws(
		{
			schema => { x => { type => 'stringref', transform => sub { {} } } },
			input  => { x => \$s },
		},
		qr/stringref transform must return a plain string/,
		'croaks when transform returns a hashref for a stringref parameter'
	);
};

subtest 'validate_strict: type stringref × transform returning arrayref → croaks' => sub {
	my $s = 'hello';
	_vs_throws(
		{
			schema => { x => { type => 'stringref', transform => sub { [] } } },
			input  => { x => \$s },
		},
		qr/stringref transform must return a plain string/,
		'croaks when transform returns an arrayref for a stringref parameter'
	);
};

subtest 'validate_strict: type stringref × transform returning plain string → ok' => sub {
	my $s = 'hello';
	my $r = _vs({
		schema => { x => { type => 'stringref', transform => sub { uc($_[0]) } } },
		input  => { x => \$s },
	});
	is($r->{x}, 'HELLO', 'transform returning a plain string is accepted normally');
};

# ── stringref × optional => CODE receives original SCALAR ref ────────────────
# The early-deref mutates $value to a plain string before optional => CODE is
# evaluated.  The fix captures the original ref so the coderef sees what the
# caller actually passed, not the module's internal representation.

subtest 'validate_strict: type stringref × optional CODE receives original SCALAR ref' => sub {
	my $received;
	my $s = 'world';
	_vs({
		schema => { x => {
			type     => 'stringref',
			optional => sub { $received = $_[0]; 0 },	# 0 = required; just capture
		} },
		input => { x => \$s },
	});
	ok(ref($received) eq 'SCALAR', 'optional coderef receives the original SCALAR ref');
	is(${$received}, 'world',      'the ref still points to the correct string value');
};

subtest 'validate_strict: type stringref × optional CODE returning true — param treated as optional' => sub {
	# Confirm the coderef return value is honoured even though the value is a ref.
	my $s = 'ignored';
	my $r = _vs({
		schema => {
			x => { type => 'stringref', optional => sub { 1 } },
		},
		input => { x => \$s },
	});
	# optional => 1 means the key is present but the parameter is optional;
	# when the value IS provided it is still validated and returned.
	ok(exists($r->{x}), 'present stringref value returned even when optional coderef returns true');
};

# ── stringref in union types ──────────────────────────────────────────────────

subtest 'validate_strict: union [string, stringref] — plain string takes string branch' => sub {
	my $r = _vs({
		schema => { x => { type => ['string', 'stringref'] } },
		input  => { x => 'plain' },
	});
	is($r->{x}, 'plain', 'plain string accepted via string branch of union');
};

subtest 'validate_strict: union [string, stringref] — string ref takes stringref branch, deref returned' => sub {
	my $s = 'wrapped';
	my $r = _vs({
		schema => { x => { type => ['string', 'stringref'] } },
		input  => { x => \$s },
	});
	is($r->{x}, 'wrapped', 'string ref accepted via stringref branch; dereferenced string returned');
	ok(!ref($r->{x}),       'returned value is a plain scalar, not a ref');
};

subtest 'validate_strict: union [string, stringref] — arrayref rejected by both branches' => sub {
	_vs_throws(
		{ schema => { x => { type => ['string', 'stringref'] } }, input => { x => [1, 2] } },
		qr/must be one of/,
		'croaks when arrayref fails both string and stringref branches'
	);
};

subtest 'validate_strict: union [string, stringref] — hashref rejected by both branches' => sub {
	_vs_throws(
		{ schema => { x => { type => ['string', 'stringref'] } }, input => { x => { a => 1 } } },
		qr/must be one of/,
		'croaks when hashref fails both string and stringref branches'
	);
};

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict — type: void
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: type void — undef value passes' => sub {
	my $r = _vs({
		schema => { result => { type => 'void' } },
		input  => { result => undef },
	});
	ok(exists($r->{result}), 'void key present in result');
	ok(!defined($r->{result}), 'void value is undef');
};

subtest 'validate_strict: type void — absent key passes (implicitly optional)' => sub {
	my $r = _vs({
		schema => { result => { type => 'void' } },
		input  => {},
	});
	ok(!defined($r->{result}), 'absent void key yields undef');
};

subtest 'validate_strict: type void — defined value rejected' => sub {
	for my $val (0, 1, '', 'hello', [], {}) {
		my $label = ref($val) ? 'a ' . ref($val) . 'ref' : "\"$val\"";
		_vs_throws(
			{ schema => { result => { type => 'void' } }, input => { result => $val } },
			qr/must be undef/,
			"defined value $label rejected for void type"
		);
	}
};

subtest 'validate_strict: type void — multiple schema keys rejected' => sub {
	_vs_throws(
		{
			schema => {
				result => { type => 'void' },
				extra  => { type => 'string', optional => 1 },
			},
			input => { result => undef },
		},
		qr/exactly one parameter/,
		'void type with more than one schema key croaks'
	);
};

subtest 'validate_strict: type void — error_msg override honoured' => sub {
	_vs_throws(
		{
			schema => { result => { type => 'void', error_msg => 'custom void error' } },
			input  => { result => 'not undef' },
		},
		qr/custom void error/,
		'custom error_msg used for void type violation'
	);
};

# ══════════════════════════════════════════════════════════════════════════════
# Params::Validate::Strict::BNF
# White-box coverage of all three subs: _parse_rhs, _rule_to_regex,
# and the public bnf_to_matcher.  The private helpers are called directly via
# their full package name.  mock_scoped is used to isolate each layer.
# ══════════════════════════════════════════════════════════════════════════════

use Scalar::Util   qw(refaddr);
use Test::Memory::Cycle;
use Params::Validate::Strict::BNF qw(bnf_to_matcher);

# ══════════════════════════════════════════════════════════════════════════════
# validate_strict: recursion-depth guard
# ══════════════════════════════════════════════════════════════════════════════

subtest 'validate_strict: depth guard — normal call is at depth 1' => sub {
	# $_depth is localised on every entry and restored on exit; after a normal
	# call it must be back to 0 (not leaked).
	validate_strict(
		schema => { x => { type => 'string' } },
		input  => { x => 'ok' },
	);
	is($Params::Validate::Strict::_depth, 0, '$_depth restored to 0 after call returns');
};

subtest 'validate_strict: depth guard — croaks above limit of 20' => sub {
	# Simulate the runaway condition by locally pinning $_depth to the threshold.
	local $Params::Validate::Strict::_depth = 20;
	throws_ok {
		validate_strict(
			schema => { x => { type => 'string' } },
			input  => { x => 'ok' },
		);
	} qr/maximum call depth exceeded/, 'croaks with depth-exceeded message at depth 21';
};

# ── _parse_rhs ────────────────────────────────────────────────────────────────

subtest 'BNF::_parse_rhs: returns an arrayref' => sub {
	# Verify the contract: callers expect an arrayref-of-arrayrefs structure.
	my $result = Params::Validate::Strict::BNF::_parse_rhs('"hello"');
	ok(ref($result) eq 'ARRAY');
};

subtest 'BNF::_parse_rhs: single quoted terminal' => sub {
	my $alts = Params::Validate::Strict::BNF::_parse_rhs('"hello"');
	is(scalar @$alts,          1,          'one alternative');
	is(scalar @{$alts->[0]},   1,          'one token in that alternative');
	is($alts->[0][0]{type},    'terminal', 'token type is terminal');
	is($alts->[0][0]{value},   'hello',    'terminal value correct');
	diag("_parse_rhs result: ", explain($alts)) if $ENV{TEST_VERBOSE};
};

subtest 'BNF::_parse_rhs: empty terminal stores empty string, not undef' => sub {
	# An empty terminal "" is the BNF idiom for epsilon (matches nothing).
	my $alts = Params::Validate::Strict::BNF::_parse_rhs('""');
	is($alts->[0][0]{type},  'terminal', 'token type is terminal');
	is($alts->[0][0]{value}, '',         'value is empty string, not undef');
	ok(defined $alts->[0][0]{value},     'value is defined');
};

subtest 'BNF::_parse_rhs: two alternatives separated by pipe' => sub {
	my $alts = Params::Validate::Strict::BNF::_parse_rhs('"yes" | "no"');
	is(scalar @$alts,        2,     'two alternatives produced');
	is($alts->[0][0]{value}, 'yes', 'first alternative value');
	is($alts->[1][0]{value}, 'no',  'second alternative value');
};

subtest 'BNF::_parse_rhs: nonterminal token' => sub {
	my $alts = Params::Validate::Strict::BNF::_parse_rhs('<foo>');
	is($alts->[0][0]{type}, 'nonterminal', 'token type is nonterminal');
	is($alts->[0][0]{name}, '<foo>',       'nonterminal name stored in {name}, not {value}');
	ok(!exists $alts->[0][0]{value},       '{value} key absent for nonterminal');
};

subtest 'BNF::_parse_rhs: sequence of mixed tokens' => sub {
	# A sequence is a single alternative containing multiple tokens in order.
	my $alts = Params::Validate::Strict::BNF::_parse_rhs('"a" <mid> "b"');
	my $seq   = $alts->[0];
	is(scalar @$seq,  3,             'three tokens in sequence');
	is($seq->[0]{type}, 'terminal',    'first token is terminal');
	is($seq->[1]{type}, 'nonterminal', 'second token is nonterminal');
	is($seq->[2]{type}, 'terminal',    'third token is terminal');
	is($seq->[1]{name}, '<mid>',       'nonterminal name correct');
};

subtest 'BNF::_parse_rhs: terminal with regex metacharacters stored verbatim' => sub {
	# quotemeta is applied by _rule_to_regex, not by _parse_rhs.
	# _parse_rhs must store the raw value so _rule_to_regex can escape it.
	my $alts = Params::Validate::Strict::BNF::_parse_rhs('"a.b+c"');
	is($alts->[0][0]{value}, 'a.b+c', 'metacharacters stored as-is');
};

subtest 'BNF::_parse_rhs: pipe with whitespace around it splits correctly' => sub {
	# split /\s*\|\s*/ must strip whitespace so "a | b" and "a|b" are equivalent.
	my $alts_spaced  = Params::Validate::Strict::BNF::_parse_rhs('"x" | "y"');
	my $alts_nospace = Params::Validate::Strict::BNF::_parse_rhs('"x"|"y"');
	is(scalar @$alts_spaced,  2, 'spaced pipe produces two alternatives');
	is(scalar @$alts_nospace, 2, 'unspaced pipe produces two alternatives');
	is($alts_spaced->[0][0]{value},  $alts_nospace->[0][0]{value}, 'first values equal');
	is($alts_spaced->[1][0]{value},  $alts_nospace->[1][0]{value}, 'second values equal');
};

# ── _rule_to_regex ─────────────────────────────────────────────────────────────

# Helper: build a minimal parsed-rules hashref from a plain terminal string.
sub _rules_terminal {
	my ($name, $value) = @_;
	return { $name => [ [ { type => 'terminal', value => $value } ] ] };
}

subtest 'BNF::_rule_to_regex: returns a string' => sub {
	my $re = Params::Validate::Strict::BNF::_rule_to_regex(
		'<x>', _rules_terminal('<x>', 'hi'), {}
	);
	ok(!ref($re));
};

subtest 'BNF::_rule_to_regex: single alternative — no (?:...) grouping' => sub {
	# A single-alternative rule produces a bare fragment; grouping is wasted
	# overhead and makes the compiled regex harder to read when debugging.
	my $re = Params::Validate::Strict::BNF::_rule_to_regex(
		'<x>', _rules_terminal('<x>', 'hi'), {}
	);
	is($re, 'hi', 'single alternative: no wrapping group');
};

subtest 'BNF::_rule_to_regex: two alternatives wrapped in (?:...)' => sub {
	my $rules = {
		'<x>' => [
			[ { type => 'terminal', value => 'yes' } ],
			[ { type => 'terminal', value => 'no'  } ],
		],
	};
	my $re = Params::Validate::Strict::BNF::_rule_to_regex('<x>', $rules, {});
	is($re, '(?:yes|no)', 'two alternatives joined inside non-capturing group');
};

subtest 'BNF::_rule_to_regex: terminal with metacharacters escaped by quotemeta' => sub {
	my $re = Params::Validate::Strict::BNF::_rule_to_regex(
		'<x>', _rules_terminal('<x>', 'a.b+c'), {}
	);
	# quotemeta('a.b+c') = 'a\.b\+c'
	is($re, quotemeta('a.b+c'), 'metacharacters escaped');
};

subtest 'BNF::_rule_to_regex: empty terminal produces empty regex fragment' => sub {
	# Empty string in regex is zero-width — valid for epsilon productions.
	my $re = Params::Validate::Strict::BNF::_rule_to_regex(
		'<x>', _rules_terminal('<x>', ''), {}
	);
	is($re, '', 'empty terminal → empty fragment');
	is(length $re, 0, 'fragment has zero length');
};

subtest 'BNF::_rule_to_regex: nonterminal expands recursively inline' => sub {
	my $rules = {
		'<ab>' => [ [
			{ type => 'nonterminal', name => '<a>' },
			{ type => 'nonterminal', name => '<b>' },
		] ],
		'<a>'  => [ [ { type => 'terminal', value => 'a' } ] ],
		'<b>'  => [ [ { type => 'terminal', value => 'b' } ] ],
	};
	my $re = Params::Validate::Strict::BNF::_rule_to_regex('<ab>', $rules, {});
	is($re, 'ab', 'nonterminals expanded inline without grouping');
};

subtest 'BNF::_rule_to_regex: undefined rule croaks with rule name' => sub {
	throws_ok {
		Params::Validate::Strict::BNF::_rule_to_regex('<missing>', {}, {})
	} qr/undefined rule.*<missing>/i, 'undefined rule error includes the rule name';
};

subtest 'BNF::_rule_to_regex: recursive rule croaks with rule name' => sub {
	my $rules = {
		'<a>' => [ [ { type => 'nonterminal', name => '<a>' } ] ],
	};
	throws_ok {
		Params::Validate::Strict::BNF::_rule_to_regex('<a>', $rules, {})
	} qr/recursive rule.*<a>/i, 'recursive rule error includes the rule name';
};

subtest 'BNF::_rule_to_regex: $seen entry is local — sibling rule reuse ok' => sub {
	# After _rule_to_regex('<a>', ...) returns, '<b>' must no longer be in $seen,
	# so that '<b>' can also be referenced directly from the parent rule.
	# This tests that `local $seen->{$rule_name}` correctly unwinds on return.
	my $rules = {
		'<root>' => [ [
			{ type => 'nonterminal', name => '<a>' },
			{ type => 'nonterminal', name => '<b>' },	# second reference to <b>
		] ],
		'<a>'    => [ [ { type => 'nonterminal', name => '<b>' } ] ],	# first via <a>
		'<b>'    => [ [ { type => 'terminal',    value => 'x'  } ] ],
	};
	my $re;
	lives_ok {
		$re = Params::Validate::Strict::BNF::_rule_to_regex('<root>', $rules, {})
	} '<b> reachable from both <a> and directly (local scoping correct)';
	is($re, 'xx', 'both expansions of <b> each contribute "x"');
};

# ── bnf_to_matcher ────────────────────────────────────────────────────────────

subtest 'BNF::bnf_to_matcher: returns a coderef' => sub {
	my $m = bnf_to_matcher(['<x> ::= "hello"']);
	ok(ref($m) eq 'CODE');
};

subtest 'BNF::_parse_rhs: result data structure has no memory cycles' => sub {
	# Test::Memory::Cycle / Devel::Cycle cannot inspect compiled qr// objects,
	# so we test the intermediate data structures that feed into the closure
	# rather than the closure itself.
	my $alts = Params::Validate::Strict::BNF::_parse_rhs('"a" | <foo> | "b"');
	memory_cycle_ok($alts, '_parse_rhs result (nested arrayrefs/hashrefs) has no cycles');
};

subtest 'BNF::bnf_to_matcher: validate_strict called with correct schema' => sub {
	# White-box: verify argument validation delegates to validate_strict
	# with the schema that enforces type=>arrayref, min=>1.
	my @captured;
	my $mock = mock_scoped(
		'Params::Validate::Strict::BNF', 'validate_strict',
		# validate_strict is called with a single hashref in BNF.pm, so $_[0] is that ref.
		sub { push @captured, $_[0]; return {} }
	);
	# Grammar compilation will still run; the mock returns {} (no validation failure).
	eval { bnf_to_matcher(['<z> ::= "z"']) };
	is(scalar @captured, 1, 'validate_strict called exactly once');
	is($captured[0]{schema}{grammar_lines}{type}, 'arrayref', 'schema type is arrayref');
	is($captured[0]{schema}{grammar_lines}{min},  1,          'schema min is 1');
	diag("captured validate_strict call: ", explain(\@captured)) if $ENV{TEST_VERBOSE};
};

subtest 'BNF::bnf_to_matcher: grammar with no ::= lines croaks after input validation' => sub {
	# An arrayref with only non-rule lines passes validate_strict (it is non-empty),
	# but then @rule_order stays empty and the manual croak fires.
	throws_ok { bnf_to_matcher(['plain text with no rule definition']) }
		qr/no rules found/i, 'no-rule grammar croaks with "no rules found"';
};

subtest 'BNF::bnf_to_matcher: _parse_rhs called once per rule on cache miss' => sub {
	# Verify the compile path: each rule's RHS is parsed exactly once.
	# $orig is captured before mock_scoped replaces the symbol, so calling
	# $orig->(@_) inside the mock does not recurse back into the mock.
	my $orig       = \&Params::Validate::Strict::BNF::_parse_rhs;
	my $call_count = 0;
	my $mock = mock_scoped(
		'Params::Validate::Strict::BNF', '_parse_rhs',
		sub { $call_count++; $orig->(@_) }
	);
	bnf_to_matcher([
		'<p> ::= "p"',
		'<q> ::= "q"',
		'<root_unique_1> ::= <p> <q>',
	]);
	is($call_count, 3, '_parse_rhs called once for each of the 3 rules');
};

subtest 'BNF::bnf_to_matcher: cache hit — _parse_rhs not called again' => sub {
	# On a cache hit the compiled regex is returned immediately; no re-parsing.
	my @g = ('<cache_hit_sentinel> ::= "cached"');
	bnf_to_matcher(\@g);	# prime the cache

	my $orig  = \&Params::Validate::Strict::BNF::_parse_rhs;
	my $calls = 0;
	my $mock = mock_scoped(
		'Params::Validate::Strict::BNF', '_parse_rhs',
		sub { $calls++; $orig->(@_) }
	);
	bnf_to_matcher(\@g);
	is($calls, 0, '_parse_rhs not called on cache hit');
};

subtest 'BNF::bnf_to_matcher: same grammar content returns identical closure' => sub {
	# Content-addressed cache: equal grammar lines => same compiled closure.
	my @g = ('<same_content_test> ::= "equal"');
	my $m1 = bnf_to_matcher(\@g);
	my $m2 = bnf_to_matcher(\@g);
	is(refaddr($m1), refaddr($m2), 'same closure refaddr on second call');
};

subtest 'BNF::bnf_to_matcher: different grammar content returns distinct closures' => sub {
	my $m1 = bnf_to_matcher(['<d1> ::= "alpha"']);
	my $m2 = bnf_to_matcher(['<d2> ::= "beta"']);
	isnt(refaddr($m1), refaddr($m2), 'distinct grammars produce distinct closures');
};

subtest 'BNF::bnf_to_matcher: continuation line joined to preceding rule' => sub {
	# White-box: _parse_rhs should see the joined RHS, not the raw separate lines.
	my $orig     = \&Params::Validate::Strict::BNF::_parse_rhs;
	my @rhs_seen;
	my $mock = mock_scoped(
		'Params::Validate::Strict::BNF', '_parse_rhs',
		sub { push @rhs_seen, $_[0]; $orig->(@_) }
	);
	bnf_to_matcher([
		'<cont_test> ::= "a"',
		'"b"',			# continuation — no ::=
	]);
	is(scalar @rhs_seen, 1,         '_parse_rhs called once, not once per raw line');
	like($rhs_seen[0], qr/"a"/,     'first part present in joined RHS');
	like($rhs_seen[0], qr/"b"/,     'continuation part present in joined RHS');
};

subtest 'BNF::bnf_to_matcher: blank continuation lines ignored (whitespace-only)' => sub {
	# A line that contains only whitespace must not be appended to the RHS.
	my $orig     = \&Params::Validate::Strict::BNF::_parse_rhs;
	my @rhs_seen;
	my $mock = mock_scoped(
		'Params::Validate::Strict::BNF', '_parse_rhs',
		sub { push @rhs_seen, $_[0]; $orig->(@_) }
	);
	bnf_to_matcher([
		'<blank_cont> ::= "a"',
		'   ',			# whitespace-only — must be skipped
		'"b"',
	]);
	is(scalar @rhs_seen, 1, '_parse_rhs called once');
	like($rhs_seen[0], qr/"b"/, 'non-blank continuation still appended');
	unlike($rhs_seen[0], qr/   /, 'whitespace-only line not appended');
};

subtest 'BNF::bnf_to_matcher: _rule_to_regex called with start rule name' => sub {
	# The start rule is the first rule defined; _rule_to_regex must receive it.
	# $orig is captured first so the mock can delegate without calling itself.
	# Recursive nonterminal expansions also flow through the mock, so
	# $names_seen[0] is the first (outermost) call — the start rule.
	my $orig       = \&Params::Validate::Strict::BNF::_rule_to_regex;
	my @names_seen;
	my $mock = mock_scoped(
		'Params::Validate::Strict::BNF', '_rule_to_regex',
		sub { push @names_seen, $_[0]; $orig->(@_) }
	);
	bnf_to_matcher([
		'<start_rule_marker> ::= "s"',
		'<second_rule>       ::= "t"',
	]);
	is($names_seen[0], '<start_rule_marker>',
		'_rule_to_regex first called with the first-defined (start) rule');
};

done_testing;
