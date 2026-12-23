#!/usr/bin/env perl

use strict;
use warnings;

use Test::Most;
use Config;
use IPC::Open3 ();
use Test::Mockingbird;
use Test::Returns;
use Test::Memory::Cycle;
use Capture::Tiny qw(capture_stdout capture_merged);
use File::Temp qw(tempdir tempfile);
use File::Spec;
use File::Path qw(make_path);
use Cwd qw(getcwd);
use Carp qw(croak);
use JSON::MaybeXS qw(decode_json);
use PPI;
use Readonly;
use Scalar::Util qw(looks_like_number);

# CORE::GLOBAL::system overrides are resolved when the *calling* code is
# compiled, not dispatched dynamically -- a "local *CORE::GLOBAL::system"
# set at runtime inside a subtest has no effect on Mutator::run_tests(),
# because Mutator.pm is already compiled by the time that subtest runs.
# This override must therefore be installed in a BEGIN block before
# App::Test::Generator::Mutator is use'd below, with the actual mock
# behaviour supplied per-subtest via $REAL_SYSTEM_HOOK so the default
# (no active subtest) passes through to the real builtin.
our $REAL_SYSTEM_HOOK;
BEGIN {
	no warnings 'redefine';
	*CORE::GLOBAL::system = sub {
		return $REAL_SYSTEM_HOOK ? $REAL_SYSTEM_HOOK->(@_) : CORE::system(@_);
	};
}

# Allow access to private helpers via the package namespace
BEGIN {
	use_ok('App::Test::Generator');
	use_ok('App::Test::Generator::Mutator');
	use_ok('App::Test::Generator::Mutant');
	use_ok('App::Test::Generator::Exporter::YAML');
	use_ok('App::Test::Generator::Analyzer::Return');
	use_ok('App::Test::Generator::Analyzer::ReturnMeta');
	use_ok('App::Test::Generator::Analyzer::Complexity');
	use_ok('App::Test::Generator::Analyzer::SideEffect');
	use_ok('App::Test::Generator::Planner::Mock');
	use_ok('App::Test::Generator::Planner::Fixture');
	use_ok('App::Test::Generator::Planner::Grouping');
	use_ok('App::Test::Generator::Planner::Isolation');
	use_ok('App::Test::Generator::Planner');
	use_ok('App::Test::Generator::LCSAJ::Coverage');
	use_ok('App::Test::Generator::LCSAJ');
	use_ok('App::Test::Generator::Mutation::Base');
	use_ok('App::Test::Generator::Mutation::ConditionalInversion');
	use_ok('App::Test::Generator::Mutation::NumericBoundary');
	use_ok('App::Test::Generator::Mutation::ReturnUndef');
	use_ok('App::Test::Generator::Mutation::BooleanNegation');
	use_ok('App::Test::Generator::TestStrategy');
	use_ok('App::Test::Generator::Model::Method');
	use_ok('App::Test::Generator::Sample::Module');
	use_ok('Devel::App::Test::Generator::LCSAJ::Runtime');
	use_ok('App::Test::Generator::Emitter::Perl');
	use_ok('App::Test::Generator::Template');
	use_ok('App::Test::Generator::SchemaExtractor');
	use_ok('App::Test::Generator::BenchmarkGenerator');
	use_ok('App::Test::Generator::CoverageGuidedFuzzer');
	use_ok('App::Test::Generator::Provenance');
	use_ok('App::Test::Generator::Mutation::Feedback');
	use_ok('App::Test::Generator::PodExampleExtractor');
}

# --------------------------------------------------
# Constants used across multiple subtests to avoid
# magic literals and make intent clear
# --------------------------------------------------
Readonly my $EMPTY_STRING  => '';
Readonly my $UNDEF_LITERAL => 'undef';

# --------------------------------------------------
# Mirrors of the boundary constants private to
# App::Test::Generator::Sample::Module, so its
# boundary tests below avoid magic numbers without
# requiring the module to export its internals
# --------------------------------------------------
Readonly my $SAMPLE_MIN_EMAIL_LEN  => 5;
Readonly my $SAMPLE_MAX_EMAIL_LEN  => 254;
Readonly my $SAMPLE_MIN_BIRTH_YEAR => 1900;
Readonly my $SAMPLE_MIN_NAME_LEN   => 1;
Readonly my $SAMPLE_MAX_NAME_LEN   => 50;
Readonly my $SAMPLE_MIN_SCORE      => 0.0;
Readonly my $SAMPLE_MAX_SCORE      => 100.0;
Readonly my $SAMPLE_PASS_THRESHOLD => 60.0;

# ==================================================================
# perl_sq
# --------------------------------------------------
# White-box tests for the low-level single-quote
# string escaper used by perl_quote and q_wrap
# ==================================================================
subtest 'perl_sq' => sub {
	# Access the private function directly via the package namespace
	my $fn = \&App::Test::Generator::perl_sq;

	# Undef input returns empty string, not 'undef'
	is($fn->(undef), $EMPTY_STRING, 'undef returns empty string');

	# Plain ASCII string passes through unchanged
	is($fn->('hello'), 'hello', 'plain ASCII unchanged');

	# Apostrophe must be escaped so it does not break the surrounding
	# single-quoted string literal in the generated test
	is($fn->("it's"), "it\\'s", 'apostrophe escaped');

	# Backslash must be escaped first so later substitutions
	# do not double-escape already-escaped sequences
	is($fn->('a\\b'), 'a\\\\b', 'backslash escaped');

	# Control characters are converted to their two-char sequences
	is($fn->("a\nb"), 'a\\nb', 'newline escaped');
	is($fn->("a\rb"), 'a\\rb', 'carriage return escaped');
	is($fn->("a\tb"), 'a\\tb', 'tab escaped');
	is($fn->("a\fb"), 'a\\fb', 'form feed escaped');

	# NUL byte is converted to \0 for double-quoted context
	is($fn->("a\0b"), 'a\\0b', 'NUL byte escaped');

	# Both apostrophe and backslash in the same string
	is($fn->("a\\'b"), "a\\\\\\'b", 'backslash and apostrophe together');

	done_testing();
};

# ==================================================================
# perl_quote
# --------------------------------------------------
# Tests for the top-level value quoter that produces
# Perl source-code literals for any scalar type
# ==================================================================
subtest 'perl_quote' => sub {
	my $fn = \&App::Test::Generator::perl_quote;

	# Undef always produces the bare word 'undef'
	is($fn->(undef), $UNDEF_LITERAL, 'undef produces undef literal');

	# YAML boolean strings must round-trip to Perl boolean constants
	is($fn->('true'),  '!!1', 'true produces !!1');
	is($fn->('false'), '!!0', 'false produces !!0');

	# Integers are emitted unquoted for numeric comparison
	is($fn->(0),   '0',   'zero unquoted');
	is($fn->(42),  '42',  'positive integer unquoted');
	is($fn->(-1),  '-1',  'negative integer unquoted');

	# Floats are emitted unquoted
	is($fn->(3.14), '3.14', 'float unquoted');

	# Plain strings are single-quoted
	is($fn->('hello'), "'hello'", 'string single-quoted');

	# Strings containing apostrophes have them escaped
	is($fn->("it's"), "'it\\'s'", 'apostrophe in string escaped');

	# Arrayrefs are recursively quoted with brackets
	is($fn->([1, 2, 3]), '[ 1, 2, 3 ]', 'arrayref recursively quoted');

	# Nested arrayrefs recurse correctly
	is($fn->([1, [2, 3]]), '[ 1, [ 2, 3 ] ]', 'nested arrayref quoted');

	# Arrayref containing undef produces undef literal in the output
	is($fn->([undef, 1]), "[ $UNDEF_LITERAL, 1 ]", 'arrayref with undef element');

	# Regexp objects are rendered as qr{} with modifiers
	my $re = qr/foo/i;
	like($fn->($re), qr/qr\{foo\}i/, 'Regexp rendered as qr{}');

	# Regexp without modifiers has no trailing flags
	my $re2 = qr/bar/;
	like($fn->($re2), qr/qr\{bar\}/, 'Regexp without modifiers');

	done_testing();
};

# ==================================================================
# q_wrap
# --------------------------------------------------
# Tests for the string wrapper that chooses the most
# readable q{} delimiter form
# ==================================================================
subtest 'q_wrap' => sub {
	my $fn = \&App::Test::Generator::q_wrap;

	# Undef returns empty single-quoted string — q_wrap is a
	# string quoter, not a value serialiser, so undef means
	# no string value rather than the Perl literal 'undef'
	is($fn->(undef), "''", 'undef returns empty single-quoted string');

	# Plain string uses the preferred q{} bracket form
	is($fn->('hello'), 'q{hello}', 'plain string uses q{}');

	# String containing { forces a different bracket pair
	my $with_brace = 'a{b';
	unlike($fn->($with_brace), qr/^q\{/, 'string with { avoids q{}');

	# String containing all bracket pairs falls back to single chars
	my $all_brackets = '{([<>])}';
	my $result = $fn->($all_brackets);
	like($result, qr/^q./, 'all-bracket string still uses q form');

	# Empty string produces empty q form
	is($fn->($EMPTY_STRING), 'q{}', 'empty string produces q{}');

	# String with apostrophe — q_wrap avoids needing to escape it
	# by choosing a delimiter that is not an apostrophe
	my $apos = "it's";
	my $wrapped = $fn->($apos);
	unlike($wrapped, qr/\\'/, 'apostrophe not escaped in q_wrap output');

	done_testing();
};

# ==================================================================
# render_fallback
# --------------------------------------------------
# Tests for the Data::Dumper-based catch-all renderer
# ==================================================================
subtest 'render_fallback' => sub {
	my $fn = \&App::Test::Generator::render_fallback;

	# Undef produces the literal string 'undef'
	is($fn->(undef), $UNDEF_LITERAL, 'undef produces undef literal');

	# Integer scalars pass through Dumper in terse mode
	my $scalar_result = $fn->(42);
	is($scalar_result, '42', 'integer scalar');

	# Hashrefs are rendered as Perl hash literals with braces
	my $hash_result = $fn->({ a => 1 });
	like($hash_result, qr/\{/, 'hashref renders with braces');
	like($hash_result, qr/'a'/, 'hashref key present');

	# No trailing newline — Dumper adds one and we strip it
	unlike($fn->({ a => 1 }), qr/\n$/, 'no trailing newline');

	# Arrayrefs render with square brackets
	my $arr_result = $fn->([1, 2]);
	like($arr_result, qr/\[/, 'arrayref renders with brackets');

	done_testing();
};

# ==================================================================
# render_args_hash
# --------------------------------------------------
# Tests for the flat hashref renderer used for output
# specs and constructor argument lists
# ==================================================================
subtest 'render_args_hash' => sub {
	my $fn = \&App::Test::Generator::render_args_hash;

	# Undef input returns empty string
	is($fn->(undef), $EMPTY_STRING, 'undef returns empty string');

	# Non-hash input returns empty string
	is($fn->([1, 2]), $EMPTY_STRING, 'arrayref returns empty string');

	# Empty hash returns empty string
	is($fn->({}), $EMPTY_STRING, 'empty hash returns empty string');

	# Single key-value pair is rendered correctly
	my $result = $fn->({ type => 'string' });
	like($result, qr/'type'\s*=>\s*'string'/, 'single key rendered');

	# Multiple keys are sorted alphabetically for deterministic output
	my $multi = $fn->({ b => 2, a => 1 });
	my $a_pos = index($multi, "'a'");
	my $b_pos = index($multi, "'b'");
	ok($a_pos < $b_pos, 'keys sorted alphabetically');

	# Numeric values are rendered unquoted
	my $num = $fn->({ min => 1, max => 10 });
	like($num, qr/'min'\s*=>\s*1\b/, 'numeric value unquoted');

	# Regexp value is rendered as qr{} not a raw string
	my $re_result = $fn->({ matches => qr/foo/ });
	like($re_result, qr/qr\{foo\}/, 'Regexp rendered as qr{}');

	done_testing();
};

# ==================================================================
# render_hash
# --------------------------------------------------
# Tests for the two-level hash renderer used for
# the %input specification in generated tests.
# Note: render_hash emits unquoted sub-keys (type =>)
# because it delegates sub-key rendering to
# render_args_hash which does not quote key names.
# ==================================================================
subtest 'render_hash' => sub {
	my $fn = \&App::Test::Generator::render_hash;

	# Undef and non-hash inputs return empty string
	is($fn->(undef), $EMPTY_STRING, 'undef returns empty string');
	is($fn->(42),    $EMPTY_STRING, 'scalar returns empty string');
	is($fn->({}),    $EMPTY_STRING, 'empty hash returns empty string');

	# Standard two-level hash renders the top-level key quoted
	# but sub-keys are rendered unquoted by render_args_hash
	my $result = $fn->({ name => { type => 'string', optional => 0 } });
	like($result, qr/'name'\s*=>\s*\{/, 'top-level key rendered quoted');
	like($result, qr/type\s*=>\s*'string'/, 'sub-key type rendered unquoted');
	like($result, qr/optional\s*=>\s*0/, 'sub-key optional rendered unquoted');

	# Scalar type shorthand is expanded to a full spec hashref
	# so it renders as a proper { type => '...' } block
	my $shorthand = $fn->({ arg => 'string' });
	like($shorthand, qr/'arg'\s*=>\s*\{/, 'shorthand expanded to hashref');
	like($shorthand, qr/type\s*=>\s*'string'/, 'shorthand type present unquoted');

	# matches pattern is compiled to Regexp before rendering
	# so it appears as qr{} not a raw string in the output
	my $re_result = $fn->({ field => { type => 'string', matches => 'foo' } });
	like($re_result, qr/qr\{/, 'matches compiled to qr{}');

	# Unknown type shorthand produces a warning, not a croak
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	$fn->({ x => 'not_a_type' });
	ok(@warnings, 'unknown type shorthand produces warning');

	done_testing();
};

# ==================================================================
# render_arrayref_map
# --------------------------------------------------
# Tests for the hash-of-arrayrefs renderer used for
# edge_cases and type_edge_cases.
# Note: undef returns '()' but an empty hash returns ''
# — these are distinct cases with different semantics.
# ==================================================================
subtest 'render_arrayref_map' => sub {
	my $fn = \&App::Test::Generator::render_arrayref_map;

	# Undef returns '()' so the generated test gets a valid
	# empty hash literal rather than a syntax error
	is($fn->(undef), '()', 'undef returns ()');

	# Empty hash returns empty string — distinct from the undef case
	is($fn->({}), $EMPTY_STRING, 'empty hash returns empty string');

	# Standard case renders the key with its arrayref correctly
	my $result = $fn->({ name => ['', 'x' x 10] });
	like($result, qr/'name'\s*=>\s*\[/, 'key rendered with arrayref');
	like($result, qr/''/, 'empty string element rendered');

	# Non-arrayref values are silently skipped
	my $mixed = $fn->({ arr => [1, 2], scalar => 'foo' });
	like($mixed,   qr/'arr'/,    'arrayref value included');
	unlike($mixed, qr/'scalar'/, 'scalar value skipped');

	# Keys are sorted alphabetically for deterministic output
	my $sorted = $fn->({ b => [2], a => [1] });
	ok(index($sorted, "'a'") < index($sorted, "'b'"), 'keys sorted');

	done_testing();
};

# ==================================================================
# _valid_type
# --------------------------------------------------
# Tests for the type string validator
# ==================================================================
subtest '_valid_type' => sub {
	my $fn = \&App::Test::Generator::_valid_type;

	# Undef is never a valid type
	ok(!$fn->(undef), 'undef is not valid');

	# All documented base types must be accepted
	for my $type (qw(string boolean integer number float hashref arrayref object)) {
		ok($fn->($type), "$type is valid");
	}

	# Short aliases must be accepted for compatibility with external
	# tools that use the shorter forms
	ok($fn->('int'),  'int alias accepted');
	ok($fn->('bool'), 'bool alias accepted');

	# Unknown and non-type strings are rejected
	ok(!$fn->('scalar'),      'scalar rejected');
	ok(!$fn->('coderef'),     'coderef rejected');
	ok(!$fn->('unknown'),     'unknown type rejected');
	ok(!$fn->($EMPTY_STRING), 'empty string rejected');

	done_testing();
};

# ==================================================================
# _has_positions
# --------------------------------------------------
# Tests for the positional argument detector
# ==================================================================
subtest '_has_positions' => sub {
	my $fn = \&App::Test::Generator::_has_positions;

	# Undef and non-hash inputs return 0 without throwing
	is($fn->(undef), 0, 'undef returns 0');
	is($fn->(42),    0, 'scalar returns 0');
	is($fn->({}),    0, 'empty hash returns 0');

	# Hash with no position keys returns 0
	my $no_pos = { a => { type => 'string' } };
	is($fn->($no_pos), 0, 'no position keys returns 0');

	# Hash with a position key returns 1
	my $with_pos = { a => { type => 'string', position => 0 } };
	is($fn->($with_pos), 1, 'position key found returns 1');

	# Mixed hash — any single position key is enough to return 1
	my $mixed = {
		a => { type => 'string',  position => 0 },
		b => { type => 'integer' },
	};
	is($fn->($mixed), 1, 'mixed: any position key returns 1');

	# Scalar spec values (shorthand) cannot carry positions
	my $scalar_spec = { a => 'string' };
	is($fn->($scalar_spec), 0, 'scalar spec has no position');

	done_testing();
};

# ==================================================================
# _load_schema_section
# --------------------------------------------------
# Tests for the safe section extractor
# ==================================================================
subtest '_load_schema_section' => sub {
	my $fn = \&App::Test::Generator::_load_schema_section;

	# Missing section returns empty hashref as the safe default
	my $schema = {};
	is_deeply($fn->($schema, 'input', 'test.yml'), {}, 'missing section returns {}');

	# Present hashref section is returned directly without copying
	my $input = { name => { type => 'string' } };
	$schema = { input => $input };
	is_deeply($fn->($schema, 'input', 'test.yml'), $input, 'hashref section returned');

	# The string 'undef' in a section means the same as absent
	$schema = { output => 'undef' };
	is_deeply($fn->($schema, 'output', 'test.yml'), {}, "'undef' string treated as absent");

	# Wrong type croaks with a message mentioning the section name
	$schema = { input => 'not_a_hash' };
	throws_ok {
		$fn->($schema, 'input', 'test.yml')
	} qr/should be a hash/, 'wrong type croaks';

	done_testing();
};

# ==================================================================
# _is_numeric_transform and _is_string_transform
# --------------------------------------------------
# Tests for the output type classifiers used by
# _detect_transform_properties
# ==================================================================
subtest '_is_numeric_transform' => sub {
	my $fn = \&App::Test::Generator::_is_numeric_transform;

	# All three numeric type strings must be detected
	for my $type (qw(number integer float)) {
		ok($fn->({}, { type => $type }), "$type output detected as numeric");
	}

	# Non-numeric types return 0
	ok(!$fn->({}, { type => 'string' }),  'string not numeric');
	ok(!$fn->({}, { type => 'boolean' }), 'boolean not numeric');
	ok(!$fn->({}, {}),                    'missing type not numeric');
	ok(!$fn->({}, undef),                 'undef output spec not numeric');

	done_testing();
};

subtest '_is_string_transform' => sub {
	my $fn = \&App::Test::Generator::_is_string_transform;

	# Only the string 'string' is detected as a string transform
	ok($fn->({}, { type => 'string' }),   'string output detected');
	ok(!$fn->({}, { type => 'integer' }), 'integer not string');
	ok(!$fn->({}, {}),                    'missing type not string');
	ok(!$fn->({}, undef),                 'undef output not string');

	done_testing();
};

# ==================================================================
# _get_dominant_type
# --------------------------------------------------
# Tests for the type extractor used by _same_type
# and _detect_transform_properties
# ==================================================================
subtest '_get_dominant_type' => sub {
	my $fn = \&App::Test::Generator::_get_dominant_type;

	# Undef and empty hash both return the default type 'string'
	is($fn->(undef), 'string', 'undef returns default string');
	is($fn->({}),    'string', 'empty hash returns default string');

	# Flat output spec with an explicit type returns it directly
	is($fn->({ type => 'integer' }), 'integer', 'flat spec type returned');

	# Multi-field input spec returns the type of the first field found
	my $multi = { a => { type => 'number' } };
	is($fn->($multi), 'number', 'multi-field spec returns first field type');

	# Fields without a type key are skipped; falls through to a typed field
	my $mixed = {
		a => { optional => 1 },
		b => { type => 'boolean' },
	};
	is($fn->($mixed), 'boolean', 'field without type skipped');

	done_testing();
};

# ==================================================================
# _same_type
# ==================================================================
subtest '_same_type' => sub {
	my $fn = \&App::Test::Generator::_same_type;

	# Identical types always match
	ok($fn->({ type => 'string' }, { type => 'string' }), 'same type matches');

	# Different types never match
	ok(!$fn->({ type => 'string' }, { type => 'integer' }), 'different types do not match');

	# Both undef default to string via _get_dominant_type so they match
	ok($fn->(undef, undef), 'both undef match via default');

	# Multi-field input matched against flat output
	my $input = { a => { type => 'number' } };
	ok($fn->($input, { type => 'number' }), 'multi-field input matches flat output');

	done_testing();
};

# ==================================================================
# _normalize_config
# --------------------------------------------------
# Tests for the config boolean normaliser
# ==================================================================
subtest '_normalize_config' => sub {
	my $fn = \&App::Test::Generator::_normalize_config;

	# Absent boolean fields must all default to 1 (enabled) so that
	# test generation is maximally thorough unless explicitly disabled
	my %config;
	$fn->(\%config);
	# The canonical set is now a lexical hash — test via _normalize_config behaviour
	for my $field (qw(test_nuls test_undef test_empty test_non_ascii dedup close_stdin test_security)) {
		next if $field eq 'properties';
		next if $field eq 'timeout';	# numeric — absence means use generated-test default, not 1
		is($config{$field}, 1, "$field defaults to 1 when absent");
	}
	is($config{timeout}, undef, 'timeout left undef when absent (numeric, not boolean)');

	# Common string boolean representations are normalised to integers
	my %bool_config = (
		test_nuls  => 'yes',
		test_undef => 'no',
		test_empty => 'true',
	);
	$fn->(\%bool_config);
	is($bool_config{test_nuls},  1, "'yes' normalised to 1");
	is($bool_config{test_undef}, 0, "'no' normalised to 0");
	is($bool_config{test_empty}, 1, "'true' normalised to 1");

	# Properties field is always a hashref after normalisation
	my %no_props;
	$fn->(\%no_props);
	is(ref($no_props{properties}), 'HASH', 'properties always a hashref');
	is($no_props{properties}{enable}, 0, 'properties defaults to disabled');

	# An existing properties hashref is preserved untouched
	my %with_props = (properties => { enable => 1, trials => 500 });
	$fn->(\%with_props);
	is($with_props{properties}{enable}, 1, 'existing properties enable preserved');
	is($with_props{properties}{trials}, 500, 'existing properties trials preserved');

	done_testing();
};

# ==================================================================
# _validate_config
# --------------------------------------------------
# Tests for the top-level schema validator.
# Warnings from 'neither input nor output defined' are
# suppressed in tests that are only checking for lives/dies
# on structural issues unrelated to warning behaviour.
# ==================================================================
subtest '_validate_config' => sub {
	my $fn = \&App::Test::Generator::_validate_config;

	# Missing both module and function croaks with a clear message
	throws_ok {
		$fn->({})
	} qr/At least one of function and module/, 'missing module and function croaks';

	# Function alone is sufficient — suppress the no-input/output warning
	# since we are testing structural validation not warning behaviour here
	lives_ok {
		local $SIG{__WARN__} = sub {};
		$fn->({ function => 'foo' })
	} 'function alone is sufficient';

	# Module alone is sufficient — same warning suppression as above
	lives_ok {
		local $SIG{__WARN__} = sub {};
		$fn->({ module => 'Foo' })
	} 'module alone is sufficient';

	# Invalid input type string croaks with a clear message
	throws_ok {
		local $SIG{__WARN__} = sub {};
		$fn->({ function => 'foo', input => 'not_undef' })
	} qr/Invalid input specification/, 'invalid input type croaks';

	# The string 'undef' for input is accepted and the key is removed
	my $schema = { function => 'foo', input => 'undef' };
	lives_ok {
		local $SIG{__WARN__} = sub {};
		$fn->($schema)
	} "'undef' input accepted";
	ok(!exists($schema->{input}), "input key removed when set to 'undef'");

	# Unknown config key croaks naming the bad key
	throws_ok {
		$fn->({ function => 'foo', config => { unknown_key => 1 } })
	} qr/unknown config setting/, 'unknown config key croaks';

	# Neither input nor output defined generates a warning not a croak
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	lives_ok {
		$fn->({ function => 'foo' })
	} 'missing input and output lives';
	ok(@warnings, 'missing input and output warns');

	done_testing();
};

# ==================================================================
# _validate_input_positions
# ==================================================================
subtest '_validate_input_positions' => sub {
	my $fn = \&App::Test::Generator::_validate_input_positions;

	# No positions at all is always valid
	lives_ok {
		$fn->({ input => { a => { type => 'string' } } })
	} 'no positions is valid';

	# Contiguous positions starting at 0 are valid
	lives_ok {
		$fn->({
			input => {
				a => { type => 'string', position => 0 },
				b => { type => 'string', position => 1 },
			}
		})
	} 'valid contiguous positions';

	# A parameter after the positional arguments is a named option, and
	# says so with named: 1 (sub f { my ($x, %opts) = @_ }).
	lives_ok {
		$fn->({
			input => {
				a => { type => 'string', position => 0 },
				b => { type => 'string', named   => 1 },
			}
		})
	} 'a trailing named option lives';

	# Duplicate position numbers always croak
	throws_ok {
		$fn->({
			input => {
				a => { type => 'string', position => 0 },
				b => { type => 'string', position => 0 },
			}
		})
	} qr/Duplicate position/, 'duplicate positions croak';

	# A parameter with neither a position nor named: 1 is a forgotten one —
	# calling it by name would test nothing.
	throws_ok {
		$fn->({
			input => {
				a => { type => 'string', position => 0 },
				b => { type => 'string' },
			}
		})
	} qr/missing position/, 'partial positions croak';

	# A gap in the position sequence warns but does not croak
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	lives_ok {
		$fn->({
			input => {
				a => { type => 'string', position => 0 },
				b => { type => 'string', position => 2 },
			}
		})
	} 'position gap lives';
	ok(@warnings, 'position gap warns');

	done_testing();
};

# ==================================================================
# _validate_input_semantics
# ==================================================================
subtest '_validate_input_semantics' => sub {
	my $fn = \&App::Test::Generator::_validate_input_semantics;

	# A known semantic type passes without any warnings
	lives_ok {
		$fn->({ input => { email => { type => 'string', semantic => 'email' } } })
	} 'known semantic type lives';

	# An unknown semantic type warns but does not croak
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	lives_ok {
		$fn->({ input => { x => { type => 'string', semantic => 'nonsense' } } })
	} 'unknown semantic lives';
	ok(@warnings, 'unknown semantic warns');

	# Having both enum and memberof on the same param always croaks
	throws_ok {
		$fn->({
			input => {
				x => { type => 'string', enum => ['a'], memberof => ['a'] }
			}
		})
	} qr/both enum and memberof/, 'enum and memberof together croaks';

	# memberof value must be an arrayref not a plain scalar
	throws_ok {
		$fn->({
			input => {
				x => { type => 'string', memberof => 'not_array' }
			}
		})
	} qr/must be an arrayref/, 'non-arrayref memberof croaks';

	done_testing();
};

# ==================================================================
# _detect_transform_properties
# --------------------------------------------------
# Tests for the automatic property detection logic
# ==================================================================
subtest '_detect_transform_properties' => sub {
	my $fn = \&App::Test::Generator::_detect_transform_properties;

	# Undef input spec always returns an empty list
	my @props = $fn->('test', undef, {});
	is(scalar @props, 0, 'undef input returns empty list');

	# The YAML string 'undef' as input also returns empty list
	@props = $fn->('test', 'undef', {});
	is(scalar @props, 0, "'undef' input returns empty list");

	# Numeric output with min generates a min_constraint property
	@props = $fn->('test', { a => { type => 'number' } }, { type => 'number', min => 0 });
	my %by_name = map { $_->{name} => $_ } @props;
	ok(exists $by_name{min_constraint}, 'min generates min_constraint');
	like($by_name{min_constraint}{code}, qr/>=\s*0/, 'min_constraint code checks >= 0');

	# Numeric output with max generates a max_constraint property
	@props = $fn->('test', { a => { type => 'number' } }, { type => 'number', max => 100 });
	%by_name = map { $_->{name} => $_ } @props;
	ok(exists $by_name{max_constraint}, 'max generates max_constraint');

	# A transform named 'positive' gets a non_negative property added
	@props = $fn->('positive', { a => { type => 'number' } }, { type => 'number' });
	%by_name = map { $_->{name} => $_ } @props;
	ok(exists $by_name{non_negative}, 'positive transform gets non_negative property');

	# An exact value in output generates an exact_value property
	@props = $fn->('test', { a => { type => 'string' } }, { type => 'string', value => 'foo' });
	%by_name = map { $_->{name} => $_ } @props;
	ok(exists $by_name{exact_value}, 'output value generates exact_value property');
	like($by_name{exact_value}{code}, qr/'foo'/, 'exact_value code contains expected value');

	# All non-undef outputs get a defined property
	@props = $fn->('test', { a => { type => 'string' } }, { type => 'string' });
	%by_name = map { $_->{name} => $_ } @props;
	ok(exists $by_name{defined}, 'non-undef output gets defined property');

	# Output type explicitly set to undef must not get a defined property
	@props = $fn->('test', { a => { type => 'string' } }, { type => 'undef' });
	%by_name = map { $_->{name} => $_ } @props;
	ok(!exists $by_name{defined}, 'undef output type gets no defined property');

	# String output with min length generates a min_length property
	@props = $fn->('test', { a => { type => 'string' } }, { type => 'string', min => 3 });
	%by_name = map { $_->{name} => $_ } @props;
	ok(exists $by_name{min_length}, 'string min generates min_length');

	# Same numeric type in and out generates a numeric_type property
	@props = $fn->('test', { a => { type => 'integer' } }, { type => 'integer' });
	%by_name = map { $_->{name} => $_ } @props;
	ok(exists $by_name{numeric_type}, 'same numeric type generates numeric_type property');

	done_testing();
};

# ==================================================================
# _schema_to_lectrotest_generator
# --------------------------------------------------
# Tests for the LectroTest generator string builder
# ==================================================================
subtest '_schema_to_lectrotest_generator' => sub {
	my $fn = \&App::Test::Generator::_schema_to_lectrotest_generator;

	# Undef spec returns undef without throwing
	is($fn->('x', undef), undef, 'undef spec returns undef');

	# Non-hashref spec returns undef without throwing
	is($fn->('x', 'string'), undef, 'non-hashref spec returns undef');

	# Unconstrained integer uses the built-in Int generator
	my $result = $fn->('n', { type => 'integer' });
	like($result, qr/n\s*<-\s*Int\b/, 'unconstrained integer uses Int');

	# Integer with both min and max uses a range expression
	$result = $fn->('n', { type => 'integer', min => 1, max => 10 });
	like($result, qr/n\s*<-/, 'integer with range has generator');
	like($result, qr/1\s*\+/, 'min appears in integer generator');

	# Unconstrained float uses the Float generator
	$result = $fn->('x', { type => 'float' });
	like($result, qr/x\s*<-\s*Float/, 'unconstrained float uses Float');

	# Unconstrained string uses the String generator
	$result = $fn->('s', { type => 'string' });
	like($result, qr/s\s*<-\s*String/, 'string uses String generator');

	# String with a matches pattern uses Data::Random::String::Matches
	$result = $fn->('s', { type => 'string', matches => 'foo' });
	like($result, qr/Matches/, 'string with matches uses Matches generator');

	# Boolean type uses the Bool generator
	$result = $fn->('b', { type => 'boolean' });
	like($result, qr/b\s*<-\s*Bool/, 'boolean uses Bool generator');

	# Arrayref type uses the List generator
	$result = $fn->('a', { type => 'arrayref' });
	like($result, qr/a\s*<-\s*List/, 'arrayref uses List generator');

	# Semantic type overrides the plain String generator
	$result = $fn->('e', { type => 'string', semantic => 'email' });
	like($result, qr/e\s*<-/, 'semantic type has a generator');
	unlike($result, qr/<-\s*String/, 'semantic type does not use plain String');

	# An invalid numeric range returns undef and emits a warning
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	is($fn->('n', { type => 'float', min => 10, max => 5 }), undef, 'invalid range returns undef');
	ok(@warnings, 'invalid range warns');

	done_testing();
};

# ==================================================================
# _get_semantic_generators
# --------------------------------------------------
# Tests that all documented semantic types are present
# and each entry is structurally valid
# ==================================================================
subtest '_get_semantic_generators' => sub {
	my $fn = \&App::Test::Generator::_get_semantic_generators;
	my $generators = $fn->();

	# Must return a hashref
	is(ref($generators), 'HASH', 'returns hashref');

	# Every documented semantic type must be present
	my @expected = qw(
		email url uuid phone_us phone_e164 ipv4 ipv6
		username slug hex_color iso_date iso_datetime
		semver jwt json base64 md5 sha256 unix_timestamp bytes
	);
	for my $type (@expected) {
		ok(exists $generators->{$type}, "$type generator present");
	}

	# Each generator entry must have both code and description keys
	for my $type (sort keys %{$generators}) {
		my $gen = $generators->{$type};
		ok(exists $gen->{code},        "$type has code key");
		ok(exists $gen->{description}, "$type has description key");
		like($gen->{code}, qr/Gen\s*\{/, "$type code contains Gen block");
		ok(length($gen->{description}) > 0, "$type description is non-empty");
	}

	done_testing();
};

# ==================================================================
# _get_builtin_properties
# --------------------------------------------------
# Tests that all documented builtin properties are
# present and each entry is structurally valid
# ==================================================================
subtest '_get_builtin_properties' => sub {
	my $fn = \&App::Test::Generator::_get_builtin_properties;
	my $props = $fn->();

	# Must return a hashref
	is(ref($props), 'HASH', 'returns hashref');

	# Every documented builtin property must be present
	my @expected = qw(
		idempotent non_negative positive non_empty
		length_preserved uppercase lowercase trimmed
		sorted_ascending sorted_descending unique_elements
		preserves_keys
	);
	for my $name (@expected) {
		ok(exists $props->{$name}, "$name property present");
	}

	# monotonic_increasing must be absent — it was intentionally removed
	# because a correct single-call implementation is not possible
	ok(!exists $props->{monotonic_increasing}, 'monotonic_increasing absent');

	# Each property must have all three required structural keys
	for my $name (sort keys %{$props}) {
		my $prop = $props->{$name};
		ok(exists $prop->{description},   "$name has description");
		ok(exists $prop->{code_template}, "$name has code_template");
		ok(exists $prop->{applicable_to}, "$name has applicable_to");
		is(ref($prop->{code_template}), 'CODE',  "$name code_template is a coderef");
		is(ref($prop->{applicable_to}), 'ARRAY', "$name applicable_to is arrayref");
	}

	# Every code_template must produce a non-empty string when invoked
	for my $name (sort keys %{$props}) {
		my $code = $props->{$name}{code_template}->('func', '$func($x)', ['x']);
		ok(defined $code && length $code, "$name code_template produces non-empty string");
	}

	done_testing();
};

# ==================================================================
# _render_properties
# --------------------------------------------------
# Tests for the LectroTest property code renderer
# ==================================================================
subtest '_render_properties' => sub {
	my $fn = \&App::Test::Generator::_render_properties;

	# Undef returns empty string — no property block to emit
	is($fn->(undef), $EMPTY_STRING, 'undef returns empty string');

	# Non-arrayref returns empty string
	is($fn->({}), $EMPTY_STRING, 'hashref returns empty string');

	# Empty arrayref returns empty string
	is($fn->([]), $EMPTY_STRING, 'empty arrayref returns empty string');

	# A single property renders a complete Property block
	my $props = [{
		name            => 'my_prop',
		generator_spec  => '$x <- Int',
		call_code       => 'abs($x)',
		property_checks => '$result >= 0',
		should_die      => 0,
		should_warn     => 0,
		trials          => 100,
	}];
	my $code = $fn->($props);

	# The LectroTest compat layer must be loaded in the output
	like($code, qr/Test::LectroTest::Compat/, 'loads LectroTest');

	# Must define a Property block
	like($code, qr/Property\s*\{/, 'emits Property block');

	# Generator spec must appear inside ##[ ]## markers
	like($code, qr/##\[.*\$x <- Int.*\]##/s, 'generator spec in markers');

	# Property checks must appear in the generated code
	like($code, qr/\$result >= 0/, 'property checks present');

	# Trial count must be emitted with the property
	like($code, qr/trials\s*=>\s*100/, 'trial count emitted');

	# should_die property checks $died not property_checks
	my $die_props = [{
		name            => 'die_prop',
		generator_spec  => '$x <- Int',
		call_code       => 'dangerous($x)',
		property_checks => '',
		should_die      => 1,
		should_warn     => 0,
		trials          => 50,
	}];
	my $die_code = $fn->($die_props);
	like($die_code, qr/\$died/, 'should_die uses $died check');

	done_testing();
};

# ==================================================================
# _load_schema (integration — requires a real temp file)
# --------------------------------------------------
# Tests for the schema file loader
# ==================================================================
subtest '_load_schema' => sub {
	my $fn = \&App::Test::Generator::_load_schema;

	# Undef file path croaks with a Usage message
	throws_ok { $fn->(undef) } qr/Usage/, 'undef path croaks';

	# Empty file path croaks before touching the filesystem
	throws_ok { $fn->($EMPTY_STRING) } qr/empty filename/, 'empty path croaks';

	# Non-existent file path croaks with a filesystem error
	throws_ok { $fn->('/no/such/file.yml') } qr/./, 'missing file croaks';

	# A valid YAML file loads successfully and returns a hashref
	my ($fh, $tmpfile) = tempfile(SUFFIX => '.yml', UNLINK => 1);
	print {$fh} "function: test\nmodule: Foo\n";
	close $fh;

	my $schema = $fn->($tmpfile);
	is(ref($schema), 'HASH', 'valid YAML returns hashref');
	is($schema->{function}, 'test', 'function key loaded correctly');
	is($schema->{module},   'Foo',  'module key loaded correctly');

	# The _source key must be injected with the originating file path
	ok(exists $schema->{_source}, '_source key injected');
	is($schema->{_source}, $tmpfile, '_source contains the file path');

	done_testing();
};

# ==================================================================
# generate (smoke tests)
# --------------------------------------------------
# End-to-end tests verifying that generate() produces
# a file that compiles and contains expected markers
# ==================================================================
subtest 'generate smoke' => sub {
	my $dir = tempdir(CLEANUP => 1);

	# Write a minimal valid schema to a temp file
	my ($schema_fh, $schema_file) = tempfile(
		DIR    => $dir,
		SUFFIX => '.yml',
		UNLINK => 1,
	);
	print {$schema_fh} <<'YAML';
function: test_func
module: builtin

input:
  type: string

output:
  type: string
YAML
	close $schema_fh;

	# Generate the test file and confirm it is non-empty
	my ($out_fh, $out_file) = tempfile(
		DIR    => $dir,
		SUFFIX => '.t',
		UNLINK => 1,
	);
	close $out_fh;

	lives_ok {
		App::Test::Generator->generate($schema_file, $out_file)
	} 'generate() lives for valid schema';

	ok(-s $out_file, 'output file is non-empty');

	# The generated file must compile cleanly under the current perl
	my $result = system($^X, '-c', $out_file);
	is($result, 0, 'generated file compiles');

	# Check for essential structural markers in the generated output
	open my $fh, '<', $out_file or die $!;
	my $content = do { local $/; <$fh> };
	close $fh;
	like($content, qr/diag\(/,       'generated file has diag line');
	like($content, qr/test_func/,    'function name present in output');
	like($content, qr/done_testing/, 'done_testing present in output');

	done_testing();
};

subtest 'generate croaks for missing schema file' => sub {
	# A non-existent schema file must croak rather than silently
	# producing empty or broken output
	throws_ok {
		App::Test::Generator->generate('/no/such/schema.yml', '/tmp/out.t')
	} qr/./, 'missing schema file croaks';

	done_testing();
};

subtest 'generate with schema hashref' => sub {
	# The modern API accepts a pre-parsed schema hashref directly,
	# bypassing file I/O entirely
	my $dir = tempdir(CLEANUP => 1);
	my ($fh, $outfile) = tempfile(DIR => $dir, SUFFIX => '.t', UNLINK => 1);
	close $fh;

	# Use named parameters with explicit position keys — the
	# validator checks position keys before treating the input
	# as positional, so both keys must be present together
	my $schema = {
		function => 'abs',
		module   => 'builtin',
		input    => {
			number => { type => 'number', position => 0 },
		},
		output   => { type => 'number', min => 0 },
	};

	lives_ok {
		App::Test::Generator->generate(schema => $schema, output_file => $outfile)
	} 'generate() with schema hashref lives';

	ok(-s $outfile, 'output file non-empty for hashref schema');

	done_testing();
};

subtest 'generate compares a numeric accessor numerically' => sub {
	# A numeric scalar has no single string form: one and the same integer can
	# stringify as "5967331536404480" or as "5.96733153640448e+15", so a getset
	# round trip on an integer has to compare with ==. CGI::Info::status
	# returned exactly what it was given and its harness still failed about
	# once in forty runs.
	my $dir = tempdir(CLEANUP => 1);

	my ($fh, $outfile) = tempfile(DIR => $dir, SUFFIX => '.t', UNLINK => 1);
	close $fh;

	my $numeric = {
		function => 'status',
		module   => 'CGI::Info',
		new      => {},
		accessor => { property => 'status', type => 'getset' },
		input    => { status => { type => 'integer', position => 0, optional => 1 } },
		output   => { type => 'integer' },
	};

	lives_ok {
		App::Test::Generator->generate(schema => $numeric, output_file => $outfile)
	} 'generate() lives for a numeric accessor';

	open my $rfh, '<', $outfile or die $!;
	my $content = do { local $/; <$rfh> };
	close $rfh;

	like($content,
		qr/cmp_ok\(\$result, '==', \$alist\[0\], 'getset function returns what was put in'\)/,
		'numeric accessor round trip compares with ==');
	like($content, qr/ok\(\$obj->status\(\) == \$result, 'test getset accessor'\)/,
		'getter is compared with ==');
	unlike($content,
		qr/cmp_ok\(\$result, 'eq', \$alist\[0\], 'getset function returns what was put in'\)/,
		'numeric accessor does not compare with eq');

	# A string accessor keeps eq: for strings, identity is the contract
	my ($sfh, $soutfile) = tempfile(DIR => $dir, SUFFIX => '.t', UNLINK => 1);
	close $sfh;

	lives_ok {
		App::Test::Generator->generate(schema => {
			function => 'nickname',
			module   => 'CGI::Info',
			new      => {},
			accessor => { property => 'nickname', type => 'getset' },
			input    => { nickname => { type => 'string', position => 0, optional => 1 } },
			output   => { type => 'string' },
		}, output_file => $soutfile)
	} 'generate() lives for a string accessor';

	open my $srfh, '<', $soutfile or die $!;
	my $scontent = do { local $/; <$srfh> };
	close $srfh;

	like($scontent, qr/cmp_ok\(\$result, 'eq', \$alist\[0\]/, 'string accessor keeps eq');

	done_testing();
};

# ==================================================================
# App::Test::Generator::Mutator
# ==================================================================

# --------------------------------------------------
# Shared temp file containing minimal valid Perl
# used across multiple Mutator subtests
# --------------------------------------------------
my ($mutator_fh, $mutator_file) = tempfile(SUFFIX => '.pm', UNLINK => 1);
print {$mutator_fh} <<'PERL';
package Foo;
sub bar {
	my $x = shift;
	if($x > 0) {
		return 1;
	}
	return 0;
}
1;
PERL
close $mutator_fh;

# ==================================================================
# new()
# ==================================================================
subtest 'Mutator::new - file required' => sub {
	# Omitting file must croak immediately
	throws_ok {
		App::Test::Generator::Mutator->new()
	} qr/file required/, 'croaks when file omitted';

	done_testing();
};

subtest 'Mutator::new - missing file croaks' => sub {
	throws_ok {
		App::Test::Generator::Mutator->new(file => '/no/such/file.pm')
	} qr/file not found/, 'croaks for non-existent file';

	done_testing();
};

subtest 'Mutator::new - valid file returns object' => sub {
	my $m = App::Test::Generator::Mutator->new(file => $mutator_file);
	isa_ok($m, 'App::Test::Generator::Mutator');
	is($m->{file}, $mutator_file, 'file stored correctly');
	is($m->{lib_dir}, 'lib', 'lib_dir defaults to lib');
	is($m->{mutation_level}, 'full', 'mutation_level defaults to full');
	is(ref($m->{mutations}), 'ARRAY', 'mutations is an arrayref');
	ok(scalar(@{$m->{mutations}}) > 0, 'at least one mutation strategy registered');

	done_testing();
};

subtest 'Mutator::new - custom lib_dir and mutation_level accepted' => sub {
	my $m = App::Test::Generator::Mutator->new(
		file           => $mutator_file,
		lib_dir        => 'src',
		mutation_level => 'fast',
	);
	is($m->{lib_dir},        'src',  'custom lib_dir stored');
	is($m->{mutation_level}, 'fast', 'custom mutation_level stored');

	done_testing();
};

# ==================================================================
# generate_mutants() - skip annotation logic
# ==================================================================
subtest 'Mutator::generate_mutants - no skip annotations generates mutants' => sub {
	my $m = App::Test::Generator::Mutator->new(file => $mutator_file);
	my @mutants = $m->generate_mutants();

	# A file with conditionals and return values must produce at least
	# one mutant from the registered strategies
	ok(scalar(@mutants) > 0, 'mutants generated for file with conditionals');
	is(ref($m->{skip_lines}), 'HASH', 'skip_lines hashref populated after call');
	is(scalar(keys %{$m->{skip_lines}}), 0, 'no lines skipped when no annotations');

	done_testing();
};

subtest 'Mutator::generate_mutants - MUTANT_SKIP_BEGIN/END excludes lines' => sub {
	my ($fh, $file) = tempfile(SUFFIX => '.pm', UNLINK => 1);
	print {$fh} <<'PERL';
package Bar;
sub safe {
	return 1;
}
sub risky {
	## MUTANT_SKIP_BEGIN
	kill 'HUP', $$;
	waitpid $$, 0;
	## MUTANT_SKIP_END
	return 1;
}
1;
PERL
	close $fh;

	my $m = App::Test::Generator::Mutator->new(file => $file);
	$m->generate_mutants();

	# Lines 7 and 8 (kill and waitpid) must be in skip_lines
	ok($m->{skip_lines}{7}, 'kill line excluded by skip annotation');
	ok($m->{skip_lines}{8}, 'waitpid line excluded by skip annotation');

	# The MUTANT_SKIP_BEGIN line itself is also excluded
	ok($m->{skip_lines}{6}, 'MUTANT_SKIP_BEGIN line itself excluded');

	# Lines outside the block are not excluded
	ok(!$m->{skip_lines}{3}, 'line outside skip block not excluded');

	done_testing();
};

subtest 'Mutator::generate_mutants - unclosed MUTANT_SKIP_BEGIN is fatal' => sub {
	my ($fh, $file) = tempfile(SUFFIX => '.pm', UNLINK => 1);
	print {$fh} <<'PERL';
package Baz;
sub x {
	## MUTANT_SKIP_BEGIN
	return 1;
}
1;
PERL
	close $fh;

	my $m = App::Test::Generator::Mutator->new(file => $file);
	throws_ok {
		$m->generate_mutants()
	} qr/MUTANT_SKIP_BEGIN.*no matching MUTANT_SKIP_END/i,
		'unclosed MUTANT_SKIP_BEGIN croaks';

	done_testing();
};

subtest 'Mutator::generate_mutants - unmatched MUTANT_SKIP_END is fatal' => sub {
	my ($fh, $file) = tempfile(SUFFIX => '.pm', UNLINK => 1);
	print {$fh} <<'PERL';
package Qux;
sub x {
	return 1;
	## MUTANT_SKIP_END
}
1;
PERL
	close $fh;

	my $m = App::Test::Generator::Mutator->new(file => $file);
	throws_ok {
		$m->generate_mutants()
	} qr/MUTANT_SKIP_END.*no matching MUTANT_SKIP_BEGIN/i,
		'unmatched MUTANT_SKIP_END croaks';

	done_testing();
};

subtest 'Mutator::generate_mutants - nested MUTANT_SKIP_BEGIN is fatal' => sub {
	my ($fh, $file) = tempfile(SUFFIX => '.pm', UNLINK => 1);
	print {$fh} <<'PERL';
package Nested;
sub x {
	## MUTANT_SKIP_BEGIN
	## MUTANT_SKIP_BEGIN
	return 1;
	## MUTANT_SKIP_END
}
1;
PERL
	close $fh;

	my $m = App::Test::Generator::Mutator->new(file => $file);
	throws_ok {
		$m->generate_mutants()
	} qr/MUTANT_SKIP_BEGIN.*no prior MUTANT_SKIP_END/i,
		'nested MUTANT_SKIP_BEGIN croaks';

	done_testing();
};

subtest 'Mutator::generate_mutants - fast mode deduplicates' => sub {
	my $m = App::Test::Generator::Mutator->new(
		file           => $mutator_file,
		mutation_level => 'fast',
	);
	my @mutants = $m->generate_mutants();

	# Fast mode must return fewer or equal mutants than full mode
	my $m_full = App::Test::Generator::Mutator->new(file => $mutator_file);
	my @full_mutants = $m_full->generate_mutants();

	ok(scalar(@mutants) <= scalar(@full_mutants),
		'fast mode returns no more mutants than full mode');

	done_testing();
};

# ==================================================================
# apply_mutant() - workspace not prepared
# ==================================================================
subtest 'Mutator::apply_mutant - croaks without workspace' => sub {
	my $m = App::Test::Generator::Mutator->new(file => $mutator_file);

	# A minimal stub mutant with a no-op transform
	my $mutant = App::Test::Generator::Mutant->new(
		id          => 'TEST_1',
		file        => $mutator_file,
		line        => 1,
		description => 'stub',
		original    => '',
		transform   => sub {},
	);

	throws_ok {
		$m->apply_mutant($mutant)
	} qr/Workspace not prepared/, 'apply_mutant croaks without workspace';

	done_testing();
};

# ==================================================================
# _dedup_mutants()
# ==================================================================
subtest 'Mutator::_dedup_mutants - removes exact duplicates' => sub {
	my $fn = \&App::Test::Generator::Mutator::_dedup_mutants;

	my $make = sub {
		my %args = @_;
		return App::Test::Generator::Mutant->new(
			id          => $args{id}          // 'TEST',
			line        => $args{line}        // 1,
			original    => $args{original}    // 'x',
			description => $args{description} // 'test',
			context     => $args{context}     // '',
			line_content => $args{line_content} // '',
			transform   => sub {},
		);
	};

	# Two identical mutants must collapse to one
	my $m1 = $make->(line => 5, original => 'foo', description => 'bar');
	my $m2 = $make->(line => 5, original => 'foo', description => 'bar');
	my $result = $fn->([$m1, $m2]);
	is(scalar(@{$result}), 1, 'duplicate mutants collapsed to one');

	# Two different mutants are both kept
	my $m3 = $make->(line => 6, original => 'baz', description => 'qux');
	$result = $fn->([$m1, $m3]);
	is(scalar(@{$result}), 2, 'distinct mutants both kept');

	# Empty input returns empty arrayref
	$result = $fn->([]);
	is(scalar(@{$result}), 0, 'empty input returns empty arrayref');

	done_testing();
};

subtest 'Mutator::_dedup_mutants - removes redundant arithmetic no-ops' => sub {
	my $fn = \&App::Test::Generator::Mutator::_dedup_mutants;

	# +0 arithmetic no-op must be filtered as redundant
	my $noop = App::Test::Generator::Mutant->new(
		id          => 'NOOP_1',
		line        => 1,
		original    => 'x + 0',
		description => 'add zero',
		context     => '',
		line_content => '',
		transform   => sub {},
	);
	my $result = $fn->([$noop]);
	is(scalar(@{$result}), 0, '+0 no-op removed as redundant');

	# -0 arithmetic no-op must also be filtered
	my $noop2 = App::Test::Generator::Mutant->new(
		id          => 'NOOP_2',
		line        => 1,
		original    => 'x - 0',
		description => 'sub zero',
		context     => '',
		line_content => '',
		transform   => sub {},
	);
	$result = $fn->([$noop2]);
	is(scalar(@{$result}), 0, '-0 no-op removed as redundant');

	done_testing();
};

# ==================================================================
# _is_redundant_mutation()
# ==================================================================
my $make_mutant = sub {
	my %args = @_;
	return App::Test::Generator::Mutant->new(
		id          => $args{id}          // 'TEST',
		line        => $args{line}        // 1,
		original    => $args{original}    // 'x',
		description => $args{description} // 'test',
		context     => $args{context}     // '',
		line_content => $args{line_content} // '',
		transform   => sub {},
	);
};

subtest 'Mutator::_is_redundant_mutation - arithmetic no-ops are redundant' => sub {
	my $fn = \&App::Test::Generator::Mutator::_is_redundant_mutation;

	ok($fn->($make_mutant->(original => 'x + 0')), '+0 is redundant');
	ok($fn->($make_mutant->(original => 'x - 0')), '-0 is redundant');
	ok(!$fn->($make_mutant->(original => 'x + 1')), '+1 is not redundant');

	done_testing();
};

subtest 'Mutator::_is_redundant_mutation - double negation in conditional' => sub {
	my $fn = \&App::Test::Generator::Mutator::_is_redundant_mutation;

	ok(
		$fn->($make_mutant->(original => '!!$x', context => 'conditional')),
		'double negation in conditional is redundant'
	);
	ok(
		!$fn->($make_mutant->(original => '!!$x', context => '')),
		'double negation outside conditional is not redundant'
	);

	done_testing();
};

subtest 'Mutator::_is_redundant_mutation - boolean literal flip is redundant' => sub {
	my $fn = \&App::Test::Generator::Mutator::_is_redundant_mutation;

	ok($fn->($make_mutant->(original => '1')), 'standalone 1 is redundant');
	ok($fn->($make_mutant->(original => '0')), 'standalone 0 is redundant');
	ok(!$fn->($make_mutant->(original => '42')), 'non-boolean integer is not redundant');

	done_testing();
};

subtest 'Mutator::_is_redundant_mutation - comment lines are redundant' => sub {
	my $fn = \&App::Test::Generator::Mutator::_is_redundant_mutation;

	ok(
		$fn->($make_mutant->(original => 'x', line_content => '# a comment')),
		'mutation on comment line is redundant'
	);
	ok(
		!$fn->($make_mutant->(original => 'x', line_content => 'my $x = 1;')),
		'mutation on code line is not redundant'
	);

	done_testing();
};

# ==================================================================
# App::Test::Generator::Exporter::YAML
# --------------------------------------------------
# White-box tests for the sole public sub, export().
# YAML::XS::DumpFile is mocked so these run without
# touching the filesystem and so the exact validated
# arguments reaching DumpFile can be asserted directly
# (the existing t/Exporter-YAML.t black-box file already
# covers the real on-disk round-trip).
# ==================================================================
subtest 'Exporter::YAML::export - validates and forwards to YAML::XS::DumpFile' => sub {
	my $exporter = bless {}, 'App::Test::Generator::Exporter::YAML';

	my @dump_calls;
	Test::Mockingbird::mock(
		'YAML::XS',
		'DumpFile',
		sub { push @dump_calls, [@_]; return; },
	);

	my $plan = { module => 'Foo', function => 'bar' };
	my $result = $exporter->export($plan, '/tmp/plan.yml');

	# export() has no meaningful return value -- Test::Returns treats an
	# undef value as satisfying any schema without inspecting it further
	returns_ok($result, { type => 'string' }, 'export() returns undef');

	is(scalar(@dump_calls), 1, 'DumpFile called exactly once');
	is($dump_calls[0][0], '/tmp/plan.yml', 'DumpFile called with the validated file path');
	is_deeply($dump_calls[0][1], $plan, 'DumpFile called with the validated plan hashref');

	# A bare bless {} object has no back-references to itself, so there
	# is nothing for Test::Memory::Cycle to find -- this assertion exists
	# to catch a future regression if export() ever starts stashing the
	# plan or file path on $self.
	memory_cycle_ok($exporter, 'exporter object has no reference cycles after export()');

	Test::Mockingbird::unmock('YAML::XS', 'DumpFile');
};

subtest 'Exporter::YAML::export - rejects a non-hashref plan without touching DumpFile' => sub {
	my $exporter = bless {}, 'App::Test::Generator::Exporter::YAML';

	my $dump_called = 0;
	Test::Mockingbird::mock(
		'YAML::XS',
		'DumpFile',
		sub { $dump_called++; return; },
	);

	throws_ok { $exporter->export('not a hashref', '/tmp/plan.yml') }
		qr/hashref/i,
		'croaks before reaching DumpFile';
	is($dump_called, 0, 'DumpFile never called for an invalid plan');

	Test::Mockingbird::unmock('YAML::XS', 'DumpFile');
};

subtest 'Exporter::YAML::export - rejects a missing or empty file path without touching DumpFile' => sub {
	my $exporter = bless {}, 'App::Test::Generator::Exporter::YAML';

	my $dump_called = 0;
	Test::Mockingbird::mock(
		'YAML::XS',
		'DumpFile',
		sub { $dump_called++; return; },
	);

	throws_ok { $exporter->export({ a => 1 }, undef) } qr/\S/, 'croaks when file is undef';
	throws_ok { $exporter->export({ a => 1 }, '') }    qr/\S/, 'croaks when file is empty';
	is($dump_called, 0, 'DumpFile never called for an invalid file path');

	Test::Mockingbird::unmock('YAML::XS', 'DumpFile');
};

# ==================================================================
# App::Test::Generator::Analyzer::Return
# --------------------------------------------------
# White-box tests for the return-pattern analyser.
# t/Analyzer-Return.t already exercises every regex
# branch in detail via Test::Mockingbird, so this
# section focuses on what that file does not cover:
# Test::Returns validation of analyze()'s undef return
# and a Test::Memory::Cycle check on the evidence-bearing
# mock object (add_evidence stores plain hashrefs with no
# back-reference to the method, so no cycle is expected;
# this guards against a future regression that starts
# stashing $method itself into the evidence list).
# ==================================================================
subtest 'Analyzer::Return - new and analyze API surface' => sub {
	Readonly my $WEIGHT_RETURNS_PROPERTY => 20;

	my $analyser = new_ok('App::Test::Generator::Analyzer::Return');
	isa_ok($analyser, 'App::Test::Generator::Analyzer::Return', 'new() returns correct class');

	my @evidence;
	my $method = bless { source => '', evidence => \@evidence }, 'MockReturnMethod';
	Test::Mockingbird::mock('MockReturnMethod', 'source', sub { $_[0]->{source} });
	Test::Mockingbird::mock('MockReturnMethod', 'add_evidence', sub {
		my ($self, %args) = @_;
		push @{ $self->{evidence} }, \%args;
	});

	$method->{source} = 'sub foo { my $self = shift; return $self->{name}; }';
	my $result = $analyser->analyze($method);

	# analyze() communicates everything via side effects on $method;
	# Test::Returns confirms the documented "type => UNDEF" contract
	returns_ok($result, { type => 'string' }, 'analyze() returns undef');
	is(scalar(@evidence), 1, 'one evidence entry recorded for property return');
	is($evidence[0]{weight}, $WEIGHT_RETURNS_PROPERTY, 'recorded weight matches WEIGHT_RETURNS_PROPERTY');

	diag('evidence after analyze: ' . join(', ', map { $_->{signal} } @evidence)) if $ENV{TEST_VERBOSE};

	# No cycle should exist between the mock method and its own evidence list
	memory_cycle_ok($method, 'mock method object has no reference cycles after analyze()');

	# A raw hashref (no Model::Method object) must also be accepted,
	# per the "Accept either a Model::Method object or a raw hashref" branch
	my $raw = { source => 'sub bar { return 1; }' };
	my $raw_result = $analyser->analyze($raw);
	is($raw_result, undef, 'analyze() accepts a raw hashref without dying');

	Test::Mockingbird::unmock('MockReturnMethod', 'source');
	Test::Mockingbird::unmock('MockReturnMethod', 'add_evidence');
};

# ==================================================================
# App::Test::Generator::Analyzer::ReturnMeta
# --------------------------------------------------
# White-box tests for the stability/consistency scoring
# analyser. t/Analyzer-ReturnMeta.t already drives every
# penalty/bonus branch individually, so this section adds
# the Test::Returns schema-shape check and a memory-cycle
# guard the skill requires, plus the documented "boolean
# bonus is a no-op unless an earlier penalty already fired"
# interaction (Notes section of analyze()'s POD) since that
# is an easy regression to introduce by reordering the
# bonus/penalty/clamp logic.
# ==================================================================
subtest 'Analyzer::ReturnMeta - report shape and clamp interaction' => sub {
	Readonly my $PENALTY_IMPLICIT_UNDEF_STABILITY => 20;
	Readonly my $BONUS_BOOLEAN_STABILITY          => 5;

	my $analyser = new_ok('App::Test::Generator::Analyzer::ReturnMeta');
	isa_ok($analyser, 'App::Test::Generator::Analyzer::ReturnMeta', 'new() returns correct class');

	# Baseline: empty output produces perfect scores and no risk flags
	my $clean_report = $analyser->analyze({ output => {} });
	returns_ok(
		$clean_report,
		{
			type => 'hashref',
			schema => {
				stability_score   => { type => 'integer' },
				consistency_score => { type => 'integer' },
				risk_flags        => { type => 'arrayref' },
			},
		},
		'analyze() report matches documented hashref shape',
	);
	is($clean_report->{stability_score},   100, 'clean schema scores full stability');
	is($clean_report->{consistency_score}, 100, 'clean schema scores full consistency');
	is_deeply($clean_report->{risk_flags}, [], 'clean schema raises no risk flags');

	# A boolean return with no other risk stays clamped at 100 -- the
	# bonus is documented as a no-op here, not an over-100 value silently
	# clamped down, so this also guards against the clamp being removed
	my $boolean_report = $analyser->analyze({ output => { type => 'boolean' } });
	is($boolean_report->{stability_score}, 100, 'boolean bonus is a no-op when already at 100');

	# Combine the implicit-undef penalty with the boolean bonus to prove
	# the bonus does take effect once stability has actually been reduced
	my $combined_report = $analyser->analyze({
		output => {
			type            => 'boolean',
			_error_handling => { implicit_undef => 1 },
		},
	});
	is(
		$combined_report->{stability_score},
		100 - $PENALTY_IMPLICIT_UNDEF_STABILITY + $BONUS_BOOLEAN_STABILITY,
		'boolean bonus applies on top of an already-reduced stability score',
	);
	is_deeply($combined_report->{risk_flags}, ['implicit_error_return'], 'implicit_error_return flag recorded');

	diag("combined report: stability=$combined_report->{stability_score} consistency=$combined_report->{consistency_score}")
		if $ENV{TEST_VERBOSE};

	# risk_flags is a fresh arrayref per call with no back-reference
	# to the schema or the analyser, so no cycle should be detectable
	memory_cycle_ok($combined_report, 'analyze() report has no reference cycles');
};

# ==================================================================
# App::Test::Generator::Analyzer::Complexity
# --------------------------------------------------
# t/Analyzer-Complexity.t already covers analyze()'s
# public behaviour in depth (branching, exceptions,
# nesting, classification, string/comment stripping
# indirectly). What it does not do is call the private
# helper _strip_strings_and_comments directly -- the
# skill explicitly requires testing internal helpers in
# isolation, so that is the focus here, plus the
# Test::Returns schema-shape check on analyze()'s report.
# ==================================================================
subtest 'Analyzer::Complexity - _strip_strings_and_comments isolated behaviour' => sub {
	my $fn = \&App::Test::Generator::Analyzer::Complexity::_strip_strings_and_comments;

	# Double- and single-quoted string contents are removed entirely,
	# including any keyword-like text inside them
	is($fn->(q{my $x = "if this then that";}), q{my $x = ;}, 'double-quoted string contents removed');
	is($fn->(q{my $x = 'unless this';}),       q{my $x = ;}, 'single-quoted string contents removed');

	# Trailing # comments are blanked from the matched line onward
	is($fn->("my \$x = 1; # if true do this\n"), "my \$x = 1; \n", 'trailing comment removed');

	# Escaped quote characters inside a string do not terminate the
	# match early -- this is the (?:[^"\\]|\\.) escape-aware alternation
	is($fn->(q{my $x = "she said \"hi\"";}), q{my $x = ;}, 'escaped quotes inside string do not break stripping');

	# A body with no strings or comments passes through unchanged
	is($fn->('if ($x) { return 1; }'), 'if ($x) { return 1; }', 'plain code is unchanged');

	# Empty input returns empty output, not undef or a die
	is($fn->(''), '', 'empty string input returns empty string');

	done_testing();
};

subtest 'Analyzer::Complexity - new and analyze report shape' => sub {
	my $analyser = new_ok('App::Test::Generator::Analyzer::Complexity');
	isa_ok($analyser, 'App::Test::Generator::Analyzer::Complexity', 'new() returns correct class');

	my $method = { body => 'sub foo { if ($x) { return 1; } return 0; }' };
	my $report = $analyser->analyze($method);

	returns_ok(
		$report,
		{
			type   => 'hashref',
			schema => {
				cyclomatic_score => { type => 'integer' },
				branching_points => { type => 'integer' },
				early_returns    => { type => 'integer' },
				exception_paths  => { type => 'integer' },
				nesting_depth    => { type => 'integer' },
				complexity_level => { type => 'string' },
			},
		},
		'analyze() report matches documented hashref shape',
	);

	diag("complexity report: $report->{complexity_level} (score=$report->{cyclomatic_score})")
		if $ENV{TEST_VERBOSE};

	# The report hashref holds only plain scalars, so no cycle is possible;
	# this guards against a future change that embeds $method or $self in it
	memory_cycle_ok($report, 'analyze() report has no reference cycles');

	# Method argument missing a body key entirely must not die --
	# documented via the "//= ''" default in the source
	lives_ok { $analyser->analyze({}) } 'analyze() tolerates a method hashref with no body key';

	done_testing();
};

# ==================================================================
# App::Test::Generator::Analyzer::SideEffect
# --------------------------------------------------
# t/Analyzer-SideEffect.t already covers analyze()'s
# public flags and purity classification thoroughly,
# including string/comment false-positive avoidance.
# This module ships its own copy of
# _strip_strings_and_comments (duplicated-by-design
# from Analyzer::Complexity per CLAUDE.md's "shared-by-
# duplication helper" convention elsewhere in this
# codebase) -- exercised directly here since it has not
# been called by its fully-qualified name anywhere else.
# ==================================================================
subtest 'Analyzer::SideEffect - _strip_strings_and_comments isolated behaviour' => sub {
	my $fn = \&App::Test::Generator::Analyzer::SideEffect::_strip_strings_and_comments;

	is($fn->(q{warn "system check failed";}), q{warn ;}, 'IO/exec-like words inside a string are blanked');
	is($fn->("\$self->{x} = 1; # warn the caller\n"), "\$self->{x} = 1; \n", 'trailing comment removed');
	is($fn->(''), '', 'empty string input returns empty string');

	done_testing();
};

subtest 'Analyzer::SideEffect - new and analyze report shape' => sub {
	my $analyser = new_ok('App::Test::Generator::Analyzer::SideEffect');
	isa_ok($analyser, 'App::Test::Generator::Analyzer::SideEffect', 'new() returns correct class');

	my $method = { body => 'sub save { my $self = shift; $self->{dirty} = 0; print "saved\n"; }' };
	my $report = $analyser->analyze($method);

	returns_ok(
		$report,
		{
			type   => 'hashref',
			schema => {
				mutates_self    => { type => 'integer' },
				mutates_globals => { type => 'integer' },
				performs_io     => { type => 'integer' },
				calls_external  => { type => 'integer' },
				mutation_fields => { type => 'arrayref' },
				purity_level    => { type => 'string' },
			},
		},
		'analyze() report matches documented hashref shape',
	);
	is($report->{purity_level}, 'impure', 'method with both self-mutation and IO is classified impure');

	diag("side-effect report: purity=$report->{purity_level} fields=@{$report->{mutation_fields}}")
		if $ENV{TEST_VERBOSE};

	# mutation_fields is a fresh arrayref of plain strings, so no cycle
	# is possible -- guards against a future change embedding $method
	memory_cycle_ok($report, 'analyze() report has no reference cycles');

	done_testing();
};

# ==================================================================
# App::Test::Generator::Planner::Mock
# --------------------------------------------------
# t/Planner-Mock.t already covers the single/dual-mock
# arrayref behaviour fixed earlier (see Changes). This
# section adds the exact croak-string check the skill
# requires for the non-hashref guard, plus Test::Returns
# on plan()'s documented "scalar | arrayref" value shape
# and a memory-cycle check across both mock plan shapes.
# ==================================================================
subtest 'Planner::Mock - exception message and return shape' => sub {
	my $planner = new_ok('App::Test::Generator::Planner::Mock');
	isa_ok($planner, 'App::Test::Generator::Planner::Mock', 'new() returns correct class');

	# Exact error string, not just a pattern -- the skill requires
	# verifying the precise croak text, since this is user-facing
	# diagnostic output if a caller passes the wrong argument type
	throws_ok { $planner->plan('not a hashref') }
		qr/^schema must be a hashref/,
		'plan() croaks with the documented exact message for a non-hashref schema';

	my $schema = {
		save => { _analysis => { side_effects => { performs_io => 1 } } },
		read => {},
	};
	my $mock_plan = $planner->plan($schema);

	returns_ok($mock_plan->{save}, { type => 'string' }, 'single-strategy entry is a plain scalar string');
	is(scalar(keys %{$mock_plan}), 1, 'pure method with no side effects is omitted from the plan');

	diag('mock plan: ' . join(', ', map { "$_=$mock_plan->{$_}" } keys %{$mock_plan}))
		if $ENV{TEST_VERBOSE};

	# Dual-strategy case returns an arrayref instead of a scalar
	my $dual_schema = {
		both => { _analysis => { side_effects => { calls_external => 1, performs_io => 1 } } },
	};
	my $dual_plan = $planner->plan($dual_schema);
	returns_ok($dual_plan->{both}, { type => 'arrayref' }, 'dual-strategy entry is an arrayref');
	is_deeply($dual_plan->{both}, ['mock_system', 'capture_io'], 'dual-strategy arrayref contains both labels in order');

	# The plan hashref holds only plain strings/arrayrefs of strings
	# with no back-reference to $schema, so no cycle is possible
	memory_cycle_ok($dual_plan, 'plan() result has no reference cycles');

	done_testing();
};

# ==================================================================
# App::Test::Generator::Planner::Fixture
# App::Test::Generator::Planner::Grouping
# App::Test::Generator::Planner::Isolation
# --------------------------------------------------
# Sibling planners, all already exhaustively covered in
# their own t/Planner-*.t files for branch coverage. This
# section adds the exact-string exception checks and the
# Test::Returns/Test::Memory::Cycle assertions the skill
# requires, without re-deriving every branch already
# proven correct elsewhere.
# ==================================================================
subtest 'Planner::Fixture - exception message and return shape' => sub {
	my $planner = new_ok('App::Test::Generator::Planner::Fixture');
	isa_ok($planner, 'App::Test::Generator::Planner::Fixture', 'new() returns correct class');

	throws_ok { $planner->plan({}, 'not a hashref') }
		qr/^isolation must be a hashref/,
		'plan() croaks with the documented exact message for a non-hashref isolation';

	my $fixture_plan = $planner->plan({}, { save => { fixture => 'shared_fixture' }, read => { fixture => 'fresh_object' } });
	returns_ok(
		$fixture_plan->{save},
		{ type => 'hashref', schema => { mode => { type => 'string' } } },
		'per-method fixture entry matches documented hashref shape',
	);
	is($fixture_plan->{save}{mode}, 'shared', 'shared_fixture isolation maps to "shared" mode');
	is($fixture_plan->{read}{mode}, 'new_per_test', 'non-shared isolation maps to "new_per_test" mode');

	memory_cycle_ok($fixture_plan, 'plan() result has no reference cycles');

	done_testing();
};

subtest 'Planner::Grouping - exception message and return shape' => sub {
	my $planner = new_ok('App::Test::Generator::Planner::Grouping');
	isa_ok($planner, 'App::Test::Generator::Planner::Grouping', 'new() returns correct class');

	throws_ok { $planner->plan('not a hashref') }
		qr/^schema must be a hashref/,
		'plan() croaks with the documented exact message for a non-hashref schema';

	my $schema = {
		pure_one => { _analysis => { side_effects => { purity_level => 'pure' } } },
	};
	my $groups = $planner->plan($schema);
	returns_ok(
		$groups,
		{
			type   => 'hashref',
			schema => {
				pure     => { type => 'arrayref' },
				mutating => { type => 'arrayref' },
				impure   => { type => 'arrayref' },
			},
		},
		'plan() result matches documented three-key hashref shape',
	);
	is_deeply($groups->{pure}, ['pure_one'], 'pure method placed in the pure group');

	memory_cycle_ok($groups, 'plan() result has no reference cycles');

	done_testing();
};

subtest 'Planner::Isolation - exception message and return shape' => sub {
	my $planner = new_ok('App::Test::Generator::Planner::Isolation');
	isa_ok($planner, 'App::Test::Generator::Planner::Isolation', 'new() returns correct class');

	throws_ok { $planner->plan({}, 'not a hashref') }
		qr/^strategy must be a hashref/,
		'plan() croaks with the documented exact message for a non-hashref strategy';

	my $schema = {
		risky => {
			_analysis => {
				side_effects => { purity_level => 'impure' },
				dependencies => { network => 1, env => { API_KEY => 1 } },
			},
		},
	};
	my $isolation = $planner->plan($schema, { risky => 1 });

	returns_ok(
		$isolation->{risky},
		{
			type   => 'hashref',
			schema => {
				fixture    => { type => 'string' },
				env        => { type => 'hashref', optional => 1 },
				network    => { type => 'integer', optional => 1 },
			},
		},
		'per-method isolation entry matches documented hashref shape',
	);
	is($isolation->{risky}{fixture}, 'isolated_block', 'impure purity maps to isolated_block fixture mode');
	is($isolation->{risky}{network}, 1, 'network dependency flag passed through');
	ok(!exists $isolation->{risky}{time}, 'time key omitted when no time dependency present');

	diag('isolation plan: fixture=' . $isolation->{risky}{fixture}) if $ENV{TEST_VERBOSE};

	memory_cycle_ok($isolation, 'plan() result has no reference cycles');

	done_testing();
};

# ==================================================================
# App::Test::Generator::Planner
# --------------------------------------------------
# t/Planner.t, t/Planner_unit.t and t/Planner-submodules_unit.t
# already exercise plan_all() and build_plan() (the latter with
# all five sub-planners mocked). Neither file asserts the exact
# croak text for new()'s two required-argument guards, which the
# skill explicitly requires -- that gap is filled here.
# ==================================================================
subtest 'Planner::new - exact exception messages for missing required args' => sub {
	throws_ok { App::Test::Generator::Planner->new(package => 'Foo') }
		qr/^schemas required/,
		'new() croaks with the documented exact message when schemas is missing';

	throws_ok { App::Test::Generator::Planner->new(schemas => {}) }
		qr/^package required/,
		'new() croaks with the documented exact message when package is missing';

	my $planner = App::Test::Generator::Planner->new(schemas => { foo => {} }, package => 'Foo');
	isa_ok($planner, 'App::Test::Generator::Planner', 'new() returns correct class when both args present');

	my $plans = $planner->plan_all();
	returns_ok(
		$plans->{foo},
		{ type => 'hashref' },
		'plan_all() per-method entry is a hashref as documented',
	);

	# $planner stores the schemas hashref by reference but plan_all()'s
	# output is a freshly built hashref with no back-reference to $planner
	memory_cycle_ok($plans, 'plan_all() result has no reference cycles');

	done_testing();
};

# ==================================================================
# App::Test::Generator::LCSAJ::Coverage
# --------------------------------------------------
# t/LCSAJ-Coverage.t covers merge()'s required-argument
# guards and the covered/not-covered annotation logic via
# real temp files. This section adds direct, isolated
# coverage of the private _slurp() helper (including its
# own croak path on an unreadable file, which merge()'s
# tests never exercise since they always pass valid
# lcsaj/hits files) plus the documented undef return.
# ==================================================================
subtest 'LCSAJ::Coverage::_slurp - isolated file-reading behaviour' => sub {
	my $fn = \&App::Test::Generator::LCSAJ::Coverage::_slurp;

	my ($fh, $tmpfile) = File::Temp::tempfile();
	print {$fh} "line one\nline two\n";
	close $fh;

	is($fn->($tmpfile), "line one\nline two\n", '_slurp reads the entire file contents in one call');

	# A nonexistent path must croak with the documented "Cannot read"
	# prefix; the OS-supplied $! text after the colon is not asserted
	# since its exact wording is platform-dependent
	my $missing = File::Spec->catfile(File::Temp::tempdir(CLEANUP => 1), 'does-not-exist.json');
	throws_ok { $fn->($missing) } qr/^Cannot read \Q$missing\E: /, '_slurp croaks with file path in message on open failure';

	unlink $tmpfile;
	done_testing();
};

subtest 'LCSAJ::Coverage::merge - undef return and exact required-argument messages' => sub {
	my $dir = File::Temp::tempdir(CLEANUP => 1);
	my $lcsaj_file = File::Spec->catfile($dir, 'in.lcsaj.json');
	my $hits_file  = File::Spec->catfile($dir, 'in.hits.json');
	my $out_file   = File::Spec->catfile($dir, 'out.json');

	open my $lfh, '>', $lcsaj_file or die $!;
	print {$lfh} '[]';
	close $lfh;
	open my $hfh, '>', $hits_file or die $!;
	print {$hfh} '{}';
	close $hfh;

	# Exact anchored messages -- the skill requires verifying precise
	# croak text, not just a loose substring match
	throws_ok { App::Test::Generator::LCSAJ::Coverage::merge(undef, $hits_file, $out_file) }
		qr/^lcsaj_file required/, 'merge() croaks with exact message when lcsaj_file is undef';
	throws_ok { App::Test::Generator::LCSAJ::Coverage::merge($lcsaj_file, undef, $out_file) }
		qr/^hits_file required/, 'merge() croaks with exact message when hits_file is undef';
	throws_ok { App::Test::Generator::LCSAJ::Coverage::merge($lcsaj_file, $hits_file, undef) }
		qr/^out_file required/, 'merge() croaks with exact message when out_file is undef';

	my $result = App::Test::Generator::LCSAJ::Coverage::merge($lcsaj_file, $hits_file, $out_file);
	returns_ok($result, { type => 'string' }, 'merge() returns undef as documented ("type => UNDEF")');
	ok(-e $out_file, 'merge() wrote the output file');

	done_testing();
};

# ==================================================================
# App::Test::Generator::LCSAJ
# --------------------------------------------------
# t/LCSAJ.t and t/LCSAJ_unit.t already give this module
# exhaustive white-box coverage down to every private
# helper (_new_block, _connect_blocks, _is_branch,
# _build_cfg, _cfg_to_lcsaj, _save_lcsaj). Re-deriving
# that here would be pure duplication, so this section
# only adds the exact-message croak check and the
# Test::Returns/Test::Memory::Cycle assertions the skill
# requires that those files do not use.
# ==================================================================
subtest 'LCSAJ::generate - exact exception message and return shape' => sub {
	throws_ok { App::Test::Generator::LCSAJ->generate('/nonexistent/path/Foo.pm') }
		qr/^Cannot parse /,
		'generate() croaks with the documented exact message prefix for an unparseable file';

	my ($fh, $file) = File::Temp::tempfile(SUFFIX => '.pm');
	print {$fh} "package Foo;\nsub bar { my \$x = 1; return \$x; }\n1;\n";
	close $fh;

	my $out_dir = File::Temp::tempdir(CLEANUP => 1);
	my $paths = App::Test::Generator::LCSAJ->generate($file, $out_dir);

	returns_ok(
		$paths,
		{
			type     => 'arrayref',
			schema   => {
				type => 'hashref',
				schema => {
					start  => { type => 'integer' },
					end    => { type => 'integer' },
					target => { type => 'integer' },
				},
			},
		},
		'generate() result matches the documented arrayref-of-hashref shape',
	);

	# Each path hashref holds only plain integers, so no cycle is
	# possible -- guards against a future change embedding the PPI
	# document or CFG blocks directly into the returned paths
	memory_cycle_ok($paths, 'generate() result has no reference cycles');

	unlink $file;
	done_testing();
};

# ==================================================================
# App::Test::Generator::Mutation::Base
# --------------------------------------------------
# t/Mutation-Base.t and t/Mutation-Base_unit.t already
# cover new()/applies_to()/mutate() abstract-method croaks
# thoroughly, including exact-class-name croak messages.
# Neither exercises the two private helpers _line_content
# and _in_conditional directly -- both are shared by every
# concrete mutation strategy subclass, so a bug here would
# silently affect all of them. Tested in isolation here via
# the base class itself (concrete subclasses inherit both
# unchanged).
# ==================================================================
subtest 'Mutation::Base::_line_content - isolated line lookup' => sub {
	my $base = new_ok('App::Test::Generator::Mutation::Base');
	my $doc  = PPI::Document->new(\"my \$x = 1;\nmy \$y = 2;\nmy \$z = 3;\n");

	is($base->_line_content($doc, 1), 'my $x = 1;', 'first line content returned');
	is($base->_line_content($doc, 3), 'my $z = 3;', 'third line content returned');

	# Out-of-range line numbers return empty string, not undef or a die --
	# callers (Mutator::_is_redundant_mutation) treat this as "no content"
	is($base->_line_content($doc, 99), '', 'out-of-range line returns empty string, not undef');

	done_testing();
};

subtest 'Mutation::Base::_in_conditional - isolated ancestor-walk behaviour' => sub {
	my $base = new_ok('App::Test::Generator::Mutation::Base');

	my $doc = PPI::Document->new(\"if (\$x) { my \$y = 1; }\n");
	# Walk to a token strictly inside the if-block's body
	my $token = $doc->find_first(sub { $_[1]->isa('PPI::Token::Symbol') && $_[1]->content eq '$y' });
	ok($base->_in_conditional($token), 'token inside an if-block body is detected as conditional');

	my $flat_doc = PPI::Document->new(\"my \$y = 1;\n");
	my $flat_token = $flat_doc->find_first(sub { $_[1]->isa('PPI::Token::Symbol') && $_[1]->content eq '$y' });
	ok(!$base->_in_conditional($flat_token), 'token with no compound-statement ancestor is not conditional');

	# unless/while/until are all recognised, not just if
	for my $keyword (qw(unless while until)) {
		my $kw_doc = PPI::Document->new(\"$keyword (\$x) { my \$y = 1; }\n");
		my $kw_token = $kw_doc->find_first(sub { $_[1]->isa('PPI::Token::Symbol') && $_[1]->content eq '$y' });
		ok($base->_in_conditional($kw_token), "token inside a $keyword-block body is detected as conditional");
	}

	done_testing();
};

# ==================================================================
# App::Test::Generator::Mutation::ConditionalInversion
# --------------------------------------------------
# t/Mutation-ConditionalInversion.t already exhaustively
# covers applies_to(), mutate() shape, and the transform
# closure's targeting logic. The one real gap: neither
# that file nor this module's own tests ever exercise the
# "if($@ || !$mutant)" failure branch inside mutate() --
# i.e. what happens when Mutant->new() itself dies. Mocked
# here via Test::Mockingbird to confirm a constructor
# failure is skipped gracefully rather than propagated or
# silently corrupting the mutant list.
# ==================================================================
subtest 'Mutation::ConditionalInversion::mutate - Mutant construction failure is skipped, not propagated' => sub {
	my $strategy = new_ok('App::Test::Generator::Mutation::ConditionalInversion');
	my $doc      = PPI::Document->new(\"if (\$x) { my \$y = 1; }\nif (\$z) { my \$w = 2; }\n");

	Test::Mockingbird::mock('App::Test::Generator::Mutant', 'new', sub { die "boom\n" });

	my @mutants;
	lives_ok { @mutants = $strategy->mutate($doc) }
		'mutate() does not propagate a Mutant construction failure';
	is(scalar(@mutants), 0, 'both candidate mutants were skipped when construction fails for all of them');

	Test::Mockingbird::unmock('App::Test::Generator::Mutant', 'new');

	done_testing();
};

subtest 'Mutation::ConditionalInversion::mutate - return shape and memory cycles' => sub {
	my $strategy = new_ok('App::Test::Generator::Mutation::ConditionalInversion');
	my $doc      = PPI::Document->new(\"if (\$x) { my \$y = 1; }\n");
	my @mutants  = $strategy->mutate($doc);

	is(scalar(@mutants), 1, 'one mutant produced for one if statement');
	isa_ok($mutants[0], 'App::Test::Generator::Mutant', 'mutant element');
	returns_ok($mutants[0]->{id}, { type => 'string' }, 'mutant id is a plain string');

	# The mutant holds a transform closure over $doc, $line, $col -- confirm
	# that closure does not create a retain cycle back through the mutant itself
	memory_cycle_ok($mutants[0], 'ConditionalInversion mutant has no reference cycles');

	done_testing();
};

# ==================================================================
# App::Test::Generator::Mutation::NumericBoundary
# --------------------------------------------------
# Same rationale as ConditionalInversion above: t/Mutation-
# NumericBoundary.t already covers applies_to()/mutate()
# shape and transform targeting in depth, so this section
# only adds the untested Mutant-construction-failure path
# and the Test::Returns/Test::Memory::Cycle checks the
# skill mandates.
# ==================================================================
subtest 'Mutation::NumericBoundary::mutate - Mutant construction failure is skipped, not propagated' => sub {
	my $strategy = new_ok('App::Test::Generator::Mutation::NumericBoundary');
	my $doc      = PPI::Document->new(\"if (\$x > 1) { my \$y = 1; }\n");

	Test::Mockingbird::mock('App::Test::Generator::Mutant', 'new', sub { die "boom\n" });

	my @mutants;
	lives_ok { @mutants = $strategy->mutate($doc) }
		'mutate() does not propagate a Mutant construction failure';
	is(scalar(@mutants), 0, 'all candidate flips for this operator were skipped');

	Test::Mockingbird::unmock('App::Test::Generator::Mutant', 'new');

	done_testing();
};

subtest 'Mutation::NumericBoundary::mutate - falsy construction result without dying is skipped' => sub {
	my $strategy = new_ok('App::Test::Generator::Mutation::NumericBoundary');
	my $doc      = PPI::Document->new(\"if (\$x > 1) { my \$y = 1; }\n");

	# Unlike the "boom" mock above, this exercises the other half of
	# "if($@ || !$mutant)": Mutant::new returning a false value without
	# dying, leaving $@ empty -- the (! $mutant) arm of the guard.
	Test::Mockingbird::mock('App::Test::Generator::Mutant', 'new', sub { return 0 });

	my @mutants;
	lives_ok { @mutants = $strategy->mutate($doc) }
		'mutate() does not propagate a falsy-without-dying construction result';
	is(scalar(@mutants), 0, 'all candidate flips for this operator were skipped');

	Test::Mockingbird::unmock('App::Test::Generator::Mutant', 'new');

	done_testing();
};

subtest 'Mutation::NumericBoundary::mutate - return shape and memory cycles' => sub {
	my $strategy = App::Test::Generator::Mutation::NumericBoundary->new();
	my $doc      = PPI::Document->new(\"if (\$x > 1) { my \$y = 1; }\n");
	my @mutants  = $strategy->mutate($doc);

	# '>' flips to <, >=, <= -- three mutants from one operator occurrence
	is(scalar(@mutants), 3, 'three mutants produced for the three flips of >');
	isa_ok($_, 'App::Test::Generator::Mutant', 'mutant element') for @mutants;
	returns_ok($mutants[0]->{id}, { type => 'string' }, 'mutant id is a plain string');

	memory_cycle_ok(\@mutants, 'NumericBoundary mutant list has no reference cycles');

	done_testing();
};

# ==================================================================
# App::Test::Generator::Mutation::ReturnUndef /
# App::Test::Generator::Mutation::BooleanNegation
# --------------------------------------------------
# t/Mutation-ReturnUndef.t, t/Mutation-BooleanNegation.t,
# and t/Mutation-BooleanNegation-ReturnUndef_unit.t already
# give applies_to()/mutate() exhaustive coverage, including
# the chained-expression and postfix-modifier edge cases.
# Two real gaps remain, identical to the ones found above
# for ConditionalInversion/NumericBoundary: the Mutant-
# construction-failure branch, and the private
# _return_expr_span() helper itself, which both modules
# duplicate by design (see CLAUDE.md) and which no existing
# test calls directly by name.
# ==================================================================
subtest 'Mutation::ReturnUndef::_return_expr_span - isolated span extraction' => sub {
	my $fn = \&App::Test::Generator::Mutation::ReturnUndef::_return_expr_span;

	my $doc1 = PPI::Document->new(\"sub f { return \$x; }\n");
	my ($ret1) = @{ $doc1->find(sub { $_[1]->isa('PPI::Statement::Break') }) };
	my @span1 = $fn->($ret1);
	is(scalar(@span1), 1, 'simple scalar return has a one-token span');
	is($span1[0]->content, '$x', 'span token is the returned scalar');

	my $doc2 = PPI::Document->new(\"sub f { return; }\n");
	my ($ret2) = @{ $doc2->find(sub { $_[1]->isa('PPI::Statement::Break') }) };
	is(scalar($fn->($ret2)), 0, 'bare return has an empty span');

	my $doc3 = PPI::Document->new(\"sub f { return \$x if \$cond; }\n");
	my ($ret3) = @{ $doc3->find(sub { $_[1]->isa('PPI::Statement::Break') }) };
	my @span3 = $fn->($ret3);
	is(scalar(@span3), 1, 'postfix-if return strips the modifier and its condition from the span');
	is($span3[0]->content, '$x', 'span excludes the "if $cond" postfix modifier entirely');

	my $doc4 = PPI::Document->new(\"sub f { return \$self->{value}; }\n");
	my ($ret4) = @{ $doc4->find(sub { $_[1]->isa('PPI::Statement::Break') }) };
	my @span4 = $fn->($ret4);
	# $self->{value} is three significant children, not one -- this is
	# precisely the case CLAUDE.md documents as having previously been
	# mishandled by mutating only the first token
	is(scalar(@span4), 3, 'chained hash-deref return has a three-token span, not one');

	done_testing();
};

subtest 'Mutation::ReturnUndef::mutate - Mutant construction failure is skipped, not propagated' => sub {
	my $strategy = App::Test::Generator::Mutation::ReturnUndef->new();
	my $doc      = PPI::Document->new(\"sub f { return \$x; }\n");

	Test::Mockingbird::mock('App::Test::Generator::Mutant', 'new', sub { die "boom\n" });

	my @mutants;
	lives_ok { @mutants = $strategy->mutate($doc) }
		'mutate() does not propagate a Mutant construction failure';
	is(scalar(@mutants), 0, 'the candidate mutant was skipped when construction fails');

	Test::Mockingbird::unmock('App::Test::Generator::Mutant', 'new');

	done_testing();
};

subtest 'Mutation::ReturnUndef::mutate - return shape and memory cycles' => sub {
	my $strategy = App::Test::Generator::Mutation::ReturnUndef->new();
	my $doc      = PPI::Document->new(\"sub f { return \$x; }\n");
	my @mutants  = $strategy->mutate($doc);

	is(scalar(@mutants), 1, 'one mutant produced for one qualifying return');
	returns_ok($mutants[0]->{id}, { type => 'string' }, 'mutant id is a plain string');
	memory_cycle_ok($mutants[0], 'ReturnUndef mutant has no reference cycles');

	done_testing();
};

subtest 'Mutation::BooleanNegation::_return_expr_span - isolated span extraction' => sub {
	my $fn = \&App::Test::Generator::Mutation::BooleanNegation::_return_expr_span;

	my $doc1 = PPI::Document->new(\"sub f { return \$self->{value}; }\n");
	my ($ret1) = @{ $doc1->find(sub { $_[1]->isa('PPI::Statement::Break') }) };
	my @span1 = $fn->($ret1);
	is(scalar(@span1), 3, 'chained hash-deref return has a three-token span, not one');

	my $doc2 = PPI::Document->new(\"sub f { return unless \$cond; }\n");
	my ($ret2) = @{ $doc2->find(sub { $_[1]->isa('PPI::Statement::Break') }) };
	is(scalar($fn->($ret2)), 0, 'bare postfix-unless return has an empty span');

	done_testing();
};

subtest 'Mutation::BooleanNegation::mutate - Mutant construction failure is skipped, not propagated' => sub {
	my $strategy = App::Test::Generator::Mutation::BooleanNegation->new();
	my $doc      = PPI::Document->new(\"sub f { return \$ok; }\n");

	Test::Mockingbird::mock('App::Test::Generator::Mutant', 'new', sub { die "boom\n" });

	my @mutants;
	lives_ok { @mutants = $strategy->mutate($doc) }
		'mutate() does not propagate a Mutant construction failure';
	is(scalar(@mutants), 0, 'the candidate mutant was skipped when construction fails');

	Test::Mockingbird::unmock('App::Test::Generator::Mutant', 'new');

	done_testing();
};

subtest 'Mutation::BooleanNegation::mutate - return shape and memory cycles' => sub {
	my $strategy = App::Test::Generator::Mutation::BooleanNegation->new();
	my $doc      = PPI::Document->new(\"sub f { return \$ok; }\n");
	my @mutants  = $strategy->mutate($doc);

	is(scalar(@mutants), 1, 'one mutant produced for one qualifying return');
	returns_ok($mutants[0]->{id}, { type => 'string' }, 'mutant id is a plain string');
	memory_cycle_ok($mutants[0], 'BooleanNegation mutant has no reference cycles');

	done_testing();
};

# ==================================================================
# App::Test::Generator::Mutant
# --------------------------------------------------
# t/Mutant.t and t/Mutant_unit.t cover every required-
# attribute croak and every accessor except two: context()
# and line_content() are never exercised by either file
# even though both are documented, real accessors used by
# Mutator's fast-mode dedup logic. Covered here, along with
# the Test::Returns/Test::Memory::Cycle checks the skill
# mandates and existing tests don't use.
# ==================================================================
subtest 'Mutant::context and Mutant::line_content - previously untested accessors' => sub {
	my $mutant = App::Test::Generator::Mutant->new(
		id          => 'TEST_ID',
		description => 'test mutant',
		original    => '==',
		line        => 5,
		transform   => sub { },
		context     => 'conditional',
		line_content => 'if ($x == $y) {',
	);

	is($mutant->context, 'conditional', 'context() returns the stored syntactic-context string');
	is($mutant->line_content, 'if ($x == $y) {', 'line_content() returns the stored raw source line');

	my $bare = App::Test::Generator::Mutant->new(
		id          => 'TEST_ID_2',
		description => 'test mutant without optional fields',
		original    => '==',
		line        => 5,
		transform   => sub { },
	);

	is($bare->context, undef, 'context() returns undef when not supplied at construction');
	is($bare->line_content, undef, 'line_content() returns undef when not supplied at construction');

	returns_ok($mutant->context, { type => 'string' }, 'context value matches its documented scalar type');
	memory_cycle_ok($mutant, 'Mutant with a transform closure has no reference cycles');

	done_testing();
};

# ==================================================================
# App::Test::Generator::Mutator -- run_tests()
# --------------------------------------------------
# new()/generate_mutants()/prepare_workspace()/apply_mutant()/
# _dedup_mutants()/_is_redundant_mutation() are all already
# covered exhaustively across t/Mutation-Mutator.t,
# t/Mutator_unit.t, t/mutator.t, and t/mutator_num_boundary.t.
# run_tests() itself, however, has zero coverage anywhere in
# the suite -- a real gap.
#
# IMPORTANT: run_tests() calls the bareword builtin system(...),
# not an imported/exported sub, so it cannot be intercepted via
# Test::Mockingbird (a plain typeglob assignment does not affect a
# bareword keyword call), nor via a runtime "local *CORE::GLOBAL::system"
# inside this subtest (that override is resolved when the *calling*
# code -- Mutator.pm -- is compiled, which already happened at the top
# of this file). Either mistake falls through to the *real*
# system('prove', '-l', 't'), which recursively re-runs the entire
# suite (including this very file) as a child process and fork-bombs
# the test run. The fix is the file-scoped $REAL_SYSTEM_HOOK dispatcher
# installed near the top of this file in a BEGIN block that runs
# before App::Test::Generator::Mutator is use'd.
# ==================================================================
subtest 'Mutator::run_tests - reflects the underlying system() exit status' => sub {
	my ($fh, $src_file) = File::Temp::tempfile(SUFFIX => '.pm', UNLINK => 1);
	print {$fh} "package RunTestsTarget;\nsub f { return 1; }\n1;\n";
	close $fh;

	my $m = App::Test::Generator::Mutator->new(file => $src_file);

	my @captured_args;
	{
		local $REAL_SYSTEM_HOOK = sub { @captured_args = @_; return 0 };
		ok($m->run_tests(), 'run_tests() returns true when system() exits 0');
	}
	is($captured_args[1], '-l', 'system() is invoked with the -l prove flag');
	is($captured_args[2], 't', 'system() is invoked against the t directory');

	{
		local $REAL_SYSTEM_HOOK = sub { return 256 };
		ok(!$m->run_tests(), 'run_tests() returns false when system() exits non-zero');
	}

	done_testing();
};

# ==================================================================
# App::Test::Generator::TestStrategy
# --------------------------------------------------
# t/TestStrategy.t already exercises every conditional branch in
# _plan_for_method exhaustively for mutation-survivor purposes.
# This module calls no non-core or imported functions (just sort/
# grep/keys on plain hashrefs), so Test::Mockingbird has nothing to
# usefully mock here. The value-add below targets the two real
# remaining gaps: the boolean_set_test flag (never referenced by
# any existing test in the suite) and the multi-candidate sort/
# tie-break logic that selects which getset input param drives the
# object_injection_test/boolean_set_test choice -- plus the
# Test::Returns/Test::Memory::Cycle coverage the skill mandates.
# ==================================================================
subtest 'TestStrategy::generate_plan - boolean_set_test for getset accessor with a boolean param' => sub {
	my $strategy = App::Test::Generator::TestStrategy->new(
		schema => {
			set_flag => {
				accessor => { type => 'getset' },
				output   => {},
				input    => { value => { type => 'boolean', position => 0 } },
			},
		},
	);
	my $plan = $strategy->generate_plan();

	ok($plan->{set_flag}{boolean_set_test}, 'boolean_set_test set for getset with boolean param');
	ok($plan->{set_flag}{getset_test}, 'getset_test also set');
	ok(!$plan->{set_flag}{object_injection_test}, 'object_injection_test not set for a boolean param');
};

subtest 'TestStrategy::generate_plan - getset param selection: lowest position wins regardless of name order' => sub {
	my $strategy = App::Test::Generator::TestStrategy->new(
		schema => {
			m => {
				accessor => { type => 'getset' },
				output   => {},
				input    => {
					zeta  => { type => 'object',  position => 2 },
					alpha => { type => 'boolean', position => 1 },
				},
			},
		},
	);
	my $plan = $strategy->generate_plan();

	ok($plan->{m}{boolean_set_test}, 'lowest-position param (alpha, boolean) wins, not zeta');
	ok(!$plan->{m}{object_injection_test}, 'higher-position object param is not selected');
};

subtest 'TestStrategy::generate_plan - getset param selection: name is the tie-break when positions are equal' => sub {
	my $strategy = App::Test::Generator::TestStrategy->new(
		schema => {
			m => {
				accessor => { type => 'getset' },
				output   => {},
				# Neither param declares a position, so both default to
				# the same sentinel (9999) and the cmp tie-break decides
				input    => {
					zeta  => { type => 'object' },
					alpha => { type => 'boolean' },
				},
			},
		},
	);
	my $plan = $strategy->generate_plan();

	ok($plan->{m}{boolean_set_test}, 'alpha sorts before zeta by name, so the boolean param wins the tie');
	ok(!$plan->{m}{object_injection_test}, 'zeta is not selected when alpha ties and sorts first');
};

subtest 'TestStrategy::generate_plan - underscore-prefixed input keys are excluded from getset param selection' => sub {
	my $strategy = App::Test::Generator::TestStrategy->new(
		schema => {
			m => {
				accessor => { type => 'getset' },
				output   => {},
				# _internal has the lowest position but must be skipped by
				# the "grep { !/^_/ }" filter, leaving "real" as the only
				# eligible candidate despite its higher position
				input    => {
					_internal => { type => 'object',  position => 0 },
					real      => { type => 'boolean', position => 5 },
				},
			},
		},
	);
	my $plan = $strategy->generate_plan();

	ok($plan->{m}{boolean_set_test}, 'underscore-prefixed candidate is excluded; "real" (boolean) is selected');
	ok(!$plan->{m}{object_injection_test}, '_internal is never considered despite its lower position');
};

subtest 'TestStrategy::_plan_for_method - direct call, return shape, and memory cycles' => sub {
	my $strategy = App::Test::Generator::TestStrategy->new();

	# Called directly as an internal helper, bypassing generate_plan(),
	# exactly as documented: "Always contains at least basic_test => 1"
	my $plan = $strategy->_plan_for_method({ output => {}, input => {} });

	returns_ok(
		$plan,
		{
			type   => 'hashref',
			schema => {
				basic_test => { type => 'integer' },
			},
		},
		'_plan_for_method() return shape matches its documented hashref-of-flags contract',
	);
	is($plan->{basic_test}, 1, '_plan_for_method() falls back to basic_test when no other flag matched');

	diag('plan keys: ' . join(', ', keys %{$plan})) if $ENV{TEST_VERBOSE};

	memory_cycle_ok($plan, '_plan_for_method() result has no reference cycles');
	memory_cycle_ok($strategy, 'TestStrategy instance has no reference cycles after use');
};

subtest 'TestStrategy::new - defaults are independent, isolated hashrefs' => sub {
	my $s1 = App::Test::Generator::TestStrategy->new();
	my $s2 = App::Test::Generator::TestStrategy->new();

	# The default thresholds/schema/plans hashrefs must not be shared
	# between instances -- mutating one must not affect the other
	$s1->{schema}{leaked} = 1;
	ok(!exists $s2->{schema}{leaked}, 'schema default hashref is not shared across instances');

	memory_cycle_ok($s1, 'first TestStrategy instance has no reference cycles');
	memory_cycle_ok($s2, 'second TestStrategy instance has no reference cycles');
};

# ==================================================================
# App::Test::Generator::Model::Method
# --------------------------------------------------
# t/Model-Method.t and t/Model-Method_unit.t already give this module
# exhaustive black-box coverage of every accessor, evidence-category/
# signal validation path, and resolve_*() branch. Two real gaps
# remain that match this skill's specific mandates:
#
#  1. resolve_confidence()'s level thresholds are only exercised with
#     scores of 0, 45, and 50 -- never at the exact threshold values
#     (20, 40) or just below them (19, 39), so a NumericBoundary
#     mutation flipping ">=" to ">" on either threshold would survive
#     undetected by the existing suite.
#  2. resolve_classification() calls $self->resolve_return_type()
#     internally (a same-module call) but no existing test isolates
#     that dependency via mocking -- every existing test drives it
#     through the real evidence-scoring algorithm instead.
# ==================================================================
subtest 'Model::Method::resolve_confidence - exact threshold boundaries' => sub {
	my %case = (
		19 => 'low',
		20 => 'medium',
		39 => 'medium',
		40 => 'high',
	);

	for my $score (sort { $a <=> $b } keys %case) {
		my $m = App::Test::Generator::Model::Method->new(
			name => 'm', source => 'sub m {}',
		);
		# A single evidence entry whose weight is exactly the score under
		# test -- avoids relying on add_evidence()'s signal-scoring rules,
		# which are irrelevant to resolve_confidence()'s own threshold logic
		$m->add_evidence(category => 'return', signal => 'returns_property', weight => $score);

		my $conf = $m->resolve_confidence;
		is($conf->{level}, $case{$score}, "score $score resolves to level '$case{$score}'");
	}
};

subtest 'Model::Method::resolve_classification - isolated from resolve_return_type via mocking' => sub {
	my %expect = (
		object   => 'chainable',
		property => 'getter',
		constant => 'constant',
	);

	for my $return_type (sort keys %expect) {
		my $m = App::Test::Generator::Model::Method->new(
			name => 'm', source => 'sub m {}',
		);

		Test::Mockingbird::mock(
			'App::Test::Generator::Model::Method',
			'resolve_return_type',
			sub { $_[0]->{return_type} = $return_type; return $return_type },
		);

		is($m->resolve_classification, $expect{$return_type},
			"mocked resolve_return_type() '$return_type' drives classification '$expect{$return_type}'");

		Test::Mockingbird::unmock('App::Test::Generator::Model::Method', 'resolve_return_type');
	}

	# An alien return_type (unreachable via resolve_return_type) now confesses
	{
		my $m = App::Test::Generator::Model::Method->new(name => 'm', source => 'sub m {}');
		Test::Mockingbird::mock(
			'App::Test::Generator::Model::Method',
			'resolve_return_type',
			sub { $_[0]->{return_type} = 'bogus'; return 'bogus' },
		);
		throws_ok { $m->resolve_classification }
			qr/invariant violation/, "mocked bogus return_type → confess fires";
		Test::Mockingbird::unmock('App::Test::Generator::Model::Method', 'resolve_return_type');
	}
};

subtest 'Model::Method::resolve_classification - does not call resolve_return_type when already resolved' => sub {
	my $m = App::Test::Generator::Model::Method->new(
		name => 'm', source => 'sub m {}',
	);
	$m->return_type('property');

	my $calls = 0;
	Test::Mockingbird::mock(
		'App::Test::Generator::Model::Method',
		'resolve_return_type',
		sub { $calls++; return 'object' },
	);

	is($m->resolve_classification, 'getter',
		'classification reflects the pre-set return_type, not a freshly resolved one');
	is($calls, 0, 'resolve_return_type() is never invoked when return_type is already defined');

	Test::Mockingbird::unmock('App::Test::Generator::Model::Method', 'resolve_return_type');
};

subtest 'Model::Method - return shapes and memory cycles across the full evidence pipeline' => sub {
	my $m = App::Test::Generator::Model::Method->new(
		name => 'process_data', source => 'sub process_data { return $self->{data}; }',
	);
	$m->absorb_legacy_output({
		type            => 'string',
		_returns_self   => 0,
		_context_aware  => 1,
		_error_return   => 'undef',
	});

	my $return_type = $m->resolve_return_type;
	returns_ok($return_type, { type => 'string' }, 'resolve_return_type() returns a plain string');

	my $classification = $m->resolve_classification;
	returns_ok($classification, { type => 'string' }, 'resolve_classification() returns a plain string');

	my $conf = $m->resolve_confidence;
	returns_ok(
		$conf,
		{
			type   => 'hashref',
			schema => {
				score => { type => 'integer' },
				level => { type => 'string' },
			},
		},
		'resolve_confidence() return shape matches its documented hashref contract',
	);

	diag("classification=$classification return_type=$return_type confidence=$conf->{level}")
		if $ENV{TEST_VERBOSE};

	memory_cycle_ok($m, 'Method instance has no reference cycles after the full evidence pipeline');
	memory_cycle_ok($m->evidence_ref, 'evidence arrayref has no reference cycles');
};

# ==================================================================
# App::Test::Generator::Sample::Module
# --------------------------------------------------
# This module has NO existing test coverage anywhere in the suite --
# it is referenced only as a documentation fixture in Generator.pm's
# SYNOPSIS, never actually exercised. Every method below is covered
# from scratch: happy path, every croak with its exact message, and
# every documented boundary. No Test::Mockingbird mocking is used --
# every method here is self-contained (only core builtins such as
# length/ref/localtime are called), so there is nothing to mock.
# ==================================================================

subtest 'Sample::Module::new - constructs a blessed instance' => sub {
	my $obj = App::Test::Generator::Sample::Module->new();
	isa_ok($obj, 'App::Test::Generator::Sample::Module');
	returns_ok(
		$obj,
		{ type => 'object', isa => 'App::Test::Generator::Sample::Module' },
		'new() return shape matches its documented API specification',
	);
	memory_cycle_ok($obj, 'new() instance has no reference cycles');
};

subtest 'Sample::Module::validate_email - happy path and exact croak messages' => sub {
	my $obj = App::Test::Generator::Sample::Module->new();

	is($obj->validate_email('user@example.com'), 1, 'valid address returns 1');

	throws_ok { $obj->validate_email(undef) } qr/^Email is required/,
		'undef email croaks with exact message';
	throws_ok { $obj->validate_email('a@b') } qr/^Email too short/,
		'below-minimum-length email croaks with exact message';
	throws_ok { $obj->validate_email('x' x ($SAMPLE_MAX_EMAIL_LEN + 1) . '@b.com') } qr/^Email too long/,
		'above-maximum-length email croaks with exact message';
	throws_ok { $obj->validate_email('no-at-sign.com') } qr/^Invalid email format/,
		'malformed email croaks with exact message';
};

subtest 'Sample::Module::validate_email - exact length boundaries' => sub {
	my $obj = App::Test::Generator::Sample::Module->new();

	# One char below the minimum must fail length, not format
	my $too_short = 'a' x ($SAMPLE_MIN_EMAIL_LEN - 1);
	throws_ok { $obj->validate_email($too_short) } qr/^Email too short/,
		'length one below minimum croaks too-short';

	# Exactly at the maximum length, well-formed, must pass
	my $local_part = 'a' x ($SAMPLE_MAX_EMAIL_LEN - length('@b.com'));
	my $exactly_max = $local_part . '@b.com';
	is(length($exactly_max), $SAMPLE_MAX_EMAIL_LEN, 'constructed fixture is exactly at the max length');
	is($obj->validate_email($exactly_max), 1, 'address at exactly the maximum length is accepted');
};

subtest 'Sample::Module::calculate_age - happy path and exact croak messages' => sub {
	my $obj = App::Test::Generator::Sample::Module->new();
	my $current_year = (localtime)[5] + 1900;

	is($obj->calculate_age($SAMPLE_MIN_BIRTH_YEAR), $current_year - $SAMPLE_MIN_BIRTH_YEAR,
		'age calculated correctly for the minimum birth year');

	throws_ok { $obj->calculate_age(undef) } qr/^Birth year required/,
		'undef birth year croaks with exact message';
	throws_ok { $obj->calculate_age('nineteen-eighty') } qr/^Birth year must be a number/,
		'non-numeric birth year croaks with exact message';
	throws_ok { $obj->calculate_age($SAMPLE_MIN_BIRTH_YEAR - 1) } qr/^Birth year out of range/,
		'birth year below the minimum croaks with exact message';
	throws_ok { $obj->calculate_age($current_year + 1) } qr/^Birth year out of range/,
		'birth year after the current year croaks with exact message';

	is($obj->calculate_age($current_year), 0, 'birth year equal to the current year gives age 0');
};

subtest 'Sample::Module::process_names - happy path, croaks, and edge cases' => sub {
	my $obj = App::Test::Generator::Sample::Module->new();

	is($obj->process_names(['Alice', 'Bob', '']), 2, 'empty-string entries are not counted');
	is($obj->process_names(['Alice', undef, 'Bob']), 2, 'undef entries are not counted');
	is($obj->process_names([]), 0, 'empty arrayref returns 0');

	throws_ok { $obj->process_names(undef) } qr/^Names required/,
		'undef names croaks with exact message';
	throws_ok { $obj->process_names('not-an-array') } qr/^Names must be an array reference/,
		'non-arrayref names croaks with exact message';
	throws_ok { $obj->process_names({}) } qr/^Names must be an array reference/,
		'hashref names croaks with exact message';
};

subtest 'Sample::Module::set_config - happy path, croaks, and storage' => sub {
	my $obj = App::Test::Generator::Sample::Module->new();

	is($obj->set_config({ timeout => 30 }), 1, 'set_config returns 1 on success');
	is_deeply($obj->{config}, { timeout => 30 }, 'config hashref is stored verbatim on the instance');

	throws_ok { $obj->set_config(undef) } qr/^Config required/,
		'undef config croaks with exact message';
	throws_ok { $obj->set_config('not-a-hash') } qr/^Config must be a hash reference/,
		'non-hashref config croaks with exact message';
	throws_ok { $obj->set_config([]) } qr/^Config must be a hash reference/,
		'arrayref config croaks with exact message';

	memory_cycle_ok($obj, 'instance has no reference cycles after storing a plain config hashref');
};

subtest 'Sample::Module::greet - happy path, default greeting, and exact croak messages' => sub {
	my $obj = App::Test::Generator::Sample::Module->new();

	is($obj->greet('Alice'), 'Hello, Alice!', 'default greeting is used when none supplied');
	is($obj->greet('Alice', 'Good morning'), 'Good morning, Alice!', 'explicit greeting overrides the default');

	throws_ok { $obj->greet(undef) } qr/^Name is required/,
		'undef name croaks with exact message';
	throws_ok { $obj->greet('x' x ($SAMPLE_MAX_NAME_LEN + 1)) } qr/^Name too long/,
		'above-maximum-length name croaks with exact message';

	is($obj->greet('x' x $SAMPLE_MIN_NAME_LEN), "Hello, " . ('x' x $SAMPLE_MIN_NAME_LEN) . '!',
		'name at exactly the minimum length is accepted');
	is($obj->greet('x' x $SAMPLE_MAX_NAME_LEN), "Hello, " . ('x' x $SAMPLE_MAX_NAME_LEN) . '!',
		'name at exactly the maximum length is accepted');
};

subtest 'Sample::Module::greet - falsy but defined greeting falls back to the default' => sub {
	my $obj = App::Test::Generator::Sample::Module->new();

	# The "||=" default applies to ANY falsy greeting, not just undef --
	# an empty string explicitly passed is replaced with 'Hello' too
	is($obj->greet('Alice', ''), 'Hello, Alice!', 'empty-string greeting falls back to the default');
	is($obj->greet('Alice', 0), 'Hello, Alice!', 'zero greeting falls back to the default');
};

subtest 'Sample::Module::check_flag - normalises truthy and falsy values to strict 1/0' => sub {
	my $obj = App::Test::Generator::Sample::Module->new();

	is($obj->check_flag(1), 1, 'truthy 1 normalises to 1');
	is($obj->check_flag('yes'), 1, 'truthy string normalises to 1');
	is($obj->check_flag(0), 0, 'falsy 0 normalises to 0');
	is($obj->check_flag(''), 0, 'falsy empty string normalises to 0');
	is($obj->check_flag(undef), 0, 'undef normalises to 0');
};

subtest 'Sample::Module::validate_score - happy path, croaks, and threshold boundary' => sub {
	my $obj = App::Test::Generator::Sample::Module->new();

	is($obj->validate_score(75.5), 'Pass', 'score above the pass threshold returns Pass');
	is($obj->validate_score(45.0), 'Fail', 'score below the pass threshold returns Fail');

	throws_ok { $obj->validate_score(undef) } qr/^Score is required/,
		'undef score croaks with exact message';
	throws_ok { $obj->validate_score('abc') } qr/^Score must be numeric/,
		'non-numeric score croaks with exact message';
	throws_ok { $obj->validate_score('1.2.3') } qr/^Score must be numeric/,
		'malformed multi-dot score croaks with exact message';

	# Note: the numeric-format regex (\d+\.?\d* | \.\d+) never matches a
	# leading minus sign, and $MIN_SCORE is 0.0 -- so there is no
	# syntactically-numeric value below the minimum, and the lower arm
	# of the range check is reached only via the boundary itself (below).
	# A below-minimum *negative* score therefore always croaks "must be
	# numeric" first, never "out of range" -- there is no test for that
	# specific croak message on the low end for this reason.
	throws_ok { $obj->validate_score(-1) } qr/^Score must be numeric/,
		'a negative score croaks as non-numeric, since the format regex excludes a leading minus sign';
	throws_ok { $obj->validate_score($SAMPLE_MAX_SCORE + 1) } qr/^Score out of range/,
		'above-maximum score croaks with exact message';

	# Exact pass-threshold boundary -- a NumericBoundary mutation flipping
	# ">=" to ">" on $PASS_THRESHOLD would survive without this assertion
	is($obj->validate_score($SAMPLE_PASS_THRESHOLD), 'Pass',
		'score exactly at the pass threshold returns Pass, not Fail');
	is($obj->validate_score($SAMPLE_PASS_THRESHOLD - 0.1), 'Fail',
		'score just below the pass threshold returns Fail');

	# Exact min/max range boundaries -- a NumericBoundary mutation flipping
	# ">=" / "<=" to ">" / "<" on $MIN_SCORE or $MAX_SCORE would wrongly
	# croak "Score out of range" for these in-range edge values
	lives_ok { $obj->validate_score($SAMPLE_MIN_SCORE) } 'score exactly at the minimum does not croak';
	lives_ok { $obj->validate_score($SAMPLE_MAX_SCORE) } 'score exactly at the maximum does not croak';

	# Leading-dot decimal form is explicitly accepted per the regex
	is($obj->validate_score('.5'), 'Fail', 'leading-dot decimal score is accepted as numeric');
};

subtest 'Sample::Module::mysterious_method - deliberately unvalidated, doubles its input' => sub {
	my $obj = new_ok('App::Test::Generator::Sample::Module');

	is($obj->mysterious_method(21), 42, 'numeric input is doubled');
	is($obj->mysterious_method(-5), -10, 'negative numeric input is doubled');
	is($obj->mysterious_method(0), 0, 'zero input is doubled to zero');

	# POD explicitly documents that non-numeric input triggers a Perl
	# warning rather than a die -- this is the fixture's intended
	# behaviour (used to test SchemaExtractor's low-confidence heuristic
	# for under-validated methods), so the test asserts a warning is
	# raised and execution continues, not that it dies
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, $_[0] };
	my $result;
	lives_ok { $result = $obj->mysterious_method('not-a-number') }
		'non-numeric input does not die, per the documented fixture behaviour';
	is($result, 0, q{non-numeric string is treated as 0 by Perl's numeric coercion, doubled to 0});
	ok(scalar(@warnings) > 0, 'non-numeric input triggers at least one Perl warning, as documented');
};

# --------------------------------------------------
# Devel::App::Test::Generator::LCSAJ::Runtime
#
# t/LCSAJ-Runtime.t already covers DB::DB()'s abs_path() memoisation
# and basic hit recording, so these subtests focus on the branches that
# file does not exercise: _normalize() in isolation, the self-exclusion
# guard, the %TARGET allow-list filter, _write_results() (including the
# autodie-disabled open()/croak path fixed in this session), and the
# BEGIN-time LCSAJ_TARGETS env-var parsing, which can only be observed
# by re-loading the module in a fresh child process.
# --------------------------------------------------
subtest 'Devel::App::Test::Generator::LCSAJ::Runtime::_normalize - path canonicalisation' => sub {
	is(
		Devel::App::Test::Generator::LCSAJ::Runtime::_normalize('/home/user/proj/blib/lib/Foo/Bar.pm'),
		'lib/Foo/Bar.pm',
		'a blib/lib/ prefixed path is stripped down to lib/...'
	);
	is(
		Devel::App::Test::Generator::LCSAJ::Runtime::_normalize('/home/user/proj/lib/Foo/Bar.pm'),
		'lib/Foo/Bar.pm',
		'a plain lib/ prefixed path is stripped down to lib/...'
	);
	is(
		Devel::App::Test::Generator::LCSAJ::Runtime::_normalize('lib/Foo/Bar.pm'),
		'lib/Foo/Bar.pm',
		'a path already in lib/... form is left unchanged'
	);
	is(
		Devel::App::Test::Generator::LCSAJ::Runtime::_normalize('/home/user/lib/proj/lib/Foo/Bar.pm'),
		'lib/Foo/Bar.pm',
		q{a path containing "lib/" more than once is stripped at the rightmost (greediest) occurrence}
	);
};

subtest 'Devel::App::Test::Generator::LCSAJ::Runtime::DB::DB - self-exclusion guard' => sub {
	# Under the dashboard's -d: pass the debugger calls DB::DB() before each
	# statement too; $DB::single = 0 stops it, so only the direct calls count
	local $DB::single = 0;
	local %Devel::App::Test::Generator::LCSAJ::Runtime::HITS = ();
	local %Devel::App::Test::Generator::LCSAJ::Runtime::NORM_CACHE = (
		'FAKE_RUNTIME_CALLER' => 'lib/Devel/App/Test/Generator/LCSAJ/Runtime.pm',
	);

	# A #line directive lets us make caller(0) report an arbitrary
	# filename from inside eval'd code, without needing a second real
	# file on disk -- the cached normalised path is what the exclusion
	# regex actually matches against
	eval qq{#line 1 "FAKE_RUNTIME_CALLER"\nDB::DB();};
	is($@, '', 'DB::DB() does not die when called against its own normalised path') or diag($@);

	ok(
		!exists $Devel::App::Test::Generator::LCSAJ::Runtime::HITS{'lib/Devel/App/Test/Generator/LCSAJ/Runtime.pm'},
		'DB::DB() never records a hit against its own module path'
	);
};

subtest 'Devel::App::Test::Generator::LCSAJ::Runtime::DB::DB - %TARGET allow-list filtering' => sub {
	local $DB::single = 0;
	local %Devel::App::Test::Generator::LCSAJ::Runtime::HITS = ();
	local %Devel::App::Test::Generator::LCSAJ::Runtime::NORM_CACHE = ();
	local %Devel::App::Test::Generator::LCSAJ::Runtime::TARGET = (
		'lib/SomeOtherModule.pm' => 1,
	);

	DB::DB();

	# DB::DB() resolves $file through abs_path() before normalising, so
	# the cache/comparison key here must be built the same way -- using
	# _normalize(__FILE__) directly (skipping abs_path) would compare a
	# relative path against DB::DB()'s absolute one and never match
	my $this_file = Devel::App::Test::Generator::LCSAJ::Runtime::_normalize(Cwd::abs_path(__FILE__));
	ok(
		!exists $Devel::App::Test::Generator::LCSAJ::Runtime::HITS{$this_file},
		'a populated %TARGET that excludes this file suppresses recording for it'
	);

	%Devel::App::Test::Generator::LCSAJ::Runtime::TARGET = ($this_file => 1);
	my $hit_line = __LINE__ + 1;
	DB::DB();
	is(
		$Devel::App::Test::Generator::LCSAJ::Runtime::HITS{$this_file}{$hit_line},
		1,
		'adding this file to %TARGET allows the next call to record a hit for it'
	);
};

subtest 'Devel::App::Test::Generator::LCSAJ::Runtime::_write_results - skips IO when %HITS is empty' => sub {
	local %Devel::App::Test::Generator::LCSAJ::Runtime::HITS = ();

	my $make_path_calls = 0;
	Test::Mockingbird::mock(
		'Devel::App::Test::Generator::LCSAJ::Runtime',
		'make_path',
		sub { $make_path_calls++; return 1 },
	);
	Devel::App::Test::Generator::LCSAJ::Runtime::_write_results();
	is($make_path_calls, 0, '_write_results() returns immediately, before touching the filesystem, when %HITS is empty');
	Test::Mockingbird::unmock('Devel::App::Test::Generator::LCSAJ::Runtime', 'make_path');
};

subtest 'Devel::App::Test::Generator::LCSAJ::Runtime::_write_results - writes a well-formed per-PID JSON file' => sub {
	my $orig_cwd = getcwd();
	my $tmp = File::Temp::tempdir(CLEANUP => 1);

	local %Devel::App::Test::Generator::LCSAJ::Runtime::HITS = (
		'lib/Foo/Bar.pm' => { 10 => 3, 12 => 1 },
	);

	eval {
		chdir $tmp or die "cannot chdir to $tmp: $!";
		Devel::App::Test::Generator::LCSAJ::Runtime::_write_results();
	};
	my $err = $@;
	chdir $orig_cwd or croak "cannot chdir back to $orig_cwd: $!";
	is($err, '', '_write_results() does not die for a normal, writable target') or diag($err);

	my $out_file = "$tmp/cover_html/lcsaj_hits/hits_$$.json";
	ok(-e $out_file, 'a per-PID JSON file is written under cover_html/lcsaj_hits, named with the current PID');

	no autodie qw(open);
	open my $fh, '<', $out_file or croak "cannot read back $out_file: $!";
	local $/;
	my $content = <$fh>;
	close $fh;

	my $decoded = decode_json($content);
	is_deeply(
		$decoded,
		{ 'lib/Foo/Bar.pm' => { 10 => 3, 12 => 1 } },
		'the written JSON round-trips back to the exact %HITS structure that was serialised'
	);

	memory_cycle_ok(\%Devel::App::Test::Generator::LCSAJ::Runtime::HITS, '%HITS holds no circular references');
};

subtest 'Devel::App::Test::Generator::LCSAJ::Runtime::_write_results - croaks with the documented message when open() fails' => sub {
	my $orig_cwd = getcwd();
	my $tmp = File::Temp::tempdir(CLEANUP => 1);

	local %Devel::App::Test::Generator::LCSAJ::Runtime::HITS = (
		'lib/Foo/Bar.pm' => { 10 => 1 },
	);

	eval {
		chdir $tmp or die "cannot chdir to $tmp: $!";

		# Pre-create the exact target path as a directory, not a file --
		# open() for write against a directory portably fails on every
		# platform this module supports, without relying on chmod-based
		# permission tricks that behave differently when run as root
		my $out_file = "cover_html/lcsaj_hits/hits_$$.json";
		make_path($out_file);

		throws_ok { Devel::App::Test::Generator::LCSAJ::Runtime::_write_results() }
			qr/^Cannot write \Q$out_file\E: /,
			'_write_results() croaks with the exact documented message when open() fails';
	};
	my $err = $@;
	chdir $orig_cwd or croak "cannot chdir back to $orig_cwd: $!";
	is($err, '', 'no unexpected exception escaped the eval wrapper') or diag($err);
};

subtest 'Devel::App::Test::Generator::LCSAJ::Runtime - BEGIN-time LCSAJ_TARGETS parsing' => sub {
	# %TARGET is populated once, at compile time, from $ENV{LCSAJ_TARGETS}.
	# That BEGIN block cannot be re-run against this already-loaded module,
	# so it is exercised by loading a fresh copy of the module in a child
	# process with the env var pre-set, then reading back %TARGET -- a
	# single bounded perl -e invocation, not a recursive test/prove run
	my $targets = join($Config{path_sep}, '/build/blib/lib/Foo.pm', '/home/user/proj/lib/Bar.pm', "\n");
	local $ENV{LCSAJ_TARGETS} = $targets;

	# List-form system() under capture_merged(), not qx{}/backticks --
	# qx{} always goes through a shell, and a shell-quoted '...' -e
	# argument that works under sh/bash is invalid syntax for
	# cmd.exe on Windows (single quotes are not its quoting
	# character), which previously made the child perl process fail
	# to parse its own -e script.
	my @inc_args = map { ('-I', $_) } @INC;
	my $code = 'print join(q{,}, sort keys %Devel::App::Test::Generator::LCSAJ::Runtime::TARGET)';
	my ($output, $exit) = capture_merged {
		system($^X, @inc_args, '-MDevel::App::Test::Generator::LCSAJ::Runtime', '-e', $code);
	};
	is($exit, 0, 'the child process exits cleanly') or diag($output);
	is(
		$output,
		'lib/Bar.pm,lib/Foo.pm',
		'LCSAJ_TARGETS entries are normalised (blib/lib and lib stripped) and stray trailing newlines are removed'
	);
};

subtest 'Devel::App::Test::Generator::LCSAJ::Runtime - Windows separators' => sub {
	my $norm = \&Devel::App::Test::Generator::LCSAJ::Runtime::_normalize;
	is($norm->('D:\\a\\proj\\blib\\lib\\Foo\\Bar.pm'), 'lib/Foo/Bar.pm', 'backslashed blib path');
	is($norm->('C:\\proj\\lib\\Foo.pm'), 'lib/Foo.pm', 'backslashed lib path');
	is($norm->('C:/proj\\lib/Foo\\Bar.pm'), 'lib/Foo/Bar.pm', 'mixed separators');
	is($norm->('/home/user/proj/lib/Foo.pm'), 'lib/Foo.pm', 'Unix path unchanged');

	# No drive letters: on Unix path_sep is ':' and would split them
	local $ENV{LCSAJ_TARGETS} = join($Config{path_sep}, '\\a\\proj\\blib\\lib\\Foo.pm', '\\proj\\lib\\Bar\\Baz.pm');
	my @inc_args = map { ('-I', $_) } @INC;
	my $code = 'print join(q{,}, sort keys %Devel::App::Test::Generator::LCSAJ::Runtime::TARGET)';
	my ($output, $exit) = capture_merged {
		system($^X, @inc_args, '-MDevel::App::Test::Generator::LCSAJ::Runtime', '-e', $code);
	};
	is($exit, 0, 'the child process exits cleanly') or diag($output);
	is($output, 'lib/Bar/Baz.pm,lib/Foo.pm', 'backslashed LCSAJ_TARGETS entries are normalised');
};

# Clear %HITS so this module's END block (_write_results) does not write
# a stray hits_$$.json file into the real project tree when this test
# script itself exits
%Devel::App::Test::Generator::LCSAJ::Runtime::HITS = ();

# --------------------------------------------------
# App::Test::Generator::Emitter::Perl
#
# t/Emitter-Perl.t and t/Emitter-Perl_unit.t already exhaustively cover
# every emitted code block and every plan-flag combination, but use only
# loose (unanchored) regex matches on croak messages and never use
# Test::Mockingbird, Test::Returns, or Test::Memory::Cycle. These
# subtests add: exact (anchored) croak-message assertions, dispatch-only
# isolation of _emit_method_tests() via mocking every _emit_*_test sub
# (so the dispatch logic is verified independently of what those subs
# actually emit), the never-before-tested predicate_test flag, the
# never-before-tested case of a method entirely absent from %schema,
# and returns_ok/memory_cycle_ok coverage.
# --------------------------------------------------
subtest 'Emitter::Perl::new - exact croak messages' => sub {
	throws_ok { App::Test::Generator::Emitter::Perl->new(plans => {}, package => 'Foo') }
		qr/^schema required at /, 'missing schema croaks with the exact documented message';
	throws_ok { App::Test::Generator::Emitter::Perl->new(schema => {}, package => 'Foo') }
		qr/^plans required at /, 'missing plans croaks with the exact documented message';
	throws_ok { App::Test::Generator::Emitter::Perl->new(schema => {}, plans => {}) }
		qr/^package required at /, 'missing package croaks with the exact documented message';

	my $bad_package = "Evil'); system('touch /tmp/pwned'); #";
	throws_ok { App::Test::Generator::Emitter::Perl->new(schema => {}, plans => {}, package => $bad_package) }
		qr/^package '\Q$bad_package\E' is not a valid Perl package name at /,
		'an invalid package name croaks with the exact interpolated message';
};

subtest 'Emitter::Perl::new - return value shape and no memory cycles' => sub {
	my $emitter = App::Test::Generator::Emitter::Perl->new(
		schema  => { foo => { input => {}, output => {} } },
		plans   => { foo => { basic_test => 1 } },
		package => 'My::Module',
	);
	returns_ok($emitter, { type => 'object', isa => 'App::Test::Generator::Emitter::Perl' },
		'new() returns a blessed Emitter::Perl instance');
	memory_cycle_ok($emitter, 'new() builds an object with no circular references');
};

subtest 'Emitter::Perl::_emit_method_tests - exact croak message for an invalid method name' => sub {
	my $emitter = App::Test::Generator::Emitter::Perl->new(
		schema => {}, plans => { 'not an identifier' => { basic_test => 1 } }, package => 'My::Module',
	);
	throws_ok { $emitter->_emit_method_tests('not an identifier') }
		qr/^method 'not an identifier' is not a valid Perl identifier at /,
		'a non-identifier method name croaks with the exact documented message';
};

subtest 'Emitter::Perl::_emit_method_tests - dispatches only to the _emit_*_test subs flagged in the plan' => sub {
	# Mock every dispatch target so this subtest isolates _emit_method_tests()'s
	# branching logic from what each individual _emit_*_test sub actually emits
	my %calls;
	for my $sub (qw(
		_emit_basic_test _emit_getter_test _emit_setter_test _emit_getset_test
		_emit_chaining_test _emit_error_test _emit_context_test
		_emit_object_injection_test _emit_boolean_test _emit_void_test
	)) {
		Test::Mockingbird::mock(
			'App::Test::Generator::Emitter::Perl',
			$sub,
			sub { $calls{$sub}++; return "[$sub]" },
		);
	}

	my $emitter = App::Test::Generator::Emitter::Perl->new(
		schema => {},
		plans  => { foo => { getter_test => 1, chaining_test => 1 } },
		package => 'My::Module',
	);
	%calls = ();
	my $code = $emitter->_emit_method_tests('foo');

	is($calls{_emit_getter_test},   1, 'getter_test flag dispatches to _emit_getter_test exactly once');
	is($calls{_emit_chaining_test}, 1, 'chaining_test flag dispatches to _emit_chaining_test exactly once');
	for my $unset (qw(
		_emit_basic_test _emit_setter_test _emit_getset_test _emit_error_test
		_emit_context_test _emit_object_injection_test _emit_boolean_test _emit_void_test
	)) {
		ok(!exists $calls{$unset}, "unset flag never dispatches to $unset");
	}
	like($code, qr/\Q[_emit_getter_test]\E/,   'dispatched getter output is included in the assembled code');
	like($code, qr/\Q[_emit_chaining_test]\E/, 'dispatched chaining output is included in the assembled code');

	%calls = ();
	$emitter = App::Test::Generator::Emitter::Perl->new(
		schema => {}, plans => { foo => { predicate_test => 1 } }, package => 'My::Module',
	);
	$emitter->_emit_method_tests('foo');
	is($calls{_emit_boolean_test}, 1,
		'the predicate_test flag alone (without boolean_test) also dispatches to _emit_boolean_test');

	for my $sub (qw(
		_emit_basic_test _emit_getter_test _emit_setter_test _emit_getset_test
		_emit_chaining_test _emit_error_test _emit_context_test
		_emit_object_injection_test _emit_boolean_test _emit_void_test
	)) {
		Test::Mockingbird::unmock('App::Test::Generator::Emitter::Perl', $sub);
	}
};

subtest 'Emitter::Perl::_emit_getset_test - a method entirely absent from %schema falls back to a string round-trip' => sub {
	my $emitter = App::Test::Generator::Emitter::Perl->new(
		schema => {}, plans => { foo => { getset_test => 1 } }, package => 'My::Module',
	);
	my $result;
	lives_ok { $result = $emitter->_emit_getset_test('foo') }
		'_emit_getset_test() does not die when the method has no entry in %schema at all';
	my $expected_line = q{is($obj->foo(), 'value', 'foo get/set works')};
	like($result, qr/\Q$expected_line\E/,
		'absent schema falls through to the default string get/set round-trip');
};

subtest 'Emitter::Perl::emit - full pipeline return value and memory-cycle safety' => sub {
	my $emitter = App::Test::Generator::Emitter::Perl->new(
		schema => { greet => { input => {}, output => {} } },
		plans  => { greet => { basic_test => 1, getter_test => 1 } },
		package => 'My::Module',
	);
	my $code = $emitter->emit();
	returns_ok($code, { type => 'string' }, 'emit() returns a string');
	like($code, qr/done_testing\(\);\s*\z/, 'emit() output ends with the done_testing() footer');
	memory_cycle_ok($emitter, 'emit() leaves the emitter free of circular references');
};

# ==================================================================
# App::Test::Generator::Template
#
# This module's own package code is a single thin wrapper,
# get_data_section(), around Data::Section::Simple::get_data_section().
# Everything else in the .pm file is __DATA__ template text (test.tt)
# rendered into *generated* downstream test files at runtime -- those
# embedded helper subs (rand_str, fuzz_inputs, etc.) never belong to the
# App::Test::Generator::Template namespace, so they are out of scope
# here; t/app.t exercises them indirectly by rendering and running the
# generated harnesses. t/Template.t and t/Template_unit.t already cover
# both call styles and the unknown-template/undef-argument cases by
# value, so this section adds only what those files do not: a mocked
# dispatch-isolation test pinning down exactly which arguments reach
# Data::Section::Simple::get_data_section() for each call style, plus
# Test::Returns/Test::Memory::Cycle coverage.
# ==================================================================
subtest 'Template::get_data_section - dispatch isolation via mocked Data::Section::Simple' => sub {
	my @captured;
	Test::Mockingbird::mock(
		'Data::Section::Simple::get_data_section',
		sub { @captured = @_; return 'mocked-content'; },
	);

	@captured = ();
	App::Test::Generator::Template->get_data_section('test.tt');
	is_deeply(\@captured, ['test.tt'],
		'class-method call strips the leading class name before delegating, passing on only the template name');

	@captured = ();
	App::Test::Generator::Template::get_data_section('test.tt');
	is_deeply(\@captured, ['test.tt'],
		'plain function call passes the template name through unchanged');

	@captured = ();
	App::Test::Generator::Template::get_data_section();
	is_deeply(\@captured, [undef],
		'a no-argument call still forwards a single undef element, since $_[0] is read (not shifted) when it is not the package name');

	Test::Mockingbird::unmock('Data::Section::Simple::get_data_section');
};

subtest 'Template::get_data_section - return value and memory-cycle safety' => sub {
	my $result = App::Test::Generator::Template->get_data_section('test.tt');
	returns_ok($result, { type => 'scalarref' }, 'get_data_section() returns a scalarref');
	memory_cycle_ok($result, 'get_data_section() result is free of circular references');
};

# ==================================================================
# App::Test::Generator::_assert_identifier
#
# Security-critical guard (see CLAUDE.md): every module/function/
# transform/field name spliced unescaped into generated test source
# passes through here first. No existing test file (t/Generator.t,
# t/Generator_unit.t) exercises this function at all, so this section
# is full by-value coverage rather than a value-add narrowing.
# ==================================================================
subtest 'Generator::_assert_identifier - accepts well-formed identifiers' => sub {
	my $fn = \&App::Test::Generator::_assert_identifier;

	is($fn->('foo', 'name'), 'foo', 'a plain bareword identifier is returned unchanged');
	is($fn->('_private', 'name'), '_private', 'a leading underscore is accepted');
	is($fn->('Foo123', 'name'), 'Foo123', 'letters and digits after the first character are accepted');
};

subtest 'Generator::_assert_identifier - package => 1 additionally allows "::" separators' => sub {
	my $fn = \&App::Test::Generator::_assert_identifier;

	is($fn->('Foo::Bar', 'module', package => 1), 'Foo::Bar',
		'a "::"-separated package name is accepted when package => 1');
	is($fn->('DB::DB', 'function', package => 1), 'DB::DB',
		'a fully-qualified sub name such as DB::DB is accepted when package => 1');

	throws_ok { $fn->('Foo::Bar', 'module') } qr/^App::Test::Generator: module 'Foo::Bar' is not a valid Perl identifier at /,
		'without package => 1, a "::"-separated name is rejected with the exact documented message';
};

subtest 'Generator::_assert_identifier - croaks with the exact message for missing or empty names' => sub {
	my $fn = \&App::Test::Generator::_assert_identifier;

	throws_ok { $fn->(undef, 'module') } qr/^App::Test::Generator: module is missing or empty at /,
		'undef name croaks with the exact documented message';
	throws_ok { $fn->('', 'function') } qr/^App::Test::Generator: function is missing or empty at /,
		'empty-string name croaks with the exact documented message';
};

subtest 'Generator::_assert_identifier - rejects injection payloads even with package => 1' => sub {
	my $fn = \&App::Test::Generator::_assert_identifier;

	for my $payload ("Foo'; system('rm -rf /'); '", 'Foo::Bar()', 'Foo::Bar; 1', 'Foo Bar', '1Foo') {
		throws_ok { $fn->($payload, 'module', package => 1) }
			qr/^App::Test::Generator: module '\Q$payload\E' is not a valid Perl identifier at /,
			"payload '$payload' is rejected even with package => 1";
	}
};

subtest 'Generator::_assert_identifier - return value shape' => sub {
	my $fn = \&App::Test::Generator::_assert_identifier;
	returns_ok($fn->('foo', 'name'), { type => 'string' }, '_assert_identifier() returns a plain string on success');
};

# ==================================================================
# App::Test::Generator::_perl_quote - circular-reference depth guard
#
# The depth > 100 croak in _perl_quote() is unreachable through any
# single-level call from the public perl_quote() wrapper (which always
# starts at depth 0), but is reachable legitimately by feeding
# perl_quote() a sufficiently deep arrayref-of-arrayrefs -- no need to
# call the private _perl_quote() directly with a fabricated depth.
# ==================================================================
subtest 'Generator::perl_quote - croaks on a structure nested past the recursion limit' => sub {
	Readonly my $DEPTH_BEYOND_LIMIT => 101;

	my $deeply_nested = [];
	my $cursor = $deeply_nested;
	for (1 .. $DEPTH_BEYOND_LIMIT) {
		push @{$cursor}, [];
		$cursor = $cursor->[0];
	}

	throws_ok { App::Test::Generator::perl_quote($deeply_nested) }
		qr/^perl_quote: structure too deeply nested \(circular reference\?\) at /,
		'an arrayref nested past the recursion limit croaks with the exact documented message';
};

# ==================================================================
# App::Test::Generator::_validate_config - dispatch isolation
#
# t/Generator.t already covers _validate_config() exhaustively by
# value. The one mandated technique missing there is mocking the four
# delegate validators to pin down exactly which ones run under which
# input shape, independent of what each delegate actually does.
# ==================================================================
subtest 'Generator::_validate_config - dispatches to input validators only when input is defined' => sub {
	my %calls;
	for my $sub (qw(_validate_input_params _validate_input_positions _validate_input_semantics _validate_transform_properties)) {
		Test::Mockingbird::mock(
			'App::Test::Generator',
			$sub,
			sub { $calls{$sub}++; return; },
		);
	}

	%calls = ();
	App::Test::Generator::_validate_config({ function => 'foo' });
	ok(!exists $calls{_validate_input_params}, 'no input section means _validate_input_params is never dispatched');

	%calls = ();
	App::Test::Generator::_validate_config({ function => 'foo', input => { x => { type => 'string' } } });
	is($calls{_validate_input_params},   1, 'a defined input section dispatches to _validate_input_params exactly once');
	is($calls{_validate_input_positions}, 1, 'a defined input section dispatches to _validate_input_positions exactly once');
	is($calls{_validate_input_semantics}, 1, 'a defined input section dispatches to _validate_input_semantics exactly once');

	%calls = ();
	App::Test::Generator::_validate_config({
		function   => 'foo',
		transforms => { t1 => { properties => ['length'] } },
	});
	is($calls{_validate_transform_properties}, 1,
		'a hashref transforms section dispatches to _validate_transform_properties exactly once');

	for my $sub (qw(_validate_input_params _validate_input_positions _validate_input_semantics _validate_transform_properties)) {
		Test::Mockingbird::unmock('App::Test::Generator', $sub);
	}
};

# ==================================================================
# App::Test::Generator::SchemaExtractor
#
# t/SchemaExtractor.t, t/SchemaExtractor_unit.t, t/SchemaExtractor_function.t,
# and t/SchemaExtractor_signature_exec.t already cover the public API and
# most internal helpers by value via extract_all(). The subtests below
# target the handful of internal helpers those files never reach at all:
# _analysis_error, _ppi, _extract_type_params_schema, _extract_function_name,
# _map_formal_input_type, _analyze_output, _extract_defaults_from_pod,
# _analyze_advanced_types, _parse_modern_signature, _detect_dependencies,
# _write_schema, _check_inheritance_for_constructor,
# _detect_constructor_requirements, _detect_external_object_dependency,
# _extract_default_value, and _log.
# ==================================================================

subtest 'SchemaExtractor::_analysis_error - croaks with module/method/file context' => sub {
	my $e = bless { _package_name => 'My::Pkg', input_file => '/tmp/foo.pm' },
		'App::Test::Generator::SchemaExtractor';

	throws_ok { $e->_analysis_error(method => 'frobnicate', message => 'Something broke') }
		qr{^Something broke\n  Module: My::Pkg\n  Method: frobnicate\n  File:   /tmp/foo\.pm\n at },
		'croak message includes the message, module, method, and file, in that exact layout';
};

subtest 'SchemaExtractor::_analysis_error - defaults to UNKNOWN for absent context fields' => sub {
	my $e = bless {}, 'App::Test::Generator::SchemaExtractor';

	throws_ok { $e->_analysis_error() }
		qr{^Analysis error\n  Module: UNKNOWN\n  Method: UNKNOWN\n  File:   UNKNOWN\n at },
		'missing method/message/_package_name/input_file all fall back to their documented defaults';
};

subtest 'SchemaExtractor::_ppi - parses a code string once and caches the result per instance' => sub {
	my $e = bless {}, 'App::Test::Generator::SchemaExtractor';

	my $code = "package Foo;\nsub bar { return 1 }\n1;\n";
	my $doc1 = $e->_ppi($code);
	isa_ok($doc1, 'PPI::Document', 'a code string is parsed into a PPI::Document');

	my $doc2 = $e->_ppi($code);
	is($doc2, $doc1, 'a second call with the identical code string returns the cached document, not a fresh parse');
};

subtest 'SchemaExtractor::_ppi - returns an object that already supports find() unchanged' => sub {
	my $e = bless {}, 'App::Test::Generator::SchemaExtractor';

	my $already_parsed = PPI::Document->new(\"package Foo;\n1;\n");
	my $result = $e->_ppi($already_parsed);
	is($result, $already_parsed, 'an object with a find() method is returned as-is, bypassing the cache entirely');
};

subtest 'SchemaExtractor::_extract_type_params_schema - dispatch isolation and short-circuit on first falsy step' => sub {
	my $e = bless { _document => bless({}, 'Fake::Doc') }, 'App::Test::Generator::SchemaExtractor';
	my @calls;

	my @steps = qw(_extract_function_name _find_signature_statement _extract_signature_expression _compile_signature_isolated _build_schema_from_meta);
	Test::Mockingbird::mock('App::Test::Generator::SchemaExtractor', '_extract_function_name', sub { push @calls, '_extract_function_name'; return 'foo'; });
	Test::Mockingbird::mock('App::Test::Generator::SchemaExtractor', '_find_signature_statement', sub { push @calls, '_find_signature_statement'; return undef; });
	Test::Mockingbird::mock('App::Test::Generator::SchemaExtractor', '_extract_signature_expression', sub { push @calls, '_extract_signature_expression'; return 'unused'; });
	Test::Mockingbird::mock('App::Test::Generator::SchemaExtractor', '_compile_signature_isolated', sub { push @calls, '_compile_signature_isolated'; return {}; });
	Test::Mockingbird::mock('App::Test::Generator::SchemaExtractor', '_build_schema_from_meta', sub { push @calls, '_build_schema_from_meta'; return { input => {} }; });

	my $result = $e->_extract_type_params_schema('sub foo { ... }');
	is($result, undef, 'returns undef when _find_signature_statement returns falsy');
	is_deeply(\@calls, [qw(_extract_function_name _find_signature_statement)],
		'short-circuits immediately after the first falsy step, never calling the later steps');

	@calls = ();
	Test::Mockingbird::mock('App::Test::Generator::SchemaExtractor', '_find_signature_statement', sub { push @calls, '_find_signature_statement'; return bless {}, 'Fake::Stmt'; });
	$result = $e->_extract_type_params_schema('sub foo { ... }');
	is_deeply($result, { input => {} }, 'returns the final step result when every step succeeds');
	is_deeply(\@calls, \@steps, 'calls all five steps in documented order when none are falsy');

	Test::Mockingbird::unmock('App::Test::Generator::SchemaExtractor', $_) for @steps;
};

subtest 'SchemaExtractor::_extract_type_params_schema - returns immediately when there is no _document' => sub {
	my $e = bless {}, 'App::Test::Generator::SchemaExtractor';
	Test::Mockingbird::mock('App::Test::Generator::SchemaExtractor', '_extract_function_name', sub { return 'foo'; });
	is($e->_extract_type_params_schema('sub foo {}'), undef, 'no _document means no signature lookup is even attempted');
	Test::Mockingbird::unmock('App::Test::Generator::SchemaExtractor', '_extract_function_name');
};

subtest 'SchemaExtractor::_extract_function_name - extracts the sub name from the start of a method body' => sub {
	my $e = bless {}, 'App::Test::Generator::SchemaExtractor';

	is($e->_extract_function_name("sub foo { return 1; }"), 'foo', 'a simple one-line sub declaration is matched');
	is($e->_extract_function_name("\n\tsub  bar_baz2 {\n\t\treturn;\n\t}"), 'bar_baz2',
		'leading whitespace and extra spaces before the name are tolerated');
	is($e->_extract_function_name("my \$x = 1; sub foo {}"), undef,
		'returns undef when "sub NAME" does not occur at the very start of the string');
	is($e->_extract_function_name(''), undef, 'returns undef for an empty string');
};

subtest 'SchemaExtractor::_map_formal_input_type - maps formal spec type fragments to canonical ATG types' => sub {
	my $e = bless {}, 'App::Test::Generator::SchemaExtractor';

	is($e->_map_formal_input_type(q{type=>'scalar'}), 'string', 'scalar maps to string');
	is($e->_map_formal_input_type(q{type => "Integer"}), 'integer', 'case is folded before lookup');
	is($e->_map_formal_input_type(q{type => 'scalar | scalarref'}), 'string',
		'a union type resolves to the first recognised alternative');
	is($e->_map_formal_input_type(q{type => 'bogus'}), undef, 'an unrecognised type name returns undef');
	is($e->_map_formal_input_type(q{name => 'x'}), undef, 'a spec fragment with no type key returns undef');
};

subtest 'SchemaExtractor::_analyze_output - dispatch isolation, conditional _validate_output, and empty fallback' => sub {
	my $e = bless {}, 'App::Test::Generator::SchemaExtractor';
	my @detectors = qw(_analyze_output_from_pod _analyze_output_from_code _enhance_boolean_detection _detect_list_context _detect_void_context _detect_chaining_pattern _detect_error_conventions);
	my @calls;

	for my $sub (@detectors, '_validate_output') {
		Test::Mockingbird::mock('App::Test::Generator::SchemaExtractor', $sub, sub { push @calls, $sub; return; });
	}

	my $result = $e->_analyze_output('POD', 'CODE', 'method_name');
	is_deeply($result, {}, 'returns {} when no detector populates the output hash');
	is_deeply(\@calls, \@detectors, '_validate_output is skipped entirely while %output stays empty');

	@calls = ();
	Test::Mockingbird::mock('App::Test::Generator::SchemaExtractor', '_analyze_output_from_pod',
		sub { push @calls, '_analyze_output_from_pod'; $_[1]->{type} = 'string'; return; });
	$result = $e->_analyze_output('POD', 'CODE', 'method_name');
	is_deeply($result, { type => 'string' }, 'returns the populated hashref once a detector sets a key');
	is($calls[-1], '_validate_output', '_validate_output runs last, once %output is non-empty');

	for my $sub (@detectors, '_validate_output') {
		Test::Mockingbird::unmock('App::Test::Generator::SchemaExtractor', $sub);
	}
};

subtest 'SchemaExtractor::_extract_defaults_from_pod - extracts defaults via all three documented POD patterns' => sub {
	my $e = bless {}, 'App::Test::Generator::SchemaExtractor';

	is_deeply($e->_extract_defaults_from_pod(''), {}, 'an empty/falsy POD string returns an empty hashref');

	my $pod1 = "The \$user parameter.\nDefault: 'admin'\n";
	is_deeply($e->_extract_defaults_from_pod($pod1), { user => 'admin' }, 'Pattern 1: Default: <value>, param found by scanning backwards');

	my $pod2 = "The \$timeout parameter is Optional, default 30\n";
	is_deeply($e->_extract_defaults_from_pod($pod2), { timeout => '30' }, 'Pattern 2: Optional, default <value>');

	my $pod3 = "\$port - integer, default 8080\n";
	is_deeply($e->_extract_defaults_from_pod($pod3), { port => '8080' }, 'Pattern 3: inline $name - type, default value');
};

subtest 'SchemaExtractor::_analyze_advanced_types - dispatches to all four detectors in documented priority order' => sub {
	my $e = bless {}, 'App::Test::Generator::SchemaExtractor';
	my @detectors = qw(_detect_datetime_type _detect_filehandle_type _detect_coderef_type _detect_enum_type);
	my @calls;

	for my $sub (@detectors) {
		Test::Mockingbird::mock('App::Test::Generator::SchemaExtractor', $sub, sub { push @calls, $sub; return; });
	}

	my %container = (x => { type => undef });
	$e->_analyze_advanced_types(\$container{x}, 'x', 'CODE');
	is_deeply(\@calls, \@detectors, 'all four detectors run, unconditionally, in datetime/filehandle/coderef/enum order');

	Test::Mockingbird::unmock('App::Test::Generator::SchemaExtractor', $_) for @detectors;
};

subtest 'SchemaExtractor::_parse_modern_signature - skips self/class and assigns sequential positions' => sub {
	my $e = bless {}, 'App::Test::Generator::SchemaExtractor';
	my %params;

	$e->_parse_modern_signature(\%params, '$self, $x, $y');
	ok(!exists $params{self}, 'self is skipped, never added to the params hash');
	is($params{x}{position}, 0, 'x is given position 0');
	is($params{y}{position}, 1, 'y is given position 1, immediately after the skipped self');
};

subtest 'SchemaExtractor::_parse_modern_signature - respects nested brackets when splitting on commas' => sub {
	my $e = bless {}, 'App::Test::Generator::SchemaExtractor';
	my %params;

	$e->_parse_modern_signature(\%params, '$self, $opts = { a => 1, b => 2 }');
	is(scalar(keys %params), 1, 'the internal comma inside the bracketed default value does not split the parameter list');
	ok(exists $params{opts}, 'opts is recognised as a single parameter despite its hashref default');
};

subtest 'SchemaExtractor::_detect_dependencies - detects a dependency only when both message and code patterns match' => sub {
	my $e = bless {}, 'App::Test::Generator::SchemaExtractor';

	my $rels = $e->_detect_dependencies(q{ croak "ssl requires key" if $ssl && !$key; }, ['ssl', 'key']);
	is(scalar(@$rels), 1, 'exactly one dependency relationship is detected');
	is($rels->[0]{type}, 'dependency', '...');
	is($rels->[0]{param}, 'ssl', '...');
	is($rels->[0]{requires}, 'key', '...');

	my $no_code_match = $e->_detect_dependencies(q{ croak "ssl requires key" if $ssl; }, ['ssl', 'key']);
	is_deeply($no_code_match, [], 'no relationship is recorded when the code-condition pattern is absent, even though the message matches');
};

subtest 'SchemaExtractor::_detect_dependencies - return value shape' => sub {
	my $e = bless {}, 'App::Test::Generator::SchemaExtractor';
	my $rels = $e->_detect_dependencies(q{ croak "ssl requires key" if $ssl && !$key; }, ['ssl', 'key']);
	returns_ok($rels, { type => 'arrayref' }, '_detect_dependencies() returns an arrayref');
	memory_cycle_ok($rels, '_detect_dependencies() result is free of circular references');
};

subtest 'SchemaExtractor::_write_schema - croaks when output_dir was not provided to new()' => sub {
	my $e = bless {}, 'App::Test::Generator::SchemaExtractor';

	throws_ok { $e->_write_schema('foo', {}) }
		qr{^App::Test::Generator::SchemaExtractor: output_dir must be provided to new\(\) when writing schema files at },
		'croaks with the exact documented message';
};

subtest 'SchemaExtractor::_write_schema - writes a YAML schema file under output_dir' => sub {
	my $tmpdir = tempdir(CLEANUP => 1);
	my $e = bless { output_dir => $tmpdir }, 'App::Test::Generator::SchemaExtractor';

	$e->_write_schema('greet', {
		input  => { name => { type => 'string', position => 0 } },
		output => { type => 'string' },
	});

	my $file = File::Spec->catfile($tmpdir, 'greet.yml');
	ok(-e $file, 'the schema file is created at output_dir/<method_name>.yml');

	open my $fh, '<', $file or die "Cannot read $file: $!";
	my $contents = do { local $/; <$fh> };
	close $fh;

	like($contents, qr/function: greet/, 'the written YAML includes the function name');
	like($contents, qr/name:/, 'the written YAML includes the input parameter name');
};

subtest 'SchemaExtractor::_check_inheritance_for_constructor - detects use parent and SUPER:: usage' => sub {
	my $src = "package Child;\nuse parent 'Parent';\nsub greet { my \$self = shift; return \$self->SUPER::greet(); }\n1;\n";
	my $e = bless { _document => PPI::Document->new(\$src) }, 'App::Test::Generator::SchemaExtractor';

	my $info = $e->_check_inheritance_for_constructor('Child', 'sub greet { my $self = shift; return $self->SUPER::greet(); }');
	ok($info, 'returns inheritance info when a parent class is declared');
	is_deeply($info->{parent_statements}, ['Parent'], 'the declared parent class is captured');
	ok($info->{uses_super}, 'SUPER:: usage in the method body is detected');
	ok(!$info->{has_own_constructor}, 'Child has no own new() method');
	ok($info->{use_parent_constructor}, 'falls back to the parent constructor since Child has none of its own');
	is($info->{parent_class}, 'Parent', 'the first declared parent is selected as the constructor source');

	returns_ok($info, { type => 'hashref' }, '_check_inheritance_for_constructor() returns a hashref');
	memory_cycle_ok($info, '_check_inheritance_for_constructor() result is free of circular references');
};

subtest 'SchemaExtractor::_check_inheritance_for_constructor - returns undef when there is no _document' => sub {
	my $e = bless {}, 'App::Test::Generator::SchemaExtractor';
	is($e->_check_inheritance_for_constructor('Foo', ''), undef, '...');
};

subtest 'SchemaExtractor::_detect_constructor_requirements - returns a minimal hashref for an external target package' => sub {
	my $e = bless { _document => PPI::Document->new(\"package Foo;\n1;\n") }, 'App::Test::Generator::SchemaExtractor';

	is_deeply(
		$e->_detect_constructor_requirements('Foo', 'Bar::External'),
		{
			external_class => 1,
			package => 'Bar::External',
			note => "Constructor for external class Bar::External - parameters unknown",
		},
		'a target package different from the current one is treated as external, with no source to analyse'
	);
};

subtest 'SchemaExtractor::_detect_constructor_requirements - extracts parameters, required flags, and defaults from new()' => sub {
	my $src = "package Foo;\nsub new {\n\tmy (\$class, \$host, \$port) = \@_;\n\tcroak \"host required\" unless defined \$host;\n\t\$port = \$port || 8080;\n\treturn bless { host => \$host, port => \$port }, \$class;\n}\n1;\n";
	my $e = bless { _document => PPI::Document->new(\$src) }, 'App::Test::Generator::SchemaExtractor';

	my $req = $e->_detect_constructor_requirements('Foo', 'Foo');
	is_deeply($req->{parameters}, ['host', 'port'], 'positional parameters are extracted from the my (...) = @_ pattern');
	is($req->{parameter_count}, 2, 'parameter_count matches the number of extracted parameters');
	is_deeply($req->{required_parameters}, ['host'], 'the croak-guarded parameter is flagged as required');
	is_deeply($req->{optional_parameters}, ['port'], 'the parameter with a default assignment is flagged optional');
	is($req->{default_values}{port}, 8080, 'the default value is captured via _extract_default_value');
};

subtest 'SchemaExtractor::_detect_constructor_requirements - returns undef when there is no new() method' => sub {
	my $e = bless { _document => PPI::Document->new(\"package Foo;\nsub bar { return 1 }\n1;\n") }, 'App::Test::Generator::SchemaExtractor';
	is($e->_detect_constructor_requirements('Foo', 'Foo'), undef, '...');
};

subtest 'SchemaExtractor::_detect_external_object_dependency - detects ->new()/->create() calls on other classes' => sub {
	my $e = bless {}, 'App::Test::Generator::SchemaExtractor';

	my $info = $e->_detect_external_object_dependency(q{ my $obj = Foo::Bar->new(); return $obj; });
	is_deeply($info->{creates_objects}, ['Foo::Bar'], 'the instantiated class is recorded');
	is($info->{package}, 'Foo::Bar', 'the first created class becomes the primary dependency package');
};

subtest 'SchemaExtractor::_detect_external_object_dependency - detects method calls on a typed object variable' => sub {
	my $e = bless {}, 'App::Test::Generator::SchemaExtractor';

	my $info = $e->_detect_external_object_dependency(q{ my $ua = LWP::UserAgent->new; $ua->get($url); });
	is_deeply($info->{uses_objects}, ['LWP::UserAgent'], 'the class of the object variable is inferred from its assignment');
};

subtest 'SchemaExtractor::_detect_external_object_dependency - returns undef for an undef or dependency-free body' => sub {
	my $e = bless {}, 'App::Test::Generator::SchemaExtractor';
	is($e->_detect_external_object_dependency(undef), undef, 'an undef method body returns undef immediately');
	is($e->_detect_external_object_dependency('return 1;'), undef, 'a body with no external object usage returns undef');
};

subtest 'SchemaExtractor::_extract_default_value - extracts a default from each of several common assignment idioms' => sub {
	my $e = bless {}, 'App::Test::Generator::SchemaExtractor';

	is($e->_extract_default_value('timeout', '$timeout = $timeout || 30;'), 30, 'Pattern 1: $param = $param || value');
	is($e->_extract_default_value('x', '$x //= 5;'), 5, 'Pattern 2: $param //= value');
	is($e->_extract_default_value('x', q{$x ||= 'foo';}), 'foo', 'Pattern 5: $param ||= value, with quotes stripped');
	is($e->_extract_default_value('x', '$x = 1;'), undef, 'a plain assignment with none of the eight idioms returns undef');
};

subtest 'SchemaExtractor::_extract_default_value - returns undef for missing param or code' => sub {
	my $e = bless {}, 'App::Test::Generator::SchemaExtractor';
	is($e->_extract_default_value(undef, '$x = 1;'), undef, 'undef param returns undef');
	is($e->_extract_default_value('x', undef), undef, 'undef code returns undef');
	is($e->_extract_default_value('x', ''), undef, 'empty code returns undef');
};

subtest 'SchemaExtractor::_compile_signature_isolated: empty stdout and empty stderr -> return undef without croaking' => sub {
	# Regression: when the child subprocess is killed by SIGKILL (e.g. the
	# kernel OOM killer) before it writes anything, $stdout and $stderr are
	# both empty strings.  Before the fix, decode_json('') croaked with
	# "malformed JSON string" and the exception propagated through the
	# Test::Builder subtest boundary, killing the test process with exit 255.
	#
	# Strategy: mock open3 in the consuming namespace so the "child" returns
	# empty filehandles; the PID is a real child that has already exited (see
	# _exited_child_pid).

	my $e = bless { allow_signature_exec => 1, verbose => 0 }, 'App::Test::Generator::SchemaExtractor';

	my $empty = '';
	open my $fake_rdr, '<', \$empty or die;
	open my $fake_err, '<', \$empty or die;

	no warnings 'redefine';
	local *App::Test::Generator::SchemaExtractor::open3 = sub {
		$_[0] = do { open my $fh, '>', \my $buf; $fh };	# writable stdin for child
		$_[1] = $fake_rdr;					# stdout: empty
		$_[2] = $fake_err;					# stderr: empty
		return _exited_child_pid();
	};

	my $result;
	lives_ok { $result = $e->_compile_signature_isolated('myfunc', '(positional => [])') }
		'does not croak when child produces nothing on stdout or stderr';
	is($result, undef, 'returns undef for silent subprocess exit');
};

subtest 'SchemaExtractor::_compile_signature_isolated: non-JSON stdout -> return undef without croaking' => sub {
	# Regression: decode_json() was called unconditionally on $stdout; when
	# the child wrote a Perl warning or truncated output instead of valid JSON,
	# the croak escaped Test::Builder's subtest eval and killed the process.
	#
	# Strategy: mock open3 so the "child" stdout returns garbage text.

	my $e = bless { allow_signature_exec => 1, verbose => 0 }, 'App::Test::Generator::SchemaExtractor';

	my $garbage = 'NOT VALID JSON AT ALL }{[]';
	open my $fake_rdr, '<', \$garbage or die;
	my $empty = '';
	open my $fake_err, '<', \$empty or die;

	no warnings 'redefine';
	local *App::Test::Generator::SchemaExtractor::open3 = sub {
		$_[0] = do { open my $fh, '>', \my $buf; $fh };
		$_[1] = $fake_rdr;
		$_[2] = $fake_err;
		return _exited_child_pid();
	};

	my $result;
	lives_ok { $result = $e->_compile_signature_isolated('myfunc', '(positional => [])') }
		'does not croak when child stdout is non-JSON';
	is($result, undef, 'returns undef for non-JSON subprocess output');
};

subtest 'SchemaExtractor::_log - prints to stdout only when verbose is true' => sub {
	my $e = bless { verbose => 1 }, 'App::Test::Generator::SchemaExtractor';

	my $stdout = capture_stdout { $e->_log('hello world') };
	is($stdout, "hello world\n", 'message is printed with a trailing newline when verbose is set');

	$e->{verbose} = 0;
	$stdout = capture_stdout { $e->_log('should not appear') };
	is($stdout, '', 'nothing is printed when verbose is false');
};

# ==================================================================
# App::Test::Generator::BenchmarkGenerator
# --------------------------------------------------
# t/BenchmarkGenerator*.t and t/domain.t cover the public API from
# the user-facing perspective.  This section adds white-box coverage
# of the three private helpers (_build_call, _representative_value,
# _quote_value) that are never called by their fully-qualified name
# elsewhere, plus exact croak strings for new() and generate().
# ==================================================================

Readonly my $BG_MODULE   => 'My::Module';
Readonly my $BG_FUNCTION => 'process';

subtest 'BenchmarkGenerator::new - croaks for absent, undef, and wrong-type schema' => sub {
	# Required arg absent — Params::Get usage error
	throws_ok { App::Test::Generator::BenchmarkGenerator->new() }
		qr/schema/i,
		'new() without schema arg croaks mentioning "schema"';

	# Explicit undef triggers the defined-check guard
	throws_ok { App::Test::Generator::BenchmarkGenerator->new(schema => undef) }
		qr/^schema is required/,
		'new(schema => undef) croaks with exact documented message';

	# Wrong reference type triggers the ref-check guard
	throws_ok { App::Test::Generator::BenchmarkGenerator->new(schema => []) }
		qr/^schema must be a hashref/,
		'new(schema => []) croaks with exact documented message';

	# Valid construction
	my $bg = App::Test::Generator::BenchmarkGenerator->new(schema => {});
	isa_ok($bg, 'App::Test::Generator::BenchmarkGenerator', 'new() with empty hashref schema returns correct class');

	memory_cycle_ok($bg, 'new() result has no reference cycles');

	done_testing();
};

subtest 'BenchmarkGenerator::generate - croaks for missing module or function key' => sub {
	# Missing module key
	throws_ok {
		App::Test::Generator::BenchmarkGenerator->new(
			schema => { function => $BG_FUNCTION }
		)->generate()
	}
		qr/^schema missing module/,
		'generate() croaks with exact message when module key absent';

	# Missing function key
	throws_ok {
		App::Test::Generator::BenchmarkGenerator->new(
			schema => { module => $BG_MODULE }
		)->generate()
	}
		qr/^schema missing function/,
		'generate() croaks with exact message when function key absent';

	done_testing();
};

subtest 'BenchmarkGenerator::generate - return shape and content invariants' => sub {
	# Minimal schema: no input, no transforms, no new
	my $bg = App::Test::Generator::BenchmarkGenerator->new(schema => {
		module   => $BG_MODULE,
		function => $BG_FUNCTION,
	});
	my $script = $bg->generate();

	ok(defined $script && length $script, 'generate() returns a non-empty string');
	like($script, qr/use strict/,               'script contains "use strict"');
	like($script, qr/use Benchmark/,            'script uses the Benchmark module');
	like($script, qr/use \Q$BG_MODULE\E/,       'script emits use line for the target module');
	like($script, qr/cmpthese/,                 'script contains exactly one cmpthese call');
	like($script, qr/'default'/,                'no transforms => default variant emitted');

	done_testing();
};

subtest 'BenchmarkGenerator::generate - builtin module skips use line' => sub {
	my $bg = App::Test::Generator::BenchmarkGenerator->new(schema => {
		module   => 'builtin',
		function => 'abs',
		input    => { n => { type => 'integer' } },
	});
	my $script = $bg->generate();

	unlike($script, qr/^use builtin/m, 'no "use builtin" line emitted for builtin module');
	like($script,   qr/abs\(/,         'function called as plain builtin');

	done_testing();
};

subtest 'BenchmarkGenerator::generate - OOP schema emits constructor and method call' => sub {
	my $bg = App::Test::Generator::BenchmarkGenerator->new(schema => {
		module   => $BG_MODULE,
		function => 'greet',
		new      => { name => 'Alice' },
		input    => { greeting => { type => 'string' } },
	});
	my $script = $bg->generate();

	like($script, qr/My::Module->new\(/,  'constructor call emitted');
	like($script, qr/\$obj->greet\(/,     'method called on $obj, not as class function');

	done_testing();
};

subtest 'BenchmarkGenerator::generate - transforms produce named variants' => sub {
	my $bg = App::Test::Generator::BenchmarkGenerator->new(schema => {
		module     => $BG_MODULE,
		function   => $BG_FUNCTION,
		transforms => {
			fast => { input => { n => { type => 'integer' } } },
			slow => { input => { n => { type => 'integer' } } },
		},
	});
	my $script = $bg->generate();

	like($script, qr/'fast'/, 'fast transform variant present');
	like($script, qr/'slow'/, 'slow transform variant present');
	unlike($script, qr/'default'/, '"default" variant not emitted when transforms defined');

	done_testing();
};

subtest 'BenchmarkGenerator::_build_call - positional and named dispatch' => sub {
	my $fn = \&App::Test::Generator::BenchmarkGenerator::_build_call;

	# Named API (no position keys) with OOP
	my $call = $fn->($BG_MODULE, 'greet', 1, { name => { type => 'string' } });
	like($call, qr/\$obj->greet\(/, 'OOP named: call via $obj->');

	# Named API without OOP
	$call = $fn->($BG_MODULE, 'greet', 0, { name => { type => 'string' } });
	like($call, qr/My::Module::greet\(/, 'non-OOP named: call via Module::');

	# Positional API with OOP
	$call = $fn->($BG_MODULE, 'greet', 1, { name => { type => 'string', position => 0 } });
	like($call, qr/\$obj->greet\(/, 'OOP positional: call via $obj->');

	# Positional builtin (no OOP, module eq builtin)
	$call = $fn->('builtin', 'abs', 0, { n => { type => 'integer', position => 0 } });
	like($call, qr/^abs\(/, 'builtin positional: bare function call');

	done_testing();
};

subtest 'BenchmarkGenerator::_representative_value - type defaults and constraint edges' => sub {
	my $fn = \&App::Test::Generator::BenchmarkGenerator::_representative_value;

	is($fn->(undef),                          'undef',  'undef spec returns literal "undef"');
	is($fn->({ type => 'integer' }),           42,       'integer default is 42');
	is($fn->({ type => 'float' }),             3.14,     'float default is 3.14');
	is($fn->({ type => 'boolean' }),           1,        'boolean default is 1');
	is($fn->({ type => 'string' }),            "'hello'", 'string default is single-quoted hello');
	is($fn->({ type => 'arrayref' }),          '[]',     'arrayref default is []');
	is($fn->({ type => 'hashref' }),           '{}',     'hashref default is {}');
	is($fn->({ type => 'unknown_xyz' }),       "'value'", 'unknown type falls back to "value"');

	# min+max: midpoint
	is($fn->({ type => 'integer', min => 10, max => 20 }), 15, 'integer midpoint of [10,20] = 15');

	# min only: default (42) satisfies > 10, so default returned
	is($fn->({ type => 'integer', min => 10 }), 42, 'default 42 > min 10, so 42 returned');

	# min only: default (42) does NOT satisfy > 50, so min+1 returned
	is($fn->({ type => 'integer', min => 50 }), 51, 'default 42 <= min 50, so min+1=51 returned');

	# max only: default (42) satisfies < 100, so default returned
	is($fn->({ type => 'integer', max => 100 }), 42, 'default 42 < max 100, so 42 returned');

	# max only: default (42) does NOT satisfy < 10, so max-1 returned
	is($fn->({ type => 'integer', max => 10 }), 9, 'default 42 >= max 10, so max-1=9 returned');

	done_testing();
};

subtest 'BenchmarkGenerator::_quote_value - quoting rules' => sub {
	my $fn = \&App::Test::Generator::BenchmarkGenerator::_quote_value;

	is($fn->(undef),       'undef',        'undef becomes literal string "undef"');
	is($fn->(0),           0,              'numeric 0 returned as-is (not quoted)');
	is($fn->(42),          42,             'integer 42 returned as-is');
	is($fn->('hello'),     "'hello'",      'plain string single-quoted');
	is($fn->("it's"),      q{'it\\'s'},    "embedded single-quote is backslash-escaped");
	is($fn->(''),          "''",           'empty string becomes two single-quotes');

	done_testing();
};

# ==================================================================
# App::Test::Generator::CoverageGuidedFuzzer
# --------------------------------------------------
# t/CoverageGuidedFuzzer*.t and t/data-flow.t cover run(),
# minimize_corpus(), and the save/load round-trip via full
# integration sequences.  This section adds the exact croak
# strings for new(), save_corpus(), and load_corpus(), plus
# memory-cycle checks on the constructed object and the
# minimize_corpus() return value.
# ==================================================================

subtest 'CoverageGuidedFuzzer::new - croaks for absent schema or target_sub' => sub {
	# Absent schema (falsy undef)
	throws_ok {
		App::Test::Generator::CoverageGuidedFuzzer->new(
			target_sub => sub {},
		)
	}
		qr/^schema required/,
		'new() without schema croaks with exact documented message';

	# Empty hashref is a truthy ref — new() must accept it (documented valid)
	lives_ok {
		App::Test::Generator::CoverageGuidedFuzzer->new(
			schema     => {},
			target_sub => sub {},
		)
	} 'new(schema => {}) lives — empty hashref is a truthy ref and is valid';

	# Absent target_sub
	throws_ok {
		App::Test::Generator::CoverageGuidedFuzzer->new(
			schema => { x => 1 },
		)
	}
		qr/^target_sub required/,
		'new() without target_sub croaks with exact documented message';

	done_testing();
};

subtest 'CoverageGuidedFuzzer::new - default values and return shape' => sub {
	my $fz = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { x => 1 },
		target_sub => sub {},
		iterations => 0,
	);

	isa_ok($fz, 'App::Test::Generator::CoverageGuidedFuzzer', 'new() returns correct class');
	is(ref $fz->corpus(), 'ARRAY', 'corpus() returns an arrayref');
	is(ref $fz->bugs(),   'ARRAY', 'bugs() returns an arrayref');
	is(scalar @{ $fz->corpus() }, 0, 'corpus is empty at construction time');
	is(scalar @{ $fz->bugs()   }, 0, 'bugs list is empty at construction time');

	memory_cycle_ok($fz, 'new() result has no reference cycles');

	done_testing();
};

subtest 'CoverageGuidedFuzzer::new - explicit seed, iterations, timeout stored' => sub {
	Readonly my $SEED       => 12345;
	Readonly my $ITERATIONS => 7;
	Readonly my $TIMEOUT    => 2;

	my $fz = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { x => 1 },
		target_sub => sub {},
		seed       => $SEED,
		iterations => $ITERATIONS,
		timeout    => $TIMEOUT,
	);

	is($fz->{seed},       $SEED,       'explicit seed stored verbatim');
	is($fz->{iterations}, $ITERATIONS, 'explicit iterations stored verbatim');
	is($fz->{timeout},    $TIMEOUT,    'explicit timeout stored verbatim');

	done_testing();
};

subtest 'CoverageGuidedFuzzer::save_corpus - croaks without path' => sub {
	my $fz = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { x => 1 },
		target_sub => sub {},
		iterations => 0,
	);

	throws_ok { $fz->save_corpus() }
		qr/^path required/,
		'save_corpus() without path arg croaks with exact documented message';

	# Unwritable path (nonexistent directory)
	my $bad = File::Spec->catfile(
		File::Temp::tempdir(CLEANUP => 1), 'nodir', 'corpus.json'
	);
	throws_ok { $fz->save_corpus($bad) }
		qr/Cannot write corpus to \Q$bad\E:/,
		'save_corpus() croaks with path in message on write failure';

	done_testing();
};

subtest 'CoverageGuidedFuzzer::load_corpus - croaks without path or for missing file' => sub {
	my $fz = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { x => 1 },
		target_sub => sub {},
		iterations => 0,
	);

	throws_ok { $fz->load_corpus() }
		qr/^path required/,
		'load_corpus() without path arg croaks with exact documented message';

	my $missing = File::Spec->catfile(
		File::Temp::tempdir(CLEANUP => 1), 'no-such-file.json'
	);
	throws_ok { $fz->load_corpus($missing) }
		qr/Cannot read corpus from \Q$missing\E:/,
		'load_corpus() croaks with path in message when file not found';

	done_testing();
};

subtest 'CoverageGuidedFuzzer::save_corpus + load_corpus - round-trip integrity' => sub {
	my ($tmp_fh, $tmp_path) = File::Temp::tempfile(SUFFIX => '.json', UNLINK => 1);
	close $tmp_fh;

	# Fuzz briefly to build a small corpus
	my $fz = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { n => { type => 'integer' } },
		target_sub => sub { my ($n) = @_; defined($n) ? $n + 1 : 1 },
		iterations => 5,
		seed       => 42,
	);
	$fz->run();

	my $before_count = scalar @{ $fz->corpus() };

	$fz->save_corpus($tmp_path);
	ok(-s $tmp_path, 'save_corpus() writes a non-empty file');

	# Load into a fresh fuzzer — corpus is populated, bugs list stays empty
	my $fz2 = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { n => { type => 'integer' } },
		target_sub => sub { my ($n) = @_; $n + 1 },
		iterations => 0,
		seed       => 99,
	);
	$fz2->load_corpus($tmp_path);

	is(scalar @{ $fz2->corpus() }, $before_count, 'loaded corpus entry count matches saved count');
	is(scalar @{ $fz2->bugs()   }, 0,             'load_corpus() does not restore bugs');
	is($fz2->{seed}, 99, 'load_corpus() does not overwrite constructor-supplied seed');

	done_testing();
};

subtest 'CoverageGuidedFuzzer::minimize_corpus - return shape and idempotent convergence' => sub {
	my $fz = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { n => { type => 'integer' } },
		target_sub => sub { my ($n) = @_; defined($n) ? $n * 2 : 0 },
		iterations => 10,
		seed       => 1,
	);
	$fz->run();

	my $stats = $fz->minimize_corpus();

	returns_ok(
		$stats,
		{
			type   => 'hashref',
			schema => {
				before   => { type => 'integer' },
				after    => { type => 'integer' },
				branches => { type => 'integer' },
			},
		},
		'minimize_corpus() returns a hashref with before/after/branches keys',
	);

	ok($stats->{after} <= $stats->{before}, 'after <= before (minimization never grows corpus)');
	is(scalar @{ $fz->corpus() }, $stats->{after}, 'corpus() size agrees with returned after value');

	# Second call must be idempotent
	my $stats2 = $fz->minimize_corpus();
	is($stats2->{before}, $stats->{after},  'second minimize: before == first after');
	is($stats2->{after},  $stats2->{before}, 'second minimize: already minimal, after == before');

	memory_cycle_ok($stats, 'minimize_corpus() return value has no reference cycles');

	done_testing();
};

# ==================================================================
# Constants for the sections below
# ==================================================================
Readonly my $GEN        => 'App::Test::Generator';
Readonly my $EXTRACTOR  => 'App::Test::Generator::SchemaExtractor';
Readonly my $FUZZER     => 'App::Test::Generator::CoverageGuidedFuzzer';
Readonly my $PROVENANCE => 'App::Test::Generator::Provenance';
Readonly my $FEEDBACK   => 'App::Test::Generator::Mutation::Feedback';
Readonly my $POD_EX     => 'App::Test::Generator::PodExampleExtractor';
Readonly my $BENCH      => 'App::Test::Generator::BenchmarkGenerator';

# How often a random generator is asked for a value.  Each faulty choice these
# tests look for was made in at least one call in a hundred, so this many calls
# misses one less than once in a million runs.
Readonly my $RANDOM_DRAWS => 1500;

# Text that would run a command, or end a string early, if a generator copied
# it into Perl source without quoting it.
Readonly my @HOSTILE_STRINGS => (
	q{'; system('id'); '},
	q{x"; die "injected},
	q{back\\slash\\},
	q{$ENV{PATH} @INC},
	"line\nbreak",
	"tab\tcr\rff\fbell\a",
	"nul\0byte",
	"\n\$x \@y \"z\"\\",
);

# Print an internal value, but only when somebody asked to see it.
sub _debug {
	my ($label, $value) = @_;

	return unless $ENV{TEST_VERBOSE};
	require Data::Dumper;
	local $Data::Dumper::Terse = 1;
	local $Data::Dumper::Sortkeys = 1;
	diag("$label: ", Data::Dumper::Dumper($value));
	return;
}

# Compile and run generated source.  Strict is on because it is on in every
# file the distribution generates, and a bareword must not pass unnoticed.
sub _evaluate {
	my $source = $_[0];

	my $value = eval "use strict; use warnings FATAL => 'all'; $source"; ## no critic (ProhibitStringyEval)
	diag("cannot evaluate <$source>: $@") if $@;
	return $value;
}

# The messages a piece of code warns with, so a test can check that it said
# something, or nothing.
sub _warnings_from {
	my $code = $_[0];

	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	$code->();
	return @warnings;
}

sub _write_file {
	my ($path, $content) = @_;

	open(my $fh, '>', $path) or die "$path: $!";
	print $fh $content;
	close($fh);
	return $path;
}

# ==================================================================
# App::Test::Generator::Provenance
# ==================================================================
subtest 'Provenance - the marker lists agree with each other' => sub {
	# The extractor writes these markers and the generated harness reads
	# them, so a marker in one list only would be silently misread.
	my %known = map { $_ => 1 } App::Test::Generator::Provenance::sources();
	ok($known{$_}, "documented source '$_' is also a known source")
		for App::Test::Generator::Provenance::documented_sources();

	my $checker = App::Test::Generator::Provenance::type_checks_source();
	ok($known{$checker}, 'the type-checking source is a known source');
	ok(!App::Test::Generator::Provenance::source_is_documented($checker),
		'a validator is a check in the code, not documentation');
	ok(App::Test::Generator::Provenance::source_checks_types($checker), 'a validator checks types');

	is(scalar(keys %known), scalar(my @all = App::Test::Generator::Provenance::sources()), 'no marker is listed twice');
	returns_ok($checker, { type => 'string', min => 1 }, 'type_checks_source() returns a name');
	done_testing();
};

subtest 'Provenance - nothing but an exact marker is accepted' => sub {
	# A marker decides whether a generated test expects the routine to die,
	# so a near miss must be refused and not guessed at.
	Readonly my @NOT_MARKERS => (undef, '', ' pod', "pod\n", 'POD', 'validator ', 0, '.*', [], {}, \'pod', sub { 'pod' });

	for my $bad (@NOT_MARKERS) {
		my $shown = defined($bad) ? "'$bad'" : 'undef';
		ok(!App::Test::Generator::Provenance::source_is_valid($bad), "$shown is not a valid source");
		ok(!App::Test::Generator::Provenance::source_is_documented($bad), "$shown is not a documented source");
		ok(!App::Test::Generator::Provenance::source_checks_types($bad), "$shown does not check types");
	}

	ok(App::Test::Generator::Provenance::source_is_valid('pod'), 'the exact name is accepted');
	done_testing();
};

subtest 'Provenance - a caller cannot alter the lists or lose $_' => sub {
	# The lists are shared by the whole process.  Changing a returned copy
	# must leave them alone, and grep() must not write to the caller's $_.
	my @copy = App::Test::Generator::Provenance::sources();
	$copy[0] = 'corrupted';
	ok(!App::Test::Generator::Provenance::source_is_valid('corrupted'), 'a changed copy does not add a marker');

	local $_ = 'sentinel';
	App::Test::Generator::Provenance::source_is_valid('pod');
	App::Test::Generator::Provenance::source_is_documented('code');
	is($_, 'sentinel', '$_ is left alone');
	done_testing();
};

# ==================================================================
# App::Test::Generator::Mutation::Feedback
# ==================================================================

# A surviving numeric-boundary mutant, in the form test-generator-mutate
# reports it.
sub _survivor {
	my (%override) = @_;

	return {
		id          => 'NUM_BOUNDARY_1_4_0',
		description => 'Numeric boundary flip > to >=',
		file        => 'lib/Foo.pm',
		line        => 1,
		status      => 'Survived',
		%override,
	};
}

subtest 'Mutation::Feedback::new - refuses results it cannot use' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $missing = File::Spec->catfile($dir, 'missing.json');

	throws_ok { $FEEDBACK->new() } qr/^mutation_results is required at /, 'no argument';
	throws_ok { $FEEDBACK->new(mutation_results => undef) } qr/^mutation_results is required at /, 'undef';
	throws_ok { $FEEDBACK->new(mutation_results => $missing) } qr/^mutation_results '\Q$missing\E' does not exist at /, 'a missing file';
	throws_ok { $FEEDBACK->new(mutation_results => $dir) } qr/^mutation_results '\Q$dir\E' does not exist at /, 'a directory is not a file';
	throws_ok { $FEEDBACK->new(mutation_results => []) } qr/^mutation_results must decode to a hashref at /, 'an arrayref';
	throws_ok { $FEEDBACK->new(mutation_results => sub { {} }) } qr/^mutation_results must decode to a hashref at /, 'a coderef is not called';

	# A truncated report is what an interrupted mutation run leaves behind.
	for my $case ([ 'truncated', '{"survived": [' ], [ 'empty', '' ], [ 'not JSON', 'system("id")' ]) {
		my ($name, $content) = @{$case};
		my $file = _write_file(File::Spec->catfile($dir, 'bad.json'), $content);
		throws_ok { $FEEDBACK->new(mutation_results => $file) } qr/^mutation_results '\Q$file\E' is not valid JSON: /, "a file that is $name";
	}

	my $list = _write_file(File::Spec->catfile($dir, 'list.json'), '[]');
	throws_ok { $FEEDBACK->new(mutation_results => $list) } qr/^mutation_results must decode to a hashref at /, 'a JSON list';
	done_testing();
};

subtest 'Mutation::Feedback::new - a file and a hashref give the same object' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $file = _write_file(File::Spec->catfile($dir, 'mutation.json'),
		'{"survived":[{"id":"A","status":"Survived"}]}');

	my $from_file = $FEEDBACK->new(mutation_results => $file);
	my $from_hash = $FEEDBACK->new(mutation_results => { survived => [ { id => 'A', status => 'Survived' } ] });

	isa_ok($from_file, $FEEDBACK);
	cmp_deeply($from_file->survivors(), $from_hash->survivors(), 'both list the same survivor');
	returns_ok($from_file->survivors(), { type => 'arrayref' }, 'survivors() returns an arrayref');
	memory_cycle_ok($from_file, 'the object holds no reference cycle');
	done_testing();
};

subtest 'Mutation::Feedback::survivors - keeps one entry per mutant of each file' => sub {
	# An id holds only a line and a column, so two files often share one.
	# Dropping the second file's survivor would hide an untested boundary.
	my $results = {
		survived => [
			_survivor(file => 'lib/Foo.pm'),
			_survivor(file => 'lib/Bar.pm'),
			_survivor(file => 'lib/Bar.pm'),
			_survivor(file => 'lib/Bar.pm', id => 'KILLED', status => 'Killed'),
		],
	};

	my $all = $FEEDBACK->new(mutation_results => $results)->survivors();
	cmp_deeply([ map { $_->{file} } @{$all} ], [ 'lib/Foo.pm', 'lib/Bar.pm' ], 'the same id in two files is two survivors');

	my $bar = $FEEDBACK->new(mutation_results => $results, module => 'Bar')->survivors();
	is(scalar(@{$bar}), 1, 'the module filter still finds the second file');

	is(scalar(@{ $FEEDBACK->new(mutation_results => {})->survivors() }), 0, 'a report with no survivors key is empty');
	is(scalar(@{ $FEEDBACK->new(mutation_results => { survived => [ {} ] })->survivors() }), 1, 'an entry with no fields does not crash');
	done_testing();
};

subtest 'Mutation::Feedback::_matches_module - matches a whole path, not part of one' => sub {
	my $match = sub {
		my ($module, $file) = @_;
		return $FEEDBACK->new(mutation_results => {}, module => $module)->_matches_module({ file => $file });
	};

	ok($match->('Foo::Bar', 'lib/Foo/Bar.pm'), 'a file under lib');
	ok($match->('Foo::Bar', './Foo/Bar.pm'), 'a leading ./ is ignored');
	ok($match->(undef, 'anything'), 'no module means no filter');
	ok($match->('', 'anything'), 'an empty module means no filter');

	ok(!$match->('Bar', 'lib/FooBar.pm'), 'the end of another name does not match');
	ok(!$match->('Foo::Bar', 'lib/Foo/BarXpm'), 'the dot is a literal dot');
	ok(!$match->('Foo::Bar', 'lib/Foo/Bar.pm.orig'), 'a longer file name does not match');
	ok(!$match->('Foo::Bar', undef), 'a survivor with no file does not match');
	ok(!$match->('.*', 'lib/Foo.pm'), 'the module name is not used as a pattern');
	done_testing();
};

subtest 'Mutation::Feedback::_numeric_comparison - finds the comparison that was mutated' => sub {
	# The only evidence is a column number.  A line with several comparisons,
	# or an arrow before the operator, must not make it pick the wrong one.
	my $fb = $FEEDBACK->new(mutation_results => {});
	my $source;
	Test::Mockingbird::mock($FEEDBACK, '_source_line', sub { $source });

	# The literal found for the operator at the end of $before
	my $found = sub {
		my ($before) = @_;
		return ($fb->_numeric_comparison('f', 1, index($source, $before) + length($before), '>'))[1];
	};

	$source = 'if($self->{x} > 5 && $y > 7) {';
	is($found->('{x} >'), 5, 'the first comparison, though -> comes before it');
	is($found->('$y >'), 7, 'the second comparison');

	$source = '$x >= 5';
	is($found->('$x >'), undef, 'a different operator is not a match');

	# Perl reads these as 1000, 16 and 1000.  Reading only the first digits
	# would put a wrong bound in the schema.
	for my $literal ('1_000', '0x10', '1e3') {
		$source = "\$x > $literal";
		is($found->('$x >'), undef, "$literal is not read as its first digits");
	}

	$source = undef;
	is(scalar(my @none = $fb->_numeric_comparison('f', 1, 4, '>')), 0, 'a missing source line gives nothing');
	Test::Mockingbird::unmock($FEEDBACK, '_source_line');
	done_testing();
};

subtest 'Mutation::Feedback::_source_line - an unreadable place gives nothing' => sub {
	my $dir = tempdir(CLEANUP => 1);
	_write_file(File::Spec->catfile($dir, 'two.pm'), "first\nsecond");
	my $fb = $FEEDBACK->new(mutation_results => {}, source_root => $dir);

	is($fb->_source_line('two.pm', 2), 'second', 'the last line needs no newline');
	is($fb->_source_line(File::Spec->catfile($dir, 'two.pm'), 1), 'first', 'an absolute path is used as it is');

	for my $case ([ 'two.pm', 0 ], [ 'two.pm', 3 ], [ 'two.pm', -1 ], [ 'none.pm', 1 ], [ undef, 1 ], [ 'two.pm', undef ]) {
		my ($file, $line) = @{$case};
		is(scalar($fb->_source_line($file, $line)), undef,
			'nothing for ' . ($file // 'undef') . ' line ' . ($line // 'undef'));
	}

	# The line reader must not disturb somebody else's loop variable.
	local $_ = 'sentinel';
	$fb->_source_line('two.pm', 1);
	is($_, 'sentinel', '$_ is left alone');
	done_testing();
};

subtest 'Mutation::Feedback::_constraint_for - the bound each operator accepts' => sub {
	Readonly my $LIMIT => 10;
	my $fn = \&App::Test::Generator::Mutation::Feedback::_constraint_for;

	cmp_deeply($fn->('>', $LIMIT), { min => $LIMIT + 1 }, '> excludes the limit');
	cmp_deeply($fn->('>=', $LIMIT), { min => $LIMIT }, '>= includes it');
	cmp_deeply($fn->('<', $LIMIT), { max => $LIMIT - 1 }, '< excludes the limit');
	cmp_deeply($fn->('<=', $LIMIT), { max => $LIMIT }, '<= includes it');

	# No single bound can be derived from any of these.
	is(scalar($fn->($_->[0], $_->[1])), undef, ($_->[0] . ' ' . ($_->[1] // 'undef')) . ' gives no bound')
		for ([ '==', $LIMIT ], [ '!=', $LIMIT ], [ '>', undef ], [ '>', '1.5' ], [ '>', 'abc' ], [ '>', '' ]);
	done_testing();
};

subtest 'Mutation::Feedback::_proposal_for - falls back to a manual review' => sub {
	# When the mutant cannot be traced to a comparison, the person still has
	# to hear about it, so a proposal always comes back.
	my $fb = $FEEDBACK->new(mutation_results => {});
	my @found = ('$args{max_size}', 10);
	Test::Mockingbird::mock($FEEDBACK, '_numeric_comparison', sub { @found });

	my $proposal = $fb->_proposal_for(_survivor());
	_debug('proposal', $proposal);
	is($proposal->{kind}, 'constraint', 'a traced mutant proposes a constraint');
	is($proposal->{parameter}, 'max_size', 'the parameter is the hash key, not the hash');
	cmp_deeply($proposal->{values}, [ 9, 10, 11 ], 'values on both sides of the boundary');

	is($fb->_proposal_for(_survivor(id => 'BOOL_NEG_1_2'))->{kind}, 'manual', 'another kind of mutant');
	is($fb->_proposal_for(_survivor(description => undef))->{kind}, 'manual', 'no description');
	is($fb->_proposal_for({})->{kind}, 'manual', 'an empty survivor');
	@found = ();
	is($fb->_proposal_for(_survivor())->{kind}, 'manual', 'no comparison on the line');

	Test::Mockingbird::unmock($FEEDBACK, '_numeric_comparison');
	done_testing();
};

subtest 'Mutation::Feedback::apply_to_schema - never overrides what is already there' => sub {
	my $fb = $FEEDBACK->new(mutation_results => {});
	my @proposals = map { { kind => 'constraint', parameter => $_, constraint => { min => 5 }, survivor_id => 'S' } }
		('Max-Size', 'fixed', 'unknown', 'scalar_spec');
	push @proposals, { %{$proposals[0]}, constraint => { min => 99 } }, { kind => 'manual' };
	Test::Mockingbird::mock($FEEDBACK, 'proposals', sub { \@proposals });

	throws_ok { $fb->apply_to_schema($_) } qr/^apply_to_schema needs a schema hashref at /, 'refuses ' . ($_ // 'undef')
		for (undef, 'schema', []);
	cmp_deeply($fb->apply_to_schema({}), [], 'a schema with no input is left alone');
	cmp_deeply($fb->apply_to_schema({ input => 'undef' }), [], "the string 'undef' is how a schema says no input");

	my $schema = { input => {
		max_size    => { type => 'integer', _constraint_source => { max => 'pod' } },
		fixed       => { type => 'integer', min => 0 },
		scalar_spec => 'integer',
	} };
	my $applied = $fb->apply_to_schema($schema);
	is(scalar(@{$applied}), 1, 'only the field with no bound of its own is changed');
	is($schema->{input}{max_size}{min}, 5, 'the first proposal for a bound wins');
	cmp_deeply($schema->{input}{max_size}{_constraint_source}, { max => 'pod', min => 'mutation' }, 'the new bound is marked and the old mark is kept');
	is($schema->{input}{fixed}{min}, 0, 'an existing bound of 0 counts as a bound');
	is($schema->{input}{scalar_spec}, 'integer', 'a shorthand spec is left alone');
	memory_cycle_ok($schema, 'the schema holds no reference cycle');

	Test::Mockingbird::unmock($FEEDBACK, 'proposals');
	done_testing();
};

# ==================================================================
# App::Test::Generator::PodExampleExtractor
# ==================================================================
subtest 'PodExampleExtractor::new - refuses a file that is not there' => sub {
	my $missing = File::Spec->catfile(tempdir(CLEANUP => 1), 'missing.pm');

	throws_ok { $POD_EX->new() } qr/^file is required at /, 'no argument';
	throws_ok { $POD_EX->new(file => undef) } qr/^file is required at /, 'undef';
	throws_ok { $POD_EX->new(file => $missing) } qr/^File not found: \Q$missing\E at /, 'a missing file';
	throws_ok { $POD_EX->new(file => '| id') } qr/^File not found: \| id at /, 'a pipe is a file name, not a command';
	done_testing();
};

subtest 'PodExampleExtractor::extract - labels the examples and drops repeats' => sub {
	# The three finders are mocked so that only the merging is under test.
	my ($file) = _write_file(File::Spec->catfile(tempdir(CLEANUP => 1), 'M.pm'), "1;\n");
	my $make = sub { +{ section => $_[0], code => $_[1], expected => undef, annotated_line => undef } };
	Test::Mockingbird::mock($POD_EX, '_extract_synopsis_blocks', sub { ($make->('SYNOPSIS', 'f(1)'), $make->('SYNOPSIS', 'f(2)')) });
	Test::Mockingbird::mock($POD_EX, '_extract_for_example_blocks', sub { $make->('other', 'f(1)') });
	Test::Mockingbird::mock($POD_EX, '_extract_annotated_lines', sub { () });

	my $examples = $POD_EX->new(file => $file)->extract();
	returns_ok($examples, { type => 'arrayref' }, 'extract() returns an arrayref');
	cmp_deeply([ map { $_->{code} } @{$examples} ], [ 'f(1)', 'f(2)' ], 'code seen twice is listed once');
	my %label = map { $_->{label} => 1 } @{$examples};
	is(scalar(keys %label), scalar(@{$examples}), 'every label is different');
	memory_cycle_ok($examples, 'the list holds no reference cycle');

	Test::Mockingbird::unmock($POD_EX, $_)
		for qw(_extract_synopsis_blocks _extract_for_example_blocks _extract_annotated_lines);
	done_testing();
};

subtest 'PodExampleExtractor::_extract_synopsis_blocks - stays inside the SYNOPSIS' => sub {
	my $fn = \&App::Test::Generator::PodExampleExtractor::_extract_synopsis_blocks;

	my @found = $fn->("=head1 SYNOPSIS\n\n    my \$x = 1;\n\n=head1 NEXT\n\n    my \$y = 2;\n");
	cmp_deeply([ map { $_->{code} } @found ], [ 'my $x = 1;' ], 'the block ends at the next heading');

	# An author who has not written the SYNOPSIS yet must not have the next
	# section's code published as one.
	is(scalar(@found = $fn->("=head1 SYNOPSIS\n\n=head1 DANGER\n\n    \$db->drop_all();\n")), 0, 'an empty SYNOPSIS gives nothing');
	is(scalar(@found = $fn->("=head1 SYNOPSIS\n\n=cut\n\n    \$db->drop_all();\n")), 0, 'code after =cut is not POD');
	is(scalar(@found = $fn->("=head1 SYNOPSIS OF CHANGES\n\n    my \$x;\n")), 0, 'another heading that starts the same way');
	is(scalar(@found = $fn->('')), 0, 'no text');
	done_testing();
};

subtest 'PodExampleExtractor::_extract_for_example_blocks - needs both markers' => sub {
	my $fn = \&App::Test::Generator::PodExampleExtractor::_extract_for_example_blocks;

	my @found = $fn->("=for example begin\n\n    f(\$x);\n\n=for example end\n" x 2);
	is(scalar(@found), 2, 'two blocks');
	isnt($found[0]{section}, $found[1]{section}, 'each block has its own name');

	is(scalar(@found = $fn->("=for example begin\n\n    f(\$x);\n")), 0, 'a block that never ends is ignored');
	is(scalar(@found = $fn->("    f(\$x);\n\n=for example end\n")), 0, 'a block that never begins is ignored');
	done_testing();
};

subtest 'PodExampleExtractor::_extract_annotated_lines - reads only real annotations' => sub {
	my $fn = \&App::Test::Generator::PodExampleExtractor::_extract_annotated_lines;

	my @found = $fn->("=head2 add\n\n    add(1, 2);    # => 3\n    add(2, 2);  # returns 4  \n");
	cmp_deeply([ map { [ @{$_}{qw(section code expected)} ] } @found ],
		[ [ 'add', 'add(1, 2);', '3' ], [ 'add', 'add(2, 2);', '4' ] ], 'both spellings');

	# A wrong match becomes a test that expects the words of the comment.
	for my $comment ('# returned value is cached', '# returning early', '# return', '# just a note') {
		is(scalar(@found = $fn->("    add(1);  $comment\n")), 0, "'$comment' is not an annotation");
	}
	is(scalar(@found = $fn->("add(1);  # => 3\n")), 0, 'a line that is not indented is prose');
	is(scalar(@found = $fn->("    # => 3\n")), 0, 'an annotation with no code');
	done_testing();
};

subtest 'PodExampleExtractor::_verbatim_paragraphs and _dedent - keep the shape of the code' => sub {
	my $paragraphs = \&App::Test::Generator::PodExampleExtractor::_verbatim_paragraphs;
	my $dedent = \&App::Test::Generator::PodExampleExtractor::_dedent;

	is($dedent->("\tif(\$x) {\n\t\tf();\n\t}"), "if(\$x) {\n\tf();\n}", 'only the shared indent goes');
	is($dedent->("  a\n\n    b"), "a\n\n  b", 'a blank line does not count as no indent');
	is($dedent->(''), '', 'no text');

	my @found = $paragraphs->("Prose.\n\n    my \$x = 1;\n\nMore.\n\n    prove -l t/\n\n    f(\$x);", 'S');
	cmp_deeply([ map { $_->{code} } @found ], [ 'my $x = 1;', 'f($x);' ], 'prose and shell commands are left out');
	is(scalar(@found = $paragraphs->("\n \n\t\n", 'S')), 0, 'lines of spaces are not an example');
	done_testing();
};

subtest 'PodExampleExtractor::_looks_like_perl - refuses shell commands' => sub {
	my $fn = \&App::Test::Generator::PodExampleExtractor::_looks_like_perl;

	ok($fn->($_), "'$_' is Perl") for ('my $x;', 'use Foo;', 'Foo::bar()', '$obj->run', 'a => 1');
	# Any of these in a generated test file would stop it compiling.
	ok(!$fn->($_), "'" . ($_ =~ s/\n/\\n/gr) . "' is not Perl") for ('cpanm Foo-Bar', 'prove -l t/', '# my $x', '', "\n\n");
	done_testing();
};

# ==================================================================
# App::Test::Generator::BenchmarkGenerator - quoting and value choice
# ==================================================================
subtest 'BenchmarkGenerator - hostile text stays text in the generated script' => sub {
	# Parameter names and values come from a schema file.  Each of these
	# strings must come back unchanged, not run as Perl.
	for my $text (@HOSTILE_STRINGS) {
		my $name = $text =~ s/[^ -~]/./gr;
		is(_evaluate(App::Test::Generator::BenchmarkGenerator::_quote_string($text)), $text, "_quote_string: $name");
		is(_evaluate(App::Test::Generator::BenchmarkGenerator::_quote_value($text)), $text, "_quote_value: $name");
		my $pair = _evaluate('+{ ' . App::Test::Generator::BenchmarkGenerator::_quote_key($text) . ' => 1 }');
		cmp_deeply($pair, { $text => 1 }, "_quote_key: $name");
	}

	throws_ok { App::Test::Generator::BenchmarkGenerator::_quote_value(sub { 1 }) }
		qr/^BenchmarkGenerator: cannot write a CODE reference as a literal at /, 'a coderef has no literal';
	throws_ok { App::Test::Generator::BenchmarkGenerator::_quote_value(bless({}, 'Foo')) }
		qr/^BenchmarkGenerator: cannot write a Foo reference as a literal at /, 'nor does an object';
	done_testing();
};

subtest 'BenchmarkGenerator::_hash_or_empty - only a hashref is a section' => sub {
	my $fn = \&App::Test::Generator::BenchmarkGenerator::_hash_or_empty;
	my $section = { x => 1 };

	is($fn->($section), $section, 'a hashref is returned as it is');
	cmp_deeply($fn->($_), {}, 'nothing in ' . ($_ // 'undef')) for (undef, 'undef', '', 0, [ 1 ], \'x');
	done_testing();
};

subtest 'BenchmarkGenerator::_build_call - a built-in is called by its own name' => sub {
	# Perl has no package called "builtin" to call these through, so a
	# qualified name would only fail when the benchmark is run.
	my $fn = \&App::Test::Generator::BenchmarkGenerator::_build_call;

	is($fn->('builtin', 'time', 0, {}), 'time()', 'no arguments');
	is($fn->('builtin', 'abs', 0, { x => { type => 'integer', min => 5, max => 5 } }), 'abs(5)', 'a value with no name');

	# A "new" key makes no sense for a built-in, and there is no object.
	my $script = $BENCH->new(schema => {
		module => 'builtin', function => 'abs', new => {}, input => { x => { type => 'integer', position => 0 } },
	})->generate();
	unlike($script, qr/\$obj/, 'no object is used that was never made');
	done_testing();
};

subtest 'BenchmarkGenerator::_representative_value - is always a value the schema allows' => sub {
	# A benchmark that passes a forbidden value measures how fast the
	# routine croaks.
	my $fn = \&App::Test::Generator::BenchmarkGenerator::_representative_value;

	for my $range ([ 0.2, 0.8 ], [ -0.8, -0.2 ], [ 10, 20 ], [ -20, -10 ], [ 3, 3 ]) {
		my ($min, $max) = @{$range};
		my $value = $fn->({ type => 'number', min => $min, max => $max });
		cmp_ok($value, '>=', $min, "$value is not below $min");
		cmp_ok($value, '<=', $max, "$value is not above $max");
	}

	is($fn->({ type => 'string', memberof => [ q{it's}, 'b' ] }), q{'it\'s'}, 'a listed value is used, and quoted');
	is($fn->({ type => 'integer', enum => [ 7 ], min => 100 }), 7, 'the list wins over a bound');
	is($fn->({ type => 'string', memberof => [] }), q{'hello'}, 'an empty list is no list');
	is($fn->({ type => 'string', memberof => 'a, b' }), q{'hello'}, 'a list that is a string is ignored');

	# Looking for a key must not create it in the caller's schema.
	my $spec = { type => 'string' };
	$fn->($spec);
	cmp_deeply($spec, { type => 'string' }, 'the spec is not changed');
	done_testing();
};

# ==================================================================
# App::Test::Generator::CoverageGuidedFuzzer - internal helpers
# ==================================================================

# A fuzzer whose target does nothing, for calling its helpers.
sub _fuzzer {
	my (%args) = @_;
	return $FUZZER->new(schema => { input => { type => 'integer' } }, target_sub => sub { }, seed => 1, timeout => 0, %args);
}

subtest 'CoverageGuidedFuzzer::_rand_int, _rand_num - stay inside the declared range' => sub {
	my $fz = _fuzzer();

	for my $spec ({ min => 10, max => 20 }, { min => -20, max => -10 }, { min => 7, max => 7 }, { min => 10, max => 1000, sample_max => 12 }) {
		my ($min, $max) = ($spec->{min}, $spec->{sample_max} // $spec->{max});
		my %outside;
		for (1 .. $RANDOM_DRAWS) {
			for my $value ($fz->_rand_int($spec), $fz->_rand_num($spec)) {
				$outside{$value} = 1 if ($value < $min) || ($value > $max);
			}
		}
		is((sort keys %outside)[0], undef, "every value is in $min..$max");
	}

	my %seen = map { $fz->_rand_int({ min => 1, max => 3 }) => 1 } 1 .. $RANDOM_DRAWS;
	cmp_deeply([ sort keys %seen ], [ 1, 2, 3 ], 'both ends of a range are reached');
	done_testing();
};

subtest 'CoverageGuidedFuzzer::_rand_string - the length is inside the declared range' => sub {
	my $fz = _fuzzer();

	for my $range ([ 3, 3 ], [ 0, 0 ], [ 2, 4 ]) {
		my ($min, $max) = @{$range};
		my %lengths = map { length($fz->_rand_string({ min => $min, max => $max })) => 1 } 1 .. $RANDOM_DRAWS;
		cmp_deeply([ sort { $a <=> $b } keys %lengths ], [ $min .. $max ], "lengths $min..$max and no others");
	}

	# A minimum above the default maximum of 64 must not give a short string.
	Readonly my $LONG => 100;
	my %lengths = map { length($fz->_rand_string({ min => $LONG })) => 1 } 1 .. $RANDOM_DRAWS;
	cmp_deeply([ keys %lengths ], [ $LONG ], 'a minimum above the default maximum is kept');
	done_testing();
};

subtest 'CoverageGuidedFuzzer::_generate_for_schema - bad edge-case lists are ignored' => sub {
	my $fz = _fuzzer();

	is($fz->_generate_for_schema($_), undef, 'no value for ' . ($_ // 'undef')) for (undef, 'undef');

	for my $list ([], 'not a list', {}) {
		my $spec = { type => 'integer', min => 1, max => 2, edge_case_array => $list };
		my @bad = grep { !defined($_) || !/\A[12]\z/ } map { $fz->_generate_for_schema($spec) } 1 .. $RANDOM_DRAWS;
		is(scalar(@bad), 0, 'a ' . (ref($list) || 'string') . ' that lists nothing gives ordinary values');
	}

	my $special = { type => 'integer', min => 1, max => 2, edge_case_array => [ 'EDGE' ] };
	my %seen = map { $fz->_generate_for_schema($special) => 1 } 1 .. $RANDOM_DRAWS;
	ok($seen{EDGE}, 'a listed value is used');
	ok($seen{1} || $seen{2}, 'but not every time');

	# Each type goes to its own generator, and an unknown one to strings.
	my %generator = (integer => '_rand_int', number => '_rand_num', arrayref => '_rand_array', hashref => '_rand_hash', string => '_rand_string', nonsense => '_rand_string');
	for my $type (sort keys %generator) {
		Test::Mockingbird::mock($FUZZER, $generator{$type}, sub { 'mocked' });
		is($fz->_generate_for_schema({ type => $type }), 'mocked', "$type uses $generator{$type}");
		Test::Mockingbird::unmock($FUZZER, $generator{$type});
	}
	done_testing();
};

subtest 'CoverageGuidedFuzzer::_validate_value - refuses what only looks right' => sub {
	# A crash is reported as a bug only when the input was valid, so calling
	# a wrong value valid reports bugs that are not there.
	my $fz = _fuzzer();
	my @valid = (
		[ 5, { type => 'integer', min => 5, max => 5 } ], [ '-1.5e3', { type => 'number' } ], [ 0, { type => 'boolean' } ],
		[ '', { type => 'string' } ], [ 'abc', { type => 'string', matches => '/^a/' } ], [ [], { type => 'arrayref' } ],
		[ { a => 1 }, { type => 'hashref', properties => { a => { type => 'integer' } } } ],
	);
	ok($fz->_validate_value(@{$_}), "valid $_->[1]{type}: $_->[0]") for @valid;

	my @invalid = (
		[ undef, { type => 'string' } ], [ "5\n", { type => 'integer' } ], [ "\x{0665}", { type => 'integer' } ], [ '5.0', { type => 'integer' } ],
		[ 4, { type => 'integer', min => 5 } ], [ 6, { type => 'integer', max => 5 } ], [ "1.5\n", { type => 'number' } ], [ 'NaN', { type => 'number' } ],
		[ '1.2.3', { type => 'number' } ], [ "1\n", { type => 'boolean' } ], [ 2, { type => 'boolean' } ], [ 'ab', { type => 'string', max => 1 } ],
		[ [], { type => 'string' } ], [ {}, { type => 'string' } ], [ 'b', { type => 'string', matches => '/^a/' } ], [ 'x', { type => 'string', matches => '(' } ],
		[ {}, { type => 'arrayref' } ], [ [], { type => 'hashref' } ], [ { a => 'x' }, { type => 'hashref', properties => { a => { type => 'integer' } } } ],
	);
	for my $case (@invalid) {
		my ($value, $spec) = @{$case};
		my $shown = ($value // 'undef') =~ s/([^ -~])/sprintf('\\x{%x}', ord($1))/ger;
		ok(!$fz->_validate_value($value, $spec), "invalid $spec->{type}: $shown");
	}
	done_testing();
};

subtest 'CoverageGuidedFuzzer::_validate_hash_input, _input_is_valid - find the missing argument' => sub {
	my $fz = _fuzzer();
	my $spec = { need => { type => 'integer' }, may => { type => 'integer', optional => 1 }, _note => 'ignored', loose => 'string' };

	ok($fz->_validate_hash_input({ need => 1 }, $spec), 'an optional argument may be left out');
	ok(!$fz->_validate_hash_input($_, $spec), 'refused') for (undef, {}, { need => undef }, { need => 'x' }, { need => 1, may => 'x' }, 'text', []);

	# Deciding which of the two checks applies is the job of
	# _input_is_valid, so both are mocked.
	my @called;
	Test::Mockingbird::mock($FUZZER, $_->[0], sub { push @called, $_->[1]; 1 }) for ([ '_validate_value', 'value' ], [ '_validate_hash_input', 'map' ]);
	my %schema = (value => { type => 'hashref' }, map => { type => { type => 'string' } });
	for my $kind (sort keys %schema) {
		$fz->{schema} = { input => $schema{$kind} };
		@called = ();
		Test::Mockingbird::unmock($FUZZER, $_), Test::Mockingbird::mock($FUZZER, $_, do { my $n = $_ eq '_validate_value' ? 'value' : 'map'; sub { push @called, $n; 1 } })
			for qw(_validate_value _validate_hash_input);
		$fz->_input_is_valid({});
		cmp_deeply(\@called, [ $kind ], "a schema that is a $kind is checked as one");
	}
	Test::Mockingbird::unmock($FUZZER, $_) for qw(_validate_value _validate_hash_input);

	$fz->{schema} = {};
	ok($fz->_input_is_valid('anything'), 'with no input described, nothing is invalid');
	done_testing();
};

subtest 'CoverageGuidedFuzzer::_call_target - survives a hostile target' => sub {
	my $call = sub { my ($target, %args) = @_; return _fuzzer(target_sub => $target, %args)->_call_target('in'); };

	cmp_deeply([ $call->(sub { "got $_[0]" }) ], [ 'got in', undef ], 'a normal return');
	like(($call->(sub { die "mid-flight\n" }))[1], qr/\Amid-flight$/, 'a die is returned, not passed on');
	isa_ok(($call->(sub { die bless({}, 'My::Error') }))[1], 'My::Error', 'an exception object');
	like(($call->(sub { warn "Use of uninitialized value\n"; 1 }))[1], qr/\Awarning: Use of uninitialized/, 'a warning about undef is a soft bug');
	is(($call->(sub { warn "just so you know\n"; 1 }))[1], undef, 'another warning is not');

	# The caller's handlers must not see what the target does.
	my $outer = 0;
	local $SIG{__DIE__} = sub { $outer++ };
	my @leaked = _warnings_from(sub { $call->(sub { warn "noise\n"; die "bang\n" }) });
	is($outer, 0, 'the die handler of the caller is not called');
	is(scalar(@leaked), 0, 'the warning does not reach the caller');

	my ($invocant) = $call->(sub { ref($_[0]) }, instance => bless({}, 'My::Object'));
	is($invocant, 'My::Object', 'an instance is passed first');

	SKIP: {
		skip 'alarm() does not interrupt a loop on Windows', 2 if $^O eq 'MSWin32';
		# A target that never returns must not stop the whole run.
		like(($call->(sub { 1 while 1 }, timeout => 1))[1], qr/\Atarget_sub timed out after 1s$/, 'an endless loop is stopped');
		is(alarm(0), 0, 'no alarm is left running');
	}
	done_testing();
};

subtest 'CoverageGuidedFuzzer::_run_one - reports only deaths on valid input' => sub {
	my $fz = _fuzzer();
	$fz->{_cover_available} = 0;
	my ($error, $valid, $interesting);
	Test::Mockingbird::mock($FUZZER, '_call_target', sub { (undef, $error) });
	Test::Mockingbird::mock($FUZZER, '_input_is_valid', sub { $valid });
	Test::Mockingbird::mock($FUZZER, '_is_interesting', sub { $interesting });

	my $run = sub { ($error, $valid, $interesting) = @_; $fz->_run_one('in'); return (scalar(@{$fz->bugs}), scalar(@{$fz->corpus})) };
	cmp_deeply([ $run->('died', 0, 0) ], [ 0, 0 ], 'refusing an invalid value is correct');
	cmp_deeply([ $run->(undef, 1, 0) ], [ 0, 0 ], 'nothing happened');
	cmp_deeply([ $run->('died', 1, 0) ], [ 1, 0 ], 'dying on a valid value is a bug');
	cmp_deeply([ $run->(undef, 1, 1) ], [ 1, 1 ], 'an interesting input is kept');
	cmp_deeply($fz->bugs()->[0], { input => 'in', error => 'died' }, 'the bug names the input');
	memory_cycle_ok($fz, 'the fuzzer holds no reference cycle');

	Test::Mockingbird::unmock($FUZZER, $_) for qw(_call_target _input_is_valid _is_interesting);
	done_testing();
};

subtest 'CoverageGuidedFuzzer - coverage bookkeeping' => sub {
	my $fz = _fuzzer();

	$fz->_update_covered({ 'branch:1:0' => 1 });
	ok(!$fz->_is_interesting({ 'branch:1:0' => 1 }), 'coverage seen before is not interesting');
	ok($fz->_is_interesting({ 'branch:1:0' => 1, 'branch:1:1' => 1 }), 'one new branch is');

	my $kept = grep { $fz->_is_interesting({}) } 1 .. $RANDOM_DRAWS;
	cmp_ok($kept, '>', 0, 'without coverage some inputs are kept');
	cmp_ok($kept, '<', $RANDOM_DRAWS, 'but not all of them');

	# _run_with_cover reports only what this one call added.
	my @snapshots = ({ a => 1 }, { a => 1, b => 1 });
	Test::Mockingbird::mock($FUZZER, '_snapshot_cover', sub { shift @snapshots });
	Test::Mockingbird::mock($FUZZER, '_call_target', sub { ('result', 'error') });
	my ($result, $error);
	cmp_deeply($fz->_run_with_cover('in', \$result, \$error), { a => 1 }, 'the first call');
	cmp_deeply($fz->_run_with_cover('in', \$result, \$error), { b => 1 }, 'the second call reports the difference');
	cmp_deeply([ $result, $error ], [ 'result', 'error' ], 'both outcomes are handed back');
	Test::Mockingbird::unmock($FUZZER, $_) for qw(_snapshot_cover _call_target);

	returns_ok($fz->_snapshot_cover(), { type => 'hashref' }, '_snapshot_cover() returns a hashref');
	done_testing();
};

subtest 'CoverageGuidedFuzzer::_mutate - picks a mutation that fits the value' => sub {
	my $fz = _fuzzer();
	my %expected = (
		'5' => '_mutate_int', '-5' => '_mutate_int', '1.5' => '_mutate_num', '-.5' => '_mutate_num',
		'1.2.3' => '_mutate_string', '.' => '_mutate_string', '' => '_mutate_string', "5\n" => '_mutate_string', '-' => '_mutate_string',
	);
	my $used;
	for my $name (qw(_mutate_int _mutate_num _mutate_string _mutate_array _mutate_hash _generate_random)) {
		Test::Mockingbird::mock($FUZZER, $name, sub { $used = $name });
	}
	for my $value (sort keys %expected) {
		$fz->_mutate($value);
		is($used, $expected{$value}, "'" . ($value =~ s/\n/\\n/r) . "' uses $expected{$value}");
	}
	for my $case ([ [], '_mutate_array' ], [ {}, '_mutate_hash' ], [ undef, '_generate_random' ]) {
		$fz->_mutate($case->[0]);
		is($used, $case->[1], ($case->[0] // 'undef') . " uses $case->[1]");
	}
	$used = 'none';
	my $object = bless({}, 'My::Object');
	is($fz->_mutate($object), $object, 'an object is returned untouched');
	is($used, 'none', 'and no mutation was tried on it');
	Test::Mockingbird::unmock($FUZZER, $_) for qw(_mutate_int _mutate_num _mutate_string _mutate_array _mutate_hash _generate_random);
	done_testing();
};

subtest 'CoverageGuidedFuzzer - mutating never changes the original or warns' => sub {
	# The original stays in the corpus, so a mutation made in place would
	# lose the input that found something.
	my $fz = _fuzzer();
	my ($array, $hash, $string) = ([ 1, 'a', undef, [ 2 ] ], { a => 1, b => [ 3 ] }, "nul\0");
	my @warnings = _warnings_from(sub {
		for (1 .. $RANDOM_DRAWS) {
			$fz->_mutate_array($array, undef);
			$fz->_mutate_hash($hash, 'not a hashref');
			$fz->_mutate_string($string);
			$fz->_mutate_string('');
			$fz->_mutate_array([], {});
			$fz->_mutate_hash({}, {});
		}
	});
	cmp_deeply([ $array, $hash, $string ], [ [ 1, 'a', undef, [ 2 ] ], { a => 1, b => [ 3 ] }, "nul\0" ], 'the originals are as they were');
	is(join('', @warnings), '', 'no warnings');
	done_testing();
};

subtest 'CoverageGuidedFuzzer::_outside_sampling_band - avoids values too costly to try' => sub {
	# Between sample_max and max a value is valid, but may take minutes.
	my $fz = _fuzzer();
	my $spec = { sample_max => 10, max => 100 };

	is($fz->_outside_sampling_band($_->[0], $spec), $_->[1], "$_->[0] becomes $_->[1]") for ([ 10, 10 ], [ 11, 101 ], [ 100, 101 ], [ 101, 101 ], [ -5, -5 ]);
	is($fz->_outside_sampling_band(50, $_), 50, 'no band without both limits') for (undef, 'integer', {}, { max => 100 }, { sample_max => 10 });

	my @costly = grep { ($_ > 10) && ($_ <= 100) } map { ($fz->_mutate_int(9, $spec), $fz->_mutate_num(9.5, $spec)) } 1 .. $RANDOM_DRAWS;
	is(scalar(@costly), 0, 'no mutation lands in the band');
	done_testing();
};

subtest 'CoverageGuidedFuzzer::_fingerprint, _load_json_module - a stable key for any value' => sub {
	my $fn = \&App::Test::Generator::CoverageGuidedFuzzer::_fingerprint;
	my %many = map { $_ => 1 } 'a' .. 'z';

	is($fn->({ %many }), $fn->({ reverse(%{ { reverse(map { ($_, $_) } 'a' .. 'z') } }), %many }), 'the order of the keys does not matter');
	my %keys = map { $fn->($_) => 1 } (undef, 'null', '', 0, [], {}, [ undef ], [ 'a', 'b' ], [ 'a,b' ]);
	is(scalar(keys %keys), 9, 'values that differ have different keys');

	# JSON has no way to write a coderef, but the fuzzer may hold one.
	my $code = sub { 1 };
	lives_ok { $fn->($code) } 'a coderef does not crash it';
	is($fn->($code), $fn->($code), 'and has the same key each time');

	like(App::Test::Generator::CoverageGuidedFuzzer::_load_json_module(), qr/\AJSON(?:::MaybeXS)?\z/, 'names the module it loaded');
	done_testing();
};

subtest 'CoverageGuidedFuzzer::_seed_corpus, _build_report - start empty and count correctly' => sub {
	my $fz = _fuzzer();
	Test::Mockingbird::mock($FUZZER, '_generate_random', sub { 'seed' });
	$fz->_seed_corpus();
	Test::Mockingbird::unmock($FUZZER, '_generate_random');

	ok(scalar(@{$fz->corpus}), 'the corpus has seeds');
	is(scalar(grep { ($_->{input} ne 'seed') || %{$_->{coverage}} } @{$fz->corpus}), 0, 'each is a random input with no coverage yet');

	my $report = $fz->_build_report();
	returns_ok($report, { type => 'hashref' }, '_build_report() returns a hashref');
	is($report->{corpus_size}, scalar(@{$fz->corpus}), 'the size is the number of entries');
	is($report->{bugs_found}, 0, 'no bug before the first run');
	memory_cycle_ok($report, 'the report holds no reference cycle');
	done_testing();
};

# ==================================================================
# App::Test::Generator - writing values as Perl source
# ==================================================================
subtest 'Generator::perl_quote - every string comes back unchanged' => sub {
	# The literal goes into a generated test, so a changed value tests
	# something else, and an unquoted one may not compile or may run.
	my @numbers_that_are_not = ('Inf', '-inf', 'NaN', '007', "5\n", ' 5 ', '0x10', '1_000', '+5', '.5', '1.', '');
	for my $text (@HOSTILE_STRINGS, @numbers_that_are_not) {
		my $name = $text =~ s/([^ -~])/sprintf('\\x%02x', ord($1))/ger;
		is(_evaluate(App::Test::Generator::perl_quote($text)), $text, "<$name>");
	}

	is(App::Test::Generator::perl_quote($_), $_, "$_ is written as a number") for (0, 42, -42, '3.14', '1e+20', '-0.5');
	is(_evaluate(App::Test::Generator::perl_quote(undef)), undef, 'undef');
	is(App::Test::Generator::_string_literal('plain'), q{'plain'}, 'ordinary text is in single quotes');
	done_testing();
};

subtest 'Generator::_regexp_literal - every pattern comes back unchanged' => sub {
	# qr{...} ends at the first brace that does not balance, and fills in
	# anything that looks like a variable.
	my @patterns = (qr/foo/i, qr/a{2,3}/, qr/^\d+$/, qr/(a|b$)/, qr/\{/, qr/a}b/, qr/[{]/, qr/\}x\{/, qr/user\@host/, qr/a\$b/, qr'x@INC', qr'a$b', qr/a\nb/x, qr{a/b});
	for my $re (@patterns) {
		my $copy = _evaluate(App::Test::Generator::_regexp_literal($re));
		is("$copy", "$re", "$re");
	}
	is(App::Test::Generator::_regexp_literal(qr/foo/i), 'qr{foo}i', 'a simple pattern is easy to read');
	done_testing();
};

subtest 'Generator::_is_perl_builtin - knows the built-ins and nothing else' => sub {
	my $fn = \&App::Test::Generator::_is_perl_builtin;

	ok($fn->($_), "$_ is a built-in") for qw(abs fc evalbytes lock print LENGTH);
	ok(!$fn->($_), '<' . ($_ // 'undef') . '> is not') for (undef, '', 'my_abs', 'CORE::abs', 'abs()', "abs\n", ' abs');
	done_testing();
};

subtest 'Generator::_generate_transform_properties - a field name cannot carry code' => sub {
	# The field name becomes a variable in the generated test.
	Readonly my $PAYLOAD => 'x; system("id")';
	my $generate = sub {
		my (%transform) = @_;
		return App::Test::Generator::_generate_transform_properties({ t => \%transform }, 'f', 'Foo', {}, {}, undef);
	};

	throws_ok { $generate->(input => { $PAYLOAD => { type => 'string' } }, output => {}) }
		qr/^App::Test::Generator: input field name '\Q$PAYLOAD\E' is not a valid Perl identifier at /, 'refused in a full spec';
	throws_ok { App::Test::Generator::_process_custom_properties([ 'idempotent' ], 'f', 'Foo', { $PAYLOAD => { type => 'string' } }, {}, undef) }
		qr/^App::Test::Generator: input field name '\Q$PAYLOAD\E' is not a valid Perl identifier at /, 'refused for a built-in property';

	my $properties = $generate->(input => { x => { type => 'string' }, $PAYLOAD => 'string' }, output => {}, properties => [ 'idempotent' ]);
	_debug('properties', $properties);
	unlike(join('', map { values %{$_} } @{$properties}), qr/system/, 'a shorthand entry never reaches the test');

	# "output: undef" is how a schema says that nothing is returned.
	lives_ok { $properties = $generate->(input => { x => { type => 'string' } }, output => 'undef', properties => [ { code => '1' } ]) } 'an output that is the string undef';
	unlike($properties->[0]{property_checks}, qr/defined\(\$result\)/, 'and no value is expected');

	cmp_deeply($generate->(input => $_, output => {}), [], 'nothing to test for input ' . ($_ // 'undef')) for (undef, 'undef', 'text', []);
	done_testing();
};

subtest 'Generator::_process_custom_properties - skips what it cannot use, and says so' => sub {
	my $process = sub { App::Test::Generator::_process_custom_properties([ $_[0] ], 'f', 'Foo', { x => { type => 'string', position => 0 } }, {}, undef) };

	for my $case (
		[ 'no_such_property', qr/^Unknown built-in property 'no_such_property', skipping at / ],
		[ { name => 'p' }, qr/^Custom property 'p' missing 'code' field, skipping at / ],
		[ { name => 'p', code => '!!' }, qr/^Custom property 'p' code looks invalid: !! at / ],
		[ [], qr/^Invalid property definition: / ],
	) {
		my ($definition, $message) = @{$case};
		my @properties;
		my @warnings = _warnings_from(sub { @properties = $process->($definition) });
		is(scalar(@properties), 0, 'nothing is generated');
		like($warnings[0] // '', $message, 'the reason is given');
	}

	my ($custom) = $process->({ code => '$result' });
	cmp_deeply($custom, { name => 'custom_property', code => '$result', description => 'Custom property: custom_property' }, 'the name is optional');
	done_testing();
};

subtest 'Generator::_render_arg_value, _render_nested_hash, _render_stub_spec - quote every part' => sub {
	my $nested = { $HOSTILE_STRINGS[0] => { deep => $HOSTILE_STRINGS[1] }, plain => [ 1, $HOSTILE_STRINGS[4] ] };
	cmp_deeply(_evaluate('+' . App::Test::Generator::_render_nested_hash($nested)), $nested, 'a nested hash');
	cmp_deeply(_evaluate('+' . App::Test::Generator::_render_nested_hash({ gone => undef })), {}, 'a key with no value is left out');

	my $stub = { isa => $HOSTILE_STRINGS[0], methods => { columns => [ $HOSTILE_STRINGS[1] ] } };
	cmp_deeply(_evaluate('+' . App::Test::Generator::_render_stub_spec($stub)), $stub, 'the description of a stand-in object');
	cmp_deeply(_evaluate('+' . App::Test::Generator::_render_stub_spec({ isa => 'Foo' })), { isa => 'Foo', methods => {} }, 'a stand-in with no methods');

	cmp_deeply(_evaluate(App::Test::Generator::_render_arg_value([ 1, [ $HOSTILE_STRINGS[3] ] ])), [ 1, [ $HOSTILE_STRINGS[3] ] ], 'a nested list');
	ok(-d _evaluate(App::Test::Generator::_render_arg_value({ _path => 'directory' })), 'a directory marker makes a directory');
	ok(-f _evaluate(App::Test::Generator::_render_arg_value({ _path => 'file' })), 'a file marker makes a file');
	unlike(App::Test::Generator::_render_arg_value({ _path => 'file; rm' }), qr/File::Temp/, 'an unknown marker is only data');
	done_testing();
};

subtest 'Generator::_validate_element_spec, _valid_nested_type - name the bad entry' => sub {
	my $check = sub { App::Test::Generator::_validate_element_spec(@_) };

	lives_ok { $check->($_, 'p', 1) } 'accepted' for (
		undef, 'string', { type => 'integer' }, { name => 'string', size => { type => 'integer' } },
		[ 'string', { type => 'integer' } ], { type => 'object', can => 'get' }, { type => 'arrayref', schema => { type => 'string' } },
	);

	my @refused = (
		[ 'nonsense', qr/^Invalid element type 'nonsense' for 'p' at / ],
		[ [], qr/^A row schema for 'p' needs at least one element at / ],
		[ \'string', qr/^schema for parameter 'p' must be a hash, a list or a type name at / ],
		[ {}, qr/^A hashref schema for 'p' with fixed keys needs at least one key at / ],
		[ { k => 'nonsense' }, qr/^Invalid element type 'nonsense' for 'p\.k' at / ],
		[ { k => [] }, qr/^Element schema for 'p\.k' must be a hash at / ],
		[ { type => undef }, qr/^Missing type in the element schema for 'p' at / ],
		[ { type => [] }, qr/^Invalid element type 'ARRAY\(0x[0-9a-f]+\)' for 'p' at / ],
		[ { type => 'object' }, qr/^Object element schema for 'p' needs 'isa' or 'can' at / ],
		[ { type => 'arrayref', schema => { type => 'arrayref', schema => 'nonsense' } }, qr/^Invalid element type 'nonsense' for 'p' at / ],
	);
	for my $case (@refused) {
		my ($spec, $message) = @{$case};
		throws_ok { $check->($spec, 'p', 1) } $message, 'refused: ' . $message;
	}

	ok(!App::Test::Generator::_valid_nested_type($_), 'not a type: ' . ($_ // 'undef')) for (undef, '', [], 'String ', "string\n");
	ok(App::Test::Generator::_valid_nested_type($_), "$_ is a type") for qw(string array coderef);
	done_testing();
};

subtest 'Generator::_validate_module - a missing module is a warning, not a failure' => sub {
	# A module is often tested before it is installed.
	local @ENV{qw(TEST_VERBOSE GENERATOR_VERBOSE GENERATOR_VALIDATE_LOAD)};
	my ($installed, $loads);
	Test::Mockingbird::mock($GEN, 'check_install', sub { $installed });
	Test::Mockingbird::mock($GEN, 'can_load', sub { $loads });
	my ($rc, @warnings);
	my $validate = sub { my @args = @_; @warnings = _warnings_from(sub { $rc = App::Test::Generator::_validate_module(@args) }); return $rc };

	ok($validate->(undef, 'f.yml'), 'no module to look for');
	ok(!$validate->('Foo', 'f.yml'), 'a module that is not installed');
	like($warnings[0], qr/^Module 'Foo' not found in \@INC during generation\.\n  Config file: f\.yml\n/, 'names the module and the file');

	$installed = { file => 'Foo.pm' };
	ok($validate->('Foo', 'f.yml'), 'an installed module');
	is(scalar(@warnings), 0, 'says nothing');

	local $ENV{GENERATOR_VALIDATE_LOAD} = 1;
	ok(!$validate->('Foo', 'f.yml'), 'an installed module that does not load');
	like($warnings[0], qr/^Module 'Foo' found but failed to load: /, 'says why');
	$loads = 1;
	ok($validate->('Foo', 'f.yml'), 'one that does');

	Test::Mockingbird::unmock($GEN, $_) for qw(check_install can_load);
	done_testing();
};

# ==================================================================
# App::Test::Generator::Template - helpers copied into every harness
#
# These subs are text inside the test.tt template, so they cannot be called
# through the module.  The template is filled in for a module called Foo and
# the helpers are compiled into a package of their own.  Test::Most's
# functions are replaced by ones that write down what they were asked to
# report: a failure the harness is meant to raise must not fail this file.
# ==================================================================
Readonly my $HARNESS => 'ATG::HarnessHelpers';

sub _load_harness {
	require Template;

	my $text = ${ App::Test::Generator::Template->get_data_section('test.tt') };
	my ($helpers) = $text =~ /^(# --- Fuzzer helpers ---.*?)^diag\('Run Fuzz Tests'\)/ms
		or die 'the helper section of test.tt has moved';
	my ($foundation) = $text =~ /^(sub _fill_foundation\n\{\n.*?^\}\n)/ms
		or die '_fill_foundation has moved';

	my $source = '';
	Template->new()->process(\($helpers . $foundation), {
		module => 'Foo', function => 'f', iterations_code => 1, call_code => '1', position_code => '1', determinism_code => '',
	}, \$source) or die Template->error();

	my $preamble = <<'END_PREAMBLE';
package ATG::HarnessHelpers;
use strict;
use warnings;
use utf8;
use Carp;
use Data::Random::String;
use Data::Random::String::Matches;
use Data::Random::Structure;
use Unicode::GCString;
use Unicode::Normalize ();
use Scalar::Util qw(looks_like_number);
use constant { PROB_LOWERCASE => 0.72, PROB_EDGE_CASE => 0.4 };
our (%config, %input, %output, %transforms, %fds_held, %edge_cases, %type_edge_cases, $seed);
our (@edge_case_array, @relationships, @log, $positions, $type_checks_source, %documented_sources);
our (%_documented_bound_logged, %_documented_constraint_contradictions);
our ($_documented_inside, $_documented_outside, $_current_input, $documented_tolerated, $documented_constraint_probe);
our @candidate_good = ('123', 'abc', 'A1B2', '0');
our @candidate_bad = ('..');
sub pass { push @log, [ pass => @_ ]; return 1 }
sub fail { push @log, [ fail => @_ ]; return 0 }
sub diag { push @log, [ diag => join('', @_) ]; return }
sub ok { push @log, [ ($_[0] ? 'pass' : 'fail') => $_[1] ]; return $_[0] }
sub returns_ok { return 1 }
sub warnings_exist(&$;$) { $_[0]->(); return 1 }
END_PREAMBLE

	no warnings 'redefine';
	eval "$preamble$source\n1;" or die "cannot compile the harness helpers: $@"; ## no critic (ProhibitStringyEval)

	no strict 'refs';
	%{"${HARNESS}::documented_sources"} = map { $_ => 1 } App::Test::Generator::Provenance::documented_sources();
	${"${HARNESS}::type_checks_source"} = App::Test::Generator::Provenance::type_checks_source();
	return;
}
_load_harness();

# Call a harness helper by name.
sub _harness {
	my ($name, @args) = @_;
	return $HARNESS->can($name)->(@args);
}

# What the helpers reported since the last call.
sub _harness_log {
	my @log = @ATG::HarnessHelpers::log;
	@ATG::HarnessHelpers::log = ();
	return @log;
}

# Split generated cases for the argument "x" into the values that must be
# accepted and the values that must be refused.
sub _split_cases {
	my ($cases) = @_;

	my @live = map { $_->{x} } grep { (($_->{_STATUS} // '') ne 'DIES') && !$_->{_DOCUMENTED_CONSTRAINTS} } @{$cases};
	my @die  = map { $_->{x} } grep { ($_->{_STATUS} // '') eq 'DIES' } @{$cases};
	my @probe = map { $_->{x} } grep { $_->{_DOCUMENTED_CONSTRAINTS} } @{$cases};
	return (\@live, \@die, \@probe);
}

subtest 'harness provenance helpers - tell a check from a remark' => sub {
	# Calling a documented limit an enforced one makes the harness demand
	# a croak that the routine never promised.
	my $mixed = { _source => 'validator', _constraint_source => { min => 'pod', max => '' } };

	ok(_harness('_constraint_is_documented', $mixed, 'min'), 'a constraint has its own source');
	ok(!_harness('_constraint_is_documented', $mixed, 'max'), 'an empty one falls back to the source of the field');
	ok(_harness('_spec_checks_types', $mixed), 'a validator checks types');
	ok(_harness('_spec_type_is_enforced', { type => 'integer' }), 'a schema written by hand is enforced');
	ok(!_harness('_spec_type_is_enforced', { _source => $_ }), "a type from '$_' is not") for qw(pod input_spec code signature);

	for my $bad (undef, 'string', [], { _source => undef }, { _constraint_source => 'pod' }) {
		is(_harness('_spec_source', $bad), '', 'no source in ' . ($bad // 'undef'));
		ok(!_harness('_constraint_is_documented', $bad, 'min'), 'and nothing documented');
	}
	done_testing();
};

subtest 'harness numeric cases - no forbidden value is expected to work' => sub {
	# A case on the wrong side of a bound fails a routine that is right.
	Readonly my @RANGES => ([ 5, 10 ], [ -10, -5 ], [ -5, 5 ], [ 0, 0 ], [ 3, 3 ], [ 5, undef ], [ undef, -5 ], [ undef, 5 ], [ undef, undef ]);

	for my $type (qw(integer float)) {
		for my $range (@RANGES) {
			my ($min, $max) = @{$range};
			my $spec = { type => $type, (defined($min) ? (min => $min) : ()), (defined($max) ? (max => $max) : ()) };
			my $in_range = sub { (!defined($min) || ($_[0] >= $min)) && (!defined($max) || ($_[0] <= $max)) };

			my ($live, $die) = _split_cases(_harness("_generate_${type}_cases", 'x', $spec, {}));
			my $shown = "$type " . ($min // '') . '..' . ($max // '');
			ok(scalar(@{$live}), "$shown has cases that work");
			is((grep { !$in_range->($_) } @{$live})[0], undef, "$shown: they are all in range");
			is((grep { !ref($_) && looks_like_number($_) && ($_ !~ /\A\d+\.\d+\z/) && $in_range->($_) } @{$die})[0], undef, "$shown: no allowed value must die");
		}
	}

	# The other arguments of the routine must be passed every time.
	my $cases = _harness('_generate_integer_cases', 'x', { type => 'integer', min => 1 }, { other => 'kept' });
	is(scalar(grep { ($_->{other} // '') ne 'kept' } @{$cases}), 0, 'every case has the mandatory arguments');
	done_testing();
};

subtest 'harness wrong-type cases - only where the routine checks types' => sub {
	for my $type (qw(integer float boolean)) {
		my (undef, $die) = _split_cases(_harness("_generate_${type}_cases", 'x', { type => $type }, {}));
		ok(scalar(grep { ref($_) eq 'ARRAY' } @{$die}), "$type: an array must be refused by a hand-written schema");

		(undef, $die) = _split_cases(_harness("_generate_${type}_cases", 'x', { type => $type, _source => 'pod' }, {}));
		is(scalar(@{$die}), 0, "$type: a documented type refuses nothing");
	}

	# A documented limit is tried, but whatever happens is only reported.
	my (undef, $die, $probe) = _split_cases(_harness('_generate_integer_cases', 'x', { type => 'integer', min => 5, _source => 'pod' }, {}));
	cmp_deeply([ $die, $probe ], [ [], [ 4 ] ], 'a documented minimum is a probe');

	my ($live) = _split_cases(_harness('_generate_boolean_cases', 'x', { type => 'boolean', memberof => [ 1 ] }, {}));
	cmp_deeply($live, [ 1 ], 'a list of booleans is the whole domain');
	cmp_deeply(_harness('_generate_type_cases', 'x', 'nonsense', {}, {}), [], 'an unknown type has no cases');
	done_testing();
};

subtest 'harness container cases - sizes obey both bounds' => sub {
	my %size = (arrayref => sub { scalar(@{$_[0]}) }, hashref => sub { scalar(keys %{$_[0]}) });

	for my $type (sort keys %size) {
		for my $range ([ 3, 3 ], [ 0, 0 ], [ 1, 2 ], [ 2, undef ], [ undef, 2 ], [ undef, 0 ]) {
			my ($min, $max) = @{$range};
			my $spec = { type => $type, (defined($min) ? (min => $min) : ()), (defined($max) ? (max => $max) : ()) };
			my ($live, $die) = _split_cases(_harness("_generate_${type}_cases", 'x', $spec, {}));
			my @wrong = grep { ($_ < ($min // 0)) || (defined($max) && ($_ > $max)) } map { $size{$type}->($_) } @{$live};
			my @right = grep { ($_ >= ($min // 0)) && (!defined($max) || ($_ <= $max)) } map { $size{$type}->($_) } @{$die};
			my $shown = "$type of " . ($min // '') . '..' . ($max // '');
			ok(scalar(@{$live}), "$shown has cases that work");
			is(scalar(@wrong), 0, "$shown: none has a forbidden size");
			is(scalar(@right), 0, "$shown: no allowed size must die");
		}
	}
	done_testing();
};

subtest 'harness _memberof_cases, _has_memberof - the list is the domain' => sub {
	my @cases = _harness('_memberof_cases', 'x', { type => 'integer', memberof => [ 10, 9, 2 ] }, {});
	my ($live, $die) = _split_cases(\@cases);
	cmp_deeply($live, [ 10, 9, 2 ], 'each member is tried');
	cmp_deeply($die, [ 11 ], 'the outside value is above the largest number, not the last string');

	# The file name in this list was invented by the harness itself.
	@cases = _harness('_memberof_cases', 'x', { memberof => [ '/tmp/x' ], _fixture => 1 }, {});
	(undef, $die) = _split_cases(\@cases);
	cmp_deeply($die, [], 'a fixture has no outside value');

	ok(!_harness('_has_memberof', $_), 'no list in ' . ($_ // 'undef')) for (undef, 'x', {}, { memberof => 'a,b' }, { memberof => [] });
	done_testing();
};

subtest 'harness _filter_documented_bound_cases - drops samples a documented bound forbids' => sub {
	my $input = { x => { type => 'string', max => 3, _source => 'pod' }, n => { type => 'integer', min => 5, _source => 'pod' } };
	my @kept = ({ x => 'abc' }, { x => undef }, { x => [ 1 .. 9 ] }, { n => 5 }, { n => 'text' }, { x => 'abcd', _DOCUMENTED_CONSTRAINTS => 1 }, { other => 'abcd' });
	my @dropped = ({ x => 'abcd' }, { n => 4 }, { _input => { x => 'abcd' } });

	cmp_deeply(_harness('_filter_documented_bound_cases', [ @kept, @dropped ], $input), \@kept, 'only the forbidden samples go');
	cmp_deeply(_harness('_filter_documented_bound_cases', \@dropped, { x => { type => 'string', max => 3 } }), \@dropped, 'an enforced bound is not this sub\'s business');
	cmp_deeply(_harness('_filter_documented_bound_cases', \@dropped, { x => 'string' }), \@dropped, 'a shorthand spec has no bound');
	done_testing();
};

subtest 'harness random values - obey the spec they were made for' => sub {
	for my $spec ({ min => 3, max => 3 }, { min => -2, max => 2 }, { min => 1, max => 99, sample_max => 4 }) {
		my ($min, $max) = ($spec->{min}, $spec->{sample_max} // $spec->{max});
		my @bad = grep { ($_ < $min) || ($_ > $max) } map { (_harness('_random_number_for_spec', $spec, 0), _harness('_random_number_for_spec', $spec, 1)) } 1 .. $RANDOM_DRAWS;
		is($bad[0], undef, "numbers in $min..$max");
	}

	is(length(_harness('_random_string_for_spec', { min => 4 })), 4, 'a string of the minimum length');
	is(_harness('_random_string_for_spec', { max => 0 }), '', 'a maximum of 0 leaves only the empty string');
	is(_harness('_random_string_for_spec', {}, 'filler'), 'filler', 'a default is used when nothing limits it');
	is(length(_harness('rand_bytes', 5)), 5, 'five bytes');
	is(_harness('rand_bytes', -1), '', 'a negative length is empty');
	is(length(_harness('_random_bytes_for_spec', { max => 2 })), 2, 'bytes obey the bound');
	unlike(join('', map { _harness('rand_bytes', 50) } 1 .. 50), qr/[^\x00-\xff]/, 'and are bytes, not characters');

	is(_harness('_pick_from', $_), undef, 'nothing to pick from in ' . ($_ // 'undef')) for (undef, [], 'abc', {});
	is(_harness('_pick_from', [ 0 ]), 0, 'a false value can be picked');
	done_testing();
};

subtest 'harness rand_email - always has a name, a host and a domain' => sub {
	my @bad = grep { !/\A[a-z]+\@[a-z]+\.[a-z]+\z/ } map { _harness('rand_email') } 1 .. $RANDOM_DRAWS;
	is($bad[0], undef, 'every address is complete');
	like(_harness('rand_email', 3), qr/\A[a-z]{3}\@/, 'the length of the name can be chosen');
	done_testing();
};

subtest 'harness Unicode strings - have the length that was asked for' => sub {
	# A string longer than the maximum makes a correct routine fail.
	my $length = sub { Unicode::GCString->new($_[0])->length() };

	local %ATG::HarnessHelpers::config = (test_non_ascii => 1, test_nuls => 1);
	my @bad = grep { $length->($_) != 4 } map { _harness('rand_str', 4) } 1 .. $RANDOM_DRAWS;
	is(scalar(@bad), 0, 'four characters each time');
	is(scalar(grep { $_->[0] eq 'fail' } _harness_log()), 0, 'and no length bug was reported');
	@bad = grep { length($_) > 4 } map { _harness('_random_string_with_length', { max => 4 }, 4) } 1 .. $RANDOM_DRAWS;
	is(scalar(@bad), 0, 'a declared maximum counts code points');
	is(_harness('rand_str', 0), '', 'no length, no text');

	is(scalar(() = _harness('_rand_codepoint_exact', 6) =~ /./gs), 6, '_rand_codepoint_exact');
	is(length(_harness('_rand_base_char')), 1, '_rand_base_char');
	is(length(_harness('_rand_unicode_char')), 1, '_rand_unicode_char');
	is(_harness($_, 0), '', "$_ of nothing") for qw(_rand_codepoint_exact _rand_grapheme_exact _rand_unicode_fuzzer);

	# TAP::Harness cannot print half of a surrogate pair.
	my $fuzz = join('', map { _harness('_rand_unicode_fuzzer', 20) } 1 .. 200);
	is(scalar(grep { (ord($_) >= 0xD800) && (ord($_) <= 0xDFFF) } split(//, $fuzz)), 0, 'no unpaired surrogate');

	%ATG::HarnessHelpers::config = ();
	unlike(_harness('rand_str', 50), qr/[^A-Za-z0-9]/, 'plain ASCII unless told otherwise');
	done_testing();
};

subtest 'harness _random_string_matching - gives up politely' => sub {
	my %bounds = _harness('_length_bounds', { min => 2, max => 4 });
	cmp_deeply(\%bounds, { min_length => 2, max_length => 4 }, 'the bounds of a spec');
	is(scalar(my @none = _harness('_length_bounds', 'string')), 0, 'a shorthand spec has none');

	my $string = _harness('_random_string_matching', qr/^[a-c]+$/, %bounds);
	like($string, qr/\A[a-c]{2,4}\z/, 'a match within the bounds');

	# A generator that loops or dies must cost one case, not the run.
	_harness_log();
	my $calls = 0;
	Test::Mockingbird::mock('Data::Random::String::Matches', 'create_random_string', sub { $calls++; die "generator broke\n" });
	is(_harness('_random_string_matching', qr/^abc$/), 'abc', 'a fixed string that matches is used instead');
	is(_harness('_random_string_matching', qr/^zzz$/), undef, 'when there is none, there is no string');
	like((_harness_log())[-1][1], qr/^cannot generate a string matching .*generator broke/s, 'the reason is reported');
	my $before = $calls;
	is(_harness('_random_string_matching', qr/^zzz$/), undef, 'the same answer again');
	is($calls, $before, 'without asking the broken generator again');
	Test::Mockingbird::unmock('Data::Random::String::Matches', 'create_random_string');

	SKIP: {
		skip 'alarm() works differently on Windows', 1 if $^O eq 'MSWin32';
		is(alarm(0), 0, 'no alarm is left running');
	}
	done_testing();
};

subtest 'harness _random_array_for_spec, _random_hash_for_spec, _random_value_for_spec - build nested values' => sub {
	cmp_deeply(_harness('_random_array_for_spec', { schema => { type => 'boolean' } }, 2), [ (any(0, 1)) x 2 ], 'typed elements');
	cmp_deeply(_harness('_random_array_for_spec', { schema => [ 'string', { type => 'integer', min => 1, max => 1 } ] }, 9), [ 'test_value', 1 ], 'a row has one value per column');
	cmp_deeply(_harness('_random_array_for_spec', { schema => { k => 'string' } }, 1), [ { k => 'test_value' } ], 'elements with fixed keys');
	cmp_deeply(_harness('_random_hash_for_spec', { schema => { a => 'string', bad => [ 1 ], none => undef } }), { a => 'test_value' }, 'a key with no usable spec is left out');
	is(scalar(keys %{ _harness('_random_hash_for_spec', {}, 3) }), 3, 'a number of keys');

	cmp_deeply(_harness('_random_array_for_spec', $_, -5), [], 'a negative size is empty') for ({}, undef, 'arrayref');
	is(_harness('_random_value_for_spec', { type => 'string', memberof => [ 'only' ] }), 'only', 'a list of one value');
	is(ref(_harness('_random_value_for_spec', 'coderef')), 'CODE', 'the name of a type is a spec');

	my $value = 'unset';
	my @warnings = _warnings_from(sub { $value = _harness('_random_value_for_spec', { type => 'nonsense' }) });
	is($value, undef, 'an unknown type has no value');
	like($warnings[0], qr/^unhandled element type 'nonsense'; using undef at /, 'and says so');
	done_testing();
};

subtest 'harness _random_object_for_spec - loads the class it is asked for' => sub {
	# The class of an argument is often not loaded by the routine's module.
	my $dir = tempdir(CLEANUP => 1);
	make_path(File::Spec->catdir($dir, 'ATGFixture'));
	_write_file(File::Spec->catfile($dir, 'ATGFixture', 'Loadable.pm'), "package ATGFixture::Loadable; sub new { bless {}, shift } 1;\n");
	_write_file(File::Spec->catfile($dir, 'ATGFixture', 'Broken.pm'), "package ATGFixture::Broken; sub new { die 'no' } 1;\n");
	local @INC = ($dir, @INC);

	isa_ok(_harness('_random_object_for_spec', { isa => 'ATGFixture::Loadable' }), 'ATGFixture::Loadable');
	for my $spec ({ isa => 'ATGFixture::Broken' }, { isa => 'ATGFixture::Missing' }, { isa => [] }, {}) {
		my $object = 'unset';
		my @warnings = _warnings_from(sub { $object = _harness('_random_object_for_spec', $spec) });
		is($object, undef, 'no object for ' . ($spec->{isa} // 'an empty spec'));
		like($warnings[-1], qr/^cannot build object element: give a class/, 'and a hint');
	}
	done_testing();
};

subtest 'harness _build_stub_object, _stub_key - one class per description' => sub {
	my $build = sub { my ($columns) = @_; return _harness('_build_stub_object', { isa => 'Carp', methods => { columns => $columns } }) };

	# If two descriptions shared a class, the second would give the canned
	# answers of the first.
	cmp_deeply($build->([ 'a', 'b' ])->columns(), [ 'a', 'b' ], 'two columns');
	cmp_deeply($build->([ 'a,s1:b' ])->columns(), [ 'a,s1:b' ], 'one column with a comma in its name');
	isnt(_harness('_stub_key', [ 'a', 'b' ]), _harness('_stub_key', [ 'a,b' ]), 'a comma does not join two values');
	isnt(_harness('_stub_key', undef), _harness('_stub_key', 'undef'), 'undef is not the word undef');
	is(_harness('_stub_key', { a => 1, b => 2 }), _harness('_stub_key', { b => 2, a => 1 }), 'the order of the keys does not matter');

	my $first = $build->([ 'a', 'b' ]);
	push @{ $first->columns() }, 'extra';
	cmp_deeply($first->columns(), [ 'a', 'b' ], 'a caller cannot change the canned answer');
	isnt($first, $build->([ 'a', 'b' ]), 'each call makes a new object');

	throws_ok { _harness('_build_stub_object', { isa => 'ATGFixture::Missing' }) } qr/^cannot stub ATGFixture::Missing: /, 'a class that does not exist';
	done_testing();
};

subtest 'harness _fill_foundation - the starting values are all valid' => sub {
	# Every transform test starts from these, so one bad value fails them
	# all for a reason that has nothing to do with the transform.
	my %spec = (
		low => { type => 'integer', max => -5 }, one => { type => 'integer', min => 2 }, real => { type => 'number', max => 1.5 },
		list => { type => 'arrayref', max => 2 }, map => { type => 'hashref', max => 2 }, flag => { type => 'boolean' }, name => { type => 'string', max => 3 },
	);
	my %bad;
	for (1 .. $RANDOM_DRAWS) {
		my $f = _harness('_fill_foundation', \%spec);
		$bad{low} = $f->{low} if $f->{low} > -5;
		$bad{one} = $f->{one} if $f->{one} < 2;
		$bad{real} = $f->{real} if $f->{real} > 1.5;
		$bad{list} = $f->{list} if @{$f->{list}} > 2;
		$bad{map} = $f->{map} if keys(%{$f->{map}}) > 2;
		$bad{name} = $f->{name} if length($f->{name}) > 3;
	}
	cmp_deeply(\%bad, {}, 'no value breaks its own bound');

	my $foundation;
	my @warnings = _warnings_from(sub { $foundation = _harness('_fill_foundation', { odd => { type => 'nonsense' }, flag => { type => 'boolean' } }) });
	cmp_deeply($foundation, { flag => 1 }, 'a type it does not know is left out');
	like($warnings[0], qr/^unhandled transform type 'nonsense' for foundation; skipping field 'odd' at /, 'and named');
	done_testing();
};

subtest 'harness populate_positions, _fuzz_args - how the arguments are passed' => sub {
	cmp_deeply(_harness('populate_positions', { a => { position => 0 }, o => { named => 1 } }), { a => 0 }, 'a named option needs no position');
	is(_harness('populate_positions', { a => {}, b => 'string' }), undef, 'no positions means named arguments');

	_harness_log();
	no warnings 'redefine', 'once';
	my @said;
	Test::Mockingbird::mock('main', 'diag', sub { push @said, @_ });
	is(_harness('populate_positions', { a => { position => 0 }, b => {} }), undef, 'a forgotten position');
	Test::Mockingbird::unmock('main', 'diag');
	like($said[0], qr/^b is missing a position parameter/, 'is named');

	my $input = { x => 1, _STATUS => 'DIES', _LINE => 3, _NAME => 'n', _DESCRIPTION => 'd' };
	my %args = _harness('_fuzz_args', $input);
	cmp_deeply(\%args, { x => 1 }, 'the notes of the harness are not arguments');
	ok(exists($input->{_STATUS}), 'and the case keeps them');
	cmp_deeply([ _harness('_fuzz_args', 'text') ], [ 'text' ], 'a single value is passed as it is');
	done_testing();
};

subtest 'harness _without_args - a relationship case leaves arguments out' => sub {
	no warnings 'once';
	my $args = { a => 1, b => 2, c => 3 };
	{
		local $ATG::HarnessHelpers::positions;
		my $out = _harness('_without_args', $args, 'b', 'c');
		cmp_deeply($out, { a => 1 }, 'a named call does not pass the arguments at all');
		ok(!exists($out->{b}), 'so exists() sees b as missing');
	}
	{
		local $ATG::HarnessHelpers::positions = { a => 0, b => 1, c => 2 };
		cmp_deeply(_harness('_without_args', $args, 'b'), { a => 1, b => undef, c => 3 }, 'a positional call keeps the slot as undef');
	}
	cmp_deeply($args, { a => 1, b => 2, c => 3 }, 'the shared arguments are not changed');
	done_testing();
};

subtest 'harness _dedup_cases - drops repeats, never a distinct case' => sub {
	cmp_deeply(_harness('_dedup_cases', [ { a => 1, b => 2 }, { b => 2, a => 1 }, { a => 1 } ]), [ { a => 1, b => 2 }, { a => 1 } ], 'the order of the keys does not matter');
	cmp_deeply(_harness('_dedup_cases', [ { a => undef }, { a => '' }, {} ]), [ { a => undef }, { a => '' }, {} ], 'undef, empty and absent differ');
	my $code = sub { 1 };
	cmp_deeply(_harness('_dedup_cases', [ { a => $code }, { a => 1 }, { a => 1 } ]), [ { a => $code }, { a => 1 }, { a => 1 } ], 'what JSON cannot write is all kept');
	done_testing();
};

subtest 'harness documented constraints - findings on both sides' => sub {
	my $schema = {
		size => { type => 'string', min => 2, max => 3, _source => 'pod' },
		kind => { type => 'string', memberof => [ 'a', 'b' ], _source => 'pod' },
		code => { type => 'string', matches => '^\d+$', _source => 'pod' },
		none => { type => 'string', nomatch => 'x', _source => 'pod' },
		hard => { type => 'string', max => 1 },
	};
	my $find = sub { my ($in, $out) = _harness('_documented_constraint_findings', @_); return (scalar(@{$in}), scalar(@{$out})) };

	cmp_deeply([ $find->({ size => 'ab', kind => 'a', code => '12', none => 'y', hard => 'long' }, $schema) ], [ 3, 0 ], 'values the documentation allows');
	cmp_deeply([ $find->({ size => 'a', kind => 'c', code => 'z', none => 'x' }, $schema) ], [ 0, 4 ], 'values it does not');
	cmp_deeply([ $find->({ size => undef, kind => [], code => {}, unknown => 1 }, $schema) ], [ 0, 0 ], 'values of the wrong type say nothing');
	cmp_deeply([ $find->(5, { type => 'integer', min => 1, _source => 'pod' }) ], [ 1, 0 ], 'a single argument');
	cmp_deeply([ $find->(undef, $_) ], [ 0, 0 ], 'nothing to check in ' . ($_ // 'undef')) for (undef, 'string', []);

	my @measure = ([ 'string', 'abc', 3 ], [ 'integer', -2, -2 ], [ 'arrayref', [ 1, 2 ], 2 ], [ 'hashref', { a => 1 }, 1 ]);
	is((_harness('_documented_bound_measure', { type => $_->[0] }, $_->[1]))[0], $_->[2], "the size of a $_->[0]") for @measure;
	for my $case ([ 'string', [] ], [ 'integer', 'text' ], [ 'arrayref', {} ], [ 'hashref', [] ], [ 'object', 1 ], [ 'string', undef ]) {
		is(scalar(my @none = _harness('_documented_bound_measure', { type => $case->[0] }, $case->[1])), 0, "no size for a $case->[0] that is " . ($case->[1] // 'undef'));
	}
	is(_harness('_documented_bound_range', $schema->{size}), 'min 2, max 3', 'the range in words');
	is(_harness('_documented_bound_range', $schema->{hard}), '', 'an enforced bound is not listed');
	done_testing();
};

subtest 'harness _note_documented_constraint - says it once' => sub {
	local %ATG::HarnessHelpers::_documented_bound_logged;
	_harness_log();
	_harness('_note_documented_constraint', '_input', { max => 3, _source => 'pod' }) for 1 .. 3;
	my @log = _harness_log();
	is(scalar(@log), 1, 'one message for three calls');
	like($log[0][1], qr/^documented-only constraint on 'input' \(max\)/, 'with the name a reader knows');
	_harness('_note_documented_constraint', 'y', $_) for (undef, 'string', {}, { max => 3 });
	is(scalar(_harness_log()), 0, 'nothing to say about an enforced constraint');
	done_testing();
};

subtest 'harness _documented_lives_ok, _dies_with_context - pass and fail correctly' => sub {
	# These two decide every verdict a harness gives.  Each must be able to
	# fail, and neither may hide a timeout.
	local ($ATG::HarnessHelpers::_documented_inside, $ATG::HarnessHelpers::_documented_outside, $ATG::HarnessHelpers::documented_constraint_probe) = ([], [], 0);
	local %ATG::HarnessHelpers::_documented_constraint_contradictions;
	my $verdict = sub { my ($name, $code, @rest) = @_; _harness_log(); _harness($name, $code, 'name', @rest); my ($first) = _harness_log(); return $first ? $first->[0] : undef };
	my ($live, $die, $hang) = (sub { 1 }, sub { die "no\n" }, sub { die "__TIMEOUT__\n" });

	is($verdict->('_documented_lives_ok', $live), 'pass', 'it lived');
	is($verdict->('_documented_lives_ok', $die), 'fail', 'it died');
	is($verdict->('_dies_with_context', $die), 'pass', 'it died as it should');
	is($verdict->('_dies_with_context', $live), 'fail', 'it should have died');
	is($verdict->('_dies_with_context', sub { die "\n" }), 'pass', 'an empty message is still a death');
	is($verdict->('_dies_with_context', $live, 1), undef, 'the caller reports a tolerated undef itself');

	$ATG::HarnessHelpers::_documented_inside = [ { key => 'refused a documented value', example => 'x' } ];
	is($verdict->('_documented_lives_ok', $die), 'pass', 'dying on a documented value is tolerated');
	is($ATG::HarnessHelpers::_documented_constraint_contradictions{'refused a documented value'}{count}, 1, 'and recorded');
	is($verdict->('_documented_lives_ok', $hang), 'fail', 'but a hang is not');

	$ATG::HarnessHelpers::documented_constraint_probe = 1;
	is($verdict->('_documented_lives_ok', $die), 'pass', 'a probe may die');
	is($verdict->('_documented_lives_ok', $hang), 'fail', 'and may not hang either');

	local $@ = 'sentinel';
	_harness('_documented_lives_ok', $live, 'name');
	is($@, 'sentinel', '$@ of the caller is left alone');
	_harness_log();
	done_testing();
};

subtest 'harness _report_documented_constraint_contradictions - strict mode fails' => sub {
	my $report = sub { _harness_log(); _harness('_report_documented_constraint_contradictions'); return _harness_log() };

	local %ATG::HarnessHelpers::_documented_constraint_contradictions;
	is(scalar(my @quiet = $report->()), 0, 'nothing found, nothing said');
	_harness('_record_documented_constraint_contradictions', [ ({ key => 'K', example => 'E' }) x 2 ]);

	local %ATG::HarnessHelpers::config = ();
	my @log = $report->();
	ok((grep { $_->[1] =~ /K \(2 times\); example: E/ } @log), 'counted, with an example');
	ok(!(grep { $_->[0] eq 'fail' } @log), 'no failure by default');
	$ATG::HarnessHelpers::config{strict_documented} = 1;
	ok((grep { $_->[0] eq 'fail' } $report->()), 'a failure in strict mode');
	done_testing();
};

subtest 'harness _short_value, _failure_context - stay on one short line' => sub {
	is(_harness('_short_value', undef), 'undef', 'undef');
	is(_harness('_short_value', [ 1 ]), 'ARRAY', 'a reference is named by its type');
	is(_harness('_short_value', "a\n\t b"), 'a b', 'white space is closed up');
	cmp_ok(length(_harness('_short_value', 'x' x 5000)), '<=', 40, 'a huge value is cut');

	my $context = _harness('_failure_context', { x => "\n" x 5000 });
	unlike($context, qr/\n/, 'the context is one line');
	cmp_ok(length($context), '<', 400, 'and is short');
	like(_harness('_failure_context', undef), qr/^seed = none; input = undef/, 'no seed and no input');
	done_testing();
};

subtest 'harness _leaked_fds, _fd_identity, _open_fds - tell a leak from a kept handle' => sub {
	no warnings 'once';
	local %ATG::HarnessHelpers::fds_held;
	my $leaks = sub { my @l = _harness('_leaked_fds', @_); return join(',', @l) };

	is($leaks->({ log => 1 }, { log => 1 }), '', 'nothing changed');
	is($leaks->({ log => 2 }, { log => 1 }), '', 'one was closed');
	is($leaks->({}, { log => 1 }), '', 'the first handle on a file is being kept');
	is($leaks->({}, { log => 1 }), 'log', 'opening it again is a leak');
	is($leaks->({}, { data => 2 }), 'data', 'two at once is a leak');

	# A new temporary file on each call never repeats a name.
	my @reported = map { $leaks->({}, { "tmp$_" => 1 }) } 1 .. 20;
	ok(scalar(grep { length } @reported), 'many different files are a leak in the end');

	is(_harness('_fd_identity', File::Spec->catfile(tempdir(CLEANUP => 1), 'missing')), 'unknown', 'a file that is gone');
	my ($fh, $path) = tempfile(UNLINK => 1);
	is(_harness('_fd_identity', $path), _harness('_fd_identity', $path), 'a file has the same name each time');
	my $open = _harness('_open_fds');
	ok(!defined($open) || (ref($open) eq 'HASH'), 'a map, or nothing where the system cannot say');
	done_testing();
};

subtest 'harness _globals_changed, _filtered_env - see what a routine left behind' => sub {
	local $_ = 'before';
	local $, = undef;
	my $state = _harness('_volatile_globals');
	is(_harness('_globals_changed', $state), '', 'no change');
	{
		local ($_, $,) = ('after', '');
		is(_harness('_globals_changed', $state), '$,, $_', 'both changes are named, and undef is not the empty string');
	}
	{
		local @ARGV = (@ARGV, 'extra');
		is(_harness('_globals_changed', $state), '@ARGV', 'an argument was added');
	}
	is($_, 'before', 'looking does not change $_');

	my %env = (KEEP => 1, GONE => undef);
	cmp_deeply(_harness('_filtered_env', \%env), { KEEP => 1 }, 'a variable set to undef is not set');
	ok(exists($env{GONE}), 'the original is not changed');
	done_testing();
};

# ==================================================================
# App::Test::Generator::SchemaExtractor - internal helpers
#
# The extractor guesses what a routine accepts by reading its source.  A
# wrong guess produces a test that fails a correct module, so most of these
# tests show a helper something that resembles what it looks for, and check
# that it is not fooled.
# ==================================================================

# An extractor with just the settings the helpers read.  With some source, its
# document is the parsed source.
sub _bare_extractor {
	my ($source) = @_;

	my $self = bless { verbose => 0, strict_pod => 0 }, $EXTRACTOR;
	$self->{_document} = PPI::Document->new(\$source) if defined($source);
	return $self;
}

# Call a helper that takes no object.
sub _extractor_sub {
	my ($name, @args) = @_;
	return $EXTRACTOR->can($name)->(@args);
}

# Parse some code and find the word "HERE" in it.  The document comes back
# too, since PPI frees the tokens when the document goes away.
sub _find_here {
	my ($code) = @_;

	my $doc = PPI::Document->new(\$code);
	my $here = $doc->find_first(sub { $_[1]->isa('PPI::Token::Word') && ($_[1]->content() eq 'HERE') });
	return ($doc, $here);
}

subtest 'SchemaExtractor::_strip_comments, _strip_literals - remove only what they name' => sub {
	my $se = _bare_extractor();

	is(_extractor_sub('_strip_comments', undef), '', 'undef is no code');
	is(_extractor_sub('_strip_comments', q{my $x = '# not a comment';}), q{my $x = '# not a comment';}, 'a # in a string stays');
	unlike(_extractor_sub('_strip_comments', "f(1); # my (\$fake) = \@_;\n"), qr/fake/, 'a declaration quoted in a comment goes');
	unlike(_extractor_sub('_strip_comments', "my \$x = <<'END';\nmy (\$fake) = \@_;\nEND\n"), qr/fake/, 'the text of a heredoc goes');

	is($se->_strip_literals(undef), '', 'undef is no code');
	unlike($se->_strip_literals(q{f('fake', "fake", qr/fake/, q{fake}) if /fake/;}), qr/fake/, 'every kind of quoting');
	like($se->_strip_literals(q{real('x');}), qr/real\(''\)/, 'the code around it stays');
	done_testing();
};

subtest 'SchemaExtractor::_always_croaks - only when no call can succeed' => sub {
	# A "yes" makes the harness demand that every call dies.
	my $always = sub { return _extractor_sub('_always_croaks', $_[0]) };

	ok($always->($_), $_) for (
		q{sub f { croak 'unsupported'; }},
		q{sub f { my $self = shift; croak('not if you can help it') }},
		q{sub f($self, $x) { croak 'unsupported'; }},
		qq{sub f {\n\t# return 1;\n\tcroak 'unsupported';\n}},
	);
	ok(!$always->($_), $_ // 'undef') for (
		undef, '', 'sub f { }', q{sub f { croak 'x' unless $_[0]; }}, q{sub f { croak 'x' if $_[0] }},
		q{sub f { return 1; croak 'x'; }}, q{sub f { croak 'x' if $y; return 1; }}, q{sub f { $x or croak 'x'; }}, q{sub f { croaked(); }},
	);
	done_testing();
};

subtest 'SchemaExtractor::_modern_signature, _has_fixed_arity - read the real signature' => sub {
	my $signature = sub { return _extractor_sub('_modern_signature', $_[0]) };
	my $fixed = sub { return _extractor_sub('_has_fixed_arity', $_[0]) };

	is($signature->('sub f($x, $y = 1) { }'), '$x, $y = 1', 'a signature');
	is($signature->('sub f($x = g(1)) { }'), '$x = g(1)', 'a default with brackets');
	is($signature->($_), undef, "no signature in: $_") for ('sub f { my ($x) = @_; }', 'sub f() { }', 'f($x) { }', '');

	ok($fixed->($_), "fixed: $_") for ('sub f($x) { }', 'sub f($x = {a => 1}, $y = [@z]) { }');
	ok(!$fixed->($_), "not fixed: $_") for ('sub f($x, @rest) { }', 'sub f(%o) { }', 'sub f($$) { }', 'sub f { }');
	done_testing();
};

subtest 'SchemaExtractor - where in the code a token is' => sub {
	# Each of these decides whether something is certain to happen.
	my @cases = (
		# helper, code, expected
		[ '_is_conditional', 'sub f { HERE; }', 0 ],
		[ '_is_conditional', 'sub f { if($x) { HERE; } }', 1 ],
		[ '_is_conditional', 'sub f { HERE if $x; }', 1 ],
		[ '_is_conditional', 'sub f { HERE unless $x; }', 1 ],
		[ '_is_conditional', 'sub f { if($x) { g(); } HERE; }', 0 ],
		[ '_is_conditional', 'sub f { while($x) { HERE; } }', 0 ],
		[ '_is_tested', 'if(HERE) { }', 1 ],
		[ '_is_tested', 'f() if HERE;', 1 ],
		[ '_is_tested', 'if($x) { HERE; }', 0 ],
		[ '_is_tested', 'HERE if $x;', 0 ],
		[ '_in_routine', 'sub f { g(HERE); }', 1 ],
		[ '_in_routine', 'BEGIN { HERE; }', 0 ],
		[ '_in_routine', 'HERE; sub f { }', 0 ],
		[ '_in_closure', 'sub f { HERE; }', 0 ],
		[ '_in_closure', 'sub f { my $c = sub { HERE; }; }', 1 ],
		[ '_in_closure', 'sub f { my $c = sub { 1 }; HERE; }', 0 ],
		[ '_in_closure', 'sub { HERE; }', 0 ],
		[ '_in_closure', 'sub { map { HERE } @x; }', 0 ],
		[ '_follows_early_return', 'sub f { return 1 if $x; HERE; }', 1 ],
		[ '_follows_early_return', 'sub f { return if $x; if($y) { HERE; } }', 1 ],
		[ '_follows_early_return', 'sub f { HERE; return 1; }', 0 ],
		[ '_follows_early_return', 'sub f { next if $x; HERE; }', 0 ],
	);
	for my $case (@cases) {
		my ($name, $code, $expected) = @{$case};
		my ($doc, $here) = _find_here($code);
		is(_extractor_sub($name, $here), $expected, "$name: $code");
	}

	# With the second argument, "when it is not there yet" counts as certain.
	for my $case ([ 'sub f { HERE unless $self->{x}; }', 0 ], [ 'sub f { if(!$x) { HERE; } }', 0 ], [ 'sub f { HERE if $x; }', 1 ], [ 'sub f { for my $i (@l) { HERE; } }', 1 ], [ 'sub f { for my $i (1 .. 3) { HERE; } }', 0 ]) {
		my ($doc, $here) = _find_here($case->[0]);
		is(_extractor_sub('_is_conditional', $here, 1), $case->[1], "unless absent: $case->[0]");
	}
	done_testing();
};

subtest 'SchemaExtractor::_postfix_condition, _operand_text - stop at the right place' => sub {
	for my $case (
		[ 'HERE unless defined($x);', 'unless', 'defined($x)' ], [ 'HERE if $x;', 'unless', '' ],
		[ 'HERE;', 'if', '' ], [ q{HERE 'unless';}, 'unless', '' ], [ 'HERE unless $x', 'unless', '$x' ],
	) {
		my ($code, $modifier, $expected) = @{$case};
		my ($doc, $here) = _find_here($code);
		is(_extractor_sub('_postfix_condition', $here, $modifier), $expected, "$modifier in: $code");
	}

	for my $case ([ '$x = 1 if $y;', '1' ], [ '$x = $a ? 1 : 2;', '$a ? 1 : 2' ], [ 'f($x // 5, 6)', '5' ], [ '$x // 5 or die', '5' ], [ '$x =', '' ]) {
		my ($code, $expected) = @{$case};
		my $doc = PPI::Document->new(\$code);
		my $operator = $doc->find_first('PPI::Token::Operator');
		is(_extractor_sub('_operand_text', $operator), $expected, "operand in: $code");
	}
	done_testing();
};

subtest 'SchemaExtractor::_starts_with_word, _is_class_method, _package_statements - class syntax' => sub {
	# Whether PPI understands "class" depends on its version.  What must
	# hold for all of them is that an ordinary sub is not a class method.
	my $doc = PPI::Document->new(\"package A; sub method { } my \$method = 1; package B;");
	ok(!_extractor_sub('_is_class_method', $doc->find_first('PPI::Statement::Sub')), 'a sub called method');
	ok(!_extractor_sub('_is_class_method', $doc->find_first('PPI::Statement::Variable')), 'a variable called $method');
	is(scalar(@{ _extractor_sub('_package_statements', $doc) }), 2, 'both packages');
	ok(!_extractor_sub('_starts_with_word', $doc->find_first('PPI::Statement::Package'), 'pack'), 'the whole word is compared');

	my $empty = PPI::Document->new(\'1;');
	cmp_deeply(_extractor_sub('_package_statements', $empty), [], 'no package gives an empty list');
	my $statement = PPI::Statement->new();
	ok(!_extractor_sub('_starts_with_word', $statement, 'class'), 'an empty statement');
	done_testing();
};

subtest 'SchemaExtractor::_in_primary_package - keeps the subs of the main package only' => sub {
	my $se = _bare_extractor("package One;\nsub a { }\npackage Two;\nsub b { }\npackage One;\nsub c { }\n");
	$se->_extract_package_name();
	my $packages = _extractor_sub('_package_statements', $se->{_document});
	my %primary = map { $_->name() => ($se->_in_primary_package($_, $packages) ? 1 : 0) } @{ $se->{_document}->find('PPI::Statement::Sub') };

	cmp_deeply(\%primary, { a => 1, b => 0, c => 1 }, 'a package that is reopened counts');
	ok($se->{_multiple_packages}, 'the file is marked');
	ok($se->_in_primary_package(undef, [ 1 ]), 'one package owns everything');
	ok($se->_in_primary_package(undef, $packages), 'a node with no place is kept');
	done_testing();
};

subtest 'SchemaExtractor::_argument_unpacking - sees every way to read @_' => sub {
	my $se = _bare_extractor();
	my $styles = sub { return join(' ', map { "$_->{style}:" . join(',', @{$_->{names}}) } @{ $se->_argument_unpacking($_[0]) }) };

	is($styles->($_->[0]), $_->[1], $_->[0]) for (
		[ 'sub f { my ($self, $x) = @_; }', 'list:$self,$x' ],
		[ 'sub f { my $self = shift; my $x = shift @_; }', 'shift:$self shift:$x' ],
		[ 'sub f { my $x = $_[1]; }', 'index:$x' ],
		[ 'sub f { my ($a, $b) = @_[2, 3]; }', 'index:$a index:$b' ],
		[ 'sub f { my $args = { @_ }; }', 'hashref:$args' ],
		# None of these reads an argument of f().
		[ 'sub f { my $x = shift @queue; }', '' ],
		[ 'sub f { my $x = shift->{name}; }', '' ],
		[ 'sub f { my $c = sub { my ($x) = @_; }; }', '' ],
		[ 'sub f { my ($x) = @list; }', '' ],
		[ 'sub f { my $x; }', '' ],
		[ '', '' ],
	);
	done_testing();
};

subtest 'SchemaExtractor::_slurpy_arguments, _argument_style - named or by position' => sub {
	my $se = _bare_extractor();

	cmp_deeply($se->_slurpy_arguments($_->[0]), $_->[1], $_->[0]) for (
		[ 'sub f { my ($self, $x, %o) = @_; }', { positional => [ 'x' ], hash => 'o' } ],
		[ 'sub f { my $self = shift; my %args = @_; }', { positional => [], hash => 'args' } ],
		[ 'sub f { my ($x, @rest) = @_; }', { positional => [ 'x' ], hash => undef } ],
		[ q{sub f { my $self = shift; my $x = shift; my $p = get_params(undef, \@_); }}, { positional => [ 'x' ], hash => undef } ],
		[ 'sub f { my ($self, $x) = @_; }', undef ],
		[ 'sub f { my $x = shift; }', undef ],
		[ 'sub f { }', undef ],
	);

	is($se->_argument_style($_->[0]), $_->[1], "'$_->[1]': " . ($_->[0] // 'undef')) for (
		[ 'my ($self, %args) = @_;', 'named' ], [ 'my %args = (a => 1, @_);', 'named' ], [ '$_[0]->{x}', 'named' ],
		[ 'my ($self, $x) = @_; $self->{x} = $x;', 'positional' ], [ 'my $x = $_[1];', 'positional' ],
		[ 'my $self = shift;', '' ], [ 'my ($self) = @_;', '' ], [ '', '' ], [ undef, '' ],
	);
	done_testing();
};

subtest 'SchemaExtractor::_hash_keys_read, _subscript_keys - find the keys of one hash only' => sub {
	my $se = _bare_extractor();
	my $keys = sub { return join(',', sort $se->_hash_keys_read($_[0], 'args')) };

	is($keys->($_->[0]), $_->[1], $_->[0]) for (
		[ '$args{a} + $args->{b};', 'a,b' ], [ q{@args{qw(a b)};}, 'a,b' ], [ q{@{$args}{'a', "b"};}, 'a,b' ], [ q{"$args{a}";}, 'a' ],
		[ '$other{a}; $myargs{b}; $args[0];', '' ], [ q{'$args{a}';}, '' ], [ '$args{$name};', '' ], [ '$args{"a b"};', '' ], [ '# $args{a}', '' ], [ '', '' ],
	);
	done_testing();
};

subtest 'SchemaExtractor::_guard_conditions, _has_required_guard - know a refusal' => sub {
	my $se = _bare_extractor();
	my $guards = sub { return [ map { join('|', @{$_}) } $se->_guard_conditions($_[0]) ] };

	cmp_deeply($guards->($_->[0]), $_->[1], $_->[0]) for (
		[ q{sub f { croak 'x' unless $x; }}, [ '$x|0|0' ] ],
		[ q{sub f { Carp::croak('x') unless defined($x); }}, [ 'defined($x)|0|0' ] ],
		[ q{sub f { my $x = $args{x} or die 'x'; }}, [ '$args{x}|0|0' ] ],
		[ q{sub f { croak 'x' unless $x || $y; }}, [ '$x || $y|1|0' ] ],
		[ q{sub f { if($z) { croak 'x' unless $x; } }}, [ '$x|0|1' ] ],
		[ q{sub f { croak 'x' if $x; }}, [] ],
		[ q{sub f { croak 'x'; }}, [] ],
		[ q{sub f { my $d = $args{_db} or croak 'private'; }}, [] ],
		[ q{sub f { warn 'croak unless $x'; }}, [] ],
		[ '', [] ],
	);

	ok($se->_has_required_guard(q{sub f { croak 'x' unless $x; }}, qr/\$x/), 'x is required');
	ok(!$se->_has_required_guard(q{sub f { croak 'x' unless $x || $y; }}, qr/\$x/), 'either of two is not');
	ok(!$se->_has_required_guard(q{sub f { croak 'x' unless $y; }}, qr/\$x/), 'another argument is not');
	done_testing();
};

subtest 'SchemaExtractor::_comparison_is_compound - looks at one statement' => sub {
	my $compound = sub {
		my ($code) = @_;
		my $start = index($code, '$x > 5');
		return _extractor_sub('_comparison_is_compound', $code, $start, $start + length('$x > 5'));
	};

	ok($compound->($_), $_) for ('if($x > 5 && $y) { }', 'f() if $y or $x > 5;');
	ok(!$compound->($_), $_) for ('$x > 5', '$a && $b; f() if $x > 5; $c || $d;', 'if($x > 5) { $a && $b }');
	done_testing();
};

subtest 'SchemaExtractor - length constraints' => sub {
	my $se = _bare_extractor("package Foo;\nuse Readonly;\nReadonly my \$MAX => 1_000;\nuse constant LIMIT => 5;\nmy \$later = 7;\n1;\n");

	cmp_deeply($se->_module_constants(), { MAX => 1000, LIMIT => 5 }, 'constants only, with their digits joined');
	is($se->_length_constraint_value($_->[0]), $_->[1], "the value of '$_->[0]'") for ([ '5', 5 ], [ '$MAX', 1000 ], [ '$later', undef ], [ '$UNKNOWN', undef ], [ '-1', undef ], [ '5 + 1', undef ], [ '', undef ]);

	my $guard = sub { return [ $se->_whole_condition_length_guard('x', $_[0]) ] };
	cmp_deeply($guard->($_->[0]), $_->[1], $_->[0]) for (
		[ 'length($x) > 5', [ '>', 5 ] ], [ ' ( (length($x) <= $MAX) ) ', [ '<=', 1000 ] ],
		[ 'length($x) > 5 && $y', [] ], [ 'length($xy) > 5', [] ], [ '(length($x) > 5) || ($y)', [] ], [ 'length($x) == 5', [] ], [ '', [] ],
	);

	# "croak if length < 3" and "croak unless length < 3" mean opposite
	# things, and the tightest of several bounds is the one that counts.
	for my $case ([ '<', 1, { min => 3 } ], [ '<=', 1, { min => 4 } ], [ '>', 1, { max => 3 } ], [ '>=', 1, { max => 2 } ], [ '<', 0, { max => 2 } ], [ '>', 0, { min => 4 } ]) {
		my ($op, $invert, $expected) = @{$case};
		my %spec;
		$se->_record_length_constraint(\%spec, $op, 3, $invert);
		cmp_deeply(\%spec, $expected, ($invert ? 'croak if' : 'croak unless') . " length $op 3");
	}
	my %spec = (min => 10, max => 1);
	$se->_record_length_constraint(\%spec, $_, 3, 0) for qw(<= >=);
	cmp_deeply(\%spec, { min => 10, max => 1 }, 'a looser bound does not replace a tighter one');
	done_testing();
};

subtest 'SchemaExtractor::_module_hash_keys, _apply_lookup_guard - a table of allowed names' => sub {
	my $se = _bare_extractor(<<'END_SOURCE');
package Foo;
my %LEVELS = (low => 1, 'high' => 2);
our %SEEN = map { $_ => 1 } qw(a b a);
my %EMPTY = ();
my %COPY = %LEVELS;
sub f { my %LOCAL = (x => 1); }
END_SOURCE

	cmp_deeply($se->_module_hash_keys('LEVELS'), bag('low', 'high'), 'a list of pairs');
	cmp_deeply($se->_module_hash_keys('SEEN'), [ 'a', 'b' ], 'a map over words, each once');
	is($se->_module_hash_keys($_), undef, 'no keys for ' . ($_ // 'undef')) for ('EMPTY', 'LOCAL', 'MISSING', '', undef);

	my $apply = sub {
		my ($code, %spec) = @_;
		$se->_apply_lookup_guard(\%spec, 'level', $code);
		return $spec{memberof};
	};
	cmp_deeply($apply->(q{sub f { my ($level) = @_; $LEVELS{$level} or croak 'bad'; }}), bag('low', 'high'), 'the keys are the allowed values');
	is($apply->($_), undef, "not proved by: $_") for (
		q{sub f { my ($level) = @_; my $n = $LEVELS{$level}; }}, q{sub f { $LEVELS{$other} or croak 'bad'; }},
		q{sub f { if($strict) { croak 'bad' unless $LEVELS{$level}; } }}, q{sub f { croak 'bad' unless $LEVELS{$level} || $force; }},
	);
	cmp_deeply($apply->(q{sub f { $LEVELS{$level} or croak 'bad'; }}, memberof => [ 'set' ]), [ 'set' ], 'an existing list is kept');
	done_testing();
};

subtest 'SchemaExtractor::_inline_module_constants - never copies in code that could run' => sub {
	# The result is evaluated (in a Safe compartment), so only plain numbers
	# and patterns may be substituted.
	my $se = _bare_extractor(<<'END_SOURCE');
package Foo;
use Readonly;
Readonly my $MAX => 10;
my $NAME_RE = qr/^\w+$/;
my $EVIL_RE = qr/(?{ system('id') })/;
my $MIXED_RE = qr/$NAME_RE/;
END_SOURCE

	is($se->_inline_module_constants('{ max => $MAX, matches => $NAME_RE }'), '{ max => 10, matches => qr/^\w+$/ }', 'a number and a pattern');
	is($se->_inline_module_constants($_), $_, "left as it is: $_") for ('$EVIL_RE', '$MIXED_RE', '$UNKNOWN', '$MAX{key}', '$MAX->[0]', '$MAX[0]', '');
	done_testing();
};

subtest 'SchemaExtractor - reading a formal Input spec' => sub {
	my @entries = _extractor_sub('_top_level_hash_entries', q{a => { type => 'string', schema => { b => { x => 1 } } }, 'c' => { }, d => 5});
	cmp_deeply([ map { $_->[0] } @entries ], [ 'a', 'c' ], 'a nested entry is not an argument');
	is(scalar(@entries = _extractor_sub('_top_level_hash_entries', $_)), 0, "no entries in '$_'") for ('', '}}}', 'a => {', 'a => 1');

	is(_extractor_sub('_spec_optionality', $_->[0]), $_->[1], $_->[0] // 'undef') for (
		[ 'optional => 1', 1 ], [ 'optional => 0', 0 ], [ 'required => 1', 0 ], [ 'required => 0', 1 ], [ 'optional => 0, required => 0', 0 ],
		[ 'nullable => 1', 1 ], [ 'optional => sub { 1 }', 1 ], [ q{type => 'string'}, undef ], [ undef, undef ],
		[ 'schema => { k => { optional => 1 } }', undef ], [ 'schema => { k => { optional => 1', undef ],
	);
	unlike(_extractor_sub('_own_spec_text', q{type => 'arrayref', schema => { type => 'integer' }}), qr/integer/, 'a nested type is not the type');
	is(_extractor_sub('_own_spec_text', undef), '', 'undef is no text');

	my $se = _bare_extractor();
	cmp_deeply($se->_formal_element_spec(q{type => 'arrayref', min => 1, schema => { type => 'integer', max => -2 }}),
		{ type => 'arrayref', min => 1, schema => { type => 'integer', max => -2 } }, 'bounds stay with their own level');
	cmp_deeply($se->_formal_element_spec(q{type => 'string', memberof => ['a', 'b'], optional => 1}), { type => 'string', memberof => [ 'a', 'b' ], optional => 1 }, 'a list of values');
	is($se->_formal_element_spec('min => 1'), undef, 'nothing without a type');
	cmp_deeply($se->_formal_nested_schema(q{schema => { k => { type => 'integer' }, any => { } }}), { k => { type => 'integer' }, any => { type => 'any' } }, 'fixed keys');
	is($se->_formal_nested_schema(q{type => 'hashref'}), undef, 'no nested schema');
	done_testing();
};

subtest 'SchemaExtractor - reading arguments out of prose' => sub {
	my $se = _bare_extractor();

	is(_extractor_sub('_pod_input_prose_type', $_->[0]), $_->[1], ($_->[0] // 'undef')) for (
		[ 'An arrayref of strings', 'arrayref' ], [ 'list of integers', 'arrayref' ], [ 'A boolean flag', 'boolean' ], [ 'the interval', undef ],
		[ 'stringent rules', undef ], [ '1024 bytes', 'string' ], [ '', undef ], [ undef, undef ],
	);

	cmp_deeply($se->_prose_memberof($_->[0]), $_->[1], $_->[0]) for (
		[ 'One of: red, green or blue.', [ qw(red green blue) ] ], [ q{'json' or 'xml'}, [ qw(json xml) ] ], [ 'Either C<get> or C<post>. Default is 5.', [ qw(get post) ] ],
		[ 'exactly C<foo> or C<bar>', [ qw(foo bar) ] ], [ q{exactly 'json' or 'xml'}, [ qw(json xml) ] ], [ 'C<string> or C<integer>', [ qw(string integer) ] ],
	);
	is($se->_prose_memberof($_), undef, 'no list in: ' . ($_ // 'undef')) for (
		undef, '', 'string or undef', 'hashref or arrayref', 'One of: red', 'One of: the things described above, or other things', 'red, green and blue things', 'one of: ' . join(', ', 1 .. 21),
	);

	cmp_deeply(_extractor_sub('_pod_element_list', 'rows', 'Each element of @rows is [str, Int, hashref]'),
		{ type => 'arrayref', schema => [ { type => 'string' }, { type => 'integer' }, { type => 'hashref' } ] }, 'a row described by position');
	is(_extractor_sub('_pod_element_list', 'rows', $_), undef, "no row in: $_") for ('', 'Each element of $other is [str]', 'Each element of $rows is [str, widget]', 'Each element of $rows is [,]');

	cmp_deeply(_extractor_sub('_pod_nested_input_shape', 'arrayref', "arrayref of {col, op}; op -- one of: =, <"), { col => { type => 'string' }, op => { type => 'string', memberof => [ '=', '<' ] } }, 'keys and their values');
	cmp_deeply(_extractor_sub('_pod_nested_input_shape', 'arrayref', 'list of hashrefs'), { type => 'hashref' }, 'a list of hashrefs');
	is(_extractor_sub('_pod_nested_input_shape', @{$_}), undef, 'no shape') for ([ undef, 'of {a}' ], [ 'arrayref', undef ], [ 'arrayref', '' ], [ 'arrayref', [] ], [ 'string', 'of {a}' ], [ 'arrayref', 'of { }' ]);
	done_testing();
};

subtest 'SchemaExtractor::_pod_input_hash_dump, _pod_input_hash_fields - a spec over several lines' => sub {
	my $names = sub { return join(',', map { "$_->[0]:" . ($_->[1]{type} // '') } _extractor_sub('_pod_input_hash_dump', $_[0])) };

	is($names->("x => { type => 'string' },\n'y' => {\n\ttype => 'arrayref',\n\tschema => { type => 'integer' },\n}\n"), 'x:string,y:arrayref', 'the nested type is not used');
	is($names->("schema => {\n a => { type => 'string' },\n b => { type => 'integer' },\n}\n"), 'a:string,b:integer', 'a wrapper called schema is opened');
	is($names->($_), '', "nothing in '" . ($_ =~ s/\n/\\n/gr) . "'") for ('', 'prose only', "x => {\n never closed", "x => 5\n");
	cmp_deeply(_extractor_sub('_pod_input_hash_fields', q{type => 'string', min => 1, enum => ['a', 'b']}), { type => 'string', min => 1, enum => [ 'a', 'b' ] }, 'the fields of an entry');
	cmp_deeply(_extractor_sub('_pod_input_hash_fields', ''), {}, 'no fields');
	done_testing();
};

subtest 'SchemaExtractor - statements in the POD are not read backwards' => sub {
	my $se = _bare_extractor();

	# When the POD says a routine writes a file, the harness does not
	# complain about one.  "Writes no files" must not switch that off.
	my $writes = sub { return $se->_pod_documents_file_write("=head3 SIDE EFFECTS\n\n$_[0]\n\n=head3 NEXT\n\nWrites a file.\n") };
	ok($writes->($_), $_) for ('Creates a file in the cache directory.', 'The log file is written.', 'Does not use the network, and writes a file.');
	ok(!$writes->($_), $_) for ('None.', 'Never writes a file.', 'Does not create any files.', 'No file is created.', 'Writes nothing to files.', 'Reads a file.');
	ok(!$se->_pod_documents_file_write($_), 'no such section') for (undef, '', "=head3 NOTES\n\nWrites a file.\n");

	ok($se->_pod_documents_class_invocant("=head4 Input\n\n    \$class - the class name\n\n=head4 Output\n"), 'a documented class invocant');
	ok($se->_pod_documents_class_invocant('This is a B<class method>.'), 'a class-method sentence');
	ok($se->_pod_documents_class_invocant('cache_from_models and models_with_cache are class methods.'), 'a plural class-method sentence');
	ok(!$se->_pod_documents_class_invocant($_), 'not one') for (undef, '', "=head4 Input\n\n    \$classes\n", "=head4 Input\n\nnone\n\n=head4 Output\n\n\$class\n", 'This is not a class method.', 'any other invocant carps C<Reset is a class method>');

	is(_extractor_sub('_pod_constructor_element_class', $_->[0]), $_->[1], $_->[0] // 'undef') for (
		[ 'instances of C<Foo::Bar>', 'Foo::Bar' ], [ 'a subclass of Foo::Bar', 'Foo::Bar' ], [ q{isa('Foo::Bar')}, 'Foo::Bar' ], [ 'instances of things', undef ], [ '', undef ], [ undef, undef ],
	);
	done_testing();
};

subtest 'SchemaExtractor::_pod_section_naming_routine - finds POD away from the sub' => sub {
	my $source = "package Foo;\nsub fetch { }\nsub get { }\nsub lost { }\n\n=head1 METHODS\n\n=head2 fetch(\$x)\n\nGets it.\n\n=head3 Input\n\nx\n\n=head2 Reading\n\n    get(\$y)\n\n=cut\n";
	my $se = _bare_extractor($source);
	my %sub = map { $_->name() => $_ } @{ $se->{_document}->find('PPI::Statement::Sub') };

	my $section = $se->_pod_section_naming_routine($sub{fetch}, 'fetch');
	like($section, qr/\A=head2 fetch.*=head3 Input\n\nx\z/s, 'the section, with its subsections and no more');
	like($se->_pod_section_naming_routine($sub{get}, 'get'), qr/\A=head2 Reading/, 'a call in the synopsis names it too');
	is($se->_pod_section_naming_routine($sub{lost}, 'lost'), undef, 'a routine the POD never names');
	is($se->_pod_section_naming_routine($sub{fetch}, 'fet'), undef, 'part of a name');
	is($se->_pod_section_naming_routine(undef, 'fetch'), undef, 'a routine with no node');
	done_testing();
};

subtest 'SchemaExtractor::_positional_pod_input, _position_get_params_input - give the argument its place' => sub {
	my $se = _bare_extractor();

	my %pod = (x => { _source => 'input_spec', type => 'string' });
	my %code = (y => { type => 'integer' });
	is($se->_positional_pod_input(\%pod, \%code, 'sub f { my ($self, $y) = @_; }'), 'x', 'the documented name wins');
	cmp_deeply([ \%pod, \%code ], [ { x => { _source => 'input_spec', type => 'string', position => 0 } }, { x => { type => 'integer' } } ], 'both analyses use it');

	%pod = (x => { _source => 'input_spec' });
	is($se->_positional_pod_input(\%pod, {}, 'sub f { my ($self, %a) = @_; }'), undef, 'a named argument has no place');
	is($se->_positional_pod_input({ x => { _source => 'pod' } }, {}, 'my ($x) = @_;'), undef, 'prose is not a spec');

	my $code = q{sub f { my $self = shift; my $p = get_params('x', \@_); }};
	my $input = { x => { type => 'string' } };
	is($se->_position_get_params_input($input, {}, $code), 1, 'the argument get_params() names');
	cmp_deeply($input, { x => { type => 'string', position => 0, _dereferenced => 1 } }, 'is first, and may be a scalar reference');

	my $spec = { _source => 'input_spec' };
	$input = { x => { type => 'string' }, opts => { type => 'hashref' } };
	is($se->_position_get_params_input($input, { opts => $spec }, $code), 1, 'with a hashref of options');
	is($input->{opts}{position}, 1, 'the options are second');

	for my $case ([ undef, $code ], [ { y => {} }, $code ], [ { x => {}, y => {}, z => {} }, $code ], [ { x => {} }, 'sub f { my ($x) = @_; }' ], [ { x => {} }, q{get_params(undef, \@_)} ]) {
		ok(!$se->_position_get_params_input($case->[0], {}, $case->[1]), 'left alone when the call form is not certain');
	}
	done_testing();
};

subtest 'SchemaExtractor::_network_methods - only when a request is certain' => sub {
	my $methods = sub { return join(',', _extractor_sub('_network_methods', PPI::Document->new(\"package Foo;\n$_[0]"))) };

	is($methods->(q{sub a { my $self = shift; $self->{ua}->get('http://x'); } sub b { $_[0]; my $self = shift; $self->a(); } sub c { 1 }}), 'a,b', 'directly, and through another method');
	is($methods->(q{sub a { my $self = shift; $self->{ua}->get($u) unless $self->{cache}; }}), 'a', 'when nothing is cached yet');
	is($methods->($_), '', $_) for (
		q{sub a { my $self = shift; $self->{ua}->get($u) if $self->{online}; }}, q{sub a { my $self = shift; $self->{cache}->get($u); }},
		q{sub a { my $self = shift; $self->{ua}->agent(); }}, q{sub a { my $self = shift; for my $u (@urls) { $self->{ua}->get($u); } }}, '1;',
	);
	# Two methods that call each other must not loop for ever.
	is($methods->(q{sub a { my $self = shift; $self->b(); } sub b { my $self = shift; $self->a(); }}), '', 'mutual recursion ends');
	done_testing();
};

subtest 'SchemaExtractor - constructors the harness cannot call' => sub {
	my $reasons = sub { return { _extractor_sub('_constructor_live_object_param_reasons', @_) } };
	my $list = { input => { dbs => { type => 'arrayref' } } };

	cmp_deeply($reasons->(q{$args{dbs}[0]->columns();}, $list), { dbs => "needs live objects in 'dbs'" }, 'a method is called on an element');
	cmp_deeply($reasons->(q{croak 'none' unless @{$args{dbs}}; $args{dbs}->[0]->columns();}, $list), { dbs => "needs a non-empty arrayref of live objects in 'dbs'" }, 'and the list may not be empty');
	cmp_deeply($reasons->(@{$_}), {}, 'nothing to report') for (
		[ undef, $list ], [ '', $list ], [ '$args{dbs}[0] + 1;', $list ], [ '$args{dbs}[0]->x();', { input => 'undef' } ], [ '$args{dbs}[0]->x();', { input => { dbs => { type => 'arrayref', optional => 1 } } } ],
	);
	is(_extractor_sub('_constructor_requires_live_objects', '1;', $list), undef, 'no reason to skip');

	my $needs = sub { return _extractor_sub('_constructor_needs_live_dependencies', { input => $_[0] }) };
	like($needs->({ db => { type => 'object' } }), qr/^constructor needs a live 'db' object, /, 'an object of no known kind');
	like($needs->({ d => { type => 'string', semantic => 'directory' } }), qr/^constructor needs an existing 'd' directory, /, 'a directory');
	like($needs->({ directory => {}, table => {} }), qr/^constructor needs a table file, /, 'a table file');
	is($needs->($_), undef, 'nothing special') for ('undef', {}, { db => { type => 'object', isa => 'Foo' } }, { db => { type => 'object', can => 'get' } }, { db => { type => 'object', _omit => 1 } }, { x => 'string' });

	my $refuses = sub { return _extractor_sub('_constructor_refuses_direct_instantiation', $_[0], { input => $_[1] }) };
	ok($refuses->($_, {}), $_) for (q{croak 'abstract' if $class eq __PACKAGE__;}, 'check_abstract($class);', q{$args{_db} or croak 'use connect()';});
	ok(!$refuses->(q{$args{x} or croak 'x';}, { x => { type => 'string' } }), 'a documented argument can be passed');
	ok(!$refuses->($_, {}), 'nothing refuses') for (undef, '', 'return bless {}, $class;');
	done_testing();
};

subtest 'SchemaExtractor::_constructor_object_stubs, _omit_optional_live_objects - stand-ins' => sub {
	my $body = q{$args{dbs}[0]->columns();};
	my $schema = sub { return { input => { dbs => { type => 'arrayref' }, join_column => { default => 'id', @_ } } } };

	my $used = $schema->();
	my $stubs = _extractor_sub('_constructor_object_stubs', $used, 'instances of Database::Abstraction', $body);
	is($stubs->{dbs}{isa}, 'Database::Abstraction', 'a stand-in of the documented class');
	is($used->{input}{dbs}{min}, 1, 'the list needs an element');
	cmp_deeply($used->{input}{join_column}{memberof}, [ 'id' ], 'the only column the stand-in has');
	memory_cycle_ok($used, 'the schema holds no reference cycle');

	cmp_deeply(_extractor_sub('_constructor_object_stubs', @{$_}), {}, 'no stand-in') for (
		[ $schema->(), 'instances of Foo::Bar', $body ], [ $schema->(), undef, $body ], [ $schema->(default => undef), 'instances of Database::Abstraction', $body ], [ $schema->(), 'instances of Database::Abstraction', '1;' ],
	);

	my %object = (type => 'object', optional => 1);
	my $ctor = { input => { log => { %object, _source => 'pod' }, guess => { %object, _source => 'code' }, known => { %object, _source => 'pod', can => 'get' }, must => { type => 'object', _source => 'pod' } } };
	cmp_deeply([ _extractor_sub('_omit_optional_live_objects', $ctor) ], [ 'log' ], 'only a documented optional object is left out');
	is(scalar(my @none = _extractor_sub('_omit_optional_live_objects', { input => 'undef' })), 0, 'no input');
	done_testing();
};

subtest 'SchemaExtractor::_ctor_representative_args - never goes online' => sub {
	my $se = _bare_extractor();
	my $args = sub { return $se->_ctor_representative_args({ input => $_[0] }) };

	cmp_deeply($args->({ online => { type => 'boolean', optional => 1 }, n => { type => 'integer' }, opt => { type => 'integer', optional => 1 } }), { online => 0, n => 42 }, 'online is switched off');
	cmp_deeply($args->({ cache_dir => { type => 'string' }, l => { type => 'arrayref', min => 1 }, u => {} }), { cache_dir => { _path => 'directory' }, l => [ 'test' ], u => 'test' }, 'a directory, a list and an unknown type');
	cmp_deeply($args->(undef), {}, 'no arguments');
	is($args->($_), undef, 'cannot be built') for ({ config_file => { type => 'string' } }, { db => { type => 'object' } }, { cb => { type => 'coderef' } });
	done_testing();
};

subtest 'SchemaExtractor::_requires_input_file - parsed, or only tested for' => sub {
	my $check = sub {
		my ($body, $input) = ($_[0], { file => { type => 'string' } });
		return join('|', _extractor_sub('_requires_input_file', $body, $input) // '', $input->{file}{semantic} // '');
	};
	Readonly my $PARSES => 'needs an existing input file whose contents it parses|';

	is($check->($_), $PARSES, "parses: $_") for ('open(my $fh, "<", $file);', q{open my $fh, '<', $file or die;}, 'my $path = $file; LoadFile($path);', 'my $f = $args{file}; read_file($f);', 'foreach my $one (@{$file}) { read_file($one); }', 'sysopen(my $fh, $file, O_RDONLY | $O_NONBLOCK) or croak;', 'my $r = $args{file}; sysopen my $fh, $r, O_RDWR;');
	is($check->($_), '|existing_file', "tests for: $_") for ('croak "no" unless -e $file;', 'return 0 unless(-f $args{file});');
	is($check->($_), '|', "neither: $_") for ('open(my $fh, ">", $file);', 'sysopen(my $fh, $file, O_WRONLY | O_CREAT);', 'sysopen(my $fh, $file, O_RDWR | O_CREAT);', 'return $file;', 'LoadFile($other);', 'LoadFile($files);', '');
	is(_extractor_sub('_requires_input_file', 'LoadFile($file)', 'undef'), undef, 'a schema with no input');
	done_testing();
};

subtest 'SchemaExtractor - small predicates are not fooled' => sub {
	my $se = _bare_extractor();

	ok(_extractor_sub('_pattern_is_self_contained', '^\w+$'), 'a plain pattern');
	ok(!_extractor_sub('_pattern_is_self_contained', $_), 'depends on something else: ' . ($_ // 'undef')) for (undef, '', '^$prefix', '@list', '\Q$x\E');
	ok(_extractor_sub('_pattern_is_self_contained', 'a\@b'), 'an escaped @ is a character');

	ok($se->_looks_like_iso8601_regex($_), "a timestamp: $_") for ('^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$', '[0-9]{4}[0-9]{2}[0-9]{2}T.*Z');
	ok(!$se->_looks_like_iso8601_regex($_), 'not a timestamp: ' . ($_ // 'undef')) for (undef, '', '^\d{4}-\d{2}-\d{2}$', '^[A-Za-z]+$', '^T\d{3}Z$');

	ok($se->_returns_time_list($_), "a time list: $_") for ('localtime(time)', '$utc ? gmtime($t) : localtime($t)');
	ok(!$se->_returns_time_list($_), 'not one: ' . ($_ // 'undef')) for (undef, '', 'scalar localtime(time)', '(localtime($t))[5]', 'localtime_string($t)', 'strftime("%Y", localtime($t))');

	is($se->_delegated_method($_->[0]), $_->[1], $_->[0] // 'undef') for (
		[ 'sub old { my $self = shift; return $self->fresh(@_); }', 'fresh' ], [ q{sub old { my $self = shift; carp 'old'; return $self->fresh(@_); }}, 'fresh' ],
		[ 'sub old { my $self = shift; return $self->fresh(1); }', undef ], [ 'sub old { my $self = shift; log_it(); return $self->fresh(@_); }', undef ], [ undef, undef ],
	);

	ok(_extractor_sub('_keeps_database_handle', 'return { dbh => $dbh };', 'Returns the dbh.'), 'a documented handle');
	ok(!_extractor_sub('_keeps_database_handle', @{$_}), 'no handle is kept') for ([ undef, '' ], [ 'return { dbh => $dbh };', '' ], [ 'return 1;', 'The SQLite cache' ]);

	is(_extractor_sub('_undigitised', '1_000'), 1000, '1_000');
	is(_extractor_sub('_undigitised', undef), undef, 'undef');
	cmp_deeply([ _extractor_sub('_split_top_level', '$a, $b = [1, 2], $c = f(3, 4)') ], [ '$a', ' $b = [1, 2]', ' $c = f(3, 4)' ], 'commas inside brackets do not split');
	done_testing();
};

subtest 'SchemaExtractor::_resolve_scalar_type, _record_default, _usable_validator_schema' => sub {
	my $se = _bare_extractor();
	my $resolve = sub { my %spec = (type => 'scalar'); $se->_resolve_scalar_type(\%spec, 'n', $_[0]); return \%spec };

	cmp_deeply($resolve->('n => positive integer'), { type => 'integer', min => 1, _source => 'input_spec' }, 'the POD narrows it');
	cmp_deeply($resolve->('n: non-negative number'), { type => 'number', _source => 'input_spec' }, 'a number has no smallest positive value');
	cmp_deeply($resolve->($_), { type => 'string' }, 'a string otherwise') for (undef, '', 'nn => integer', 'the n => integer', 'n => integers_only');

	my %params;
	$se->_record_default(\%params, 'x', q{'http://x'}, 'test');
	cmp_deeply(\%params, { x => { _default => 'http://x', optional => 1 } }, 'a default makes it optional');
	$se->_record_default(\%params, 'h', '{ a => 1 }', 'test');
	cmp_deeply($params{h}{_default}, {}, 'a hashref default is not evaluated');

	ok($se->_usable_validator_schema({ x => {} }), 'one argument');
	ok(!$se->_usable_validator_schema($_), 'not a schema') for (undef, 'x', [], {}, { x => 1 }, { x => {}, y => 'z' }, { '' => {} });
	done_testing();
};

subtest 'SchemaExtractor::_sanitize_parameter_names - drops what cannot be a name' => sub {
	my $se = _bare_extractor();
	my %params = map { $_ => {} } ('ok', '0', 'HASH(0x55d0c0de)', 'two words', '', "new\nline");
	my $dropped;
	my @warnings = _warnings_from(sub { $dropped = $se->_sanitize_parameter_names(\%params, 'a test') });

	cmp_deeply([ sort keys %params ], [ '0', 'ok' ], 'the names are kept');
	is($dropped, 4, 'the rest are counted');
	is(scalar(@warnings), 4, 'and each is reported');
	like(join('', @warnings), qr/ignoring parameter key 'two words' from a test: not a parameter name/, 'by name');
	done_testing();
};

# ==================================================================
# Regression tests: each of these gave the wrong answer before
# ==================================================================
subtest 'SchemaExtractor::_parse_constraints - negative, decimal and worded ranges' => sub {
	my $se = _bare_extractor();
	my $parse = sub {
		my ($text, $type) = @_;
		my %spec = (type => $type // 'integer');
		$se->_parse_constraints(\%spec, $text);
		return { map { $_ => $spec{$_} } grep { exists($spec{$_}) } qw(min max) };
	};

	cmp_deeply($parse->($_->[0], $_->[2]), $_->[1], $_->[0]) for (
		[ '-5 to 5', { min => -5, max => 5 } ], [ '0.5-1.5', { min => 0.5, max => 1.5 }, 'number' ], [ '1..10', { min => 1, max => 10 } ],
		[ 'min 3, max 7', { min => 3, max => 7 } ], [ 'at least -2', { min => -2 } ], [ '>=3', { min => 3 } ], [ '< 5', { max => 4 } ],
		[ 'non-positive', { max => 0 } ], [ 'non-negative', { min => 0 } ], [ 'positive', { min => 1 } ],
		# Not ranges at all.
		[ '10-5', {} ], [ 'some text', {} ], [ '>= abc', {} ], [ '', {} ],
	);
	done_testing();
};

subtest 'SchemaExtractor::_clean_default_value - leaves quoted text whole' => sub {
	my $se = _bare_extractor();

	is($se->_clean_default_value($_->[0], 1), $_->[1], $_->[0]) for (
		[ q{'http://example.com/'}, 'http://example.com/' ], [ q{'a || b'}, 'a || b' ], [ q{'f(x)'}, 'f(x)' ], [ q{$x || 'b // c'}, 'b // c' ],
		[ '-5', -5 ], [ '1.5', 1.5 ], [ 'undef', undef ], [ '$other', undef ],
	);
	is(scalar($se->_clean_default_value(undef, 1)), undef, 'undef');
	done_testing();
};

subtest 'SchemaExtractor::_infer_type_from_expression - punctuation in a string is not code' => sub {
	my $se = _bare_extractor();

	is($se->_infer_type_from_expression($_->[0])->{type}, $_->[1], $_->[0] // 'undef') for (
		[ q{'Hello, world'}, 'string' ], [ q{"a, b" . 'c, d'}, 'string' ], [ q{f(1, 2)}, 'scalar' ], [ q{(1, 2), 3}, 'array' ], [ q{'a', 'b'}, 'array' ],
		[ q{[1, 2]}, 'arrayref' ], [ q{'it\\'s, fine'}, 'string' ], [ q{f(1, }, 'scalar' ], [ undef, 'scalar' ],
	);
	done_testing();
};

subtest 'SchemaExtractor - relationships compare whole names' => sub {
	# $id is the start of $idle, and a relationship between the wrong two
	# arguments makes the harness expect a croak that never comes.
	my $se = _bare_extractor();
	my @names = qw(id idle x);

	cmp_deeply($se->_detect_mutually_exclusive(q{die 'no' if $x && $idle;}, \@names), [ superhashof({ params => bag('x', 'idle') }) ], 'exclusive');
	cmp_deeply($se->_detect_required_groups(q{die 'no' unless $x || $idle;}, \@names), [ superhashof({ params => bag('x', 'idle') }) ], 'one of two');
	cmp_deeply($se->_detect_conditional_requirements(q{die 'no' if $x && !$idle;}, \@names), [ superhashof({ if => 'x', then_required => 'idle' }) ], 'needs the other');
	cmp_deeply($se->_detect_value_constraints(q{die 'no' if $x && $idle != 5;}, \@names), [ superhashof({ then => 'idle', value => 5 }) ], 'a value');
	for my $name (qw(_detect_mutually_exclusive _detect_required_groups _detect_conditional_requirements _detect_dependencies _detect_value_constraints)) {
		cmp_deeply($se->$name('return 1;', \@names), [], "$name finds nothing in other code");
		cmp_deeply($se->$name(q{die 'no' if $x && $y;}, []), [], "$name with no arguments");
	}

	# A signature built in hash order would let the same thing in twice.
	my @same = map { { type => 'novel', a => 1, b => 2, c => 3, d => undef } } 1 .. 2;
	is(scalar(my @unique = $se->_deduplicate_relationships(\@same)), 1, 'an unknown kind is listed once');
	done_testing();
};

subtest 'SchemaExtractor::_types_are_compatible - the same in both directions' => sub {
	my $se = _bare_extractor();
	my @types = qw(string integer number scalar arrayref array hashref hash boolean object nonsense);

	my @uneven = grep { my $type = $_; grep { $se->_types_are_compatible($type, $_) != $se->_types_are_compatible($_, $type) } @types } @types;
	cmp_deeply(\@uneven, [], 'the order of the two does not matter');
	ok($se->_types_are_compatible('number', 'integer'), 'an integer is a number');
	ok(!$se->_types_are_compatible(@{$_}), "$_->[0] is not $_->[1]") for ([ 'string', 'arrayref' ], [ 'hashref', 'arrayref' ], [ 'nonsense', 'string' ]);
	done_testing();
};

subtest 'SchemaExtractor::_get_parent_class - reads every way to inherit' => sub {
	is(_bare_extractor("package Foo;\n$_->[0]\n1;\n")->_get_parent_class(), $_->[1], $_->[0]) for (
		[ q{use parent 'Base::One';}, 'Base::One' ], [ q{use parent -norequire, 'Base::One';}, 'Base::One' ], [ 'use base qw(Base::One Base::Two);', 'Base::One' ],
		[ q{use parent ('Base::One');}, 'Base::One' ], [ q{our @ISA = ('Base::One');}, 'Base::One' ],
		[ q{# use parent 'Fake';}, undef ], [ q{use parenthesis 'Fake';}, undef ], [ 'use parent;', undef ],
	);
	is(scalar(_bare_extractor()->_get_parent_class()), undef, 'no document');
	done_testing();
};

subtest 'SchemaExtractor::_parse_schema_hash - reads every entry of a validator' => sub {
	# The block is data from the module under test, so nothing in it runs.
	my $parse = sub {
		my ($text) = @_;
		my $doc = PPI::Document->new(\"f($text);");
		my $block = $doc->find_first(sub { $_[1]->isa('PPI::Structure::Constructor') || $_[1]->isa('PPI::Structure::Block') });
		return _bare_extractor()->_parse_schema_hash($block)->{input};
	};

	my $input = $parse->(q|{ a => { type => 'INTEGER', min => -1, max => 5 }, b => { type => 'string', optional => 1, matches => qr/^x/i } }|);
	_debug('input', $input);
	cmp_deeply([ @{$input->{a}}{qw(type min max optional)} ], [ 'integer', -1, 5, 0 ], 'the first');
	is($input->{b}{optional}, 1, 'the second');
	ok('XYZ' =~ $input->{b}{matches}, 'a pattern keeps its modifiers');

	$input = $parse->(q|{ a => { min => $MIN, max => 'lots', matches => '(' }, b => 5 }|);
	cmp_deeply($input, { a => { type => 'string', optional => 0 } }, 'what cannot be read is left out, not guessed');
	done_testing();
};

subtest 'SchemaExtractor::_extract_field_declarations, _merge_field_declarations - a false default is a default' => sub {
	my $se = _bare_extractor();
	my $fields = $se->_extract_field_declarations(<<'END_CLASS');
	field $count :param = 0;
	field $url :param //= 'x';
	field $host :param(hostname) = 'a:b';
	field $name :param;
	field $private = 5;
END_CLASS
	my %params;
	$se->_merge_field_declarations(\%params, $fields);

	is($params{count}{_default}, 0, 'zero is kept');
	is($params{count}{optional}, 1, 'and makes the field optional');
	is($params{hostname}{_default}, 'a:b', 'a colon in the default does not end it');
	ok(!$params{name}{optional}, 'a field with no default is required');
	ok(!exists($params{private}), 'a field that is not a parameter is left out');
	done_testing();
};

# ==================================================================
# The smaller modules: LCSAJ, Emitter::Perl, Planner, Model::Method, Mutator
# ==================================================================
subtest 'LCSAJ - the path table cannot be written outside its directory' => sub {
	Readonly my $LCSAJ => 'App::Test::Generator::LCSAJ';
	my $container = tempdir(CLEANUP => 1);
	my $dir = File::Spec->catdir($container, 'report');
	make_path($dir);
	my $save = $LCSAJ->can('_save_lcsaj');

	$save->('lib/../escaped/Evil.pm', $dir, []);
	$save->('../Evil.pm', $dir, []);
	opendir(my $dh, $container) or die $!;
	cmp_deeply([ grep { !/\A\.\.?\z/ } readdir($dh) ], [ 'report' ], 'nothing appears beside the report');
	closedir($dh);
	ok(-f File::Spec->catfile($dir, 'Evil.pm.lcsaj', 'Evil.pm.lcsaj.json'), 'it is written inside instead');

	my @paths = ({ start => 1, end => 2, target => 3 }, { start => 1, end => 2, target => 3 }, { start => undef, end => 2, target => 3 });
	$save->('lib/Foo.pm', $dir, \@paths);
	open(my $fh, '<', File::Spec->catfile($dir, 'Foo.pm.lcsaj', 'Foo.pm.lcsaj.json')) or die $!;
	cmp_deeply(decode_json(do { local $/; <$fh> }), [ { start => 1, end => 2, target => 3 } ], 'each complete path once');
	close($fh);
	done_testing();
};

subtest 'LCSAJ - building the graph' => sub {
	my $call = sub { my ($name, @args) = @_; return App::Test::Generator::LCSAJ->can($name)->(@args) };
	my $graph = sub { my $doc = PPI::Document->new(\$_[0]); return $call->('_build_cfg', $doc->find_first('PPI::Statement::Sub')) };

	my ($from, $to) = map { $call->('_new_block', $_) } 1, 2;
	cmp_deeply($from, { id => 1, lines => [], edges => [] }, 'a new block is empty');
	$call->('_connect_blocks', $from, $to);
	cmp_deeply([ $from->{edges}, $to->{edges} ], [ [ 2 ], [] ], 'an edge goes one way');
	memory_cycle_ok([ $from, $to ], 'blocks name each other by number, so there is no cycle');

	is(scalar(@{ $graph->('sub f { 1; }') }), 1, 'no branch, one block');
	is(scalar(@{ $graph->('sub f { if($x) { 1 } 2; }') }), 3, 'a branch adds two');
	is(scalar(@{ $graph->('sub f { { 1 } 2; }') }), 1, 'a bare block is not a branch');
	cmp_deeply($graph->('sub f;'), [], 'a forward declaration has no blocks');

	cmp_deeply($call->('_cfg_to_lcsaj', []), [], 'no blocks, no paths');
	cmp_deeply($call->('_cfg_to_lcsaj', [ $from, $to ]), [], 'a block with no lines gives no path');
	push @{ $from->{lines} }, 4, 6;
	cmp_deeply($call->('_cfg_to_lcsaj', [ $from, $to ]), [ { start => 4, end => 6, target => 0 } ], 'a target with no lines is 0');
	done_testing();
};

subtest 'Emitter::Perl - hostile test data stays data' => sub {
	my $class = 'App::Test::Generator::Emitter::Perl';
	my $emitter = sub { return $class->new(schema => { f => { _yamltest_hints => $_[0] } }, plans => { f => { boundary_tests => 1 } }, package => 'Foo') };

	# Run the emitted code with an object that writes down what it is given.
	my @got;
	{
		no strict 'refs';
		*{'ATG::Recorder::f'} = sub { push @got, $_[1]; return };
		*{'ATG::Recorder::pass'} = sub { return 1 };
	}
	my $code = $emitter->({ boundary_values => [ @HOSTILE_STRINGS ], invalid_inputs => [ undef, '' ] })->_emit_boundary_test('f');
	eval "package ATG::Recorder; use strict; my \$obj = bless {}; $code 1;" or fail("the emitted code does not compile: $@"); ## no critic (ProhibitStringyEval)
	cmp_deeply(\@got, [ @HOSTILE_STRINGS, undef, '' ], 'every value arrives unchanged');

	is($emitter->($_)->_emit_boundary_test('f'), '', 'no values, no code') for (undef, {}, { boundary_values => [] });
	like($emitter->({})->_emit_header(), qr/use Test::Most;.*use_ok\('Foo'\);/s, 'the header loads the module');
	throws_ok { $emitter->({})->_emit_method_tests('f; system("id")') } qr/^method 'f; system\("id"\)' is not a valid Perl identifier at /, 'a method name cannot carry code';
	done_testing();
};

subtest 'Emitter::Perl::_emit_boolean_test - false is a boolean too' => sub {
	# A predicate on a new object often answers no, and that is correct.
	my $code = App::Test::Generator::Emitter::Perl->new(schema => {}, plans => {}, package => 'Foo')->_emit_boolean_test('is_ready');
	my $answer;
	my $failures = sub {
		$answer = $_[0];
		my $failed = 0;
		no warnings 'redefine', 'once';
		local *ATG::Predicate::is_ready = sub { return $answer };
		local *ATG::Predicate::ok = sub { $failed++ unless $_[0] };
		eval "package ATG::Predicate; use strict; my \$obj = bless {}; $code 1;" or die $@; ## no critic (ProhibitStringyEval)
		return $failed;
	};

	is($failures->($_), 0, "'$_' passes") for (1, 0, '');
	cmp_ok($failures->($_), '>', 0, ($_ // 'undef') . ' does not') for (undef, []);
	done_testing();
};

subtest 'Planner::plan_all, TestStrategy - a schema that returns nothing' => sub {
	# "output: undef" is loaded as a string.  It must neither crash the
	# planner nor be turned into a hash in the caller's schema.
	my $schemas = { f => { output => 'undef' }, g => {}, h => { output => { type => 'boolean' } }, i => { accessor => { type => 'nonsense' } } };
	my $plan;
	lives_ok { $plan = App::Test::Generator::Planner->new(schemas => $schemas, package => 'Foo')->plan_all() } 'plan_all()';
	cmp_deeply($plan, { f => {}, g => {}, h => { boolean_test => 1 }, i => {} }, 'only what is described is planned');
	lives_ok { App::Test::Generator::TestStrategy->new(schema => $schemas)->generate_plan() } 'generate_plan()';
	cmp_deeply([ $schemas->{f}, $schemas->{g} ], [ { output => 'undef' }, {} ], 'the schemas are not changed');
	done_testing();
};

subtest 'Model::Method::absorb_legacy_output - ignores what is not a description' => sub {
	my $method = App::Test::Generator::Model::Method->new(name => 'f', source => 'sub f { }');

	$method->absorb_legacy_output($_) for (undef, '', 'undef', [], {}, { type => '' });
	cmp_deeply($method->evidence_ref(), [], 'no evidence from any of them');

	$method->absorb_legacy_output({ type => 'object', _returns_self => 1, _context_aware => 1, _error_return => 'undef' });
	cmp_deeply([ map { $_->{signal} } $method->evidence() ], [ qw(legacy_type returns_self context_aware error_pattern) ], 'one entry for each fact');
	is($method->confidence(), undef, 'the confidence is not worked out until asked for');
	is($method->resolve_confidence()->{level}, 'high', 'and then it is');
	memory_cycle_ok($method, 'the method holds no reference cycle');
	done_testing();
};

subtest 'Mutator::prepare_workspace - a copy that fails leaves nothing half done' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $file = _write_file(File::Spec->catfile($dir, 'Foo.pm'), "package Foo;\n1;\n");
	my $mutator = App::Test::Generator::Mutator->new(file => $file, lib_dir => $dir);

	# A full disk is the likely cause in practice.
	Test::Mockingbird::mock('App::Test::Generator::Mutator', 'dircopy', sub { $! = 28; return 0 });
	throws_ok { $mutator->prepare_workspace() } qr/^dircopy failed: /, 'the error is passed on';
	Test::Mockingbird::unmock('App::Test::Generator::Mutator', 'dircopy');
	throws_ok { $mutator->apply_mutant(undef) } qr/^Workspace not prepared -- call prepare_workspace first at /, 'and the workspace is not used';

	my $first = $mutator->prepare_workspace();
	ok(-d $first, 'a second try works');
	isnt($mutator->prepare_workspace(), $first, 'each call makes a new one');
	memory_cycle_ok($mutator, 'the mutator holds no reference cycle');
	done_testing();
};

# The code under test waits for the PID its open3 returns.  A mock must hand
# back a real child: on Windows waitpid on a non-child (such as $$) opens
# that process and waits for it to exit, which never happens for ourselves.
sub _exited_child_pid {
	my $pid = IPC::Open3::open3(my $in, my $out, undef, $^X, q{-e}, q{1});
	close $in;
	return $pid;
}

done_testing();
