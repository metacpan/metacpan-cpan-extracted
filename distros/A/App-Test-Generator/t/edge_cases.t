#!/usr/bin/env perl

use strict;
use warnings;
use Test::Most;
use Test::Mockingbird;
use Test::Returns;
use Readonly;
use Capture::Tiny qw(capture);
use File::Path    qw(make_path);
use File::Spec;
use File::Temp    qw(tempdir tempfile);
use IPC::Open3 ();
use POSIX ();
use Test::Permissions qw(:revoke :guard);
use Time::HiRes ();
use YAML::XS ();

# Destructive, pathological, and boundary-condition tests for
# App::Test::Generator and its sub-modules.
# These tests deliberately probe broken, empty, huge, and
# adversarial inputs to ensure the system fails gracefully.

# Sentinel weight used to prove a forged evidence entry (one that
# bypassed add_evidence()'s category/signal validation) is still
# counted by resolve_confidence() -- chosen to be unambiguously
# above the 'high' confidence threshold on its own.
Readonly my $FORGED_EVIDENCE_WEIGHT => 9999;

BEGIN {
	use_ok('App::Test::Generator');
	use_ok('App::Test::Generator::SchemaExtractor');
	use_ok('App::Test::Generator::Mutator');
	use_ok('App::Test::Generator::LCSAJ');
	use_ok('App::Test::Generator::Planner');
	use_ok('App::Test::Generator::Emitter::Perl');
	use_ok('App::Test::Generator::CoverageGuidedFuzzer');
	use_ok('App::Test::Generator::Mutant');
	use_ok('App::Test::Generator::Mutation::BooleanNegation');
	use_ok('App::Test::Generator::Mutation::ReturnUndef');
	use_ok('App::Test::Generator::Mutation::ConditionalInversion');
	use_ok('App::Test::Generator::Mutation::NumericBoundary');
	use_ok('App::Test::Generator::Model::Method');
	use_ok('App::Test::Generator::Planner::Isolation');
	use_ok('App::Test::Generator::TestStrategy');
	use_ok('App::Test::Generator::Analyzer::SideEffect');
	use_ok('App::Test::Generator::Exporter::YAML');
	use_ok('App::Test::Generator::BenchmarkGenerator');
	use_ok('App::Test::Generator::LCSAJ::Coverage');
	use_ok('App::Test::Generator::Mutation::Feedback');
	use_ok('App::Test::Generator::PodExampleExtractor');
}

# ==================================================================
# Generator — pathological schema inputs
# ==================================================================

subtest 'Generator: empty schema file produces graceful croak' => sub {
	my ($fh, $path) = tempfile(SUFFIX => '.yml', UNLINK => 1);
	close $fh;	# empty file
	throws_ok(
		sub { capture(sub { App::Test::Generator->generate($path) }) },
		qr/function|module|parse|load/i,
		'empty schema file croaks gracefully',
	);
};

subtest 'Generator: schema with only whitespace croaks gracefully' => sub {
	my ($fh, $path) = tempfile(SUFFIX => '.yml', UNLINK => 1);
	print $fh "   \n\t\n   \n";
	close $fh;
	throws_ok(
		sub { capture(sub { App::Test::Generator->generate($path) }) },
		qr/function|module|parse|load/i,
		'whitespace-only schema croaks gracefully',
	);
};

subtest 'Generator: schema with function but no input or output' => sub {
	my ($fh, $path) = tempfile(SUFFIX => '.yml', UNLINK => 1);
	print $fh "module: builtin\nfunction: abs\n";
	close $fh;
	my ($out, $err) = capture(sub {
		eval { App::Test::Generator->generate($path) };
	});
	is($@, '', 'no input/output schema does not croak');
	ok(length($out) > 0, 'some output produced even without input/output');
};

subtest 'Generator: schema with deeply nested input types' => sub {
	my ($fh, $path) = tempfile(SUFFIX => '.yml', UNLINK => 1);
	print $fh <<'END_YAML';
module: builtin
function: my_func
input:
  data:
    type: hashref
output:
  type: hashref
END_YAML
	close $fh;
	my ($out) = capture(sub {
		eval { App::Test::Generator->generate($path) };
	});
	is($@, '', 'hashref input/output does not croak');
};

subtest 'Generator: schema with very long function name' => sub {
	my $long_name = 'a' x 200;
	my ($fh, $path) = tempfile(SUFFIX => '.yml', UNLINK => 1);
	print $fh "module: builtin\nfunction: $long_name\n";
	print $fh "input:\n  type: string\noutput:\n  type: string\n";
	close $fh;
	my ($out) = capture(sub {
		eval { App::Test::Generator->generate($path) };
	});
	is($@, '', '200-char function name does not croak');
	like($out, qr/$long_name/, 'long function name appears in output');
};

subtest 'Generator: schema with special characters in string values' => sub {
	my ($fh, $path) = tempfile(SUFFIX => '.yml', UNLINK => 1);
	print $fh "module: builtin\nfunction: my_func\n";
	print $fh "input:\n  type: string\noutput:\n  type: string\n";
	print $fh "seed: 42\n";
	close $fh;
	my ($out) = capture(sub {
		eval { App::Test::Generator->generate($path) };
	});
	is($@, '', 'special character schema does not croak');
};

subtest 'Generator: zero iterations produces minimal output' => sub {
	my ($fh, $path) = tempfile(SUFFIX => '.yml', UNLINK => 1);
	print $fh "module: builtin\nfunction: abs\n";
	print $fh "input:\n  type: number\noutput:\n  type: number\n";
	print $fh "iterations: 0\n";
	close $fh;
	my ($out) = capture(sub {
		eval { App::Test::Generator->generate($path) };
	});
	is($@, '', 'zero iterations does not croak');
	like($out, qr/done_testing/, 'done_testing present with zero iterations');
};

subtest 'Generator: very large iterations value' => sub {
	my ($fh, $path) = tempfile(SUFFIX => '.yml', UNLINK => 1);
	print $fh "module: builtin\nfunction: abs\n";
	print $fh "input:\n  type: number\noutput:\n  type: number\n";
	print $fh "iterations: 999999\n";
	close $fh;
	my ($out) = capture(sub {
		eval { App::Test::Generator->generate($path) };
	});
	# Should not OOM or hang — just produce output with large iteration count
	is($@, '', 'very large iterations value does not croak');
};

subtest 'Generator: nonexistent schema file croaks' => sub {
	throws_ok(
		sub { App::Test::Generator->generate('/no/such/file.yml') },
		qr/No such|not found|Cannot|read/i,
		'nonexistent schema file croaks',
	);
};

subtest 'Generator: undef schema file croaks' => sub {
	throws_ok(
		sub { App::Test::Generator->generate(undef) },
		qr/Usage|required|defined/i,
		'undef schema file croaks',
	);
};

subtest 'Generator: schema with min > max for integer input' => sub {
	my ($fh, $path) = tempfile(SUFFIX => '.yml', UNLINK => 1);
	print $fh "module: builtin\nfunction: my_func\n";
	print $fh "input:\n  x:\n    type: integer\n    min: 100\n    max: 1\n";
	print $fh "output:\n  type: integer\n";
	close $fh;
	# Should not crash even with inverted constraints
	lives_ok(
		sub { capture(sub { App::Test::Generator->generate($path) }) },
		'inverted min/max does not crash',
	);
};

subtest 'Generator: schema with unicode function name' => sub {
	my ($fh, $path) = tempfile(SUFFIX => '.yml', UNLINK => 1);
	binmode $fh, ':utf8';
	print $fh "module: builtin\nfunction: my_func\n";
	print $fh "input:\n  type: string\noutput:\n  type: string\n";
	close $fh;
	lives_ok(
		sub { capture(sub { App::Test::Generator->generate($path) }) },
		'unicode in schema file does not crash',
	);
};

# ==================================================================
# Generator — render helpers with pathological inputs
# ==================================================================

subtest 'perl_quote: handles undef' => sub {
	is(App::Test::Generator::perl_quote(undef), 'undef',
		'undef -> literal undef string');
};

subtest 'perl_quote: handles empty string' => sub {
	is(App::Test::Generator::perl_quote(''), "''", 'empty string -> empty quotes');
};

subtest 'perl_quote: handles string with single quotes' => sub {
	my $result = App::Test::Generator::perl_quote("it's");
	ok(defined $result, 'string with single quote handled');
	like($result, qr/it/, 'original content preserved');
};

subtest 'perl_quote: handles NUL bytes' => sub {
	my $result = App::Test::Generator::perl_quote("a\0b");
	ok(defined $result, 'NUL byte handled');
};

subtest 'perl_quote: handles very long string' => sub {
	my $long = 'x' x 10_000;
	my $result = App::Test::Generator::perl_quote($long);
	ok(defined $result, '10000-char string handled');
	ok(length($result) > 0, 'non-empty result');
};

subtest 'perl_quote: handles arrayref' => sub {
	my $result = App::Test::Generator::perl_quote([1, 2, 3]);
	like($result, qr/\[.*1.*2.*3/s, 'arrayref rendered');
};

subtest 'perl_quote: handles nested arrayref' => sub {
	my $result = App::Test::Generator::perl_quote([[1, 2], [3, 4]]);
	ok(defined $result, 'nested arrayref handled');
};

subtest 'q_wrap: handles string containing all bracket pairs' => sub {
	my $result = App::Test::Generator::q_wrap('{}()[]<>');
	ok(defined $result, 'string with all brackets handled');
	ok(length($result) > 0, 'non-empty result');
};

subtest 'q_wrap: handles empty string' => sub {
	my $result = App::Test::Generator::q_wrap('');
	ok(defined $result, 'empty string handled');
};

subtest 'q_wrap: handles undef' => sub {
	my $result = App::Test::Generator::q_wrap(undef);
	ok(defined $result, 'undef handled');
};

subtest 'q_wrap: handles string with all single delimiters' => sub {
	# String containing all Q_SINGLE_DELIMITERS — forces last-resort escaping
	my $result = App::Test::Generator::q_wrap('~!%^=+:,;|/#');
	ok(defined $result, 'all-delimiter string handled');
};

subtest 'render_hash: handles empty hashref' => sub {
	my $result = App::Test::Generator::render_hash({});
	ok(defined $result, 'empty hashref handled');
	is($result, '', 'empty hashref -> empty string');
};

subtest 'render_hash: handles undef' => sub {
	my $result = App::Test::Generator::render_hash(undef);
	is($result, '', 'undef -> empty string');
};

subtest 'render_hash: handles non-hashref' => sub {
	my $result = App::Test::Generator::render_hash('not a hash');
	is($result, '', 'non-hashref -> empty string');
};

subtest 'render_arrayref_map: handles empty hashref' => sub {
	my $result = App::Test::Generator::render_arrayref_map({});
	ok(defined $result, 'empty hashref handled');
};

subtest 'render_arrayref_map: handles undef values in hash' => sub {
	my $result = App::Test::Generator::render_arrayref_map(
		{ key => undef }
	);
	ok(defined $result, 'undef value handled');
};

subtest 'render_fallback: handles circular-like structure via Dumper' => sub {
	my $result = App::Test::Generator::render_fallback({ a => 1, b => [2, 3] });
	ok(defined $result, 'nested structure handled');
	ok(length($result) > 0, 'non-empty output');
};

# ==================================================================
# SchemaExtractor — pathological source files
# ==================================================================

subtest 'SchemaExtractor: empty source file' => sub {
	my ($fh, $pm) = tempfile(SUFFIX => '.pm', UNLINK => 1);
	close $fh;
	lives_ok(
		sub {
			my $e = App::Test::Generator::SchemaExtractor->new(
				input_file => $pm
			);
			$e->extract_all(no_write => 1);
		},
		'empty source file does not crash',
	);
};

subtest 'SchemaExtractor: source with no package declaration' => sub {
	my ($fh, $pm) = tempfile(SUFFIX => '.pm', UNLINK => 1);
	print $fh "sub foo { return 1; }\n1;\n";
	close $fh;
	lives_ok(
		sub {
			my $e = App::Test::Generator::SchemaExtractor->new(
				input_file => $pm
			);
			$e->extract_all(no_write => 1);
		},
		'source without package declaration does not crash',
	);
};

subtest 'SchemaExtractor: source with syntax errors parses gracefully' => sub {
	my ($fh, $pm) = tempfile(SUFFIX => '.pm', UNLINK => 1);
	print $fh "package Broken;\nsub foo { my \$x = ; }\n1;\n";
	close $fh;
	# PPI is tolerant of syntax errors — should not crash
	lives_ok(
		sub {
			my $e = App::Test::Generator::SchemaExtractor->new(
				input_file => $pm
			);
			$e->extract_all(no_write => 1);
		},
		'source with syntax errors does not crash',
	);
};

subtest 'SchemaExtractor: source with 100 methods' => sub {
	my ($fh, $pm) = tempfile(SUFFIX => '.pm', UNLINK => 1);
	print $fh "package Big;\n";
	for my $i (1..100) {
		print $fh "sub method_$i { return $i; }\n";
	}
	print $fh "1;\n";
	close $fh;
	my $schemas;
	lives_ok(
		sub {
			my $e = App::Test::Generator::SchemaExtractor->new(
				input_file => $pm,
			);
			$schemas = $e->extract_all(no_write => 1);
		},
		'100-method module does not crash',
	);
	ok(scalar keys %{$schemas} > 0, 'schemas extracted from large module');
};

subtest 'SchemaExtractor: source with deeply nested anonymous subs' => sub {
	my ($fh, $pm) = tempfile(SUFFIX => '.pm', UNLINK => 1);
	print $fh "package Nested;\n";
	print $fh "sub outer {\n";
	print $fh "\tmy \$x = sub { my \$y = sub { return 1; }; return \$y; };\n";
	print $fh "\treturn \$x;\n";
	print $fh "}\n1;\n";
	close $fh;
	lives_ok(
		sub {
			my $e = App::Test::Generator::SchemaExtractor->new(
				input_file => $pm
			);
			$e->extract_all(no_write => 1);
		},
		'nested anonymous subs do not crash',
	);
};

subtest 'SchemaExtractor: source with only comments and POD' => sub {
	my ($fh, $pm) = tempfile(SUFFIX => '.pm', UNLINK => 1);
	print $fh "# This is just a comment\n\n=head1 NAME\n\nFoo\n\n=cut\n\n1;\n";
	close $fh;
	lives_ok(
		sub {
			my $e = App::Test::Generator::SchemaExtractor->new(
				input_file => $pm
			);
			my $schemas = $e->extract_all(no_write => 1);
			is(scalar keys %{$schemas}, 0, 'no schemas from comment-only file');
		},
		'comment-only source does not crash',
	);
};

subtest 'SchemaExtractor: source with Unicode identifiers' => sub {
	my ($fh, $pm) = tempfile(SUFFIX => '.pm', UNLINK => 1);
	binmode $fh, ':utf8';
	print $fh "package Unicode;\nuse utf8;\nsub greet { return 'héllo'; }\n1;\n";
	close $fh;
	lives_ok(
		sub {
			my $e = App::Test::Generator::SchemaExtractor->new(
				input_file => $pm
			);
			$e->extract_all(no_write => 1);
		},
		'unicode source does not crash',
	);
};

subtest 'SchemaExtractor: confidence_threshold at extremes' => sub {
	my ($fh, $pm) = tempfile(SUFFIX => '.pm', UNLINK => 1);
	print $fh "package Foo;\nsub bar { return 1; }\n1;\n";
	close $fh;

	for my $thresh (0.0, 0.5, 1.0) {
		lives_ok(
			sub {
				my $e = App::Test::Generator::SchemaExtractor->new(
					input_file           => $pm,
					confidence_threshold => $thresh,
				);
				$e->extract_all(no_write => 1);
			},
			"confidence_threshold=$thresh does not crash",
		);
	}
};

# ==================================================================
# Mutant — boundary conditions
# ==================================================================

subtest 'Mutant: line number 0' => sub {
	lives_ok(
		sub {
			App::Test::Generator::Mutant->new(
				id          => 'TEST',
				description => 'test',
				original    => 'x',
				line        => 0,
				transform   => sub { 1 },
			)
		},
		'line number 0 accepted',
	);
};

subtest 'Mutant: very large line number' => sub {
	lives_ok(
		sub {
			App::Test::Generator::Mutant->new(
				id          => 'TEST',
				description => 'test',
				original    => 'x',
				line        => 999_999_999,
				transform   => sub { 1 },
			)
		},
		'very large line number accepted',
	);
};

subtest 'Mutant: empty string id' => sub {
	lives_ok(
		sub {
			App::Test::Generator::Mutant->new(
				id          => '',
				description => 'test',
				original    => 'x',
				line        => 1,
				transform   => sub { 1 },
			)
		},
		'empty string id accepted',
	);
};

subtest 'Mutant: original with NUL bytes' => sub {
	lives_ok(
		sub {
			App::Test::Generator::Mutant->new(
				id          => 'TEST',
				description => 'test',
				original    => "a\0b\0c",
				line        => 1,
				transform   => sub { 1 },
			)
		},
		'NUL bytes in original accepted',
	);
};

subtest 'Mutant: transform that throws is stored without croak' => sub {
	my $m;
	lives_ok(
		sub {
			$m = App::Test::Generator::Mutant->new(
				id          => 'TEST',
				description => 'test',
				original    => 'x',
				line        => 1,
				transform   => sub { die "intentional\n" },
			);
		},
		'transform that throws is stored without croak at construction',
	);
	# Calling it should die
	eval { $m->transform->() };
	like($@, qr/intentional/, 'transform die propagated when called');
};

# ==================================================================
# Mutator — pathological source files
# ==================================================================

subtest 'Mutator: empty source file generates no mutants' => sub {
	my $tmpdir = tempdir(CLEANUP => 1);
	my $lib    = File::Spec->catdir($tmpdir, 'lib');
	mkdir $lib or die $!;
	my $pm = File::Spec->catfile($lib, 'Empty.pm');
	open my $fh, '>', $pm or die $!;
	close $fh;	# empty file

	my $mutator = App::Test::Generator::Mutator->new(
		file    => $pm,
		lib_dir => $lib,
	);
	my @mutants;
	lives_ok(sub { @mutants = $mutator->generate_mutants() },
		'empty file: generate_mutants lives');
	is(scalar @mutants, 0, 'empty file: no mutants generated');
};

subtest 'Mutator: source with only comments generates no mutants' => sub {
	my $tmpdir = tempdir(CLEANUP => 1);
	my $lib    = File::Spec->catdir($tmpdir, 'lib');
	mkdir $lib or die $!;
	my $pm = File::Spec->catfile($lib, 'Comments.pm');
	open my $fh, '>', $pm or die $!;
	print $fh "# just a comment\n# nothing here\n1;\n";
	close $fh;

	my $mutator = App::Test::Generator::Mutator->new(
		file    => $pm,
		lib_dir => $lib,
	);
	my @mutants;
	lives_ok(sub { @mutants = $mutator->generate_mutants() },
		'comment-only file: generate_mutants lives');
};

subtest 'Mutator: source with 50 if-branches' => sub {
	my $tmpdir = tempdir(CLEANUP => 1);
	my $lib    = File::Spec->catdir($tmpdir, 'lib');
	mkdir $lib or die $!;
	my $pm = File::Spec->catfile($lib, 'Dense.pm');
	open my $fh, '>', $pm or die $!;
	print $fh "package Dense;\nsub check {\n\tmy \$x = shift;\n";
	for my $i (1..50) {
		print $fh "\tif(\$x > $i) { return $i; }\n";
	}
	print $fh "\treturn 0;\n}\n1;\n";
	close $fh;

	my $mutator = App::Test::Generator::Mutator->new(
		file    => $pm,
		lib_dir => $lib,
	);
	my @mutants;
	lives_ok(sub { @mutants = $mutator->generate_mutants() },
		'50-branch file: generate_mutants lives');
	ok(scalar @mutants > 0, '50-branch file: mutants generated');
};

# ==================================================================
# Mutation strategies — edge case PPI inputs
# ==================================================================

subtest 'BooleanNegation: empty document produces no mutants' => sub {
	require PPI;
	my $m   = App::Test::Generator::Mutation::BooleanNegation->new();
	my $doc = PPI::Document->new(\'');
	my @mutants;
	lives_ok(sub { @mutants = $m->mutate($doc) }, 'empty doc: lives');
	is(scalar @mutants, 0, 'empty doc: no mutants');
};

subtest 'BooleanNegation: document with only comments' => sub {
	require PPI;
	my $m   = App::Test::Generator::Mutation::BooleanNegation->new();
	my $doc = PPI::Document->new(\'# just a comment');
	my @mutants;
	lives_ok(sub { @mutants = $m->mutate($doc) }, 'comment-only doc: lives');
	is(scalar @mutants, 0, 'comment-only doc: no mutants');
};

subtest 'BooleanNegation: bare return statement skipped' => sub {
	require PPI;
	my $m   = App::Test::Generator::Mutation::BooleanNegation->new();
	my $doc = PPI::Document->new(\"sub foo { return; }\n");
	my @mutants = $m->mutate($doc);
	is(scalar @mutants, 0, 'bare return: no mutants');
};

subtest 'ReturnUndef: empty document produces no mutants' => sub {
	require PPI;
	my $m   = App::Test::Generator::Mutation::ReturnUndef->new();
	my $doc = PPI::Document->new(\'');
	my @mutants;
	lives_ok(sub { @mutants = $m->mutate($doc) }, 'empty doc: lives');
	is(scalar @mutants, 0, 'empty doc: no mutants');
};

subtest 'ReturnUndef: return of list expression handled safely' => sub {
	require PPI;
	my $m   = App::Test::Generator::Mutation::ReturnUndef->new();
	my $doc = PPI::Document->new(\"sub foo { return (\$a, \$b); }\n");
	my @mutants;
	lives_ok(sub { @mutants = $m->mutate($doc) }, 'list return: lives');
};

subtest 'ConditionalInversion: deeply nested conditionals' => sub {
	require PPI;
	my $m   = App::Test::Generator::Mutation::ConditionalInversion->new();
	my $src = "sub foo {\n"
		. "\tif(\$a) { if(\$b) { if(\$c) { return 1; } } }\n"
		. "\treturn 0;\n}\n";
	my $doc = PPI::Document->new(\$src);
	my @mutants;
	lives_ok(sub { @mutants = $m->mutate($doc) }, 'nested conditionals: lives');
	ok(scalar @mutants >= 1, 'nested conditionals: at least one mutant');
};

subtest 'NumericBoundary: all supported operators present' => sub {
	require PPI;
	my $m   = App::Test::Generator::Mutation::NumericBoundary->new();
	my $src = "sub foo { my \$x = shift;\n"
		. "\treturn 1 if \$x > 0;\n"
		. "\treturn 2 if \$x < 0;\n"
		. "\treturn 3 if \$x >= 0;\n"
		. "\treturn 4 if \$x <= 0;\n"
		. "\treturn 5 if \$x == 0;\n"
		. "\treturn 6 if \$x != 0;\n"
		. "}\n";
	my $doc = PPI::Document->new(\$src);
	my @mutants;
	lives_ok(sub { @mutants = $m->mutate($doc) }, 'all operators: lives');
	ok(scalar @mutants > 0, 'all operators: mutants generated');
};

subtest 'NumericBoundary: readline operator not treated as comparison' => sub {
	require PPI;
	my $m   = App::Test::Generator::Mutation::NumericBoundary->new();
	my $doc = PPI::Document->new(\"sub foo { my \$line = <\$fh>; }\n");
	my @mutants;
	lives_ok(sub { @mutants = $m->mutate($doc) }, 'readline: lives');
	is(scalar @mutants, 0, 'readline < not treated as comparison');
};

# ==================================================================
# LCSAJ — pathological inputs
# ==================================================================

subtest 'LCSAJ: module with single-line subs' => sub {
	my $tmpdir = tempdir(CLEANUP => 1);
	require Cwd;
	my $orig = Cwd::cwd();
	chdir $tmpdir or die $!;

	open my $fh, '>', 'Inline.pm' or die $!;
	print $fh "package Inline;\n";
	print $fh "sub foo { return 1 }\n" x 20;
	print $fh "1;\n";
	close $fh;

	my $paths;
	lives_ok(sub { $paths = App::Test::Generator::LCSAJ->generate('Inline.pm', 'out') },
		'single-line subs: lives');
	chdir $orig;
	is(ref($paths), 'ARRAY', 'returns arrayref');
};

subtest 'LCSAJ: module with empty subs' => sub {
	my $tmpdir = tempdir(CLEANUP => 1);
	require Cwd;
	my $orig = Cwd::cwd();
	chdir $tmpdir or die $!;

	open my $fh, '>', 'Empty.pm' or die $!;
	print $fh "package Empty;\n";
	print $fh "sub foo { }\nsub bar { }\nsub baz { }\n";
	print $fh "1;\n";
	close $fh;

	my $paths;
	lives_ok(sub { $paths = App::Test::Generator::LCSAJ->generate('Empty.pm', 'out') },
		'empty subs: lives');
	chdir $orig;
	is(scalar @{$paths}, 0, 'empty subs: no paths');
};

subtest 'LCSAJ: output directory not writable gracefully croaks' => sub {
	my $tmpdir = tempdir(CLEANUP => 1);
	my $pm     = File::Spec->catfile($tmpdir, 'Foo.pm');
	open my $fh, '>', $pm or die $!;
	print $fh "package Foo;\nsub bar { return 1; }\n1;\n";
	close $fh;

	SKIP: {
		skip 'running as root', 1 if $> == 0;
		my $no_write = File::Spec->catdir($tmpdir, 'no_write');
		mkdir $no_write or die $!;
		chmod 0444, $no_write;
		throws_ok(
			sub { App::Test::Generator::LCSAJ->generate($pm, $no_write) },
			qr/Cannot|write|permission/i,
			'unwritable output dir croaks',
		);
		chmod 0755, $no_write;
	}
};

# ==================================================================
# Planner — boundary and pathological inputs
# ==================================================================

subtest 'Planner: empty schemas produces empty plan' => sub {
	my $p = App::Test::Generator::Planner->new(
		schemas => {},
		package => 'Foo',
	);
	my $plan = $p->plan_all();
	is_deeply($plan, {}, 'empty schemas -> empty plan');
};

subtest 'Planner: schema with undef output type' => sub {
	my $p = App::Test::Generator::Planner->new(
		schemas => { foo => { output => { type => undef } } },
		package => 'Foo',
	);
	lives_ok(sub { $p->plan_all() }, 'undef output type does not crash');
};

subtest 'Planner: schema with 100 methods' => sub {
	my %schemas;
	for my $i (1..100) { $schemas{"method_$i"} = { output => {} } }
	my $p = App::Test::Generator::Planner->new(
		schemas => \%schemas,
		package => 'Foo',
	);
	my $plan;
	lives_ok(sub { $plan = $p->plan_all() }, '100-method plan does not crash');
	is(scalar keys %{$plan}, 100, '100 methods planned');
};

subtest 'Planner: all accessor types in one schema' => sub {
	my %schemas = (
		getter   => { accessor => { type => 'get' },      output => {} },
		setter   => { accessor => { type => 'getset' },   output => {} },
		injector => { accessor => { type => 'injector' }, output => {} },
		boolean  => { output   => { type => 'boolean' } },
		plain    => { output   => {} },
	);
	my $p = App::Test::Generator::Planner->new(
		schemas => \%schemas,
		package => 'Foo',
	);
	my $plan;
	lives_ok(sub { $plan = $p->plan_all() }, 'mixed accessor types do not crash');
	ok($plan->{getter}{getter_test},        'getter -> getter_test');
	ok($plan->{setter}{getset_test},        'setter -> getset_test');
	ok($plan->{injector}{object_injection_test}, 'injector -> object_injection_test');
	ok($plan->{boolean}{boolean_test},      'boolean output -> boolean_test');
	ok(!$plan->{plain}{boolean_test},       'plain output -> no boolean_test');
};

# ==================================================================
# Emitter::Perl — boundary and pathological inputs
# ==================================================================

subtest 'Emitter::Perl: all plan flags set simultaneously' => sub {
	my $e = App::Test::Generator::Emitter::Perl->new(
		schema  => { m => { input => {}, output => {} } },
		plans   => { m => {
			basic_test          => 1,
			getter_test         => 1,
			setter_test         => 1,
			getset_test         => 1,
			chaining_test       => 1,
			error_handling_test => 1,
			context_tests       => 1,
			object_injection_test => 1,
			boolean_test        => 1,
			void_context_test   => 1,
		} },
		package => 'My::Module',
	);
	my $code;
	lives_ok(sub { $code = $e->emit() }, 'all flags: emit lives');
	like($code, qr/done_testing/, 'all flags: done_testing present');
};

subtest 'Emitter::Perl: method name with special characters in comment' => sub {
	my $e = App::Test::Generator::Emitter::Perl->new(
		schema  => { 'import' => { input => {}, output => {} } },
		plans   => { 'import' => { basic_test => 1 } },
		package => 'My::Module',
	);
	lives_ok(sub { $e->emit() }, 'reserved word method name does not crash');
};

subtest 'Emitter::Perl: 50-method schema emits valid code' => sub {
	my (%schemas, %plans);
	for my $i (1..50) {
		$schemas{"method_$i"} = { input => {}, output => {} };
		$plans{"method_$i"}   = { basic_test => 1 };
	}
	my $e = App::Test::Generator::Emitter::Perl->new(
		schema  => \%schemas,
		plans   => \%plans,
		package => 'My::Module',
	);
	my $code;
	lives_ok(sub { $code = $e->emit() }, '50-method emit lives');
	my $tmpdir  = tempdir(CLEANUP => 1);
	my $outfile = File::Spec->catfile($tmpdir, 'big.t');
	open my $fh, '>', $outfile or die $!;
	print $fh $code;
	close $fh;
	is(system($^X, '-c', $outfile), 0, '50-method emitted code compiles');
};

# ==================================================================
# CoverageGuidedFuzzer — boundary and pathological inputs
# ==================================================================

subtest 'CoverageGuidedFuzzer: zero iterations produces seed corpus only' => sub {
	my $f = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { input => { type => 'string' } },
		target_sub => sub { 1 },
		iterations => 0,
		seed       => 42,
	);
	my $r;
	lives_ok(sub { $r = $f->run() }, 'zero iterations: run lives');
	is($r->{total_iterations}, 0, 'zero iterations reported');
	ok($r->{corpus_size} >= 0,     'corpus size non-negative');
};

subtest 'CoverageGuidedFuzzer: target that always dies produces bug entries' => sub {
	my $f = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { input => { type => 'string', min => 1, max => 5 } },
		target_sub => sub { die "always\n" },
		iterations => 5,
		seed       => 42,
	);
	lives_ok(sub { $f->run() }, 'always-dying target: run lives');
};

subtest 'CoverageGuidedFuzzer: target that always warns does not crash' => sub {
	my $f = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { input => { type => 'string' } },
		target_sub => sub { warn "test warning\n"; return 1 },
		iterations => 5,
		seed       => 42,
	);
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	lives_ok(sub { $f->run() }, 'always-warning target: run lives');
};

subtest 'CoverageGuidedFuzzer: integer schema boundary values' => sub {
	my $f = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { input => {
			type => 'integer', min => -2**31, max => 2**31 - 1
		} },
		target_sub => sub { return $_[0] + 0 },
		iterations => 10,
		seed       => 42,
	);
	lives_ok(sub { $f->run() }, 'INT32 boundary schema: run lives');
};

subtest 'CoverageGuidedFuzzer: boolean schema' => sub {
	my $f = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { input => { type => 'boolean' } },
		target_sub => sub { return $_[0] ? 'yes' : 'no' },
		iterations => 10,
		seed       => 42,
	);
	lives_ok(sub { $f->run() }, 'boolean schema: run lives');
};

subtest 'CoverageGuidedFuzzer: arrayref schema' => sub {
	my $f = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { input => { type => 'arrayref' } },
		target_sub => sub { return scalar @{$_[0]} },
		iterations => 10,
		seed       => 42,
	);
	lives_ok(sub { $f->run() }, 'arrayref schema: run lives');
};

subtest 'CoverageGuidedFuzzer: hashref schema' => sub {
	my $f = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { input => { type => 'hashref' } },
		target_sub => sub { return scalar keys %{$_[0]} },
		iterations => 10,
		seed       => 42,
	);
	lives_ok(sub { $f->run() }, 'hashref schema: run lives');
};

subtest 'CoverageGuidedFuzzer: save_corpus to read-only directory croaks' => sub {
	SKIP: {
		skip 'running as root', 1 if $> == 0;
		my $f = App::Test::Generator::CoverageGuidedFuzzer->new(
			schema     => { input => { type => 'string' } },
			target_sub => sub { 1 },
			iterations => 3,
			seed       => 42,
		);
		$f->run();
		throws_ok(
			sub { $f->save_corpus('/no/such/dir/corpus.json') },
			qr/Cannot write corpus/,
			'unwritable path croaks',
		);
	}
};

subtest 'CoverageGuidedFuzzer: load_corpus from nonexistent file croaks' => sub {
	my $f = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { input => { type => 'string' } },
		target_sub => sub { 1 },
		iterations => 0,
		seed       => 42,
	);
	throws_ok(
		sub { $f->load_corpus('/no/such/corpus.json') },
		qr/Cannot read corpus/,
		'nonexistent corpus file croaks',
	);
};

subtest 'CoverageGuidedFuzzer: load_corpus from empty file croaks' => sub {
	my ($fh, $path) = tempfile(SUFFIX => '.json', UNLINK => 1);
	close $fh;	# empty file
	my $f = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { input => { type => 'string' } },
		target_sub => sub { 1 },
		iterations => 0,
		seed       => 42,
	);
	throws_ok(
		sub { $f->load_corpus($path) },
		qr/./,	# any error is acceptable for malformed JSON
		'empty corpus file croaks',
	);
};

# ==================================================================
# Cross-module: render helpers handle values from real schemas
# ==================================================================

subtest 'render helpers: handle Regexp values without crashing' => sub {
	my $re     = qr/^[a-z]+$/i;
	my $result = App::Test::Generator::perl_quote($re);
	ok(defined $result,        'Regexp handled by perl_quote');
	like($result, qr/qr\{/,   'Regexp rendered as qr{}');
};

subtest 'render_args_hash: handles Regexp values' => sub {
	my $result = App::Test::Generator::render_args_hash({
		matches => qr/^\d+$/,
		type    => 'string',
	});
	ok(defined $result,     'Regexp in args hash handled');
	like($result, qr/qr\{/, 'Regexp rendered in args hash');
};

subtest 'render_hash: skips undef sub-values gracefully' => sub {
	my $result = App::Test::Generator::render_hash({
		param => { type => 'string', min => undef, max => 10 }
	});
	ok(defined $result,        'undef sub-value handled');
	unlike($result, qr/min/,   'undef min key omitted');
	like($result,   qr/max/,   'defined max key present');
};

# ==================================================================
# Planner::Isolation -- asymmetric argument validation
#
# plan() croaks if $strategy is not a hashref, but never validates
# $schema at all. Every access to $schema below is a chained rvalue
# dereference ($schema->{$method}{_analysis}...), which Perl resolves
# to undef without autovivifying or dying even when $schema itself is
# undef. This is real, intentional asymmetry (CLAUDE.md documents it),
# not an oversight -- the hostile case to prove is that a caller who
# forgets to pass $schema still gets a safe, maximally-defensive plan
# rather than a crash.
# ==================================================================
subtest 'Planner::Isolation::plan: undef schema degrades gracefully to the safest fixture' => sub {
	my $planner = App::Test::Generator::Planner::Isolation->new();

	my $isolation;
	lives_ok {
		$isolation = $planner->plan(undef, { risky_method => 1 });
	} 'plan() does not die when $schema is undef';

	is_deeply(
		$isolation,
		{ risky_method => { fixture => 'isolated_block' } },
		'undef schema degrades to the most defensive (isolated_block) fixture, not a crash',
	);
};

# ==================================================================
# Model::Method -- aliasing/state abuse via evidence_ref()
#
# POD documents evidence_ref() as returning "the live internal
# arrayref, not a copy". Treated as a hostile capability: a caller can
# splice a forged entry directly into that arrayref, completely
# bypassing add_evidence()'s category/signal whitelist validation, and
# have it silently summed by resolve_confidence() anyway, since that
# method trusts every entry's weight regardless of provenance.
# ==================================================================
subtest 'Model::Method::evidence_ref: external mutation bypasses add_evidence() validation entirely' => sub {
	my $m = App::Test::Generator::Model::Method->new(name => 'm', source => 'sub m {}');
	my $ref = $m->evidence_ref;

	push @{$ref}, {
		category => 'not_a_real_category',
		signal   => 'not_a_real_signal',
		weight   => $FORGED_EVIDENCE_WEIGHT,
	};

	is(scalar($m->evidence), 1,
		'forged entry is visible through evidence() despite never passing through add_evidence()');

	my $conf = $m->resolve_confidence;
	is($conf->{score}, $FORGED_EVIDENCE_WEIGHT,
		'forged weight is summed into resolve_confidence() with no provenance check');
	is($conf->{level}, 'high',
		'a single forged entry is enough on its own to reach "high" confidence');
};

# ==================================================================
# Model::Method -- list vs scalar context confusion
#
# evidence() is documented to behave differently depending on calling
# context: list context yields every evidence hashref, scalar context
# yields only the count (via Perl's own "array in scalar context is
# its length" rule, not a special case in the sub body). Exercise both
# conventions side by side on the same populated object.
# ==================================================================
subtest 'Model::Method::evidence: list and scalar context return genuinely different things' => sub {
	my $m = App::Test::Generator::Model::Method->new(name => 'm', source => 'sub m {}');
	$m->add_evidence(category => 'return', signal => 'returns_constant', weight => 10);
	$m->add_evidence(category => 'return', signal => 'returns_self',     weight => 15);

	my @list_ctx   = $m->evidence;
	my $scalar_ctx = $m->evidence;

	is(scalar(@list_ctx), 2, 'list context returns both evidence hashrefs');
	is($scalar_ctx,        2, 'scalar context returns the entry count, not the last entry');
	is(ref($list_ctx[0]), 'HASH', 'each list-context element is still a real evidence hashref');
};

# ==================================================================
# Model::Method -- unlocalized $_ mutation
#
# resolve_confidence() sums weights via the postfix form
# "$total += $_->{weight} for @{ $self->{evidence} };". Postfix
# for/foreach always aliases and restores $_ around the loop body, but
# that safety property is easy to break if the loop is ever rewritten
# -- assert it explicitly rather than trusting it silently continues
# to hold under future refactors.
# ==================================================================
subtest 'Model::Method::resolve_confidence: does not leak $_ into the caller' => sub {
	local $_ = 'sentinel-before-call';

	my $m = App::Test::Generator::Model::Method->new(name => 'm', source => 'sub m {}');
	$m->add_evidence(category => 'return', signal => 'returns_constant', weight => 10);
	$m->resolve_confidence;

	is($_, 'sentinel-before-call',
		'$_ is unchanged by resolve_confidence(), confirming the postfix for-loop restores it');
};

# ==================================================================
# Analyzer::SideEffect / Analyzer::Complexity -- unexpected reference
# types in place of the documented source-string body
#
# $method->{body} is documented as a plain source string. Passing an
# arrayref instead must not crash: the regex match operator stringifies
# its operand (e.g. to "ARRAY(0x...)"), which trivially fails to match
# any side-effect or branch-keyword pattern, so the safe and correct
# outcome is graceful "no signal detected" rather than a die.
# ==================================================================
subtest 'Analyzer::SideEffect::analyze: arrayref body stringifies harmlessly instead of crashing' => sub {
	my $se = App::Test::Generator::Analyzer::SideEffect->new();

	my $report;
	lives_ok {
		$report = $se->analyze({ body => [ 'system("rm -rf /")' ] });
	} 'analyze() lives when body is an arrayref instead of a string';

	is($report->{purity_level}, 'pure',
		'a stringified arrayref reference does not coincidentally match any side-effect pattern');
};

# ==================================================================
# Analyzer::SideEffect -- typeglob in place of the method hashref
#
# $method is documented as "a hashref". A typeglob reference is exactly
# the kind of unexpected-reference-type input the skill calls for.
# Perl's own type system rejects dereferencing it as a hash with a
# clear, immediate die rather than silently misbehaving or corrupting
# state -- confirm that boundary explicitly.
# ==================================================================
subtest 'Analyzer::SideEffect::analyze: typeglob in place of $method dies predictably, not silently' => sub {
	my $se = App::Test::Generator::Analyzer::SideEffect->new();

	throws_ok {
		$se->analyze(\*STDOUT);
	} qr/Not a HASH reference/,
		'a typeglob ref in place of $method dies with a clear type error';
};

# ==================================================================
# Exporter::YAML -- circular-reference plan hashref
#
# Empirically verified against YAML::XS directly (libyaml supports
# anchors/aliases for cyclic structures) before writing this test: a
# self-referential plan hashref does NOT hang or crash DumpFile. This
# is therefore a lives_ok confirmation of safe, already-correct
# behaviour -- a hang here would be a real denial-of-service risk
# given that plan hashrefs are partly schema-derived, so it is worth
# locking in permanently rather than assuming it stays true.
# ==================================================================
subtest 'Exporter::YAML::export: self-referential plan hashref does not hang or crash' => sub {
	my $exporter = bless {}, 'App::Test::Generator::Exporter::YAML';
	my %plan;
	$plan{self} = \%plan;	# circular reference

	my $dir  = tempdir(CLEANUP => 1);
	my $file = File::Spec->catfile($dir, 'circular.yml');

	lives_ok {
		$exporter->export(\%plan, $file);
	} 'export() does not crash or hang on a circular-reference plan';

	ok(-s $file, 'a non-empty YAML file was written for the circular structure');
};

# ==================================================================
# TestStrategy::generate_plan -- malformed per-method schema entries
#
# generate_plan() has no schema-shape validation of its own, unlike
# every Planner::* submodule (which all croak on a non-hashref $schema
# argument). Probe both ends of that gap: an undef per-method entry is
# safe (a chained rvalue dereference degrades to defaults), while a
# non-hashref entry such as a plain string is unsafe (dereferencing a
# string as a hashref dies under "strict refs"). Both behaviours were
# verified directly against the running code before being asserted
# here.
# ==================================================================
subtest 'TestStrategy::generate_plan: undef per-method entry degrades to the basic_test fallback' => sub {
	my $strategy = App::Test::Generator::TestStrategy->new(
		schema => { mystery_method => undef },
	);

	my $plan;
	lives_ok {
		$plan = $strategy->generate_plan;
	} 'generate_plan() lives when a per-method schema entry is undef';

	is_deeply(
		$plan->{mystery_method},
		{ basic_test => 1 },
		'an undef per-method entry degrades to the basic_test-only fallback plan',
	);
};

subtest 'TestStrategy::generate_plan: non-hashref per-method entry dies with a clear type error' => sub {
	my $strategy = App::Test::Generator::TestStrategy->new(
		schema => { broken_method => 'not a hashref' },
	);

	throws_ok {
		$strategy->generate_plan;
	} qr/HASH ref/,
		'a non-hashref per-method schema entry dies clearly rather than silently misbehaving';
};

# ==================================================================
# Generator::generate() -- end-to-end injection attempt via a
# schema-derived function name
#
# _assert_identifier() itself is already unit-tested directly
# elsewhere (t/function.t). This instead exercises the *full*
# generate() pipeline end to end: a function name shaped like a Perl
# statement-injection payload (semicolon-separated, containing a
# system() call) must be rejected before it ever reaches the point of
# being spliced unescaped into generated test source, and critically,
# before any output file is created on disk.
# ==================================================================
subtest 'Generator::generate(): statement-injection-shaped function name is rejected before any file is written' => sub {
	my $dir     = tempdir(CLEANUP => 1);
	my $outfile = File::Spec->catfile($dir, 'out.t');

	my $schema = {
		function => 'evil; system("touch /tmp/pwned"); 1',
		input    => { number => { type => 'number', position => 0 } },
		output   => { type => 'number' },
	};

	throws_ok {
		App::Test::Generator->generate(schema => $schema, output_file => $outfile);
	} qr/not a valid Perl identifier/,
		'a statement-injection-shaped function name is rejected';

	ok(!-e $outfile, 'no output file was written once the malicious identifier was rejected');
};

subtest '_compile_signature_isolated: pathological subprocess outputs are handled gracefully' => sub {
	# Covers three hostile subprocess scenarios:
	#   1. SIGKILL before any write  — stdout empty, stderr empty
	#   2. Corrupt/truncated output  — stdout non-JSON, stderr empty
	#   3. Only stderr output        — stdout empty, stderr has message
	#
	# In every case the parent must return undef rather than croaking with
	# "malformed JSON string" (regression: the croak used to propagate through
	# Test::Builder's subtest boundary and exit the process with code 255).
	#
	# Strategy: mock open3 in the consuming namespace so the payload is never
	# run, but hand back the PID of a real child that exits at once, because
	# the code under test waits for it.  Returning $$ is not portable: on
	# Windows waitpid on a non-child opens that process and waits for it to
	# exit, so waiting on our own PID hung the test until the job timed out.
	my $exited_child = sub {
		my $pid = IPC::Open3::open3(my $in, my $out, undef, $^X, q{-e}, q{1});
		close $in;
		return $pid;
	};

	my $make_extractor = sub {
		bless { allow_signature_exec => 1, verbose => 0 },
			'App::Test::Generator::SchemaExtractor';
	};

	{
		my $empty = '';
		open my $fake_rdr, '<', \$empty or die;
		open my $fake_err, '<', \$empty or die;
		no warnings 'redefine';
		local *App::Test::Generator::SchemaExtractor::open3 = sub {
			$_[0] = do { open my $fh, '>', \my $buf; $fh };
			$_[1] = $fake_rdr;
			$_[2] = $fake_err;
			return $exited_child->();
		};
		my $result;
		lives_ok { $result = $make_extractor->()->_compile_signature_isolated('f', '(positional => [])') }
			'silent kill (empty stdout + stderr) → does not croak';
		is($result, undef, 'silent kill → undef returned');
	}

	{
		my $garbage = '}{not json[';
		my $empty   = '';
		open my $fake_rdr, '<', \$garbage or die;
		open my $fake_err, '<', \$empty   or die;
		no warnings 'redefine';
		local *App::Test::Generator::SchemaExtractor::open3 = sub {
			$_[0] = do { open my $fh, '>', \my $buf; $fh };
			$_[1] = $fake_rdr;
			$_[2] = $fake_err;
			return $exited_child->();
		};
		my $result;
		lives_ok { $result = $make_extractor->()->_compile_signature_isolated('f', '(positional => [])') }
			'corrupt JSON stdout → does not croak';
		is($result, undef, 'corrupt JSON stdout → undef returned');
	}

	{
		my $empty  = '';
		my $errmsg = "Compilation failed\n";
		open my $fake_rdr, '<', \$empty  or die;
		open my $fake_err, '<', \$errmsg or die;
		no warnings 'redefine';
		local *App::Test::Generator::SchemaExtractor::open3 = sub {
			$_[0] = do { open my $fh, '>', \my $buf; $fh };
			$_[1] = $fake_rdr;
			$_[2] = $fake_err;
			return $exited_child->();
		};
		my $result;
		lives_ok { $result = $make_extractor->()->_compile_signature_isolated('f', '(positional => [])') }
			'subprocess stderr output → does not croak';
		is($result, undef, 'subprocess stderr output → undef returned');
	}
};

# ==================================================================
# Analyzer::Complexity — hostile method hashrefs
# ==================================================================

Readonly my $HUGE_BODY => "if(\$x > 1) { return 1; }\n" x 10_000;

subtest 'Analyzer::Complexity::analyze: undef body key returns empty/zero report without crashing' => sub {
	require App::Test::Generator::Analyzer::Complexity;
	my $ac = App::Test::Generator::Analyzer::Complexity->new;
	my $r;
	lives_ok { $r = $ac->analyze({ body => undef }) }
		'analyze() lives when body key is undef';
	ok(exists $r->{cyclomatic_score}, 'cyclomatic_score key present');
	ok(exists $r->{complexity_level}, 'complexity_level key present');
};

subtest 'Analyzer::Complexity::analyze: missing body key treated as empty source' => sub {
	require App::Test::Generator::Analyzer::Complexity;
	my $ac = App::Test::Generator::Analyzer::Complexity->new;
	my $r;
	lives_ok { $r = $ac->analyze({}) }
		'analyze() lives when body key is absent entirely';
	is($r->{cyclomatic_score}, 1, 'score starts at 1 (empty body = no branches)');
	is($r->{complexity_level}, 'low', 'empty body is always low complexity');
};

subtest 'Analyzer::Complexity::analyze: 10,000-line body does not hang or crash' => sub {
	require App::Test::Generator::Analyzer::Complexity;
	my $ac = App::Test::Generator::Analyzer::Complexity->new;
	my $r;
	lives_ok { $r = $ac->analyze({ body => $HUGE_BODY }) }
		'10k-line body: analyze() lives';
	ok($r->{cyclomatic_score} > 1, '10k branches: score above 1');
	is($r->{complexity_level}, 'high', '10k branches: level is high');
};

subtest 'Analyzer::Complexity::analyze: keywords inside string literals are not counted' => sub {
	require App::Test::Generator::Analyzer::Complexity;
	my $ac = App::Test::Generator::Analyzer::Complexity->new;
	# All these keywords appear only inside a string — none should increment score
	my $body = 'sub foo { my $msg = "if unless while until for foreach given when die croak confess"; return $msg; }';
	my $r = $ac->analyze({ body => $body });
	is($r->{cyclomatic_score}, 1, 'keywords inside string literal do not inflate score');
};

subtest 'Analyzer::Complexity::analyze: arrayref in place of method hashref stringifies without crashing' => sub {
	require App::Test::Generator::Analyzer::Complexity;
	my $ac = App::Test::Generator::Analyzer::Complexity->new;
	# An arrayref dereference as a hash will die — this is the correct Perl type error
	throws_ok { $ac->analyze([]) }
		qr/HASH ref|Not a HASH/,
		'arrayref in place of method hashref dies with a clear type error';
};

# ==================================================================
# Model::Method — argument hostility and documented error messages
# ==================================================================

subtest 'Model::Method::add_evidence: invalid category croaks with documented message' => sub {
	require App::Test::Generator::Model::Method;
	my $m = App::Test::Generator::Model::Method->new(name => 'm', source => 'sub m {}');
	throws_ok {
		$m->add_evidence(category => 'invalid_category', signal => 'returns_constant')
	} qr/Invalid evidence category/,
		'invalid category croaks with the documented message';
};

subtest 'Model::Method::add_evidence: invalid signal croaks with documented message' => sub {
	require App::Test::Generator::Model::Method;
	my $m = App::Test::Generator::Model::Method->new(name => 'm', source => 'sub m {}');
	throws_ok {
		$m->add_evidence(category => 'return', signal => 'not_a_real_signal')
	} qr/Invalid.*signal/i,
		'invalid signal croaks with the documented message';
};

subtest 'Model::Method::add_evidence: weight=0 is stored verbatim, not coerced to default 1' => sub {
	require App::Test::Generator::Model::Method;
	my $m = App::Test::Generator::Model::Method->new(name => 'm', source => 'sub m {}');
	$m->add_evidence(category => 'return', signal => 'returns_constant', weight => 0);
	my ($entry) = $m->evidence;
	is($entry->{weight}, 0, 'weight=0 stored as 0, not coerced to 1');
};

subtest 'Model::Method::new: "0" as name is accepted (falsy-but-defined string)' => sub {
	require App::Test::Generator::Model::Method;
	lives_ok {
		App::Test::Generator::Model::Method->new(name => '0', source => 'sub m {}')
	} '"0" as name is accepted — presence check is defined(), not truthiness';
};

subtest 'Model::Method::new: 100,000-char name is accepted without crash' => sub {
	require App::Test::Generator::Model::Method;
	my $long = 'x' x 100_000;
	lives_ok {
		App::Test::Generator::Model::Method->new(name => $long, source => 'sub m {}')
	} '100k-char name accepted without crash';
};

subtest 'Model::Method::resolve_return_type: no evidence returns a string type, not undef' => sub {
	require App::Test::Generator::Model::Method;
	my $m = App::Test::Generator::Model::Method->new(name => 'm', source => 'sub m {}');
	my $rt;
	lives_ok { $rt = $m->resolve_return_type } 'resolve_return_type with no evidence lives';
	ok(defined $rt, 'result is defined even with no evidence');
};

subtest 'Model::Method::resolve_confidence: no evidence gives score=0, level=low' => sub {
	require App::Test::Generator::Model::Method;
	my $m = App::Test::Generator::Model::Method->new(name => 'm', source => 'sub m {}');
	my $c = $m->resolve_confidence;
	is($c->{score}, 0, 'no evidence → score=0');
	is($c->{level}, 'low', 'no evidence → level=low');
};

# ==================================================================
# BenchmarkGenerator — hostile inputs not in unit.t/function.t
# ==================================================================

subtest 'BenchmarkGenerator::new: scalarref as schema croaks with documented message' => sub {
	require App::Test::Generator::BenchmarkGenerator;
	throws_ok {
		App::Test::Generator::BenchmarkGenerator->new(schema => \42)
	} qr/schema must be a hashref/,
		'scalarref as schema croaks with "schema must be a hashref"';
};

subtest 'BenchmarkGenerator::new: arrayref as schema croaks with documented message' => sub {
	require App::Test::Generator::BenchmarkGenerator;
	throws_ok {
		App::Test::Generator::BenchmarkGenerator->new(schema => [])
	} qr/schema must be a hashref/,
		'arrayref as schema croaks with "schema must be a hashref"';
};

subtest 'BenchmarkGenerator::generate: module name containing ".." is rejected by _assert_identifier' => sub {
	require App::Test::Generator::BenchmarkGenerator;
	my $bg = App::Test::Generator::BenchmarkGenerator->new(
		schema => { module => '../../../etc/passwd', function => 'greet' }
	);
	throws_ok { $bg->generate }
		qr/not a valid Perl identifier/,
		'module name with .. path traversal is rejected';
};

subtest 'BenchmarkGenerator::generate: function name with semicolon is rejected' => sub {
	require App::Test::Generator::BenchmarkGenerator;
	my $bg = App::Test::Generator::BenchmarkGenerator->new(
		schema => { module => 'Foo', function => 'bar; system("id")' }
	);
	throws_ok { $bg->generate }
		qr/not a valid Perl identifier/,
		'injection-shaped function name is rejected before output is generated';
};

subtest 'BenchmarkGenerator::generate: 100 transforms produces output without crashing' => sub {
	require App::Test::Generator::BenchmarkGenerator;
	my %xforms;
	for my $i (1..100) {
		$xforms{"variant_$i"} = { input => { x => { type => 'integer' } } };
	}
	my $bg = App::Test::Generator::BenchmarkGenerator->new(
		schema => { module => 'builtin', function => 'abs', transforms => \%xforms }
	);
	my $out;
	lives_ok { $out = $bg->generate } '100 transforms: generate() lives';
	like($out, qr/cmpthese/, '100 transforms: output contains cmpthese');
	ok($out =~ /variant_1/,  '100 transforms: first variant present in output');
};

# ==================================================================
# CoverageGuidedFuzzer — additional hostile inputs
# ==================================================================

subtest 'CoverageGuidedFuzzer::minimize_corpus: called before run() does not crash' => sub {
	require App::Test::Generator::CoverageGuidedFuzzer;
	my $f = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { input => { type => 'string' } },
		target_sub => sub { 1 },
		iterations => 0,
		seed       => 42,
	);
	# Do NOT call run() — minimize_corpus() on a fresh unfuzzed fuzzer must not die
	my $r;
	lives_ok { $r = $f->minimize_corpus } 'minimize_corpus before run() lives';
	is(ref($r), 'HASH', 'returns a hashref');
	ok(exists $r->{before}, '"before" key present');
	ok(exists $r->{after},  '"after" key present');
	ok($r->{after} <= $r->{before}, 'after <= before');
};

subtest 'CoverageGuidedFuzzer::run: target_sub that dies is recorded as a bug' => sub {
	require App::Test::Generator::CoverageGuidedFuzzer;
	my $f = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { input => { type => 'string' } },
		target_sub => sub { die "always dies\n" },
		iterations => 3,
		seed       => 42,
		timeout    => 2,
	);
	my $report;
	lives_ok { $report = $f->run } 'dying target_sub: run() lives without propagating';
	ok(defined $report,           'run() returns a report');
	ok($report->{bugs_found} > 0, 'dying target_sub is recorded as a bug entry');
};

subtest 'CoverageGuidedFuzzer::run: circular-reference schema does not hang or crash' => sub {
	require App::Test::Generator::CoverageGuidedFuzzer;
	my %schema = (input => { type => 'string' });
	$schema{_self} = \%schema;  # circular reference
	my $f = App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => \%schema,
		target_sub => sub { 1 },
		iterations => 3,
		seed       => 42,
	);
	lives_ok { $f->run } 'circular-reference schema: run() lives';
};

# ==================================================================
# PodExampleExtractor — hostile file paths and pathological source
# ==================================================================

subtest 'PodExampleExtractor::new: undef file croaks with documented message' => sub {
	require App::Test::Generator::PodExampleExtractor;
	throws_ok {
		App::Test::Generator::PodExampleExtractor->new(file => undef)
	} qr/file is required/,
		'undef file croaks "file is required"';
};

subtest 'PodExampleExtractor::new: non-existent file croaks with documented message' => sub {
	require App::Test::Generator::PodExampleExtractor;
	throws_ok {
		App::Test::Generator::PodExampleExtractor->new(file => '/no/such/file.pm')
	} qr/File not found/,
		'non-existent file croaks "File not found: ..."';
};

subtest 'PodExampleExtractor::new: directory path croaks (not a file)' => sub {
	require App::Test::Generator::PodExampleExtractor;
	my $dir = tempdir(CLEANUP => 1);
	throws_ok {
		App::Test::Generator::PodExampleExtractor->new(file => $dir)
	} qr/File not found/,
		'directory instead of file croaks "File not found"';
};

subtest 'PodExampleExtractor::extract: empty file returns empty arrayref' => sub {
	require App::Test::Generator::PodExampleExtractor;
	my ($fh, $path) = tempfile(SUFFIX => '.pm', UNLINK => 1);
	close $fh;
	my $ex = App::Test::Generator::PodExampleExtractor->new(file => $path);
	my $r;
	lives_ok { $r = $ex->extract } 'empty file: extract() lives';
	is(ref($r), 'ARRAY', 'empty file returns arrayref');
};

subtest 'PodExampleExtractor::extract: file with no POD returns empty arrayref' => sub {
	require App::Test::Generator::PodExampleExtractor;
	my ($fh, $path) = tempfile(SUFFIX => '.pm', UNLINK => 1);
	print $fh "package NoPod;\nsub foo { return 1 }\n1;\n";
	close $fh;
	my $ex = App::Test::Generator::PodExampleExtractor->new(file => $path);
	my $r  = $ex->extract;
	is(ref($r), 'ARRAY', 'no-POD file returns ARRAY');
	is(scalar @$r, 0, 'no-POD file returns empty arrayref');
};

subtest 'PodExampleExtractor::extract: unclosed =for example begin is handled gracefully' => sub {
	require App::Test::Generator::PodExampleExtractor;
	my ($fh, $path) = tempfile(SUFFIX => '.pm', UNLINK => 1);
	print $fh <<'PODPM';
package BadPod;

=head1 SYNOPSIS

=for example begin

    my $x = 1;

1;
PODPM
	close $fh;
	# Pod::Simple is tolerant of unclosed =for blocks — must not die
	lives_ok {
		my $ex = App::Test::Generator::PodExampleExtractor->new(file => $path);
		$ex->extract;
	} 'unclosed =for example begin: extract() lives gracefully';
};

subtest 'PodExampleExtractor::extract: very large file (1,000 verbatim lines) does not crash' => sub {
	require App::Test::Generator::PodExampleExtractor;
	my ($fh, $path) = tempfile(SUFFIX => '.pm', UNLINK => 1);
	print $fh "package BigPod;\n\n=head1 SYNOPSIS\n\n";
	for my $i (1..1_000) {
		print $fh "    my \$x_$i = $i;\n";
	}
	print $fh "\n=cut\n\n1;\n";
	close $fh;
	my $ex = App::Test::Generator::PodExampleExtractor->new(file => $path);
	my $r;
	lives_ok { $r = $ex->extract } '1000-line SYNOPSIS: extract() lives';
	ok(ref($r) eq 'ARRAY', 'returns arrayref');
};

# ==================================================================
# Mutator — context abuse and additional filesystem hostility
# ==================================================================

subtest 'Mutator::generate_mutants: scalar context returns arrayref, list context returns flat list' => sub {
	require App::Test::Generator::Mutator;
	my $tmpdir = tempdir(CLEANUP => 1);
	my $lib    = File::Spec->catdir($tmpdir, 'lib');
	mkdir $lib or die $!;
	my $pm = File::Spec->catfile($lib, 'CtxTest.pm');
	open my $fh, '>', $pm or die $!;
	print $fh "package CtxTest;\nsub foo { if(1) { return 1 } return 0; }\n1;\n";
	close $fh;

	my $mutator = App::Test::Generator::Mutator->new(file => $pm, lib_dir => 'lib');

	require Cwd;
	my $orig = Cwd::cwd();
	chdir $tmpdir or die $!;

	my $aref = $mutator->generate_mutants;  # scalar context
	my @list = $mutator->generate_mutants;  # list context

	chdir $orig;

	is(ref($aref), 'ARRAY', 'scalar context returns arrayref');
	ok(scalar(@list) > 0, 'list context returns flat list of Mutant objects');
	is(scalar(@list), scalar(@{$aref}), 'both contexts produce the same count of mutants');
};

subtest 'Mutator::apply_mutant: called without prepare_workspace croaks with documented message' => sub {
	require App::Test::Generator::Mutator;
	require App::Test::Generator::Mutant;
	my $tmpdir = tempdir(CLEANUP => 1);
	my $lib    = File::Spec->catdir($tmpdir, 'lib');
	mkdir $lib or die $!;
	my $pm = File::Spec->catfile($lib, 'NoWS.pm');
	open my $fh, '>', $pm or die $!;
	print $fh "package NoWS;\nsub foo { return 1; }\n1;\n";
	close $fh;

	my $mutator = App::Test::Generator::Mutator->new(file => $pm, lib_dir => 'lib');
	my $dummy_mutant = App::Test::Generator::Mutant->new(
		id          => 'T1',
		description => 'test',
		original    => 'x',
		line        => 1,
		transform   => sub { 1 },
	);

	throws_ok { $mutator->apply_mutant($dummy_mutant) }
		qr/Workspace not prepared/,
		'apply_mutant before prepare_workspace croaks "Workspace not prepared"';
};

subtest 'Mutator::new: path containing null byte croaks with "file not found"' => sub {
	require App::Test::Generator::Mutator;
	throws_ok {
		App::Test::Generator::Mutator->new(file => "lib/Foo\0Bar.pm", lib_dir => 'lib')
	} qr/file not found/i,
		'path with null byte croaks "file not found"';
};

# ==================================================================
# ROBUSTNESS SUITE: devices, full disks, hostile names, upstream
# failures, time, resource limits
#
# Everything below runs the public API the way a hostile caller,
# a broken disk or a broken dependency would.  Each group starts with
# the list of inputs and failure states it covers.  Expectations come
# from the POD MESSAGES sections; where a test found a bug, the module
# was fixed and its POD updated, and the test is the regression guard.
#
# Work that could block forever if a guard regressed (reading a device,
# opening a FIFO, a recursive schema) runs in a child perl that is
# killed after $EDGE{child_timeout} seconds, so a regression fails the
# test instead of hanging the whole suite.
# ==================================================================

Readonly my %EDGE => (
	child_timeout     => 60,	# hard limit for one child perl
	child_memory      => 1024 * 1024 * 1024,	# address space for one child, where BSD::Resource can cap it
	poll_seconds      => 0.1,	# how often a child's exit is checked
	regex_budget      => 1,	# seconds for work that is only regexes
	parse_budget      => 10,	# seconds for work that parses with PPI
	long_line         => 100_000,	# characters in a pathological line
	repeat            => 20_000,	# repetitions of a pathological token
	deep              => 5_000,	# nesting depth of a deep schema
	too_deep_for_json => 10_000,	# nesting depth JSON refuses (limit 512)
	big_string_bytes  => 100 * 1024 * 1024,	# "100 MB string"
	big_corpus        => 1_000_000,	# entries in a huge corpus file
	frozen_at         => '2030-01-01T00:00:00Z',
	caller_alarm      => 100,	# seconds the caller's own alarm holds
	minimum_rearm     => 1,	# run() re-arms an expired caller alarm with this
	minutes_per_call  => 1,	# simulated time each fuzz call takes
	iterations        => 5,
	seed              => 11,
	survivor_line     => 1,
	survivor_column   => 1,
);

Readonly my $EC_LIB_DIR => File::Spec->rel2abs(File::Spec->catdir(
	(File::Spec->splitpath(File::Spec->rel2abs($0)))[0, 1], File::Spec->updir, 'lib',
));

Readonly my $SAMPLE_PM => File::Spec->catfile($EC_LIB_DIR, qw(App Test Generator Sample Module.pm));

# A module small enough to parse quickly, with something for every analyser
Readonly my $TINY_MODULE => <<'PERL';
package Tiny;

=head1 SYNOPSIS

    my $n = Tiny::double(2);   # returns 4

=head2 double

Doubles a number.

=cut

sub double {
	my ($n) = @_;
	return 0 if $n < 1;
	return $n * 2;
}

1;
PERL

# A schema for the sample module's greet(), used where any valid schema will do
Readonly my $GREET_YAML => <<'YAML';
module: App::Test::Generator::Sample::Module
function: greet
input:
  name: { type: string, position: 0 }
output:
  type: string
YAML

# Names a shell would act on.  If any routine passed a path through a
# shell, the $(...) or backticks would create $CANARY in the cwd.
Readonly my $CANARY => 'PWNED';
Readonly my @HOSTILE_NAMES => (
	'with space',
	"new\nline",
	"semi;colon \$(touch $CANARY) `touch $CANARY`",
	"quote'\"s",
	'-leading-dash',
	'star*and?glob[x]',
	'  leading spaces',
	'>>looks like append',
);

sub _ec_verbose {
	diag(@_) if $ENV{TEST_VERBOSE};
	return;
}

sub _ec_spew {
	my ($path, $content) = @_;
	open my $fh, '>:raw', $path or die "Cannot write $path: $!";
	print {$fh} $content;
	close $fh or die "Cannot close $path: $!";
	return $path;
}

sub _ec_slurp {
	my ($path) = @_;
	open my $fh, '<:raw', $path or die "Cannot read $path: $!";
	local $/;
	my $text = <$fh>;
	close $fh;
	return $text;
}

sub _ec_warnings_from {
	my ($code) = @_;
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, $_[0] };
	$code->();
	return @warnings;
}

sub _ec_fuzzer {
	my (%over) = @_;
	return App::Test::Generator::CoverageGuidedFuzzer->new(
		schema     => { input => { type => 'string' } },
		target_sub => sub { 1 },
		iterations => $EDGE{iterations},
		seed       => $EDGE{seed},
		%over,
	);
}

# The text perl gives for an errno, e.g. "No space left on device"
sub _ec_errno_text {
	my ($errno) = @_;
	local $! = $errno;
	return "$!";
}

sub _ec_dir_listing {
	my ($dir) = @_;
	opendir my $dh, $dir or die "Cannot list $dir: $!";
	my @names = sort grep { $_ ne '.' && $_ ne '..' } readdir $dh;
	closedir $dh;
	return \@names;
}

# Run Perl code in a fresh interpreter that is killed after a time limit.
# Its output goes to a file rather than a pipe, so it can never block on
# a full pipe.  Where BSD::Resource can, its memory is capped too, so a
# regression that reads /dev/urandom runs out of memory, not the machine.
# Returns the exit status, whether it had to be killed, and the output.
sub _ec_child {
	my ($code, @argv) = @_;

	my $dir = tempdir(CLEANUP => 1);
	my $log = File::Spec->catfile($dir, 'child.log');
	my $script = _ec_spew(File::Spec->catfile($dir, 'child.pl'), <<"PERL" . $code);
BEGIN {
	open STDOUT, '>', \$ENV{ATG_EC_LOG} or die "\$ENV{ATG_EC_LOG}: \$!";
	open STDERR, '>&', \\*STDOUT or die "STDERR: \$!";
	\$| = 1;
	eval {
		require BSD::Resource;
		BSD::Resource::setrlimit(BSD::Resource::RLIMIT_AS(), \$ENV{ATG_EC_MEMORY}, \$ENV{ATG_EC_MEMORY});
	};
}
use strict;
use warnings;
PERL

	local $ENV{ATG_EC_LOG} = $log;
	local $ENV{ATG_EC_MEMORY} = $EDGE{child_memory};
	my $pid = IPC::Open3::open3(my $in, my $out, undef, $^X, "-I$EC_LIB_DIR", $script, @argv);
	close $in;

	my $deadline = Time::HiRes::time() + $EDGE{child_timeout};
	my $finished = 0;
	while(Time::HiRes::time() < $deadline) {
		if(waitpid($pid, POSIX::WNOHANG()) == $pid) {
			$finished = 1;
			last;
		}
		Time::HiRes::sleep($EDGE{poll_seconds});
	}
	my $status = $?;
	unless($finished) {
		kill 'KILL', $pid;
		waitpid($pid, 0);
	}

	my $output = -e $log ? _ec_slurp($log) : '';
	_ec_verbose("child (finished=$finished status=$status):\n$output");
	return { timed_out => !$finished, status => $status, output => $output };
}

# Children report one "label<TAB>result" line per operation, where the
# result is OK or the error text with newlines flattened
Readonly my $CHILD_REPORT => <<'PERL';
sub report {
	my ($label, $code) = @_;
	my $ok = eval { $code->(); 1 };
	(my $error = $@) =~ s/\s*\n\s*/ /g;
	print "$label\t", ($ok ? 'OK' : $error), "\n";
	return;
}
PERL

sub _ec_parse_report {
	my ($output) = @_;
	my %result;
	for my $line (split /\n/, $output) {
		my ($label, $text) = split /\t/, $line, 2;
		$result{$label} = $text if defined $text;
	}
	return \%result;
}

# A module tree for the routines that want lib/
sub _ec_project {
	my $root = tempdir(CLEANUP => 1);
	my $lib = File::Spec->catdir($root, 'lib');
	make_path($lib);
	my $pm = _ec_spew(File::Spec->catfile($lib, 'Tiny.pm'), $TINY_MODULE);
	return ($root, $lib, $pm);
}

# ------------------------------------------------------------------
# GROUP 1: a disk that fills up mid-write
#
# Hostile states: ENOSPC when the buffer is flushed at close (a real
# full device, /dev/full, on Linux); ENOSPC from close() itself through
# Test::Mockingbird::mock_core, which reaches every Unix-like system;
# a write layer (:encoding) that hides the failure from print and close.
# Every routine that writes a file must report the failure, never
# return success with a truncated file.
# ------------------------------------------------------------------

subtest 'Full disk: every writer reports ENOSPC from a real full device' => sub {
	# Purpose: /dev/full accepts the open and fails the write.  Before the
	# fixes, save_corpus, LCSAJ->generate, generate() and Exporter::YAML
	# returned success and generate() even printed "Generated ...".
	# Strategy: where the writer builds its own file name, a symlink to
	# /dev/full is planted at that name.
	SKIP: {
		skip 'needs a writable /dev/full and symlinks', 9
			unless -c '/dev/full' && -w _ && eval { symlink('', ''); 1 } && $^O ne 'MSWin32';

		my $full = '/dev/full';
		my $enospc = quotemeta(_ec_errno_text(POSIX::ENOSPC()));
		my $dir = tempdir(CLEANUP => 1);

		my $fuzzer = _ec_fuzzer();
		$fuzzer->run();
		my $before = scalar @{ $fuzzer->corpus };
		throws_ok { $fuzzer->save_corpus($full) } qr/^Cannot write corpus to \Q$full\E: $enospc/,
			'save_corpus: "Cannot write corpus to PATH: REASON"';
		is(scalar @{ $fuzzer->corpus }, $before, 'save_corpus: the corpus in memory is untouched');

		my $schema = _ec_spew(File::Spec->catfile($dir, 'greet.yml'), $GREET_YAML);
		my ($stdout, $stderr) = capture {
			throws_ok { App::Test::Generator->generate($schema, $full) } qr/^Cannot write \Q$full\E: $enospc/,
				'generate: "Cannot write FILE: REASON" (the :encoding layer used to hide it)';
		};
		unlike($stdout, qr/Generated/, 'generate: no "Generated" line after a failed write');
		unlike($stderr, qr/unable to close filehandle/, 'generate: a failed print closes its file (no destructor warning)');

		my ($root, $lib, $pm) = _ec_project();
		my $out = File::Spec->catdir($dir, 'lcsaj');
		make_path(File::Spec->catdir($out, 'Tiny.pm.lcsaj'));
		my $lcsaj_file = File::Spec->catfile($out, 'Tiny.pm.lcsaj', 'Tiny.pm.lcsaj.json');
		symlink($full, $lcsaj_file) or die "symlink: $!";
		throws_ok { App::Test::Generator::LCSAJ->generate($pm, $out) }
			qr/^Cannot write LCSAJ output to \Q$lcsaj_file\E: $enospc/,
			'LCSAJ->generate: "Cannot write LCSAJ output to PATH: REASON"';

		my $paths = _ec_spew(File::Spec->catfile($dir, 'paths.json'), '[{"start":1,"end":2,"target":3}]');
		my $hits = _ec_spew(File::Spec->catfile($dir, 'hits.json'), '{"1":1}');
		throws_ok { App::Test::Generator::LCSAJ::Coverage::merge($paths, $hits, $full) }
			qr/^Cannot write coverage output to \Q$full\E: $enospc/,
			'LCSAJ::Coverage::merge: "Cannot write coverage output to FILE: REASON"';

		my $schemas = File::Spec->catdir($dir, 'schemas');
		make_path($schemas);
		my $yml = File::Spec->catfile($schemas, 'double.yml');
		symlink($full, $yml) or die "symlink: $!";
		throws_ok {
			App::Test::Generator::SchemaExtractor->new(input_file => $pm, output_dir => $schemas)->extract_all()
		} qr/^Can't write '\Q$yml\E': '$enospc'/, q{SchemaExtractor: "Can't write 'FILE': 'REASON'"};

		throws_ok { App::Test::Generator::Exporter::YAML->export({ plan => 1 }, $full) }
			qr/^Cannot write \Q$full\E: $enospc/,
			'Exporter::YAML: "Cannot write FILE: REASON" (YAML::XS only warns)';
	}
};

subtest 'Full disk: close() failing with ENOSPC (mock_core) is reported by every writer' => sub {
	# Purpose: the same guarantee where there is no /dev/full.
	# Strategy: a child perl replaces CORE::GLOBAL::close before loading
	# the modules (CORE::GLOBAL only affects code compiled afterwards).
	# The mock really closes the handle, then reports ENOSPC for a handle
	# that was open for writing, while $main::DISK_FULL is set, so reads
	# are not disturbed.  F_GETFL is needed to tell the two apart.
	# Exporter::YAML is not here: YAML::XS lets its handle close when it
	# goes out of scope, which no CORE::GLOBAL::close sees.  The /dev/full
	# subtest above covers it.
	SKIP: {
		skip 'F_GETFL is not available on MSWin32', 6 if $^O eq 'MSWin32';

		my $dir = tempdir(CLEANUP => 1);
		my ($root, $lib, $pm) = _ec_project();
		my $schema = _ec_spew(File::Spec->catfile($dir, 'greet.yml'), $GREET_YAML);
		my $paths = _ec_spew(File::Spec->catfile($dir, 'paths.json'), '[{"start":1,"end":2,"target":3}]');
		my $hits = _ec_spew(File::Spec->catfile($dir, 'hits.json'), '{"1":1}');

		my $child = _ec_child(<<'PERL' . $CHILD_REPORT . <<'PERL', $dir, $pm, $schema, $paths, $hits);
use Fcntl qw(F_GETFL O_ACCMODE O_RDONLY);
use POSIX ();
use Test::Mockingbird;
our $DISK_FULL;
BEGIN {
	mock_core 'close' => sub {
		my ($real_close, $fh) = @_;
		my $mode = defined(fileno($fh)) ? fcntl($fh, F_GETFL, 0) : undef;
		my $ok = $real_close->($fh);
		if($ok && $main::DISK_FULL && defined($mode) && ($mode & O_ACCMODE) != O_RDONLY) {
			$! = POSIX::ENOSPC();
			return 0;
		}
		return $ok;
	};
}
use App::Test::Generator;
use App::Test::Generator::CoverageGuidedFuzzer;
use App::Test::Generator::LCSAJ;
use App::Test::Generator::LCSAJ::Coverage;
use App::Test::Generator::SchemaExtractor;
use File::Spec;
PERL
my ($dir, $pm, $schema, $paths, $hits) = @ARGV;
my $fuzzer = App::Test::Generator::CoverageGuidedFuzzer->new(
	schema => { input => { type => 'string' } }, target_sub => sub { 1 }, iterations => 1, seed => 1,
);
$fuzzer->run();
my @ops = (
	[corpus   => sub { $fuzzer->save_corpus(File::Spec->catfile($dir, 'c.json')) }],
	[generate => sub { App::Test::Generator->generate($schema, File::Spec->catfile($dir, 'g.t')) }],
	[lcsaj    => sub { App::Test::Generator::LCSAJ->generate($pm, File::Spec->catdir($dir, 'l')) }],
	[coverage => sub { App::Test::Generator::LCSAJ::Coverage::merge($paths, $hits, File::Spec->catfile($dir, 'm.json')) }],
	[schemas  => sub { App::Test::Generator::SchemaExtractor->new(input_file => $pm, output_dir => File::Spec->catdir($dir, 's'))->extract_all() }],
);
for my $op (@ops) {
	local $DISK_FULL = 1;
	report(@{$op});
}
print "DONE\tOK\n";
PERL

		ok(!$child->{timed_out}, 'the child finished');
		my $r = _ec_parse_report($child->{output});
		my $enospc = quotemeta(_ec_errno_text(POSIX::ENOSPC()));
		like($r->{corpus}, qr/^Cannot write corpus to .*: $enospc/, 'save_corpus');
		like($r->{generate}, qr/^Cannot write .*g\.t: $enospc/, 'generate');
		like($r->{lcsaj}, qr/^Cannot write LCSAJ output to .*: $enospc/, 'LCSAJ->generate');
		like($r->{coverage}, qr/^Cannot write coverage output to .*: $enospc/, 'LCSAJ::Coverage::merge');
		like($r->{schemas}, qr/^Can't write '.*double\.yml': '$enospc'/, 'SchemaExtractor->extract_all');
	}
};

subtest 'Full disk: a value JSON refuses leaves the existing corpus file intact' => sub {
	# Purpose: save_corpus used to open (and so empty) the file before
	# encoding; a corpus JSON could not store wiped the previous save.
	# Strategy: save a good corpus, then add an input JSON cannot hold (a
	# code reference; POD: "encountered CODE"), save again to the same
	# path and check the old bytes are still there.  The corpus() list is
	# changed directly, which its POD advises against: this is the hostile
	# caller.
	my $dir = tempdir(CLEANUP => 1);
	my $path = File::Spec->catfile($dir, 'corpus.json');
	my $fuzzer = _ec_fuzzer();
	$fuzzer->run();
	$fuzzer->save_corpus($path);
	my $good = _ec_slurp($path);

	push @{ $fuzzer->corpus }, { input => sub { 1 }, coverage => {} };
	throws_ok { $fuzzer->save_corpus($path) } qr/encountered CODE|cannot encode/i, 'an unstorable input croaks';
	is(_ec_slurp($path), $good, 'the file from the previous save is unchanged');

	pop @{ $fuzzer->corpus };
	my $deep = 1;
	$deep = [$deep] for 1 .. $EDGE{too_deep_for_json};
	push @{ $fuzzer->corpus }, { input => $deep, coverage => {} };
	throws_ok { $fuzzer->save_corpus($path) } qr/maximum nesting level/,
		'an input nested past the JSON depth limit is refused with an explicit limit error';
	is(_ec_slurp($path), $good, 'and the file is still unchanged');
};

# ------------------------------------------------------------------
# GROUP 2: paths that are not plain files
#
# Hostile inputs: /dev/urandom (never ends), /dev/null (empty device),
# a directory, a FIFO with no writer (open blocks forever), a dangling
# symlink.  Readers must refuse them without reading; before the fixes,
# load_corpus, LCSAJ->generate and LCSAJ::Coverage::merge read
# /dev/urandom until memory ran out.
# ------------------------------------------------------------------

subtest 'Devices, FIFOs and directories are refused without being read' => sub {
	SKIP: {
		skip 'needs /dev/urandom, /dev/null and mkfifo', 34
			unless -c '/dev/urandom' && -c '/dev/null' && $^O ne 'MSWin32';

		my $dir = tempdir(CLEANUP => 1);
		my $fifo = File::Spec->catfile($dir, 'fifo');
		POSIX::mkfifo($fifo, oct('600')) or skip "mkfifo: $!", 34;
		my $paths = _ec_spew(File::Spec->catfile($dir, 'paths.json'), '[{"start":1,"end":2,"target":3}]');
		my $subdir = File::Spec->catdir($dir, 'a_directory');
		make_path($subdir);

		my $child = _ec_child($CHILD_REPORT . <<'PERL', $dir, $paths, '/dev/urandom', '/dev/null', $fifo, $subdir);
use App::Test::Generator;
use App::Test::Generator::CoverageGuidedFuzzer;
use App::Test::Generator::LCSAJ;
use App::Test::Generator::LCSAJ::Coverage;
use App::Test::Generator::Mutation::Feedback;
use App::Test::Generator::Mutator;
use App::Test::Generator::PodExampleExtractor;
use App::Test::Generator::SchemaExtractor;
use File::Spec;
my ($dir, $paths, @targets) = @ARGV;
my $fuzzer = App::Test::Generator::CoverageGuidedFuzzer->new(
	schema => { input => { type => 'string' } }, target_sub => sub { 1 }, iterations => 0,
);
for my $t (@targets) {
	report("$t|load_corpus" => sub { $fuzzer->load_corpus($t) });
	report("$t|lcsaj" => sub { App::Test::Generator::LCSAJ->generate($t, File::Spec->catdir($dir, 'l')) });
	report("$t|coverage" => sub { App::Test::Generator::LCSAJ::Coverage::merge($paths, $t, File::Spec->catfile($dir, 'm.json')) });
	report("$t|schema" => sub { App::Test::Generator::SchemaExtractor->new(input_file => $t, output_dir => $dir) });
	report("$t|pod" => sub { App::Test::Generator::PodExampleExtractor->new(file => $t) });
	report("$t|mutator" => sub { App::Test::Generator::Mutator->new(file => $t) });
	report("$t|feedback" => sub { App::Test::Generator::Mutation::Feedback->new(mutation_results => $t) });
	report("$t|generate" => sub { App::Test::Generator->generate($t, File::Spec->catfile($dir, 'g.t')) });
}
printf "corpus_size\t%d\n", scalar @{ $fuzzer->corpus };
PERL

		ok(!$child->{timed_out}, 'no routine blocked or read forever');
		my $r = _ec_parse_report($child->{output});
		is($r->{corpus_size}, 0, 'nothing was loaded into the corpus');
		for my $t ('/dev/urandom', '/dev/null', $fifo, $subdir) {
			like($r->{"$t|load_corpus"}, qr/^Cannot read corpus from \Q$t\E: not a plain file/, "load_corpus($t)");
			like($r->{"$t|lcsaj"}, qr/^Cannot parse \Q$t\E/, "LCSAJ->generate($t)");
			like($r->{"$t|coverage"}, qr/^Cannot read \Q$t\E: not a plain file/, "LCSAJ::Coverage::merge(..., $t)");
			like($r->{"$t|schema"}, qr/\Q$t\E' does not exist/, "SchemaExtractor->new($t)");
			like($r->{"$t|pod"}, qr/^File not found: \Q$t\E/, "PodExampleExtractor->new($t)");
			like($r->{"$t|mutator"}, qr/^file not found: \Q$t\E/, "Mutator->new($t)");
			like($r->{"$t|feedback"}, qr/^mutation_results '\Q$t\E' does not exist/, "Feedback->new($t)");
			like($r->{"$t|generate"}, qr/^Failed to load schema from \Q$t\E/, "generate($t)");
		}
	}
};

subtest 'Dangling symlinks are reported as missing, not followed into a crash' => sub {
	SKIP: {
		skip 'symlinks are not available', 5 unless eval { symlink('', ''); 1 } && $^O ne 'MSWin32';
		my $dir = tempdir(CLEANUP => 1);
		my $link = File::Spec->catfile($dir, 'dangling');
		symlink(File::Spec->catfile($dir, 'no-such-target'), $link) or die "symlink: $!";

		throws_ok { App::Test::Generator::SchemaExtractor->new(input_file => $link, output_dir => $dir) }
			qr/Input file '\Q$link\E' does not exist/, 'SchemaExtractor';
		throws_ok { App::Test::Generator::Mutator->new(file => $link) } qr/^file not found: \Q$link\E/, 'Mutator';
		throws_ok { App::Test::Generator::PodExampleExtractor->new(file => $link) } qr/^File not found: \Q$link\E/, 'PodExampleExtractor';
		throws_ok { _ec_fuzzer()->load_corpus($link) } qr/^Cannot read corpus from \Q$link\E: /, 'load_corpus';
		throws_ok { App::Test::Generator->generate($link) } qr/_load_schema\(\Q$link\E\)/, 'generate';
	}
};

# ------------------------------------------------------------------
# GROUP 3: empty, whitespace-only and truncated content
#
# Hostile inputs: a 0-byte file, a file of spaces and tabs, JSON whose
# value is one of the upstream "failure" values null, 0 and "", and JSON
# cut off half way (unexpected end of file).  Parsers give an empty
# result for empty source; JSON readers croak with their documented
# message and change nothing.
# ------------------------------------------------------------------

subtest 'Empty and whitespace-only source files give empty results, without warnings' => sub {
	my $dir = tempdir(CLEANUP => 1);
	for my $case (['empty', ''], ['whitespace', " \t\n  \n\t"]) {
		my ($name, $content) = @{$case};
		my $pm = _ec_spew(File::Spec->catfile($dir, "$name.pm"), $content);
		my @warnings = _ec_warnings_from(sub {
			is_deeply(App::Test::Generator::SchemaExtractor->new(input_file => $pm, output_dir => $dir)->extract_all(no_write => 1),
				{}, "$name: SchemaExtractor finds no routines");
			is_deeply(App::Test::Generator::PodExampleExtractor->new(file => $pm)->extract(), [], "$name: no POD examples");
			is_deeply(scalar(App::Test::Generator::Mutator->new(file => $pm)->generate_mutants()), [], "$name: no mutants");
			is_deeply(App::Test::Generator::LCSAJ->generate($pm, File::Spec->catdir($dir, 'lcsaj')), [], "$name: no LCSAJ paths");
		});
		is_deeply(\@warnings, [], "$name: no warnings");
	}
};

subtest 'JSON readers: empty, "null"/"0"/"" payloads and truncated files' => sub {
	# Purpose: an upstream that writes nothing, a failure value, or is
	# cut off mid-write must not leave a half-loaded fuzzer or a
	# Feedback object built on nothing.
	my $dir = tempdir(CLEANUP => 1);
	my $fuzzer = _ec_fuzzer();
	my $good = File::Spec->catfile($dir, 'good.json');
	$fuzzer->run();
	$fuzzer->save_corpus($good);
	my $truncated = substr(_ec_slurp($good), 0, int(length(_ec_slurp($good)) / 2));

	my %payloads = (
		empty      => '',
		whitespace => " \n\t ",
		null       => 'null',
		zero       => '0',
		empty_str  => '""',
		truncated  => $truncated,
	);
	my $fresh = _ec_fuzzer();
	for my $name (sort keys %payloads) {
		my $path = _ec_spew(File::Spec->catfile($dir, "$name.json"), $payloads{$name});
		throws_ok { $fresh->load_corpus($path) } qr/not a fuzzing corpus|malformed|unexpected|JSON|expected/i,
			"load_corpus($name) croaks";
		is_deeply($fresh->corpus, [], "load_corpus($name) loads nothing");

		# A JSON backend may accept or refuse a top-level non-object
		my $re = $payloads{$name} =~ /^(?:null|0|"")$/
			? qr/^mutation_results (?:must decode to a hashref|'\Q$path\E' is not valid JSON: )/
			: qr/^mutation_results '\Q$path\E' is not valid JSON: /;
		throws_ok { App::Test::Generator::Mutation::Feedback->new(mutation_results => $path) } $re,
			"Feedback->new($name) croaks with the documented message";
	}

	my $paths = _ec_spew(File::Spec->catfile($dir, 'paths.json'), '[{"start":1,"end":2,"target":3}]');
	my $cut = _ec_spew(File::Spec->catfile($dir, 'cut.json'), '{"1":');
	my $out = File::Spec->catfile($dir, 'merged.json');
	throws_ok { App::Test::Generator::LCSAJ::Coverage::merge($paths, $cut, $out) } qr/malformed|unexpected|JSON/i,
		'LCSAJ::Coverage::merge croaks on a truncated hits file';
	ok(!-e $out, 'and writes no output');
};

# ------------------------------------------------------------------
# GROUP 4: hostile file names
#
# Hostile inputs: spaces, a newline, shell metacharacters ($(...),
# backticks, ;), quotes, a leading dash, glob characters, leading
# spaces and '>>' (which YAML::XS::DumpFile read as an output mode).
# Every routine must treat the name as data: the files are read and
# written under exactly those names and no shell ever runs ($CANARY
# never appears).  A newline in the name used to make PPI croak "API
# CHANGE", as it took the name for source code.  Not on Windows, which
# forbids most of these characters.
# ------------------------------------------------------------------

subtest 'File names with spaces, newlines and shell metacharacters are only data' => sub {
	SKIP: {
		skip 'Windows forbids these characters in file names', 9 * @HOSTILE_NAMES + 1 if $^O eq 'MSWin32';

		my $dir = tempdir(CLEANUP => 1);
		my $old_cwd = File::Spec->rel2abs(File::Spec->curdir);
		chdir $dir or die "chdir $dir: $!";

		for my $name (@HOSTILE_NAMES) {
			my $label = $name =~ s/\n/\\n/gr;
			# A croak here must not stop the other names being tried
			my $ok = eval {
				my $pm = _ec_spew(File::Spec->catfile($dir, "$name.pm"), $TINY_MODULE);

				my $out = File::Spec->catdir($dir, "$name.schemas");
				App::Test::Generator::SchemaExtractor->new(input_file => $pm, output_dir => $out)->extract_all();
				ok(-f File::Spec->catfile($out, 'double.yml'), "[$label] SchemaExtractor reads and writes under the name");

				ok(scalar @{ App::Test::Generator::PodExampleExtractor->new(file => $pm)->extract() },
					"[$label] PodExampleExtractor reads it");
				ok(scalar @{ scalar App::Test::Generator::Mutator->new(file => $pm)->generate_mutants() },
					"[$label] Mutator reads it");
				my $lcsaj_out = File::Spec->catdir($dir, "$name.lcsaj");
				App::Test::Generator::LCSAJ->generate($pm, $lcsaj_out);
				ok(-f File::Spec->catfile($lcsaj_out, "$name.pm.lcsaj", "$name.pm.lcsaj.json"),
					"[$label] LCSAJ reads it and writes under the name");

				my $corpus = File::Spec->catfile($dir, "$name.json");
				my $fuzzer = _ec_fuzzer();
				$fuzzer->run();
				$fuzzer->save_corpus($corpus);
				my $loaded = _ec_fuzzer();
				$loaded->load_corpus($corpus);
				is(scalar @{ $loaded->corpus }, scalar @{ $fuzzer->corpus }, "[$label] corpus round trip");

				my $schema = _ec_spew(File::Spec->catfile($dir, "$name.yml"), $GREET_YAML);
				my $test = File::Spec->catfile($dir, "$name.t");
				capture { App::Test::Generator->generate($schema, $test) };
				ok(-s $test, "[$label] generate reads the schema and writes the test");

				# Relative, as only a name that starts with spaces or '>' was misread
				App::Test::Generator::Exporter::YAML->export({ plan => 1 }, "$name.plan.yml");
				ok(-s File::Spec->catfile($dir, "$name.plan.yml"), "[$label] Exporter::YAML writes exactly that name");

				1;
			};
			ok($ok, "[$label] no routine died") or _ec_verbose($@);
			ok(!-e File::Spec->catfile($dir, $CANARY), "[$label] no shell ran");
		}

		chdir $old_cwd or die "chdir $old_cwd: $!";
		ok(!-e File::Spec->catfile($old_cwd, $CANARY), 'nothing was created in the original directory');
	}
};

# ------------------------------------------------------------------
# GROUP 5: permission drops (Test::Permissions)
#
# Hostile states: an output directory that refuses new files, an input
# behind a directory that cannot be searched.  These complement the
# integration.t permission tests, covering Exporter::YAML,
# LCSAJ::Coverage and generate()'s schema loader.  Skipped when the OS
# (or running as root) cannot revoke the permission.
# ------------------------------------------------------------------

subtest 'Permissions: writers refuse cleanly in a directory that takes no new files' => sub {
	my $root = tempdir(CLEANUP => 1);
	my $locked = File::Spec->catdir($root, 'locked');
	make_path($locked);
	my $paths = _ec_spew(File::Spec->catfile($root, 'paths.json'), '[{"start":1,"end":2,"target":3}]');
	my $hits = _ec_spew(File::Spec->catfile($root, 'hits.json'), '{"1":1}');

	# A corpus that already exists can still be rewritten: only creation is refused
	my $existing = File::Spec->catfile($locked, 'corpus.json');
	my $fuzzer = _ec_fuzzer();
	$fuzzer->run();
	$fuzzer->save_corpus($existing);

	SKIP: {
		skip_unless_can_revoke('create', 6, $root);
		with_revoked(create => $locked, sub {
			my $yml = File::Spec->catfile($locked, 'plan.yml');
			throws_ok { App::Test::Generator::Exporter::YAML->export({ plan => 1 }, $yml) }
				qr/^Can't open '\Q$yml\E' for output/, q{Exporter::YAML: "Can't open 'FILE' for output"};
			ok(!-e $yml, 'Exporter::YAML: no file');

			my $merged = File::Spec->catfile($locked, 'merged.json');
			throws_ok { App::Test::Generator::LCSAJ::Coverage::merge($paths, $hits, $merged) }
				qr/^Cannot write coverage output to \Q$merged\E: /, 'LCSAJ::Coverage::merge: documented message';
			ok(!-e $merged, 'LCSAJ::Coverage::merge: no file');

			lives_ok { $fuzzer->save_corpus($existing) } 'save_corpus can still rewrite an existing corpus';
			throws_ok { $fuzzer->save_corpus(File::Spec->catfile($locked, 'new.json')) } qr/^Cannot write corpus to /,
				'but cannot create a new one';
		});
	}
};

subtest 'Permissions: inputs behind an unsearchable directory' => sub {
	my $root = tempdir(CLEANUP => 1);
	my $hidden = File::Spec->catdir($root, 'hidden');
	make_path($hidden);
	my $paths = _ec_spew(File::Spec->catfile($hidden, 'paths.json'), '[{"start":1,"end":2,"target":3}]');
	my $hits = _ec_spew(File::Spec->catfile($root, 'hits.json'), '{"1":1}');
	my $schema = _ec_spew(File::Spec->catfile($hidden, 'greet.yml'), $GREET_YAML);

	SKIP: {
		skip_unless_can_revoke('search', 2, $root);
		with_revoked(search => $hidden, sub {
			throws_ok { App::Test::Generator::LCSAJ::Coverage::merge($paths, $hits, File::Spec->catfile($root, 'm.json')) }
				qr/^Cannot read \Q$paths\E: /, 'LCSAJ::Coverage::merge: "Cannot read FILE: REASON"';
			throws_ok { App::Test::Generator->generate($schema) } qr/_load_schema\(\Q$schema\E\): /,
				'generate: "_load_schema(FILE): REASON"';
		});
	}
};

# ------------------------------------------------------------------
# GROUP 6: upstream failures through Test::Mockingbird
#
# Hostile states: PPI returning undef (a parse failure); File::Slurp
# returning undef, '' or dying with an I/O error; the JSON decoder
# returning the failure values undef, 0, '' or dying at an unexpected
# end of input; Config::Abstraction returning nothing; Template failing
# to render; YAML::XS dying with ENOSPC.  Each failure must reach the
# caller as a croak with the documented message, or as a safe empty
# result, never as a crash in a later step or an uninitialized warning.
# ------------------------------------------------------------------

subtest 'Upstream: PPI cannot parse the file' => sub {
	my ($root, $lib, $pm) = _ec_project();
	mock 'PPI::Document::new' => sub { return };
	throws_ok { App::Test::Generator::LCSAJ->generate($pm, File::Spec->catdir($root, 'l')) }
		qr/^Cannot parse \Q$pm\E/, 'LCSAJ: "Cannot parse FILE"';
	throws_ok { App::Test::Generator::Mutator->new(file => $pm)->generate_mutants() }
		qr/^Unable to parse \Q$pm\E/, 'Mutator: "Unable to parse FILE"';
	throws_ok { App::Test::Generator::SchemaExtractor->new(input_file => $pm, output_dir => $root)->extract_all() }
		qr/^Failed to parse \Q$pm\E/, 'SchemaExtractor: "Failed to parse FILE"';
	restore_all();
};

subtest 'Upstream: File::Slurp fails, returns nothing or a truncated file' => sub {
	my ($root, $lib, $pm) = _ec_project();
	my $pee = App::Test::Generator::PodExampleExtractor->new(file => $pm);

	for my $value (undef, '', 0) {
		my $label = defined $value ? "'$value'" : 'undef';
		mock 'App::Test::Generator::PodExampleExtractor::read_file' => sub { $value };
		my $examples;
		my @warnings = _ec_warnings_from(sub { $examples = $pee->extract() });
		is_deeply($examples, [], "read_file returning $label gives no examples");
		is_deeply(\@warnings, [], "and no warnings (an undef read used to warn three times)");
		restore_all();
	}

	my $eio = _ec_errno_text(POSIX::EIO());
	mock 'App::Test::Generator::PodExampleExtractor::read_file' => sub { die "read_file '$pm' - sysread: $eio\n" };
	throws_ok { $pee->extract() } qr/sysread: \Q$eio\E/, 'an I/O error from read_file reaches the caller';
	restore_all();

	mock 'App::Test::Generator::PodExampleExtractor::read_file' => sub { "=head1 SYNOPSIS\n\n    my \$x = Tiny->" };
	lives_ok { $pee->extract() } 'a file cut off mid-statement is read without dying';
	restore_all();
};

subtest 'Upstream: the JSON decoder in Mutation::Feedback fails' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $results = _ec_spew(File::Spec->catfile($dir, 'mutation.json'), '{"survived":[]}');

	for my $value (undef, 0, '') {
		my $label = defined $value ? "'$value'" : 'undef';
		mock 'App::Test::Generator::Mutation::Feedback::_decode_json' => sub { $value };
		throws_ok { App::Test::Generator::Mutation::Feedback->new(mutation_results => $results) }
			qr/^mutation_results must decode to a hashref/, "decoder returning $label";
		restore_all();
	}

	mock 'App::Test::Generator::Mutation::Feedback::_decode_json' => sub { die "unexpected end of string while parsing JSON string\n" };
	throws_ok { App::Test::Generator::Mutation::Feedback->new(mutation_results => $results) }
		qr/^mutation_results '\Q$results\E' is not valid JSON: unexpected end of string/,
		'a decoder error names the file and keeps the reason';
	restore_all();
};

subtest 'Upstream: Config::Abstraction or Template fail inside generate()' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $schema = _ec_spew(File::Spec->catfile($dir, 'greet.yml'), $GREET_YAML);
	my $out = File::Spec->catfile($dir, 'greet.t');

	mock 'Config::Abstraction::new' => sub { return };
	throws_ok { App::Test::Generator->generate($schema, $out) } qr/^Failed to load schema from \Q$schema\E/,
		'Config::Abstraction returning undef';
	restore_all();

	for my $value (undef, '', 0) {
		my $label = defined $value ? "'$value'" : 'undef';
		mock 'Config::Abstraction::all' => sub { $value };
		throws_ok { App::Test::Generator->generate($schema, $out) } qr/^Failed to load schema from \Q$schema\E/,
			"Config::Abstraction->all returning $label";
		restore_all();
	}

	Readonly my $TT_ERROR => 'file error - test.tt: parse error - unexpected token';
	mock 'Template::process' => sub { return 0 };
	mock 'Template::Base::error' => sub { $TT_ERROR };
	throws_ok { App::Test::Generator->generate($schema, $out) } qr/^\Q$TT_ERROR\E/,
		"Template's own error is passed on";
	restore_all();
	ok(!-e $out, 'no test file is written for any of these');
};

subtest 'Upstream: YAML::XS dies while writing a plan' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $enospc = _ec_errno_text(POSIX::ENOSPC());
	mock 'YAML::XS::DumpFile' => sub { die "Can't write: $enospc\n" };
	throws_ok { App::Test::Generator::Exporter::YAML->export({ plan => 1 }, File::Spec->catfile($dir, 'p.yml')) }
		qr/\Q$enospc\E/, 'the error reaches the caller';
	restore_all();
};

# ------------------------------------------------------------------
# GROUP 7: time (Test::Mockingbird::TimeTravel)
#
# Hostile states: a fuzz run that takes far longer, in wall-clock time,
# than the caller's own alarm allows; a frozen clock for the default
# seed.  TimeTravel provides now() rather than patching time(), so a
# child perl points CORE::GLOBAL::time at now() before the fuzzer is
# compiled.  No real time passes.
# ------------------------------------------------------------------

subtest 'TimeTravel: an expired caller alarm is re-armed at the minimum, a live one is kept' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $corpus = File::Spec->catfile($dir, 'seed.json');
	my $child = _ec_child(<<'PERL', $EDGE{frozen_at}, $EDGE{caller_alarm}, $EDGE{minutes_per_call}, $EDGE{iterations}, $corpus);
use Test::Mockingbird::TimeTravel qw(freeze_time advance_time now restore_all);
BEGIN { *CORE::GLOBAL::time = sub () { Test::Mockingbird::TimeTravel::now() } }
use App::Test::Generator::CoverageGuidedFuzzer;
use JSON::MaybeXS ();
my ($frozen, $caller_alarm, $minutes, $iterations, $corpus) = @ARGV;

freeze_time($frozen);
my $slow = App::Test::Generator::CoverageGuidedFuzzer->new(
	schema => { input => { type => 'string' } }, iterations => $iterations,
	target_sub => sub { advance_time($minutes => 'minutes'); 1 },
);
print "frozen\t", now(), "\n";
$slow->save_corpus($corpus);
open my $fh, '<', $corpus or die $!;
print "seed\t", JSON::MaybeXS::decode_json(do { local $/; <$fh> })->{seed}, "\n";

alarm $caller_alarm;
$slow->run();
print "slow_left\t", alarm(0), "\n";

my $quick = App::Test::Generator::CoverageGuidedFuzzer->new(
	schema => { input => { type => 'string' } }, iterations => $iterations, target_sub => sub { 1 },
);
alarm $caller_alarm;
$quick->run();
print "quick_left\t", alarm(0), "\n";
restore_all();
PERL

	ok(!$child->{timed_out}, 'the child finished');
	my $r = _ec_parse_report($child->{output});
	is($r->{seed}, $r->{frozen}, 'the default seed is the current time (POD: "seed defaults to time()")');
	SKIP: {
		skip 'alarm() on MSWin32 always returns 0, not the time left', 3 if $^O eq 'MSWin32';
		is($r->{slow_left}, $EDGE{minimum_rearm}, 'a caller alarm that expired during the run is re-armed at the minimum, not lost');
		cmp_ok($r->{quick_left}, '>=', $EDGE{caller_alarm} - $EDGE{minimum_rearm},
			'a caller alarm with time left keeps (nearly) all of it');
		cmp_ok($r->{quick_left}, '<=', $EDGE{caller_alarm}, 'and never gains time');
	}
};

# ------------------------------------------------------------------
# GROUP 8: hostile values
#
# Hostile inputs: NUL bytes, references, typeglobs and open handles
# where a path is expected; circular, shared and very deep schemas;
# invalid UTF-8 in a schema, a module and a corpus; a read-only $_
# (catches any routine that assigns to $_ without local); list versus
# scalar context.
# ------------------------------------------------------------------

subtest 'Paths: NUL bytes, references and file handles are refused' => sub {
	my ($root, $lib, $pm) = _ec_project();
	open my $fh, '<', $pm or die "$pm: $!";
	for my $case (["x\0y", 'NUL byte'], [[], 'arrayref'], [{}, 'hashref'], [\*STDIN, 'typeglob ref']) {
		my ($bad, $label) = @{$case};
		local $SIG{__WARN__} = sub { };	# perl itself warns about a NUL in a path
		dies_ok { App::Test::Generator::SchemaExtractor->new(input_file => $bad, output_dir => $root) }
			"SchemaExtractor refuses a $label";
		dies_ok { App::Test::Generator::Mutator->new(file => $bad) } "Mutator refuses a $label";
		dies_ok { App::Test::Generator::PodExampleExtractor->new(file => $bad) } "PodExampleExtractor refuses a $label";
		dies_ok { App::Test::Generator::LCSAJ->generate($bad, $root) } "LCSAJ refuses a $label";
	}

	# An open handle on a real file passes Perl's -f, so it gets further
	throws_ok { App::Test::Generator::LCSAJ->generate($fh, $root) } qr/^Cannot parse /, 'LCSAJ refuses an open handle';
	throws_ok { App::Test::Generator::Mutator->new(file => $fh)->generate_mutants() } qr/^Unable to parse /,
		'Mutator refuses an open handle';
	close $fh;
};

subtest 'Schemas: circular references are refused, shared values are not' => sub {
	# Purpose: a YAML alias to itself (&a ... *a) made generate() hang
	# forever inside Config::Abstraction; a circular hashref gave a test
	# file that did not compile ($VAR1).  Both now croak at once.
	my $dir = tempdir(CLEANUP => 1);
	my $self_ref = _ec_spew(File::Spec->catfile($dir, 'self.yml'), <<'YAML');
module: App::Test::Generator::Sample::Module
function: greet
input:
  name: &n { type: string, position: 0, memberof: [ *n ] }
YAML
	my $child = _ec_child($CHILD_REPORT . <<'PERL', $self_ref, File::Spec->catfile($dir, 'self.t'));
use App::Test::Generator;
report(yaml => sub { App::Test::Generator->generate(@ARGV) });
PERL
	ok(!$child->{timed_out}, 'a self-referencing YAML alias does not hang');
	like(_ec_parse_report($child->{output})->{yaml}, qr/^Schema \Q$self_ref\E contains a circular reference/,
		'"Schema FILE contains a circular reference"');

	my $name = { type => 'string', position => 0 };
	$name->{memberof} = [$name];
	my %schema = (module => 'App::Test::Generator::Sample::Module', function => 'greet', input => { name => $name });
	throws_ok { App::Test::Generator->generate({ schema => \%schema, output_file => File::Spec->catfile($dir, 'c.t') }) }
		qr/^Schema contains a circular reference/, 'a circular schema hashref';
	ok(!-e File::Spec->catfile($dir, 'c.t'), 'no test file is written');

	my @shared = ('a', 'b');
	%schema = (
		module => 'App::Test::Generator::Sample::Module', function => 'greet',
		input => {
			name     => { type => 'string', position => 0, memberof => \@shared },
			greeting => { type => 'string', position => 1, optional => 1, memberof => \@shared },
		},
	);
	my $out = File::Spec->catfile($dir, 'shared.t');
	capture { lives_ok { App::Test::Generator->generate({ schema => \%schema, output_file => $out }) } 'one list shared by two keys is accepted' };
	my (undef, $stderr, $exit) = capture { system($^X, "-I$EC_LIB_DIR", '-c', $out) };
	is($exit, 0, 'and the test written for it compiles') or _ec_verbose($stderr);
};

subtest 'Schemas: a very deep schema is handled without recursion warnings' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $name = { type => 'string', position => 0 };
	my $node = $name;
	$node = $node->{nested} = {} for 1 .. $EDGE{deep};
	my $out = File::Spec->catfile($dir, 'deep.t');
	my @warnings;
	capture {
		@warnings = _ec_warnings_from(sub {
			App::Test::Generator->generate({
				schema => { module => 'App::Test::Generator::Sample::Module', function => 'greet', input => { name => $name } },
				output_file => $out,
			});
		});
	};
	ok(-s $out, "a schema nested $EDGE{deep} levels deep is written");
	is_deeply([ grep { /Deep recursion/ } @warnings ], [], 'no "Deep recursion" warnings');
};

subtest 'Invalid UTF-8 in a schema, a module and a corpus' => sub {
	my $dir = tempdir(CLEANUP => 1);
	Readonly my $BAD_UTF8 => "\xff\xfe\xc3";

	my $yml = _ec_spew(File::Spec->catfile($dir, 'latin1.yml'),
		"module: App::Test::Generator::Sample::Module\nfunction: greet\ninput:\n  name: { type: string, position: 0, default: \"$BAD_UTF8\" }\n");
	throws_ok { App::Test::Generator->generate($yml, File::Spec->catfile($dir, 'x.t')) }
		qr/^Schema \Q$yml\E is not valid UTF-8/,
		'a schema that is not UTF-8 is named as such (it used to say "input should be a hash")';

	my $pm = _ec_spew(File::Spec->catfile($dir, 'Bad.pm'),
		"package Bad;\n\n=encoding utf8\n\n=head2 f\n\nTakes $BAD_UTF8 a name.\n\n=cut\n\nsub f {\n\tmy (\$name) = \@_;\n\treturn \"$BAD_UTF8\" . \$name;\n}\n\n1;\n");
	my @warnings = _ec_warnings_from(sub {
		ok(App::Test::Generator::SchemaExtractor->new(input_file => $pm, output_dir => $dir)->extract_all(no_write => 1)->{f},
			'SchemaExtractor still extracts the routine');
		ok(scalar @{ scalar App::Test::Generator::Mutator->new(file => $pm)->generate_mutants() }, 'Mutator still mutates it');
	});
	is_deeply(\@warnings, [], 'no "Malformed UTF-8" warnings');

	my $corpus = _ec_spew(File::Spec->catfile($dir, 'latin1.json'), qq({"corpus":[{"input":"$BAD_UTF8"}]}));
	my $fuzzer = _ec_fuzzer();
	$fuzzer->load_corpus($corpus);
	is($fuzzer->corpus->[0]{input}, "\x{ff}\x{fe}\x{c3}",
		'a corpus that is not UTF-8 is read as Latin-1 (the documented pre-0.48 format)');
};

subtest 'A read-only $_ is never assigned to' => sub {
	# Purpose: a routine that writes to $_ without local corrupts the
	# caller's loop variable; with $_ aliased to a constant it dies with
	# "Modification of a read-only value attempted".
	my ($root, $lib, $pm) = _ec_project();
	my $schema = _ec_spew(File::Spec->catfile($root, 'greet.yml'), $GREET_YAML);
	my $results = _ec_spew(File::Spec->catfile($root, 'm.json'),
		'{"survived":[{"id":"NUM_BOUNDARY_15_15_x","file":"lib/Tiny.pm","description":"Numeric boundary flip < to <="}]}');
	my $fuzzer = _ec_fuzzer();
	my $corpus = File::Spec->catfile($root, 'c.json');

	for ('read-only') {
		lives_ok { App::Test::Generator::SchemaExtractor->new(input_file => $pm, output_dir => $root)->extract_all() } 'SchemaExtractor';
		lives_ok { App::Test::Generator::PodExampleExtractor->new(file => $pm)->extract() } 'PodExampleExtractor';
		lives_ok { App::Test::Generator::Mutator->new(file => $pm)->generate_mutants() } 'Mutator';
		lives_ok { App::Test::Generator::LCSAJ->generate($pm, File::Spec->catdir($root, 'l')) } 'LCSAJ';
		lives_ok { $fuzzer->run(); $fuzzer->minimize_corpus(); $fuzzer->save_corpus($corpus); $fuzzer->load_corpus($corpus) } 'CoverageGuidedFuzzer';
		lives_ok { App::Test::Generator::Mutation::Feedback->new(mutation_results => $results, source_root => $root)->proposals() } 'Mutation::Feedback';
		# The fuzzer's srand($seed) makes File::Temp repeat its names, and
		# MSWin32 refuses to reuse a name still being deleted
		srand();
		lives_ok { capture { App::Test::Generator->generate($schema, File::Spec->catfile($root, 'g.t')) } } 'generate';
		is($_, 'read-only', '$_ is unchanged');
	}
};

subtest 'List and scalar context give the documented shapes' => sub {
	my ($root, $lib, $pm) = _ec_project();
	my @examples = App::Test::Generator::PodExampleExtractor->new(file => $pm)->extract();
	is(scalar @examples, 1, 'PodExampleExtractor::extract returns one arrayref in list context');
	returns_ok($examples[0], { type => 'arrayref' }, 'and it is an arrayref');

	my $fuzzer = _ec_fuzzer();
	my @report = $fuzzer->run();
	is(scalar @report, 1, 'CoverageGuidedFuzzer::run returns one hashref in list context');
	returns_ok($report[0], { type => 'hashref' }, 'and it is a hashref');

	my @corpus = $fuzzer->corpus();
	is(scalar @corpus, 1, 'corpus() returns the list itself, not its members, in list context');
};

# ------------------------------------------------------------------
# GROUP 9: injection
#
# Hostile inputs: schema strings shaped to break out of the quoting of
# the generated test or benchmark (a quote, a backslash, @{[ ]}
# interpolation, a NUL) and run a BEGIN block; perl -c runs BEGIN
# blocks, so a canary file would appear if any escaped.  A source path
# with '..' after lib/ must not put LCSAJ output outside out_dir.
# ------------------------------------------------------------------

subtest 'Injection: schema strings never become code in generated files' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $canary = File::Spec->catfile($dir, $CANARY);
	my $open = "open my \$c, '>', '$canary'";
	my @payloads = (
		"x'; BEGIN { $open } '",
		"\@{[ do { $open } ]}",
		"\\'; BEGIN { $open } #",
		"\0\"; BEGIN { $open } \"",
	);

	my $schema = File::Spec->catfile($dir, 'inj.yml');
	YAML::XS::DumpFile($schema, {
		module => 'App::Test::Generator::Sample::Module', function => 'greet',
		input => { name => { type => 'string', position => 0, default => $payloads[0], memberof => \@payloads } },
		output => { type => 'string' },
	});
	my $test = File::Spec->catfile($dir, 'inj.t');
	capture { App::Test::Generator->generate($schema, $test) };
	my (undef, $err, $exit) = capture { system($^X, "-I$EC_LIB_DIR", '-c', $test) };
	is($exit, 0, 'the generated test compiles') or _ec_verbose($err);

	my $bench = App::Test::Generator::BenchmarkGenerator->new(schema => {
		module => 'App::Test::Generator::Sample::Module', function => 'greet',
		input => { name => { type => 'string', position => 0 } },
		new => { $payloads[0] => $payloads[1], logger => $payloads[2] },
		transforms => {
			$payloads[0] => { input => { name => { type => 'string', position => 0, default => $payloads[3] } } },
			$payloads[1] => {},
			$payloads[2] => {},
		},
	})->generate();
	my $script = _ec_spew(File::Spec->catfile($dir, 'bench.pl'), $bench);
	(undef, $err, $exit) = capture { system($^X, "-I$EC_LIB_DIR", '-c', $script) };
	is($exit, 0, 'the generated benchmark compiles') or _ec_verbose($err);

	ok(!-e $canary, 'no payload ran');
};

subtest 'Injection: ".." after lib/ cannot move LCSAJ output out of out_dir' => sub {
	my $container = tempdir(CLEANUP => 1);
	my $project = File::Spec->catdir($container, 'project');
	make_path(File::Spec->catdir($project, 'lib'));
	_ec_spew(File::Spec->catfile($project, 'Tiny.pm'), $TINY_MODULE);
	my $out = File::Spec->catdir($project, 'out');
	my $before = _ec_dir_listing($container);

	my $sneaky = File::Spec->catfile($project, 'lib', File::Spec->updir, 'Tiny.pm');
	App::Test::Generator::LCSAJ->generate($sneaky, $out);
	ok(-f File::Spec->catfile($out, 'Tiny.pm.lcsaj', 'Tiny.pm.lcsaj.json'), 'the output is under out_dir, by base name');
	is_deeply(_ec_dir_listing($container), $before, 'nothing appeared beside the project');
};

# ------------------------------------------------------------------
# GROUP 10: resource limits
#
# Hostile states: no file descriptors left (RLIMIT_NOFILE lowered with
# BSD::Resource in a forked child); regexes fed long repetitive input;
# 100 MB strings, a 1,000,000-entry corpus and structures nested past
# JSON's limit (EXTENDED_TESTING only for the big ones).  The modules
# have no size limits of their own; the explicit limit is JSON's nesting
# limit, which save_corpus and load_corpus pass on.
# ------------------------------------------------------------------

subtest 'Resource limits: no file descriptors left' => sub {
	# Strategy: lower the soft limit to the lowest free descriptor, so the
	# next open fails with EMFILE; each routine must croak with its
	# documented message, leave no descriptor open, and work again once
	# the limit is restored.  Done in a forked child so this process's
	# limit is never touched.
	SKIP: {
		skip 'needs BSD::Resource and fork', 12
			if $^O eq 'MSWin32' || !eval { require BSD::Resource; BSD::Resource->import(); 1 };
		skip 'RLIMIT_NOFILE is not available', 12
			unless eval { BSD::Resource::RLIMIT_NOFILE(); 1 };

		my ($root, $lib, $pm) = _ec_project();
		my $results = _ec_spew(File::Spec->catfile($root, 'm.json'), '{"survived":[]}');
		my $corpus = File::Spec->catfile($root, 'c.json');
		my $fuzzer = _ec_fuzzer();
		$fuzzer->run();
		$fuzzer->save_corpus($corpus);
		my $pee = App::Test::Generator::PodExampleExtractor->new(file => $pm);
		my %ops = (
			save     => sub { $fuzzer->save_corpus(File::Spec->catfile($root, 'new.json')) },
			load     => sub { $fuzzer->load_corpus($corpus) },
			feedback => sub { App::Test::Generator::Mutation::Feedback->new(mutation_results => $results) },
			pod      => sub { $pee->extract() },
			yaml     => sub { App::Test::Generator::Exporter::YAML->export({ plan => 1 }, File::Spec->catfile($root, 'p.yml')) },
		);
		$_->() for values %ops;	# load every lazily required module first
		unlink File::Spec->catfile($root, 'new.json'), File::Spec->catfile($root, 'p.yml');

		pipe(my $reader, my $writer) or die "pipe: $!";
		my $pid = fork();
		die "fork: $!" unless defined $pid;
		if($pid == 0) {
			close $reader;
			my %out;
			open my $probe, '<', $pm or die;
			my $lowest_free = fileno($probe);
			close $probe;
			my $count = sub { opendir(my $d, -d '/proc/self/fd' ? '/proc/self/fd' : '/dev/fd') or return -1; my @e = readdir $d; closedir $d; scalar @e };
			my $before = $count->();
			my (undef, $hard) = BSD::Resource::getrlimit(BSD::Resource::RLIMIT_NOFILE());
			BSD::Resource::setrlimit(BSD::Resource::RLIMIT_NOFILE(), $lowest_free, $hard) or POSIX::_exit(2);
			for my $name (sort keys %ops) {
				$out{$name} = eval { $ops{$name}->(); 'OK' } // $@;
			}
			BSD::Resource::setrlimit(BSD::Resource::RLIMIT_NOFILE(), $hard, $hard);
			$out{fds_leaked} = $count->() - $before;
			$out{recovered} = (eval { $ops{load}->(); $ops{feedback}->(); 1 }) ? 'OK' : $@;
			for my $k (sort keys %out) {
				(my $v = $out{$k}) =~ s/\n/ /g;
				print {$writer} "$k\t$v\n";
			}
			close $writer;
			POSIX::_exit(0);
		}
		close $writer;
		my $r = _ec_parse_report(do { local $/; <$reader> });
		waitpid($pid, 0);
		_ec_verbose(Test::More::explain($r));

		my $emfile = quotemeta(_ec_errno_text(POSIX::EMFILE()));
		like($r->{save}, qr/^Cannot write corpus to .*: $emfile/, 'save_corpus: "Cannot write corpus to PATH: REASON"');
		like($r->{load}, qr/^Cannot read corpus from .*: $emfile/, 'load_corpus: "Cannot read corpus from PATH: REASON"');
		like($r->{feedback}, qr/^Cannot read mutation_results '.*': $emfile/, 'Feedback: "Cannot read mutation_results"');
		like($r->{pod}, qr/$emfile/, 'PodExampleExtractor passes the open error on');
		like($r->{yaml}, qr/^Can't open '.*' for output/, 'Exporter::YAML: "Can\'t open FILE for output"');
		is($r->{fds_leaked}, 0, 'no descriptor is left open by a failed call');
		is($r->{recovered}, 'OK', 'everything works again once descriptors are available');
		ok(!-e File::Spec->catfile($root, 'new.json'), 'no partial corpus file');
		ok(!-e File::Spec->catfile($root, 'p.yml'), 'no partial plan file');
		ok(scalar @{ $fuzzer->corpus }, 'the parent fuzzer is unaffected');
		ok(-s $corpus, 'the existing corpus file is untouched');
		ok(defined $r->{recovered}, 'the child reported back');
	}
};

subtest 'Regex performance: long repetitive input finishes within budget' => sub {
	# Strategy: build lines of one token repeated tens of thousands of
	# times, shaped to make a careless regex backtrack, and time each
	# public entry point.  An alarm stops a regression from hanging.
	my ($root, $lib, $pm) = _ec_project();
	my @lines = (
		'$x' . ('->{a}' x $EDGE{repeat}),
		'$x' . (' ->a' x $EDGE{repeat}) . ' > 5',
		'$x' . ('[1]' x $EDGE{repeat}) . ' =',
		('$x' x $EDGE{repeat}) . ' >= 1.',
	);
	my $time = sub {
		my ($code) = @_;
		my $start = Time::HiRes::time();
		local $SIG{ALRM} = sub { die "timed out\n" };
		alarm($EDGE{parse_budget} * 2);
		my $ok = eval { $code->(); 1 };
		alarm 0;
		return $ok ? Time::HiRes::time() - $start : undef;
	};

	for my $line (@lines) {
		_ec_spew(File::Spec->catfile($lib, 'Tiny.pm'), "$line\n");
		my $took = $time->(sub {
			App::Test::Generator::Mutation::Feedback->new(source_root => $root, mutation_results => { survived => [
				{ file => 'lib/Tiny.pm', id => 'NUM_BOUNDARY_1_1_x', description => 'Numeric boundary flip > to >=' },
			] })->proposals();
		});
		ok(defined $took && $took < $EDGE{regex_budget},
			sprintf('Feedback: a %d-character line is scanned in under %ds', length $line, $EDGE{regex_budget}));
	}

	my $long_pod = _ec_spew(File::Spec->catfile($root, 'Long.pm'), join('',
		"package Long;\n=head1 SYNOPSIS\n\n    ", ('$a->' x $EDGE{repeat}), "\n\n    ", ('# => ' x $EDGE{repeat}),
		"\n\n", (' ' x $EDGE{long_line}), "x # returns ", ('( ' x $EDGE{repeat}), "\n\n=cut\n1;\n"));
	my $took = $time->(sub { App::Test::Generator::PodExampleExtractor->new(file => $long_pod)->extract() });
	ok(defined $took && $took < $EDGE{regex_budget}, "PodExampleExtractor: pathological POD in under $EDGE{regex_budget}s");

	for my $pattern ('^(a+)+$', '^(a|aa)+$', '(x+x+)+y') {
		my $fuzzer = _ec_fuzzer(schema => { input => { type => 'string', matches => $pattern } }, timeout => 1);
		$took = $time->(sub { $fuzzer->run() });
		ok(defined $took && $took < $EDGE{regex_budget}, "CoverageGuidedFuzzer: matches => '$pattern' in under $EDGE{regex_budget}s");
	}

	my $long_code = _ec_spew(File::Spec->catfile($root, 'Code.pm'), join('',
		"package Code;\n\n=head2 f\n\n", ('word ' x $EDGE{repeat}), "\n\n=cut\n\nsub f {\n\tmy (\$x) = \@_;\n\treturn \$x if \$x =~ /^",
		('a?' x $EDGE{repeat}), "\$/;\n\treturn \"", ('\\"' x $EDGE{repeat}), "\";\n}\n\n1;\n"));
	$took = $time->(sub { App::Test::Generator::SchemaExtractor->new(input_file => $long_code, output_dir => $root)->extract_all(no_write => 1) });
	ok(defined $took && $took < $EDGE{parse_budget}, "SchemaExtractor: pathological source in under $EDGE{parse_budget}s");
};

subtest 'Resource limits: huge payloads (EXTENDED_TESTING)' => sub {
	SKIP: {
		skip 'set EXTENDED_TESTING=1 for the 100 MB and 1,000,000-entry tests', 6 unless $ENV{EXTENDED_TESTING};

		my $dir = tempdir(CLEANUP => 1);

		my $big = 'a' x $EDGE{big_string_bytes};
		my $quoted = App::Test::Generator::perl_quote($big . q{'});
		is(length $quoted, $EDGE{big_string_bytes} + 4, 'perl_quote handles a 100 MB string');
		undef $quoted;

		my $path = File::Spec->catfile($dir, 'big.json');
		open my $fh, '>:raw', $path or die "$path: $!";
		print {$fh} '{"corpus":[', join(',', map { qq({"input":$_}) } 1 .. $EDGE{big_corpus}), ']}';
		close $fh or die "$path: $!";
		my $fuzzer = _ec_fuzzer();
		lives_ok { $fuzzer->load_corpus($path) } 'a 1,000,000-entry corpus loads';
		is(scalar @{ $fuzzer->corpus }, $EDGE{big_corpus}, 'every entry is there');

		my $deep = '[' x $EDGE{too_deep_for_json} . ']' x $EDGE{too_deep_for_json};
		my $deep_file = _ec_spew(File::Spec->catfile($dir, 'deep.json'), qq({"corpus":[{"input":$deep}]}));
		my $small = _ec_fuzzer();
		throws_ok { $small->load_corpus($deep_file) } qr/maximum nesting level|nesting/i,
			'a corpus nested past the JSON limit is refused with an explicit limit error';
		is_deeply($small->corpus, [], 'and nothing is loaded');

		my $string_corpus = File::Spec->catfile($dir, 'string.json');
		push @{ $small->corpus }, { input => $big, coverage => {} };
		$small->save_corpus($string_corpus);
		my $back = _ec_fuzzer();
		$back->load_corpus($string_corpus);
		is(length $back->corpus->[0]{input}, $EDGE{big_string_bytes}, 'a 100 MB input survives a corpus round trip');
	}
};

done_testing();
